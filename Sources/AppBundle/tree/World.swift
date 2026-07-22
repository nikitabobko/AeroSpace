import AppKit
import Common

struct WorldNode: Sendable { // todo make normalizations the invariant of the World
    var monitors: [MonitorNode] = []
    fileprivate(set) var workspaces: [String: WorkspaceNode] = [:]
    fileprivate(set) var minimizedWindows = WindowListNode()
    fileprivate(set) var popupWindows = WindowListNode()
}

@MainActor var globalWorld = WorldNode()

/// Data flow:
/// 1. Normal windows become unconventional (minimized, native fullscreen, background native tab)
/// 2. Native background tab detection
/// 3. All remaining unconventional windows are poured into this archive
struct UnconventionalWindowsArchieve {
    private var snapshots: [WorldSnapshot] = []

    mutating func append(_ snapshot: WorldSnapshot) {
        snapshots = snapshots.filter { it in !it.windowsOfInterest.isSubset(of: snapshot.windowsOfInterest) }
        snapshots.append(snapshot)
    }

    // func poll(windowId: UInt32) ->  {
    // }
}

struct WorldSnapshot {
    let allWindowIds: Set<UInt32>
    let world: WorldNode
    let windowsOfInterest: Set<UInt32>

    init(
        _ world: WorldNode,
        windowsOfInterest: Set<UInt32>,
    ) {
        self.world = world
        self.allWindowIds = world.allWindowsIdsRecursive
        self.windowsOfInterest = windowsOfInterest
    }

    init(
        totallyDominatingSnapshot world: WorldNode,
    ) {
        self.world = world
        self.allWindowIds = world.allWindowsIdsRecursive
        self.windowsOfInterest = allWindowIds
    }
}

enum BindTarget {
    case tiling(workspace: String, containerId: ContainerId, index: Int, adaptiveWeight: CGFloat)
    case rootTilingContainer(workspace: String, index: Int, adaptiveWeight: CGFloat)
    case floating(workspace: String)
    case macosFullscreen(workspace: String)
    case macosHiddenApp(workspace: String)
    case minimized
    case popup
}

extension WorldNode {
    func location(ofWindow windowId: UInt32) -> WindowLocation? {
        if minimizedWindows.contains(windowId) { return .minimized }
        if popupWindows.contains(windowId) { return .popup }
        for workspace in workspaces.values {
            switch workspace.kindOfWindow(windowId) {
                case .floating: return .floating(workspace: workspace.name)
                case .macosFullscreen: return .macosFullscreen(workspace: workspace.name)
                case .macosHiddenApp: return .macosHiddenApp(workspace: workspace.name)
                case .tiling:
                    let zipper = ContainerZipper(workspaceName: workspace.name, root: workspace.rootTilingContainer)
                    return zipper.findWindow(windowId).map(WindowLocation.tiling).orDie()
                case nil: break
            }
        }
        return nil
    }

    mutating func restore(snapshot: consuming WorldSnapshot) {
        let monitorInfos = globalUnsortedMonitorInfos
        rearrangeMonitors(accordingTo: monitorInfos)
        var otherWorld = snapshot.world
        otherWorld.rearrangeMonitors(accordingTo: monitorInfos)

        if monitors.count != otherWorld.monitors.count {
            return
        }

        // todo: wip
    }

    var allWindowsIdsRecursive: Set<UInt32> {
        var result = Set<UInt32>()
        collectWindowIdsRecursive(&result)
        return result
    }

    private func collectWindowIdsRecursive(_ out: inout Set<UInt32>) {
        minimizedWindows.collectWindowIdsRecursive(&out)
        popupWindows.collectWindowIdsRecursive(&out)
        for workspace in workspaces.values {
            workspace.collectWindowIdsRecursive(&out)
        }
    }

    func tilingZipper(ofWindow windowId: UInt32) -> WindowZipper? { location(ofWindow: windowId)?.tilingZipperOrNil }

    func workspaceNode(_ name: String) -> WorkspaceNode? {
        workspaces[name]
    }

    func monitorIndex(ofWorkspace name: String) -> Int? {
        monitors.firstIndex(where: { $0.containsWorkspace(name) })
    }

    mutating func modifyWorkspaceIfExists(_ name: String, _ body: (inout WorkspaceNode) -> ()) {
        if workspaces[name] == nil { return }
        body(&workspaces[name]!)
    }

    mutating func commit(_ zipper: ContainerZipper) {
        let root = zipper.zippedUp()
        modifyWorkspaceIfExists(zipper.workspaceName) { $0.rootTilingContainer = root }
    }

    mutating func commit(_ zipper: WindowZipper) {
        commit(zipper.parentZipper)
    }

    @MainActor mutating func getOrCreateWorkspace(_ name: String) -> WorkspaceNode {
        if let existing = workspaces[name] {
            return existing
        }
        let targetMonitorInfo = WorkspaceHandle.getUnregistered(name).forceAssignedMonitorInfo ?? mainMonitorInfo
        let monitorIndex = monitorIndexOrRearrange(for: targetMonitorInfo) ?? 0
        check(monitors.indices.contains(monitorIndex), "The world must have at least one monitor")
        let workspace = WorkspaceNode(
            name: name,
            rootTilingContainer: defaultRootTilingContainer(monitors[monitorIndex].info),
        )
        workspaces[name] = workspace
        monitors[monitorIndex].appendWorkspace(name, markAsMostRecent: false)
        return workspace
    }

    @MainActor mutating func bindWorkspace(_ name: String, toMonitorAt targetMonitorIndex: Int) -> Bool {
        if !monitors.indices.contains(targetMonitorIndex) { return false }
        if !isValidAssignment(workspaceName: name, point: monitors[targetMonitorIndex].info.rect.topLeftCorner) { return false }
        guard let monitorIndex = monitorIndex(ofWorkspace: name) else {
            _ = getOrCreateWorkspace(name)
            return monitorIndex(ofWorkspace: name) == targetMonitorIndex || bindWorkspace(name, toMonitorAt: targetMonitorIndex)
        }
        if monitorIndex == targetMonitorIndex {
            monitors[monitorIndex].raiseMru(workspaceName: name)
            return true
        }
        check(monitors[monitorIndex].removeWorkspace(name))
        monitors[targetMonitorIndex].appendWorkspace(name)
        return true
    }

    func isWorkspaceVisible(_ name: String) -> Bool {
        monitorIndex(ofWorkspace: name).map { monitors[$0].visibleWorkspaceNameOrStale == name } ?? false
    }

    /// `focusedWorkspaceName` is a parameter (and not read from the global focus) because
    /// resolving the focus might mutate the world, which is not allowed while the world is already being mutated
    @MainActor mutating func garbageCollectUnusedWorkspaces(focusedWorkspaceName focusedName: String) {
        for name in config.persistentWorkspaces {
            _ = getOrCreateWorkspace(name) // Make sure that all persistent workspaces are "cached"
        }
        for monitorIndex in monitors.indices {
            let visibleName = monitors[monitorIndex].visibleWorkspaceNameOrStale
            let unusedNames = monitors[monitorIndex].workspaces.filter { name in
                !config.persistentWorkspaces.contains(name) &&
                    workspaces[name]?.isEffectivelyEmpty == true &&
                    visibleName != name &&
                    name != focusedName
            }
            for name in unusedNames {
                monitors[monitorIndex].removeWorkspace(name)
                workspaces.removeValue(forKey: name)
            }
        }
    }

    @MainActor mutating func forceAssignWorkspaces() { // todo make it the invariant of the world itself
        for wsName in config.workspaceToMonitorForceAssignment.keys {
            _ = getOrCreateWorkspace(wsName)
            if let info = WorkspaceHandle.getUnregistered(wsName).forceAssignedMonitorInfo,
               let monitorIndex = monitorIndexOrRearrange(for: info)
            {
                _ = bindWorkspace(wsName, toMonitorAt: monitorIndex)
            }
        }
    }

    @MainActor private func isValidAssignment(workspaceName: String, point: CGPoint) -> Bool {
        switch WorkspaceHandle.getUnregistered(workspaceName).forceAssignedMonitorInfo {
            case let forceAssigned? where forceAssigned.rect.topLeftCorner != point: false
            default: true
        }
    }
}

extension WorldNode {
    @MainActor mutating func setVisibleWorkspace(_ workspaceName: String, monitorIndex: Int) -> Bool {
        if !bindWorkspace(workspaceName, toMonitorAt: monitorIndex) { return false }
        if monitors[monitorIndex].visibleWorkspaceNameOrStale == workspaceName { return true }
        monitors[monitorIndex].prevVisibleWorkspaceName = monitors[monitorIndex].visibleWorkspaceNameOrStale
        monitors[monitorIndex].visibleWorkspaceNameOrStale = workspaceName
        return true
    }

    @MainActor mutating func getVisibleWorkspaceOrCreate(monitorIndex: Int) -> WorkspaceNode {
        let monitor = monitors[monitorIndex]
        if let name = monitor.visibleWorkspaceNameOrStale, monitor.containsWorkspace(name) {
            return workspaces[name].orDie()
        }
        let stub = getStubWorkspaceOrCreate(monitorIndex: monitorIndex)
        check(setVisibleWorkspace(stub.name, monitorIndex: monitorIndex))
        return workspaceNode(stub.name).orDie()
    }

    @MainActor mutating func getStubWorkspaceOrCreate(monitorIndex: Int) -> WorkspaceNode {
        let monitor = monitors[monitorIndex]
        if let prevName = monitor.prevVisibleWorkspaceName,
           workspaceNode(prevName) != nil,
           !isWorkspaceVisible(prevName),
           self.monitorIndex(ofWorkspace: prevName) == monitorIndex,
           WorkspaceHandle.getUnregistered(prevName).forceAssignedMonitorInfo == nil
        {
            return workspaceNode(prevName).orDie()
        }
        if let candidateName = monitor.mostRecentWorkspaceName {
            return workspaceNode(candidateName).orDie()
        }
        for i in 1 ... Int.max {
            let name = String(i)
            if let existing = workspaceNode(name) {
                if existing.isEffectivelyEmpty && !isWorkspaceVisible(name) &&
                    !config.persistentWorkspaces.contains(name) && WorkspaceHandle.getUnregistered(name).forceAssignedMonitorInfo == nil
                {
                    check(bindWorkspace(name, toMonitorAt: monitorIndex))
                    return workspaceNode(name).orDie()
                }
            } else {
                if !config.persistentWorkspaces.contains(name) && WorkspaceHandle.getUnregistered(name).forceAssignedMonitorInfo == nil {
                    _ = getOrCreateWorkspace(name)
                    check(bindWorkspace(name, toMonitorAt: monitorIndex))
                    return workspaceNode(name).orDie()
                }
            }
        }
        die("Can't create empty workspace")
    }

    @discardableResult mutating func unbindWindow(_ windowId: UInt32) -> WindowLocation? {
        guard let location = location(ofWindow: windowId) else { return nil }
        switch location {
            case .minimized: minimizedWindows.removeWindow(windowId)
            case .popup: popupWindows.removeWindow(windowId)
            case .floating(let workspace): modifyWorkspaceIfExists(workspace) { $0.floatingWindows.removeWindow(windowId) }
            case .macosFullscreen(let workspace): modifyWorkspaceIfExists(workspace) { $0.macosFullscreenWindows.removeWindow(windowId) }
            case .macosHiddenApp(let workspace): modifyWorkspaceIfExists(workspace) { $0.macosHiddenAppsWindows.removeWindow(windowId) }
            case .tiling(let zipper):
                let (parent, _, _) = zipper.removeFocused()
                commit(parent)
        }
        return location
    }

    @MainActor mutating func bindWindow(_ windowId: UInt32, to target: BindTarget) {
        unbindWindow(windowId)
        switch target {
            case .minimized:
                minimizedWindows.appendWindow(windowId)
            case .popup:
                popupWindows.appendWindow(windowId)
            case .floating(let workspace):
                _ = getOrCreateWorkspace(workspace)
                modifyWorkspaceIfExists(workspace) { $0.floatingWindows.appendWindow(windowId) }
            case .macosFullscreen(let workspace):
                _ = getOrCreateWorkspace(workspace)
                modifyWorkspaceIfExists(workspace) { $0.macosFullscreenWindows.appendWindow(windowId) }
            case .macosHiddenApp(let workspace):
                _ = getOrCreateWorkspace(workspace)
                modifyWorkspaceIfExists(workspace) { $0.macosHiddenAppsWindows.appendWindow(windowId) }
            case .rootTilingContainer(let workspace, let index, let adaptiveWeight):
                _ = getOrCreateWorkspace(workspace)
                let containerId = workspaceNode(workspace).orDie().rootTilingContainer.id
                bindWindow(windowId, to: .tiling(workspace: workspace, containerId: containerId, index: index, adaptiveWeight: adaptiveWeight))
                return
            case .tiling(let workspace, let containerId, let index, let adaptiveWeight):
                _ = getOrCreateWorkspace(workspace)
                let root = workspaceNode(workspace).orDie().rootTilingContainer
                var zipper = ContainerZipper(workspaceName: workspace, root: root)
                    .findContainer(containerId)
                    .orDie("Container \(containerId) is not found in workspace \(workspace)")
                let weight = zipper.resolveWeight(adaptiveWeight)
                zipper.insertChild(.window(WindowNode(windowId: windowId, adaptiveWeight: weight)), at: index)
                commit(zipper)
        }
        markAsMostRecent(windowId: windowId)
    }

    mutating func markAsMostRecent(windowId: UInt32) {
        guard let location = location(ofWindow: windowId) else { return }
        switch location {
            case .minimized: minimizedWindows.appendWindow(windowId)
            case .popup: popupWindows.appendWindow(windowId)
            case .floating(let workspace):
                modifyWorkspaceIfExists(workspace) {
                    $0.floatingWindows.appendWindow(windowId)
                    $0.raiseMru(.floating)
                }
                raiseWorkspaceMru(workspace)
            case .macosFullscreen(let workspace):
                modifyWorkspaceIfExists(workspace) {
                    $0.macosFullscreenWindows.appendWindow(windowId)
                    $0.raiseMru(.macosFullscreen)
                }
                raiseWorkspaceMru(workspace)
            case .macosHiddenApp(let workspace):
                modifyWorkspaceIfExists(workspace) {
                    $0.macosHiddenAppsWindows.appendWindow(windowId)
                    $0.raiseMru(.macosHiddenApp)
                }
                raiseWorkspaceMru(workspace)
            case .tiling(var zipper):
                zipper.markFocusedAsMostRecent()
                commit(zipper)
                modifyWorkspaceIfExists(zipper.workspaceName) { $0.raiseMru(.tiling) }
                raiseWorkspaceMru(zipper.workspaceName)
        }
    }

    private mutating func raiseWorkspaceMru(_ workspaceName: String) {
        if let monitorIndex = monitorIndex(ofWorkspace: workspaceName) {
            monitors[monitorIndex].raiseMru(workspaceName: workspaceName)
        }
    }
}

@MainActor private func defaultRootTilingContainer(_ monitorInfo: MonitorInfo) -> ContainerNode {
    let orientation: Orientation = switch config.defaultRootContainerOrientation {
        case .horizontal: .h
        case .vertical: .v
        case .auto: monitorInfo.then { $0.width >= $0.height } ? .h : .v
    }
    return ContainerNode(orientation: orientation, layout: config.defaultRootContainerLayout, adaptiveWeight: 1)
}
