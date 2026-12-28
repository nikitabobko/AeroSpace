import AppKit
import Common

/// #lockscreen
/// First line of defence against lock screen
///
/// When you lock the screen, all accessibility API becomes unobservable (all attributes become empty, window id
/// becomes nil, etc.) which tricks AeroSpace into thinking that all windows were closed.
/// That's why every time a window dies AeroSpace caches the "entire world" (unless window is already presented in the cache)
/// so that once the screen is unlocked, AeroSpace could restore windows to where they were
///
/// macOS reuses window ids. When a window dies and its id is reused for a new window, it's not a lock screen.
/// The lock screen makes all windows disappear, while id reuse after ordinary closes leaves other cached windows alive.
/// That's why the cache is restored only if all cached windows died since the world was cached.
/// Limitations: if all cached windows die for another reason (the user closes every window one by one, the last app
/// quits) and macOS then reuses one of the ids, it's indistinguishable from the lock screen and the cache is restored.
/// If some cached window survives the lock screen (e.g. its app times out during the refresh), the cache is not
/// restored
@MainActor private var closedWindowsCache = FrozenWorld(monitors: [], windowIds: [])

struct FrozenMonitor: Sendable {
    let visibleWorkspace: String
    let topLeftCorner: Point
    let workspaces: [FrozenWorkspace]

    @MainActor init(_ monitor: Monitor) {
        self.topLeftCorner = monitor.info.rect.topLeftCorner
        self.workspaces = monitor.getWorkspacesContainerOrCreate().children.map { FrozenWorkspace($0 as! Workspace) }
        self.visibleWorkspace = monitor.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: monitor).name
    }
}

struct FrozenWorkspace: Sendable {
    let name: String
    let rootTilingNode: FrozenContainer
    let floatingWindows: [FrozenWindow]
    let macosUnconventionalWindows: [FrozenWindow]
    let mostRecentWindowId: OpaqueWindowId?

    @MainActor init(_ workspace: Workspace) {
        name = workspace.name
        mostRecentWindowId = workspace.mostRecentWindowRecursive?.windowId
        rootTilingNode = FrozenContainer(workspace.rootTilingContainer)
        floatingWindows = workspace.floatingWindows.map(FrozenWindow.init)
        macosUnconventionalWindows =
            workspace.macOsNativeHiddenAppsWindowsContainer.children.map { FrozenWindow($0 as! Window) } +
            workspace.macOsNativeFullscreenWindowsContainer.children.map { FrozenWindow($0 as! Window) }
    }
}

/// Takes the snapshot of the world (unless it's already cached) and records the window death.
/// `skipSnapshot` only skips taking the snapshot, the death is always recorded
@MainActor func cacheClosedWindowIfNeeded(_ closedWindowId: OpaqueWindowId, skipSnapshot: Bool) {
    if !skipSnapshot {
        let allWs = Workspace.all
        let allWindowIds = allWs.flatMap { collectAllWindowIdsRecursive($0) }.toSet()
        if !allWindowIds.isSubset(of: closedWindowsCache.windowIds) { // not cached yet
            closedWindowsCache = FrozenWorld(
                monitors: Monitor.all.map(FrozenMonitor.init),
                windowIds: allWindowIds,
            )
        }
    }
    if closedWindowsCache.windowIds.contains(closedWindowId) { // Popups aren't cached
        closedWindowsCache.closedWindowIds.insert(closedWindowId)
    }
}

@MainActor func isInClosedWindowsCache(_ windowId: OpaqueWindowId) -> Bool {
    closedWindowsCache.windowIds.contains(windowId)
}

@MainActor func restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: Window) async throws -> Bool {
    if !isInClosedWindowsCache(newlyDetectedWindow.windowId) {
        return false
    }
    if closedWindowsCache.closedWindowIds != closedWindowsCache.windowIds {
        // Not a lock screen, because some of the cached windows didn't die. macOS reused the id of a closed window
        // for a new window. The cache is stale because it contains the reused id
        resetClosedWindowsCache()
        return false
    }
    let monitors = globalUnsortedMonitorInfos
    let topLeftCornerToMonitorInfo = monitors.grouped { $0.rect.topLeftCorner }

    for monitor in closedWindowsCache.monitors {
        for frozenWorkspace in monitor.workspaces {
            let workspace = Workspace.getOrCreate(byName: frozenWorkspace.name)
            _ = topLeftCornerToMonitorInfo[monitor.topLeftCorner]?
                .singleOrNil()?
                .bindWorkspace(workspace)
            for frozenWindow in frozenWorkspace.floatingWindows {
                MacWindow.get(byId: frozenWindow.id)?.bindAsFloatingWindow(to: workspace)
            }
            for frozenWindow in frozenWorkspace.macosUnconventionalWindows { // Will get fixed by normalizations
                MacWindow.get(byId: frozenWindow.id)?.bindAsFloatingWindow(to: workspace)
            }
            let prevRoot = workspace.rootTilingContainer // Save prevRoot into a variable to avoid it being garbage collected earlier than needed
            let potentialOrphans = prevRoot.allLeafWindowsRecursive
            prevRoot.unbindFromParent()
            restoreTreeRecursive(frozenContainer: frozenWorkspace.rootTilingNode, parent: workspace, index: INDEX_BIND_LAST)
            for window in (potentialOrphans - workspace.rootTilingContainer.allLeafWindowsRecursive) {
                _ = try await window.relayoutWindow(on: workspace, .cancellable, forceTile: true)
            }
            if let mostRecentWindow = frozenWorkspace.mostRecentWindowId.flatMap({ MacWindow.get(byId: $0) }),
               mostRecentWindow.nodeWorkspace == workspace
            {
                mostRecentWindow.markAsMostRecentChild()
            }
        }

        _ = topLeftCornerToMonitorInfo[monitor.topLeftCorner]?
            .singleOrNil()?
            .setVisibleWorkspace(Workspace.getOrCreate(byName: monitor.visibleWorkspace))
    }
    return true
}

@discardableResult
@MainActor
private func restoreTreeRecursive(frozenContainer: FrozenContainer, parent: NonLeafTreeNodeObject, index: Int) -> Bool {
    let container = TilingContainer(
        parent: parent,
        adaptiveWeight: frozenContainer.weight,
        frozenContainer.orientation,
        frozenContainer.layout,
        index: index,
    )
    defer {
        for index in frozenContainer.childIndicesInMruOrder.reversed() {
            container.children.getOrNil(atIndex: index)?.markAsMostRecentChild()
        }
    }

    for (index, child) in frozenContainer.children.enumerated() {
        switch child {
            case .window(let w):
                // Stop the loop if can't find the window, because otherwise all the subsequent windows will have incorrect index
                guard let window = MacWindow.get(byId: w.id) else { return false }
                window.bind(to: container, adaptiveWeight: w.weight, index: index)
            case .container(let c):
                // There is no reason to continue
                if !restoreTreeRecursive(frozenContainer: c, parent: container, index: index) { return false }
        }
    }
    return true
}

// Consider the following case:
// 1. Close window
// 2. The previous step lead to caching the whole world
// 3. Change something in the layout
// 4. Lock the screen
// 5. The cache won't be updated because all alive windows are already cached
// 6. Unlock the screen
// 7. The wrong cache is used
//
// That's why we have to reset the cache every time layout changes. The layout can only be changed by running commands
// and with mouse manipulations
@MainActor func resetClosedWindowsCache() {
    closedWindowsCache = FrozenWorld(monitors: [], windowIds: [])
}
