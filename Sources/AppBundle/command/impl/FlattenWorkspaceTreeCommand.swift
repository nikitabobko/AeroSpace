import AppKit
import Common

struct FlattenWorkspaceTreeCommand: Command {
    let args: FlattenWorkspaceTreeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        let windowIds = workspace.rootContainerNode.allWindowIdsRecursive
        for windowId in windowIds {
            globalWorld.bindWindow(windowId, to: .rootTilingContainer(workspace: workspace.name, index: INDEX_BIND_LAST, adaptiveWeight: 1))
        }
        return .succ
    }
}
