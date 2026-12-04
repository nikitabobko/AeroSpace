import AppKit
import Carbon
import SwiftUI

private let iconSize = CGSize(width: 50, height: 50)
private let textSize = CGSize(width: 440, height: 145)

public final class SecureInputPanel: NSPanelHud {
    @MainActor public static var shared: SecureInputPanel = SecureInputPanel()
    private var hostingView = NSHostingView(rootView: SecureInputView())

    override private init() {
        super.init()
    }

    @MainActor
    public func refresh() {
        if let activeMode, TrayMenuModel.shared.isEnabled &&
            config.modes[activeMode]?.bindings.isEmpty == false && IsSecureEventInputEnabled()
        {
            if isVisible { return }
            self.contentView?.subviews.removeAll()
            hostingView = NSHostingView(rootView: SecureInputView())
            hostingView.frame = NSRect(x: 0, y: 0, width: iconSize.width, height: iconSize.height)
            self.contentView?.addSubview(hostingView)
            let x = mainMonitorInfo.width - iconSize.width - 20
            let panelFrame = NSRect(x: x, y: 20, width: iconSize.width, height: iconSize.width)
            self.setFrame(panelFrame, display: true)
            self.orderFrontRegardless()
        } else {
            close()
        }
    }

    public func updateFrame(isMinimized: Bool) {
        let width = isMinimized ? iconSize.width : textSize.width
        let height = isMinimized ? iconSize.height : textSize.height
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let x = mainMonitorInfo.width - width - 20
        let panelFrame = NSRect(x: x, y: 20, width: width, height: height)
        self.setFrame(panelFrame, display: true)
    }
}

struct SecureInputView: View {
    @State var isMinimized: Bool = true
    @State private var reportedOwner = unknownAppText

    @Environment(\.colorScheme) var colorScheme: ColorScheme
    private var fontColor: Color {
        colorScheme == .dark ? Color.black : Color.white
    }

    var body: some View {
        ZStack(alignment: .center) {
            Rectangle()
                .fill(Color.gray.opacity(isMinimized ? 0.8 : 1.0))
            if isMinimized {
                Image(systemName: "lock.shield.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(6)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AeroSpace cannot respond to keyboard shortcuts while **Secure Input** is active. **Secure Input** is a macOS security feature that prevents applications from reading keyboard events.")
                    Text("**Secure Input** is activated by: \(reportedOwner)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.title3)
                .padding(10)
            }
        }
        .foregroundStyle(fontColor)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            if !isMinimized {
                SecureInputPanel.shared.refresh()
            } else {
                reportedOwner = reportedSecureInputOwner()
            }
            isMinimized.toggle()
            SecureInputPanel.shared.updateFrame(isMinimized: isMinimized)
        }
        .frame(
            width: isMinimized ? iconSize.width : textSize.width,
            height: isMinimized ? iconSize.height : textSize.height,
        )
    }
}

private func secureInputOwnerPid(in sessions: [[String: Any]]) -> pid_t? {
    guard let session = sessions.first(where: { $0[kCGSessionOnConsoleKey] as? Bool == true }) else { return nil }
    guard let value = session["kCGSSessionSecureInputPID"] as? Int, value > 0 else { return nil }
    guard let pid = pid_t(exactly: value) else { return nil }
    return pid
}

private let unknownAppText = "Unknown app"

@MainActor private func reportedSecureInputOwner() -> String {
    let root = IORegistryGetRootEntry(kIOMainPortDefault)
    if root == MACH_PORT_NULL { return unknownAppText }
    defer { IOObjectRelease(root) }

    guard let sessions = unsafe IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0) else { return unknownAppText }
    guard let sessions = unsafe sessions.takeRetainedValue() as? [[String: Any]] else { return unknownAppText }
    guard let pid = secureInputOwnerPid(in: sessions) else { return unknownAppText }

    return [
        NSRunningApplication(processIdentifier: pid)?.localizedName ?? processName(pid),
        "PID: \(pid)",
    ].filterNotNil().joined(separator: ", ")
}

private func processName(_ pid: pid_t) -> String? {
    var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
    let length = unsafe proc_name(pid, &buffer, UInt32(buffer.count))
    return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
}
