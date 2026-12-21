import AppKit
import Common

struct WindowSwitcherCommand: Command {
    let args: WindowSwitcherCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        WindowSwitcherPanel.shared.toggle()
        return .succ
    }
}
