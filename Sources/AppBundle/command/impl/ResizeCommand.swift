import AppKit
import Common

struct ResizeCommand: Command {
    let args: ResizeCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }

        var candidates: [TreeNodeZipper] = []
        if var cursor = target.windowOrNil?.tilingZipper?.asTreeNodeZipper {
            while true {
                if cursor.parentContainerOrNil?.layout == .tiles {
                    candidates.append(cursor)
                }
                if !cursor.tryGoUp() { break }
            }
        }

        let orientation: Orientation?
        let chosen: TreeNodeZipper?
        switch args.dimension.val {
            case .width:
                orientation = .h
                chosen = candidates.first(where: { $0.parentContainerOrNil?.orientation == orientation })
            case .height:
                orientation = .v
                chosen = candidates.first(where: { $0.parentContainerOrNil?.orientation == orientation })
            case .smart:
                chosen = candidates.first
                orientation = chosen?.parentContainerOrNil?.orientation
            case .smartOpposite:
                orientation = candidates.first?.parentContainerOrNil?.orientation.opposite
                chosen = candidates.first(where: { $0.parentContainerOrNil?.orientation == orientation })
        }
        guard let chosen, var parentZipper = chosen.parentZipperOrNil else {
            return .fail(io.err("resize command doesn't support floating windows yet https://github.com/nikitabobko/AeroSpace/issues/9"))
        }
        guard let orientation else { return .fail }
        let diff: CGFloat = switch args.units.val {
            case .set(let unit): CGFloat(unit) - chosen.getWeight(orientation)
            case .add(let unit): CGFloat(unit)
            case .subtract(let unit): -CGFloat(unit)
        }

        guard let childDiff = diff.div(chosen.siblingsCount - 1) else { return .fail }
        let ownIndex = chosen.ownIndex
        for index in parentZipper.focus.children.indices where index != ownIndex {
            parentZipper.focus.children[index].adaptiveWeight -= childDiff
        }
        parentZipper.focus.children[ownIndex].adaptiveWeight = chosen.getWeight(orientation) + diff
        globalWorld.commit(parentZipper)
        return .succ
    }
}
