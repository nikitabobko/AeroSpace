import AppKit
import Common

struct FlattenWorkspaceTreeCommand: Command {
    let args: FlattenWorkspaceTreeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        let root = workspace.rootTilingContainer
        let children = root.inhabitedChildren.isEmpty ? root.children : root.inhabitedChildren
        let totalWeight = CGFloat(children.sumOfDouble { $0.getWeight(root.orientation) })
        let equalWeight = totalWeight / CGFloat(max(1, root.allInhabitedLeafWindowsRecursive.count))
        for window in root.allLeafWindowsRecursive {
            window.bind(to: root, adaptiveWeight: equalWeight, index: INDEX_BIND_LAST)
        }
        return .succ
    }
}
