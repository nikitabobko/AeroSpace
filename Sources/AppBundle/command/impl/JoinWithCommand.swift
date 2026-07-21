import AppKit
import Common

struct JoinWithCommand: Command {
    let args: JoinWithCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let direction = args.direction.val
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        guard let (parentZipper, ownIndex) = currentWindow.tilingZipper?.closestParent(hasChildrenInDirection: direction, withLayout: nil) else {
            return .fail(io.err("No windows in the specified direction"))
        }
        let targetZipper = parentZipper.down(to: ownIndex + direction.focusOffset)
            .wrappedInFreshContainer(orientation: parentZipper.focus.orientation.opposite, layout: .tiles)
        globalWorld.commit(targetZipper)

        globalWorld.bindWindow(
            currentWindow.windowId,
            to: .tiling(
                workspace: targetZipper.workspaceName,
                containerId: targetZipper.focus.id,
                index: direction.isPositive ? 0 : INDEX_BIND_LAST,
                adaptiveWeight: WEIGHT_AUTO,
            ),
        )
        return .succ
    }
}
