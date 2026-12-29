import AppKit
import Common

struct QuitServerCommand: Command {
    let args: QuitServerCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        switch env.quitServerRequestRef {
            case .some(let quitServerRequest):
                quitServerRequest.isRequested = true
                return .succ
            case .none:
                quitApp()
        }
    }
}
