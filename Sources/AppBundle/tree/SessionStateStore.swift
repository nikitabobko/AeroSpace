import AppKit
import Common
import Foundation

struct SavedWindowIdentity: Codable, Equatable, Sendable {
    let pid: Int32
    let nativeWindowId: UInt32?
    let bundleId: String?
    let appName: String?
    let ordinalInApp: Int
}

struct SavedWindowLeaf: Codable, Equatable, Sendable {
    let identity: SavedWindowIdentity
    let weight: Double
    let isFullscreen: Bool
}

struct SavedContainerNode: Codable, Equatable, Sendable {
    let layout: String
    let orientation: String
    let weight: Double
    let children: [SavedTreeChild]
}

enum SavedTreeChild: Codable, Equatable, Sendable {
    case window(SavedWindowLeaf)
    case container(SavedContainerNode)
}

struct SavedWorkspaceState: Codable, Equatable, Sendable {
    let name: String
    let rootContainer: SavedContainerNode
    let floatingWindows: [SavedWindowIdentity]
}

struct SavedSessionState: Codable, Equatable, Sendable {
    let version: Int
    let focusedWorkspaceName: String
    let focusedWindowIdentity: SavedWindowIdentity?
    let workspaces: [SavedWorkspaceState]
}

@MainActor
private func nativeIdForPersistence(_ window: Window) -> UInt32? {
    if let macApp = window.app as? MacApp {
        return macApp.nativeWindowId(of: window.windowId)
    }
    return UInt32(exactly: window.windowId.rawId)
}

@MainActor
private func makeWindowIdentity(_ window: Window, ordinalByAppKey: inout [String: Int]) -> SavedWindowIdentity {
    let appKey = window.app.rawAppBundleId ?? window.app.name ?? "pid:\(window.app.pid)"
    let ordinal = ordinalByAppKey[appKey, default: 0]
    ordinalByAppKey[appKey] = ordinal + 1
    return SavedWindowIdentity(
        pid: window.app.pid,
        nativeWindowId: nativeIdForPersistence(window),
        bundleId: window.app.rawAppBundleId,
        appName: window.app.name,
        ordinalInApp: ordinal,
    )
}

@MainActor
func captureSessionState(
    workspaces: [Workspace],
    focusedWorkspace: Workspace,
    focusedWindow: Window?,
) -> SavedSessionState {
    var ordinalByAppKey: [String: Int] = [:]
    var identityByWindowId: [OpaqueWindowId: SavedWindowIdentity] = [:]

    func captureContainer(_ container: TilingContainer) -> SavedContainerNode {
        var children: [SavedTreeChild] = []
        for child in container.children {
            switch child.nodeCases {
                case .window(let window):
                    let identity = makeWindowIdentity(window, ordinalByAppKey: &ordinalByAppKey)
                    identityByWindowId[window.windowId] = identity
                    children.append(
                        .window(
                            SavedWindowLeaf(
                                identity: identity,
                                weight: Double(window.getWeight(container.orientation)),
                                isFullscreen: window.isFullscreen,
                            ),
                        ),
                    )
                case .tilingContainer(let nested):
                    children.append(.container(captureContainer(nested)))
                default:
                    break
            }
        }
        let parentOrientation = (container.parent as? TilingContainer)?.orientation ?? container.orientation
        return SavedContainerNode(
            layout: container.layout.rawValue,
            orientation: container.orientation == .h ? "h" : "v",
            weight: Double(container.getWeight(parentOrientation)),
            children: children,
        )
    }

    let savedWorkspaces: [SavedWorkspaceState] = workspaces
        .filter { !$0.isEffectivelyEmpty }
        .sorted()
        .map { ws in
            let root = captureContainer(ws.rootTilingContainer)
            let floating: [SavedWindowIdentity] = ws.floatingWindows.map { window in
                let identity = makeWindowIdentity(window, ordinalByAppKey: &ordinalByAppKey)
                identityByWindowId[window.windowId] = identity
                return identity
            }
            return SavedWorkspaceState(name: ws.name, rootContainer: root, floatingWindows: floating)
        }

    let focusedId = focusedWindow.flatMap { identityByWindowId[$0.windowId] }
    return SavedSessionState(
        version: 1,
        focusedWorkspaceName: focusedWorkspace.name,
        focusedWindowIdentity: focusedId,
        workspaces: savedWorkspaces,
    )
}

@MainActor
@discardableResult
func restoreSessionState(_ state: SavedSessionState, availableWindows: [Window]) -> Bool {
    guard state.version == 1, !availableWindows.isEmpty else { return false }

    var pool = availableWindows
    var liveOrdinalByAppKey: [String: Int] = [:]
    var liveOrdinalForWindowId: [OpaqueWindowId: Int] = [:]
    for window in availableWindows {
        let key = window.app.rawAppBundleId ?? window.app.name ?? "pid:\(window.app.pid)"
        let ordinal = liveOrdinalByAppKey[key, default: 0]
        liveOrdinalByAppKey[key] = ordinal + 1
        liveOrdinalForWindowId[window.windowId] = ordinal
    }

    func takeMatch(for identity: SavedWindowIdentity) -> Window? {
        if let nativeId = identity.nativeWindowId,
           let idx = pool.firstIndex(where: { $0.app.pid == identity.pid && nativeIdForPersistence($0) == nativeId })
        {
            return pool.remove(at: idx)
        }
        if let bundleId = identity.bundleId,
           let idx = pool.firstIndex(where: {
               $0.app.rawAppBundleId == bundleId && liveOrdinalForWindowId[$0.windowId] == identity.ordinalInApp
           })
        {
            return pool.remove(at: idx)
        }
        if let bundleId = identity.bundleId,
           let idx = pool.firstIndex(where: { $0.app.rawAppBundleId == bundleId })
        {
            return pool.remove(at: idx)
        }
        if let appName = identity.appName,
           let idx = pool.firstIndex(where: { $0.app.name == appName })
        {
            return pool.remove(at: idx)
        }
        return nil
    }

    var restoredWindowCount = 0
    var focusedWindowMatch: Window? = nil
    var touchedWorkspaces: [Workspace] = []

    func populateContainer(_ saved: SavedContainerNode, into container: TilingContainer) {
        let layout = Layout(rawValue: saved.layout) ?? .tiles
        let orientation: Orientation = saved.orientation == "v" ? .v : .h
        container.layout = layout
        container.changeOrientation(orientation)

        for child in saved.children {
            switch child {
                case .window(let leaf):
                    guard let matched = takeMatch(for: leaf.identity) else { continue }
                    let weight = leaf.weight > 0 ? CGFloat(leaf.weight) : WEIGHT_AUTO
                    matched.bind(to: container, adaptiveWeight: weight, index: INDEX_BIND_LAST)
                    matched.isFullscreen = leaf.isFullscreen
                    restoredWindowCount += 1
                    if leaf.identity == state.focusedWindowIdentity {
                        focusedWindowMatch = matched
                    }
                case .container(let nestedSaved):
                    let nestedLayout = Layout(rawValue: nestedSaved.layout) ?? .tiles
                    let nestedOrientation: Orientation = nestedSaved.orientation == "v" ? .v : .h
                    let weight = nestedSaved.weight > 0 ? CGFloat(nestedSaved.weight) : WEIGHT_AUTO
                    let nested = TilingContainer(
                        parent: container,
                        adaptiveWeight: weight,
                        nestedOrientation,
                        nestedLayout,
                        index: INDEX_BIND_LAST,
                    )
                    populateContainer(nestedSaved, into: nested)
                    if nested.children.isEmpty {
                        nested.unbindFromParent()
                    }
            }
        }
    }

    for savedWs in state.workspaces {
        let workspace = Workspace.get(byName: savedWs.name)
        populateContainer(savedWs.rootContainer, into: workspace.rootTilingContainer)
        for floatingId in savedWs.floatingWindows {
            if let matched = takeMatch(for: floatingId) {
                matched.bindAsFloatingWindow(to: workspace)
                restoredWindowCount += 1
                if floatingId == state.focusedWindowIdentity {
                    focusedWindowMatch = matched
                }
            }
        }
        touchedWorkspaces.append(workspace)
    }

    guard restoredWindowCount > 0 else { return false }

    for ws in touchedWorkspaces {
        ws.normalizeContainers()
    }

    if let focusedWindowMatch {
        _ = focusedWindowMatch.focusWindow()
    } else {
        let targetWs = Workspace.get(byName: state.focusedWorkspaceName)
        if !targetWs.isEffectivelyEmpty {
            _ = targetWs.focusWorkspace()
        }
    }
    return true
}

@MainActor
final class SessionStateStore {
    static let shared = SessionStateStore()

    private var saveTimer: Timer?

    private init() {}

    private var stateFileUrl: URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport
            .appending(component: "AeroSpace", directoryHint: .isDirectory)
            .appending(component: "session-state.json")
    }

    func scheduleSave() {
        if isUnitTest || isStartup { return }
        guard TrayMenuModel.shared.isEnabled,
              TrayMenuModel.shared.experimentalUISettings.restoreSessionState
        else { return }
        saveTimer?.invalidate()
        saveTimer = .scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            Task.startUnstructured { @MainActor in
                self?.saveCurrentStateSync()
            }
        }
    }

    func saveCurrentStateSync() {
        if isUnitTest { return }
        guard TrayMenuModel.shared.experimentalUISettings.restoreSessionState else { return }
        saveTimer?.invalidate()
        saveTimer = nil
        let snapshot = captureSessionState(
            workspaces: Workspace.all,
            focusedWorkspace: globalFocus.workspace,
            focusedWindow: globalFocus.windowOrNil,
        )
        guard !snapshot.workspaces.isEmpty, let url = stateFileUrl else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            // Best-effort persistence; never crash on termination or background save
        }
    }

    @discardableResult
    func restoreSavedState() -> Bool {
        if isUnitTest { return false }
        guard TrayMenuModel.shared.experimentalUISettings.restoreSessionState,
              let url = stateFileUrl,
              let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SavedSessionState.self, from: data)
        else {
            return false
        }
        let allLiveWindows = Workspace.all.flatMap(\.allLeafWindowsRecursive)
        return restoreSessionState(state, availableWindows: allLiveWindows)
    }
}
