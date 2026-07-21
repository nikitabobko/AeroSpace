import AppKit
import Common

struct MoveCommand: Command {
    let args: MoveCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let direction = args.direction.val
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        if await shouldFailBecauseFullscreen_nonCancellable(
            window: currentWindow,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        switch currentWindow.location {
            case nil: return .fail
            case .tiling(let zipper):
                let indexOfSiblingTarget = zipper.ownIndex + direction.focusOffset
                if zipper.parentContainer.orientation == direction.orientation && zipper.siblingsIndicies.contains(indexOfSiblingTarget) {
                    switch zipper.parentContainer.children[indexOfSiblingTarget] {
                        case .container(let topLevelSiblingTargetContainer):
                            return deepMoveIn(window: currentWindow, into: topLevelSiblingTargetContainer, in: zipper.workspaceName, moveDirection: direction, io)
                        case .window: // "swap windows"
                            var (parentZipper, removed, _) = zipper.removeFocused()
                            parentZipper.insertChild(removed, at: indexOfSiblingTarget)
                            globalWorld.commit(parentZipper)
                            globalWorld.markAsMostRecent(windowId: currentWindow.windowId)
                            return .succ
                    }
                } else {
                    return moveOut(tilingWindow: currentWindow, zipper: zipper, direction: direction, io, args, env)
                }
            case .floating: // floating window
                return .fail(io.err("moving floating windows isn't yet supported")) // todo
            case .minimized, .macosFullscreen, .macosHiddenApp:
                return .fail(io.err(moveOutMacosUnconventionalWindow))
            case .popup:
                return .fail(io.err(bugPrompt())) // Impossible
        }
    }
}

@MainActor private func hitWorkspaceBoundaries(
    _ window: WindowHandle,
    _ workspace: WorkspaceHandle,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
    _ direction: CardinalDirection,
    _ env: CmdEnv,
) -> BinaryExitCode {
    switch args.boundaries {
        case .workspace:
            switch args.boundariesAction {
                case .stop: return .succ
                case .fail: return .fail
                case .createImplicitContainer:
                    createImplicitContainerAndMoveWindow(window, workspace, direction)
                    return .succ
            }
        case .allMonitorsOuterFrame:
            guard let (monitors, index) = window.nodeMonitorInfo?.findRelativeMonitor(inDirection: direction) else {
                return .fail(io.err("Should never happen. Can't find the current monitor"))
            }

            if monitors.indices.contains(index) {
                let moveNodeToMonitorArgs = MoveNodeToMonitorCmdArgs(target: .direction(direction))
                    .copy(\.windowId, window.windowId)
                    .copy(\.focusFollowsWindow, globalFocus.windowOrNil == window)

                return MoveNodeToMonitorCommand(args: moveNodeToMonitorArgs).run(env, io)
            } else {
                return hitAllMonitorsOuterFrameBoundaries(window, workspace, args, direction)
            }
    }
}

@MainActor private func hitAllMonitorsOuterFrameBoundaries(
    _ window: WindowHandle,
    _ workspace: WorkspaceHandle,
    _ args: MoveCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop: return .succ
        case .fail: return .fail
        case .createImplicitContainer:
            createImplicitContainerAndMoveWindow(window, workspace, direction)
            return .succ
    }
}

private let moveOutMacosUnconventionalWindow = "moving macOS fullscreen, minimized windows and windows of hidden apps isn't yet supported. This behavior is subject to change"

@MainActor private func moveOut(
    tilingWindow window: WindowHandle,
    zipper: WindowZipper,
    direction: CardinalDirection,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
    _ env: CmdEnv,
) -> BinaryExitCode {
    // Find the innermost ancestor container whose parent container has the orientation of the move
    var innerMost = zipper.parentZipper
    while let parent = innerMost.parentZipperOrNil, parent.focus.orientation != direction.orientation {
        innerMost = parent
    }
    if let parent = innerMost.parentContainerOrNil {
        check(parent.orientation == direction.orientation)
        let ownIndex = innerMost.ownIndex
        globalWorld.bindWindow(
            window.windowId,
            to: .tiling(workspace: innerMost.workspaceName, containerId: parent.id, index: ownIndex + direction.insertionOffset, adaptiveWeight: WEIGHT_AUTO),
        )
        return .succ
    } else {
        return hitWorkspaceBoundaries(window, innerMost.workspace, io, args, direction, env)
    }
}

@MainActor private func createImplicitContainerAndMoveWindow(
    _ window: WindowHandle,
    _ workspace: WorkspaceHandle,
    _ direction: CardinalDirection,
) {
    var newRoot = ContainerNode(orientation: direction.orientation, layout: .tiles, adaptiveWeight: 1)
    globalWorld.modifyWorkspaceIfExists(workspace.name) { workspaceNode in
        var prevRoot = workspaceNode.rootTilingContainer
        prevRoot.adaptiveWeight = 1
        newRoot.insertChild(.container(prevRoot), at: 0)
        workspaceNode.rootTilingContainer = newRoot
    }
    globalWorld.bindWindow(
        window.windowId,
        to: .rootTilingContainer(workspace: workspace.name, index: direction.insertionOffset, adaptiveWeight: WEIGHT_AUTO),
    )
}

@MainActor private func deepMoveIn(
    window: WindowHandle,
    into container: ContainerNode,
    in workspaceName: String,
    moveDirection: CardinalDirection,
    _ io: CmdIo,
) -> BinaryExitCode {
    switch TreeNode.container(container).findDeepMoveInTargetRecursive(moveDirection.orientation) {
        case .container(let deepTarget):
            globalWorld.bindWindow(
                window.windowId,
                to: .tiling(workspace: workspaceName, containerId: deepTarget.id, index: 0, adaptiveWeight: WEIGHT_AUTO),
            )
        case .window(let deepTarget):
            guard let deepTargetZipper = globalWorld.tilingZipper(ofWindow: deepTarget.windowId) else { return .fail(io.err(bugPrompt())) }
            let parent = deepTargetZipper.parentContainer
            let deepTargetIndex = deepTargetZipper.ownIndex
            globalWorld.bindWindow(
                window.windowId,
                to: .tiling(workspace: workspaceName, containerId: parent.id, index: deepTargetIndex + 1, adaptiveWeight: WEIGHT_AUTO),
            )
    }
    return .succ
}

extension TreeNode {
    fileprivate func findDeepMoveInTargetRecursive(_ orientation: Orientation) -> TreeNode { // todo return zipper
        switch self {
            case .window:
                self
            case .container(let container) where container.orientation == orientation:
                .container(container)
            case .container(let container):
                container.mostRecentChild.orDie("Empty containers must be detached during normalization")
                    .findDeepMoveInTargetRecursive(orientation)
        }
    }
}

func shouldFailBecauseFullscreen_nonCancellable(
    window: WindowHandle,
    failIfFullscreen: Bool,
    failIfMacosNativeFullscreen: Bool,
) async -> Bool {
    if failIfFullscreen && window.isFullscreen {
        return true
    }
    if failIfMacosNativeFullscreen {
        if true == (try? await window.isMacosFullscreen(.nonCancellable)) {
            return true
        }
    }
    return false
}
