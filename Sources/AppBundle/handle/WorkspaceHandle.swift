import AppKit
import Common

/// See also: `WorkspaceNode`
///
/// The handle is safe to pass around and keep across await points (unlike WorkspaceNode values and zippers,
/// which are detached snapshots). All accessors resolve against the current state of the world
struct WorkspaceHandle: AeroAny, Hashable, Comparable, Sendable { // todo think about WorkspaceHandle necessity
    let name: String

    private init(name: String) { self.name = name }

    static func getUnregistered(_ name: String) -> WorkspaceHandle { // todo figure out what is the usage rule.
        return .init(name: name)
    }

    /// Get the handle and make sure the workspace exists in the world
    @MainActor static func getOrCreate(byName name: String) -> WorkspaceHandle {
        _ = globalWorld.getOrCreateWorkspace(name)
        return .init(name: name)
    }

    @MainActor static var all: [WorkspaceHandle] {
        globalWorld.allWorkspaceNames.map { WorkspaceHandle.getUnregistered($0) }.sorted()
    }

    static func < (lhs: WorkspaceHandle, rhs: WorkspaceHandle) -> Bool {
        lhs.name.toLogicalSegments() < rhs.name.toLogicalSegments()
    }

    @MainActor var description: String {
        let description = [
            ("name", name),
            ("isVisible", String(isVisible)),
            ("isEffectivelyEmpty", String(isEffectivelyEmpty)),
            ("doKeepAlive", String(config.persistentWorkspaces.contains(name))),
        ].map { "\($0.0): \(String(describing: $0.1).singleQuoted)" }.joined(separator: ", ")
        return "Workspace(\(description))"
    }

    @MainActor static func garbageCollectUnusedWorkspaces() {
        let focusedWorkspaceName = globalFocus.workspace.name // Resolve the focus before mutating the world
        globalWorld.garbageCollectUnusedWorkspaces(focusedWorkspaceName: focusedWorkspaceName)
    }
}

extension WorkspaceHandle {
    @MainActor var asNode: WorkspaceNode? { globalWorld.workspaceNode(name) }
    @MainActor var nodeOrCreate: WorkspaceNode { globalWorld.getOrCreateWorkspace(name) }
    @MainActor var rootTreeNodeZipper: ContainerZipper {
        ContainerZipper(workspaceName: name, root: nodeOrCreate.rootTilingContainer)
    }

    @MainActor var rootContainerNode: ContainerNode { nodeOrCreate.rootTilingContainer }

    @MainActor var floatingWindows: [WindowHandle] {
        (asNode?.floatingWindows.windowIds ?? []).compactMap { WindowHandle.get(byId: $0) }
    }

    @MainActor var isVisible: Bool { globalWorld.isWorkspaceVisible(name) }

    @MainActor var workspaceMonitorInfo: MonitorInfo {
        if let monitorIndex = globalWorld.monitorIndex(ofWorkspace: name) {
            return globalWorld.monitors[monitorIndex].info
        }
        _ = globalWorld.getOrCreateWorkspace(name)
        return globalWorld.monitors[globalWorld.monitorIndex(ofWorkspace: name).orDie()].info
    }

    @MainActor var forceAssignedMonitorInfo: MonitorInfo? {
        guard let monitorDescriptions = config.workspaceToMonitorForceAssignment[name] else { return nil }
        let sortedMonitors = globalSortedMonitorInfos
        return monitorDescriptions.lazy
            .compactMap { $0.resolveMonitorInfo(sortedMonitors: sortedMonitors) }
            .first
    }

    @MainActor var allLeafWindowsRecursive: [WindowHandle] {
        (asNode?.allWindowIds ?? []).compactMap { WindowHandle.get(byId: $0) }
    }

    @MainActor var mostRecentWindowRecursive: WindowHandle? {
        asNode?.mostRecentWindowIdRecursive.flatMap { WindowHandle.get(byId: $0) }
    }

    @MainActor var anyLeafWindowRecursive: WindowHandle? {
        asNode?.anyLeafWindowIdRecursive.flatMap { WindowHandle.get(byId: $0) }
    }

    @MainActor var isEffectivelyEmpty: Bool { asNode?.isEffectivelyEmpty ?? true }
}
