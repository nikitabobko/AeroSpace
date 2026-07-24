import AppKit
import Common

/// First line of defence against lock screen
///
/// When you lock the screen, all accessibility API becomes unobservable (all attributes become empty, window id
/// becomes nil, etc.) which tricks AeroSpace into thinking that all windows were closed.
/// That's why every time a window dies AeroSpace caches the "entire world" (unless window is already presented in the cache)
/// so that once the screen is unlocked, AeroSpace could restore windows to where they were
@MainActor private var closedWindowsCache = FrozenWorld(monitors: [], windowIds: [])

struct FrozenMonitor: Sendable {
    let visibleWorkspace: String
    let topLeftCorner: CGPoint
    let workspaces: [FrozenWorkspace]

    @MainActor init(monitorIndex: Int) {
        let monitor = globalWorld.monitors[monitorIndex]
        topLeftCorner = monitor.info.rect.topLeftCorner
        workspaces = monitor.workspaces.map { FrozenWorkspace(globalWorld.workspaces[$0].orDie()) }
        visibleWorkspace = globalWorld.getVisibleWorkspaceOrCreate(monitorIndex: monitorIndex).name
    }
}

struct FrozenWorkspace: Sendable {
    let name: String
    let rootTilingNode: FrozenContainer
    let floatingWindows: [FrozenWindow]
    let macosUnconventionalWindows: [FrozenWindow]

    init(_ workspace: WorkspaceNode) {
        name = workspace.name
        rootTilingNode = FrozenContainer(workspace.rootTilingContainer, isRoot: true)
        floatingWindows = workspace.floatingWindows.windows.map(FrozenWindow.init(untiled:))
        macosUnconventionalWindows =
            workspace.macosHiddenAppsWindows.windows.map(FrozenWindow.init(untiled:)) +
            workspace.macosFullscreenWindows.windows.map(FrozenWindow.init(untiled:))
    }
}

@MainActor func cacheClosedWindowIfNeeded() {
    let allWindowIds = globalWorld.workspaces.values.flatMap(\.allWindowIds).toSet()
    if allWindowIds.isSubset(of: closedWindowsCache.windowIds) {
        return // already cached
    }
    closedWindowsCache = FrozenWorld(
        monitors: globalWorld.monitors.indices.map { FrozenMonitor(monitorIndex: $0) },
        windowIds: allWindowIds,
    )
}

@MainActor func restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: WindowHandle) async throws -> Bool {
    if !closedWindowsCache.windowIds.contains(newlyDetectedWindow.windowId) {
        return false
    }
    let monitors = globalUnsortedMonitorInfos
    let topLeftCornerToMonitorInfo = monitors.grouped { $0.rect.topLeftCorner }

    for monitor in closedWindowsCache.monitors {
        for frozenWorkspace in monitor.workspaces {
            let workspace = WorkspaceHandle.getOrCreate(byName: frozenWorkspace.name)
            _ = topLeftCornerToMonitorInfo[monitor.topLeftCorner]?
                .singleOrNil()?
                .bindWorkspace(workspace)
            for frozenWindow in frozenWorkspace.floatingWindows {
                MacWindowHandle.get(byId: frozenWindow.id)?.bindAsFloatingWindow(to: workspace)
            }
            for frozenWindow in frozenWorkspace.macosUnconventionalWindows { // Will get fixed by normalizations
                MacWindowHandle.get(byId: frozenWindow.id)?.bindAsFloatingWindow(to: workspace)
            }
            let potentialOrphans = workspace.asNode?.rootTilingContainer.allWindowIdsRecursive ?? []
            let restoredRoot = restoreTreeRecursive(frozenContainer: frozenWorkspace.rootTilingNode)
            globalWorld.modifyWorkspaceIfExists(workspace.name) { $0.rootTilingContainer = restoredRoot }
            let restoredWindowIds = restoredRoot.allWindowIdsRecursive
            for orphanId in potentialOrphans where !restoredWindowIds.contains(orphanId) {
                if let window = MacWindowHandle.get(byId: orphanId) {
                    try await window.relayoutWindow(on: workspace, .cancellable, forceTile: true)
                }
            }
        }

        _ = topLeftCornerToMonitorInfo[monitor.topLeftCorner]?
            .singleOrNil()?
            .setVisibleWorkspace(WorkspaceHandle.getOrCreate(byName: monitor.visibleWorkspace))
    }
    return true
}

@MainActor private func restoreTreeRecursive(frozenContainer: FrozenContainer) -> ContainerNode {
    var container = ContainerNode(
        orientation: frozenContainer.orientation,
        layout: frozenContainer.layout,
        adaptiveWeight: frozenContainer.weight,
    )

    loop: for child in frozenContainer.children {
        switch child {
            case .window(let w):
                // Stop the loop if can't find the window, because otherwise all the subsequent windows will have incorrect index
                guard MacWindowHandle.get(byId: w.id) != nil else { break loop }
                globalWorld.unbindWindow(w.id) // Detach from wherever the window is now
                container.insertChild(.window(WindowTreeNode(windowId: w.id, adaptiveWeight: w.weight)), at: INDEX_BIND_LAST)
            case .container(let c):
                container.insertChild(.container(restoreTreeRecursive(frozenContainer: c)), at: INDEX_BIND_LAST)
        }
    }
    return container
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
