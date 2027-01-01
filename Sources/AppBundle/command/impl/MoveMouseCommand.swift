import AppKit
import Common

struct MoveMouseCommand: Command {
    let args: MoveMouseCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let mouse = mouseLocation
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        switch args.mouseTarget.val {
            case .windowLazyCenter:
                guard let rect = await windowSubjectRectOrReportError(target, io) else { return .fail }
                if rect.contains(mouse) {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("The mouse already belongs to the window. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                return moveMouse(io, rect.center)
            case .windowForceCenter:
                guard let rect = await windowSubjectRectOrReportError(target, io) else { return .fail }
                return moveMouse(io, rect.center)
            case .monitorLazyCenter:
                let rect = target.workspace.workspaceMonitorInfo.rect
                if rect.contains(mouse) {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("The mouse already belongs to the monitor. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                return moveMouse(io, rect.center)
            case .monitorForceCenter:
                return moveMouse(io, target.workspace.workspaceMonitorInfo.rect.center)
        }
    }
}

@MainActor
var moveMouseForTests: ((Point) -> Void)? = nil

@MainActor
private func moveMouse(_ io: CmdIo, _ point: Point) -> BinaryExitCode {
    if isUnitTest {
        moveMouseForTests?(point)
        return .succ
    }
    check(moveMouseForTests == nil)
    let event = CGEvent(
        mouseEventSource: nil,
        mouseType: CGEventType.mouseMoved,
        mouseCursorPosition: point.asCGPoint,
        mouseButton: CGMouseButton.left,
    )
    switch event {
        case nil: return .fail(io.err("Failed to move mouse"))
        case let event?:
            event.post(tap: CGEventTapLocation.cghidEventTap)
            return .succ
    }
}

@MainActor
private func windowSubjectRectOrReportError(_ target: LiveFocus, _ io: CmdIo) async -> Rect? {
    // todo bug it's bad that we operate on the "ax physical" state directly. command seq won't work correctly
    //      focus <direction> command has the similar problem
    guard let window: Window = target.windowOrNil else {
        io.err(noWindowIsFocused)
        return nil
    }
    if window.isFullscreen, let workspace = window.nodeWorkspace {
        return window.fullscreenRect(on: workspace)
    }
    if let rect = window.lastAppliedLayoutPhysicalRect {
        return rect
    }
    if window.isFloating, window.isHiddenInCorner, let workspace = window.nodeWorkspace {
        let size = if let lastFloatingSize = window.lastFloatingSize {
            lastFloatingSize
        } else {
            try? await window.getAxSize(.nonCancellable)
        }
        if let size, let topLeft = window.unhiddenFloatingTopLeft(in: workspace, size: size) {
            return Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height)
        }
    }
    if let rect = try? await window.getAxRect(.nonCancellable) {
        return rect
    } else {
        io.err("Failed to get rect of window '\(window.windowId)'")
        return nil
    }
}
