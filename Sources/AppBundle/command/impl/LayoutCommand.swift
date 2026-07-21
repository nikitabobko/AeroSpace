import AppKit
import Common

struct LayoutCommand: Command {
    let args: LayoutCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }

        let containerZipper: ContainerZipper?
        switch args.root ? nil : target.windowOrNil {
            case let window?:
                switch window.location {
                    case .floating:
                        containerZipper = nil
                    case .tiling(let zipper):
                        containerZipper = zipper.parentZipper
                    case .macosFullscreen, .macosHiddenApp, .minimized:
                        let msg = "Can't change layout for macOS minimized, fullscreen windows or windows or hidden apps. " +
                            "This behavior is subject to change"
                        return .fail(io.err(msg))
                    case nil, .popup:
                        return .fail(io.err(bugPrompt()))
                }
            case nil:
                containerZipper = target.workspace.rootTreeNodeZipper
        }
        let container: ContainerNode? = containerZipper?.focus

        let targetDescription = args.toggleBetween.val.first(where: { !container.matchesDescription($0) })
            ?? args.toggleBetween.val.first.orDie()
        if container.matchesDescription(targetDescription) {
            switch args.failIfNoop {
                case true: return .fail
                case false:
                    let msg = "Already in the requested \(targetDescription.rawValue) mode. " +
                        "Tip: use --fail-if-noop to exit with non-zero exit code"
                    return .succ(io.err(msg))
            }
        }
        switch targetDescription {
            case .h_accordion:
                return changeTilingLayout(io, targetLayout: .accordion, targetOrientation: .h, containerZipper)
            case .v_accordion:
                return changeTilingLayout(io, targetLayout: .accordion, targetOrientation: .v, containerZipper)
            case .h_tiles:
                return changeTilingLayout(io, targetLayout: .tiles, targetOrientation: .h, containerZipper)
            case .v_tiles:
                return changeTilingLayout(io, targetLayout: .tiles, targetOrientation: .v, containerZipper)
            case .accordion:
                return changeTilingLayout(io, targetLayout: .accordion, targetOrientation: nil, containerZipper)
            case .tiles:
                return changeTilingLayout(io, targetLayout: .tiles, targetOrientation: nil, containerZipper)
            case .horizontal:
                return changeTilingLayout(io, targetLayout: nil, targetOrientation: .h, containerZipper)
            case .vertical:
                return changeTilingLayout(io, targetLayout: nil, targetOrientation: .v, containerZipper)
            case .tiling:
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                if containerZipper != nil {
                    return .succ // Nothing to do
                }
                window.lastFloatingSize = (try? await window.getAxSize(.nonCancellable)) ?? window.lastFloatingSize
                guard let workspace = window.nodeWorkspace else { return .fail(io.err(bugPrompt())) }
                do {
                    try await window.relayoutWindow(on: workspace, .nonCancellable, forceTile: true)
                } catch {
                    return .fail(io.err(bugPrompt()))
                }
                return .succ
            case .floating:
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                let workspace = target.workspace
                window.bindAsFloatingWindow(to: workspace)
                if let size = window.lastFloatingSize { window.setAxFrame(nil, size) }
                return .succ
        }
    }
}

@MainActor private func changeTilingLayout(
    _ io: CmdIo,
    targetLayout: Layout?,
    targetOrientation: Orientation?,
    _ containerZipper: ContainerZipper?,
) -> BinaryExitCode {
    guard var zipper = containerZipper else {
        return .fail(io.err("The window is non-tiling"))
    }
    let targetOrientation = targetOrientation ?? zipper.focus.orientation
    zipper.focus.layout = targetLayout ?? zipper.focus.layout
    zipper.changeOrientation(targetOrientation)
    globalWorld.commit(zipper)
    return .succ
}

extension ContainerNode? { // todo: fix the nillable type. Not cool
    fileprivate func matchesDescription(_ layout: LayoutCmdArgs.LayoutDescription) -> Bool {
        return switch layout {
            case .accordion:   self?.layout == .accordion
            case .tiles:       self?.layout == .tiles
            case .horizontal:  self?.orientation == .h
            case .vertical:    self?.orientation == .v
            case .h_accordion: self.map { $0.layout == .accordion && $0.orientation == .h } == true
            case .v_accordion: self.map { $0.layout == .accordion && $0.orientation == .v } == true
            case .h_tiles:     self.map { $0.layout == .tiles && $0.orientation == .h } == true
            case .v_tiles:     self.map { $0.layout == .tiles && $0.orientation == .v } == true
            case .tiling:      self != nil
            case .floating:    self == nil
        }
    }
}
