import AppKit
import Common

// OpaqueWindowId can be reassigned on restart, particularly with native tabs.
// It is only a local reference within a snapshot. Match the live window separately.
struct SessionIdentity: Codable, Hashable, Sendable {
    // periphery:ignore - Used by synthesized Hashable and Codable conformances
    let nativeId: UInt32
    // periphery:ignore - Used by synthesized Hashable and Codable conformances
    let pid: Int32
    // periphery:ignore - Used by synthesized Hashable and Codable conformances
    let launched: Date
    // periphery:ignore - Used by synthesized Hashable and Codable conformances
    let bundle: String?

    @MainActor static func identify(_ window: Window) -> Self? {
        guard let app = window.app as? MacApp, let launched = app.nsApp.launchDate,
              let id = app.nativeWindowId(of: window.windowId), id != 0 else { return nil }
        return Self(nativeId: id, pid: app.pid, launched: launched, bundle: app.rawAppBundleId)
    }
}

struct SessionLayout: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let identity: SessionIdentity
        let frame: SessionFrame?
        let floating: Bool
        let fullscreen: Bool
        let noOuterGaps: Bool
    }

    let version: Int
    let focusedWorkspace: String
    let monitors: [FrozenMonitor]
    let windows: [OpaqueWindowId: Entry]

    @MainActor static func capture(
        identify: @MainActor (Window) -> SessionIdentity? = SessionIdentity.identify,
    ) -> Self? {
        var entries = [OpaqueWindowId: Entry]()
        for workspace in Workspace.all {
            for window in workspace.allLeafWindowsRecursive {
                guard let identity = identify(window) else { continue }
                let floating = window.isFloatingInSession
                entries[window.windowId] = Entry(
                    identity: identity,
                    frame: floating ? window.sessionFrame : nil,
                    floating: floating,
                    fullscreen: window.isFullscreen,
                    noOuterGaps: window.noOuterGapsInFullscreen,
                )
            }
        }
        guard !entries.isEmpty else { return nil }
        let monitors = Monitor.all.sorted { $0.info.monitorAppKitNsScreenScreensId < $1.info.monitorAppKitNsScreenScreensId }
        return Self(version: 1, focusedWorkspace: globalFocus.workspace.name, monitors: monitors.map(FrozenMonitor.init), windows: entries)
    }

    // Reject malformed graphs before detaching anything from the live tree.
    var isValid: Bool {
        guard version == 1, !windows.isEmpty,
              Set(windows.values.map(\.identity)).count == windows.count else { return false }
        var names = Set<String>()
        var ids = Set<OpaqueWindowId>()
        for monitor in monitors {
            guard monitor.workspaces.contains(where: { $0.name == monitor.visibleWorkspace }) else { return false }
            for workspace in monitor.workspaces {
                guard case .success = WorkspaceName.parse(workspace.name),
                      names.insert(workspace.name).inserted,
                      workspace.rootTilingNode.validate(ids: &ids) else { return false }
                guard workspace.floatingWindows.allSatisfy({ windows[$0.id]?.floating != false }) else { return false }
                for window in workspace.floatingWindows + workspace.macosUnconventionalWindows {
                    guard ids.insert(window.id).inserted else { return false }
                }
            }
        }
        return names.contains(focusedWorkspace) && Set(windows.keys).isSubset(of: ids)
    }

    @MainActor func restore(
        _ live: [Window],
        identify: @MainActor (Window) -> SessionIdentity? = SessionIdentity.identify,
    ) -> Bool {
        guard isValid else { return false }
        let savedIDs = Dictionary(uniqueKeysWithValues: windows.map { ($0.value.identity, $0.key) })
        var matches = [OpaqueWindowId: Window]()
        for window in live where window.nodeWorkspace != nil {
            if let key = identify(window), let saved = savedIDs[key] { matches[saved] = window }
        }
        guard !matches.isEmpty else { return false }
        let screens = globalUnsortedMonitorInfos
        guard !screens.isEmpty else { return false }

        // Move every matched window out first. An unmatched startup window stays
        // in the workspace selected by its on-window-detected rules.
        var nativeParents = [OpaqueWindowId: WindowParentCases.Kind]()
        for (id, window) in matches {
            nativeParents[id] = window.windowParentCases?.kind
            window.unbindFromParent()
        }
        for monitor in monitors {
            let screen = monitor.resolve(in: screens)
            for saved in monitor.workspaces {
                let workspace = Workspace.getOrCreate(byName: saved.name)
                _ = screen?.bindWorkspace(workspace) // respects workspace-to-monitor-force-assignment
                var tiled = [OpaqueWindowId: Window]()
                for id in saved.windowIDs {
                    guard let window = matches[id], let entry = windows[id] else { continue }
                    switch nativeParents[id] {
                        case .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
                            let parent: NonLeafTreeNodeObject = nativeParents[id] == .macosFullscreenWindowsContainer
                                ? workspace.macOsNativeFullscreenWindowsContainer : workspace.macOsNativeHiddenAppsWindowsContainer
                            window.layoutReason = .macos(prevParentKind: entry.floating ? .floatingWindowsContainer : .tilingContainer)
                            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
                            if let frame = entry.frame { window.restoreSessionFrame(frame, on: workspace) }
                        case _ where entry.floating:
                            window.bindAsFloatingWindow(to: workspace)
                            if let frame = entry.frame { window.restoreSessionFrame(frame, on: workspace) }
                        default:
                            window.isFullscreen = entry.fullscreen
                            window.noOuterGapsInFullscreen = entry.noOuterGaps
                            tiled[id] = window
                    }
                }

                saved.restoreTiling(in: workspace, windows: tiled)
                if let id = saved.mostRecentWindowId, let recent = matches[id], recent.nodeWorkspace === workspace {
                    recent.markAsMostRecentChild()
                }
            }
            _ = screen?.setVisibleWorkspace(Workspace.getOrCreate(byName: monitor.visibleWorkspace))
        }
        // Multiple old monitors can now resolve to the same display. setFocus
        // short-circuits for an unchanged focus, even if a different desk is visible.
        let focused = Workspace.getOrCreate(byName: focusedWorkspace)
        _ = focused.workspaceMonitorInfo.setVisibleWorkspace(focused)
        _ = focused.focusWorkspace()
        return true
    }
}

extension FrozenMonitor {
    func resolve(in screens: [MonitorInfo]) -> MonitorInfo? {
        let named = screens.filter { $0.name == name }
        if named.count == 1 { return named.first }
        return (named.isEmpty ? screens : named).first { $0.rect.topLeftCorner == topLeftCorner }
    }
}

extension FrozenWorkspace {
    var windowIDs: [OpaqueWindowId] {
        rootTilingNode.windowIDs + (floatingWindows + macosUnconventionalWindows).map(\.id)
    }

    @MainActor
    fileprivate func restoreTiling(in workspace: Workspace, windows: [OpaqueWindowId: Window]) {
        let root = workspace.rootTilingContainer
        guard !windows.isEmpty || root.isEffectivelyEmpty else { return }

        // Keep new windows in their existing groups, including nested splits.
        let newChildren = root.children.filter { !$0.isEffectivelyEmpty }
        for child in root.children { child.unbindFromParent() }
        rootTilingNode.populate(root, using: windows)

        let nowTiled = macosUnconventionalWindows.compactMap { windows[$0.id] }
        for child in newChildren + nowTiled {
            child.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }

        // Derive visibility for nested groups before sharing the available width or height.
        workspace.normalizeContainers()
        root.fitSessionWeights()
    }
}

extension FrozenContainer {
    fileprivate var windowIDs: [OpaqueWindowId] {
        children.flatMap { child -> [OpaqueWindowId] in
            switch child {
                case .window(let w): [w.id]
                case .container(let c): c.windowIDs
            }
        }
    }

    fileprivate func validate(ids: inout Set<OpaqueWindowId>) -> Bool {
        for child in children {
            switch child {
                case .window(let w):
                    guard ids.insert(w.id).inserted, abs(w.weight) < 1_000_000 else { return false }
                case .container(let c):
                    guard abs(c.weight) < 1_000_000, c.validate(ids: &ids) else { return false }
            }
        }
        return true
    }

    @MainActor fileprivate func populate(_ parent: TilingContainer, using windows: [OpaqueWindowId: Window]) {
        parent.changeOrientation(orientation)
        parent.layout = layout
        var restored = [Int: TreeNode]()
        for (index, child) in children.enumerated() {
            switch child {
                case .window(let w):
                    guard let window = windows[w.id] else { continue }
                    window.bind(to: parent, adaptiveWeight: max(1, w.weight), index: INDEX_BIND_LAST)
                    restored[index] = window
                case .container(let c):
                    let nested = TilingContainer(parent: parent, adaptiveWeight: max(1, c.weight), c.orientation, c.layout, index: INDEX_BIND_LAST)
                    c.populate(nested, using: windows)
                    if nested.children.isEmpty { nested.unbindFromParent() } else { restored[index] = nested }
            }
        }
        // Indices in the saved MRU order still refer to the unpruned children.
        for index in childIndicesInMruOrder.reversed() { restored[index]?.markAsMostRecentChild() }
    }
}

extension TilingContainer {
    // layoutTiles distributes leftover points equally. First rescale weights
    // proportionally for a smaller display or a missing sibling.
    @MainActor fileprivate func fitSessionWeights() {
        if layout == .tiles {
            let total = inhabitedChildren.reduce(CGFloat.zero) { $0 + $1.getWeight(orientation) }
            let available = getWeight(orientation)
            if total > 0 && available > 0 {
                for child in inhabitedChildren {
                    child.setWeight(orientation, child.getWeight(orientation) / total * available)
                }
            }
        }
        for child in children { (child as? TilingContainer)?.fitSessionWeights() }
    }
}
