import AppKit
import Common

@MainActor
private var moveWithMouseTask: Task<(), any Error>? = nil

func movedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let windowId = ax.containingWindowId()
    let notif = notif as String
    Task.startUnstructured { @MainActor in
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        guard let windowId, let window = WindowHandle.get(byId: windowId), try await isManipulatedWithMouse(window) else {
            scheduleCancellableCompleteRefreshSession(.ax(notif))
            return
        }
        moveWithMouseTask?.cancel()
        moveWithMouseTask = Task.startUnstructured {
            try checkCancellation()
            try await runLightSession(.ax(notif), token) {
                try await moveWithMouse(window)
            }
        }
    }
}

@MainActor
private func moveWithMouse(_ window: WindowHandle) async throws { // todo cover with tests
    resetClosedWindowsCache()
    switch window.location {
        case .floating:
            try await moveFloatingWindow(window)
        case .macosFullscreen, .minimized, .popup, .macosHiddenApp:
            return // Unconventional windows can't be moved with mouse
        case .tiling:
            moveTilingWindow(window)
        case nil: return
    }
}

@MainActor
private func moveFloatingWindow(_ window: WindowHandle) async throws {
    guard let targetWorkspace = try await window.getCenter(.cancellable)?.monitorApproximation.visibleWorkspace else { return }
    guard let location = window.location else { return }
    switch location {
        case .floating(let workspaceName) where workspaceName != targetWorkspace.name:
            window.bindAsFloatingWindow(to: targetWorkspace)
        case .floating, .macosFullscreen, .macosHiddenApp, .minimized, .popup, .tiling: break
    }
}

@MainActor
private func moveTilingWindow(_ window: WindowHandle) {
    currentlyManipulatedWithMouseWindowId = window.windowId
    window.lastAppliedLayoutPhysicalRect = nil
    let mouseLocation = mouseLocation
    let targetWorkspace = mouseLocation.monitorApproximation.visibleWorkspace
    let swapTarget = mouseLocation
        .findWindowRecursively(in: .container(targetWorkspace.rootContainerNode), virtual: false, fullscreenCoversAll: false)?
        .takeIf { $0 != window }
    if targetWorkspace != window.nodeWorkspace { // Move window to a different monitor
        if let swapTarget, let zipper = swapTarget.tilingZipper {
            let parentData = zipper.parentContainer
            let index: Int = if let targetRect = swapTarget.lastAppliedLayoutPhysicalRect {
                mouseLocation.getProjection(parentData.orientation) >= targetRect.center.getProjection(parentData.orientation)
                    ? zipper.ownIndex + 1
                    : zipper.ownIndex
            } else {
                0
            }
            globalWorld.bindWindow(window.windowId, to: .tiling(workspace: targetWorkspace.name, containerId: parentData.id, index: index, adaptiveWeight: WEIGHT_AUTO))
        } else {
            globalWorld.bindWindow(window.windowId, to: .rootTilingContainer(workspace: targetWorkspace.name, index: 0, adaptiveWeight: WEIGHT_AUTO))
        }
    } else if let swapTarget {
        swapWindows(mruDominant: window, swapTarget)
    }
}

@MainActor
func swapWindows(mruDominant window1: WindowHandle, _ window2: WindowHandle) {
    if window1 == window2 { return }

    guard let target1 = window1.location?.asBindTarget else { return }
    guard let target2 = window2.location?.asBindTarget else { return }

    globalWorld.bindWindow(window2.windowId, to: target1)
    globalWorld.bindWindow(window1.windowId, to: target2)
}

extension CGPoint {
    @MainActor
    func findWindowRecursively(
        in tree: TreeNode,
        virtual: Bool,
        fullscreenCoversAll: Bool,
    ) -> WindowHandle? {
        if fullscreenCoversAll {
            if let windowId = tree.mostRecentWindowIdRecursive,
               let window = WindowHandle.get(byId: windowId),
               window.isFullscreen
            {
                return window
            }
        }
        return _findWindowRecursively(in: tree, virtual: virtual)
    }

    @MainActor
    private func _findWindowRecursively(in node: TreeNode, virtual: Bool) -> WindowHandle? {
        switch node {
            case .window(let windowNode):
                return WindowHandle.get(byId: windowNode.windowId)
            case .container(let container):
                let point = self
                let target: TreeNode? = switch container.layout {
                    case .tiles:
                        container.children.first(where: {
                            (virtual ? $0.lastAppliedLayoutVirtualRect : $0.lastAppliedLayoutPhysicalRect)?.contains(point) == true
                        })
                    case .accordion:
                        container.mostRecentChild
                }
                guard let target else { return nil }
                return _findWindowRecursively(in: target, virtual: virtual)
        }
    }
}
