import AppKit
import Common
import Foundation

struct BalanceSizesCommand: Command {
    let args: BalanceSizesCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        globalWorld.modifyWorkspaceIfExists(target.workspace.name) {
            balance(&$0.rootTilingContainer)
        }
        return .succ
    }
}

private func balance(_ parent: inout ContainerNode) {
    let equalWeight: CGFloat? = switch parent.layout {
        case .tiles: CGFloat(parent.children.sumOfDouble { $0.adaptiveWeight }).div(parent.children.count)
        case .accordion: nil
    }
    for index in parent.children.indices {
        switch parent.layout {
            case .tiles: parent.children[index].adaptiveWeight = equalWeight ?? 1
            case .accordion: break // Do nothing
        }
        parent.children[index].modifyIfContainer { child in
            balance(&child)
        }
    }
}
