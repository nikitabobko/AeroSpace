import AppKit
import Common

struct CmdEnv: Sendable {
    var windowId: OpaqueWindowId? = nil
    var workspaceName: String? = nil
    var quitServerRequestRef: QuitServerRequest? = nil
    /// Modifiers of the hotkey binding that triggered the command. nil if the command wasn't triggered by a hotkey
    /// (CLI, callbacks, etc.). Used by 'focus mru-next|mru-prev' to detect the end of a cycle (modifiers release)
    var hotkeyModifiers: NSEvent.ModifierFlags? = nil

    static let defaultEnv: CmdEnv = .init()

    consuming func withFocus(_ focus: LiveFocus) -> Self {
        return switch focus.asLeaf {
            case .window(let wd): withWindowId(wd.windowId)
            case .emptyWorkspace(let ws): withWorkspaceName(ws.name)
        }
    }

    consuming func withWindowId(_ windowId: OpaqueWindowId) -> CmdEnv {
        self.windowId = windowId
        self.workspaceName = nil
        return self
    }

    consuming func withWorkspaceName(_ workspaceName: String) -> CmdEnv {
        self.windowId = nil
        self.workspaceName = workspaceName
        return self
    }

    var asMap: [String: String] {
        var result = [String: String]()
        if let windowId {
            result[AEROSPACE_WINDOW_ID] = windowId.description
        }
        if let workspaceName {
            result[AEROSPACE_WORKSPACE] = workspaceName.description
        }
        return result
    }
}

final class QuitServerRequest: Sendable {
    @MainActor var isRequested = false
    init() {}
}
