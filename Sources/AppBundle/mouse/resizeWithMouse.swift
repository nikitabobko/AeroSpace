import AppKit
import Common

@MainActor
private var resizeWithMouseTask: Task<(), any Error>? = nil

func resizedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let windowId = ax.containingWindowId()
    Task.startUnstructured { @MainActor in
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        guard let windowId, let window = WindowHandle.get(byId: windowId), try await isManipulatedWithMouse(window) else {
            scheduleCancellableCompleteRefreshSession(.ax(notif))
            return
        }
        resizeWithMouseTask?.cancel()
        resizeWithMouseTask = Task.startUnstructured {
            try checkCancellation()
            try await runLightSession(.ax(notif), token) {
                try await resizeWithMouse(window)
            }
        }
    }
}

@MainActor
func resetManipulatedWithMouseIfPossible() async throws {
    if currentlyManipulatedWithMouseWindowId != nil {
        currentlyManipulatedWithMouseWindowId = nil
        adaptiveWeightBeforeResizeWithMouse = [:]
        scheduleCancellableCompleteRefreshSession(.resetManipulatedWithMouse, optimisticallyPreLayoutWorkspaces: true)
    }
}

@MainActor private var adaptiveWeightBeforeResizeWithMouse: [TreeNodeId: CGFloat] = [:]

@MainActor
private func resizeWithMouse(_ window: WindowHandle) async throws { // todo cover with tests
    resetClosedWindowsCache()
    switch window.location {
        case nil: return
        case .floating, .minimized, .macosFullscreen, .popup, .macosHiddenApp:
            return // Nothing to do for floating, or unconventional windows
        case .tiling:
            guard let rect = try await window.getAxRect(.cancellable) else { return }
            guard let lastAppliedLayoutRect = window.lastAppliedLayoutPhysicalRect else { return }
            let table: [(CGFloat, CardinalDirection, Bool)] = [ // (diff, direction, expandTowardsHigherIndices)
                (lastAppliedLayoutRect.minX - rect.minX, .left, false),  // Horizontal, to the left of the window
                (rect.maxY - lastAppliedLayoutRect.maxY, .down, true),   // Vertical, to the down of the window
                (lastAppliedLayoutRect.minY - rect.minY, .up, false),    // Vertical, to the up of the window
                (rect.maxX - lastAppliedLayoutRect.maxX, .right, true),  // Horizontal, to the right of the window
            ]
            for (diff, direction, towardsHigherIndices) in table {
                if abs(diff) <= 5 { continue } // 5 pixels should be enough to fight with accumulated floating precision error
                // Re-locate the window on every iteration: the previous iteration invalidated the zipper
                guard var windowZipper = globalWorld.tilingZipper(ofWindow: window.windowId) else { return }
                guard let (parentZipper, childIndex) = windowZipper.closestParent(hasChildrenInDirection: direction, withLayout: .tiles) else { continue }
                let parentContainer = parentZipper.focus
                let (startIndex, pastTheEndIndex) = towardsHigherIndices
                    ? (childIndex + 1, parentContainer.children.count)
                    : (0, childIndex)
                if pastTheEndIndex - startIndex <= 0 { continue }
                let siblingDiff = diff.div(pastTheEndIndex - startIndex).orDie()
                let orientation = parentContainer.orientation
                let parentDepth = parentZipper.crumbs.count

                // Grow the window and all its ancestors up to the parent container
                if windowZipper.parentContainer.orientation == orientation && windowZipper.parentContainer.layout == .tiles {
                    windowZipper.focus.adaptiveWeight = weightBeforeResize(.window(windowZipper.focus), orientation) + diff
                }
                var cursor = windowZipper.parentZipper
                while cursor.crumbs.count > parentDepth, var parent = cursor.parentZipperOrNil {
                    if parent.focus.orientation == orientation && parent.focus.layout == .tiles {
                        let index = cursor.ownIndex
                        parent.focus.children[index].adaptiveWeight = weightBeforeResize(parent.focus.children[index], orientation) + diff
                    }
                    cursor = parent
                }
                // And shrink the siblings in the direction of the resize
                for index in startIndex ..< pastTheEndIndex {
                    cursor.focus.children[index].adaptiveWeight = weightBeforeResize(cursor.focus.children[index], orientation) - siblingDiff
                }
                globalWorld.commit(cursor)
            }
            currentlyManipulatedWithMouseWindowId = window.windowId
    }
}

@MainActor
private func weightBeforeResize(_ node: TreeNode, _ orientation: Orientation) -> CGFloat {
    if let stashed = adaptiveWeightBeforeResizeWithMouse[node.id] {
        return stashed
    }
    let weight = node.lastAppliedLayoutVirtualRect?.getDimension(orientation) ?? node.adaptiveWeight
    adaptiveWeightBeforeResizeWithMouse[node.id] = weight
    return weight
}
