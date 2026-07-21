import AppKit
import Common

struct SplitCommand: Command {
    let args: SplitCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        if config.enableNormalizationFlattenContainers {
            return .fail(io.err("'split' has no effect when 'enable-normalization-flatten-containers' normalization enabled. My recommendation: keep the normalizations enabled, and prefer 'join-with' over 'split'."))
        }
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        switch window.location {
            case nil: return .fail(io.err(bugPrompt()))
            case .floating:
                // Nothing to do for floating and macOS native fullscreen windows
                return .fail(io.err("Can't split floating windows"))
            case .tiling(let zipper):
                let orientation: Orientation = switch args.arg.val {
                    case .vertical: .v
                    case .horizontal: .h
                    case .opposite: zipper.parentContainer.orientation.opposite
                }
                if zipper.siblingsCount == 1 {
                    var parentZipper = zipper.parentZipper
                    parentZipper.changeOrientation(orientation)
                    globalWorld.commit(parentZipper)
                } else {
                    globalWorld.commit(zipper.asTreeNodeZipper.wrappedInFreshContainer(orientation: orientation, layout: .tiles))
                }
                return .succ
            case .minimized, .macosFullscreen, .macosHiddenApp:
                return .fail(io.err("Can't split macos fullscreen, minimized windows and windows of hidden apps. This behavior may change in the future"))
            case .popup:
                return .fail(io.err(bugPrompt())) // Impossible
        }
    }
}
