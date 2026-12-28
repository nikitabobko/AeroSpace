import AppKit
import SwiftUI

open class NSPanelHud: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless, .hudWindow, .utilityWindow],
            backing: .buffered,
            defer: false,
        )
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isMovableByWindowBackground = false
        self.alphaValue = 1
        self.hasShadow = true
        self.backgroundColor = .clear
        self.isOpaque = false
    }
}

struct NativeVibrancyBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var cornerRadius: CGFloat = 16

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.layer?.cornerRadius = cornerRadius
    }
}

/// Shared Raycast-inspired modern macOS design tokens for AeroSpace floating overlays
/// (Window Switcher, Accordion/Stack Indicator, Workspace/Mode HUD).
enum OverlayDesign {
    static let modalCornerRadius: CGFloat = 16
    static let itemCornerRadius: CGFloat = 10
    static let keycapCornerRadius: CGFloat = 6

    static func surfaceTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.09, green: 0.095, blue: 0.11).opacity(0.68)
            : Color(red: 0.98, green: 0.98, blue: 0.99).opacity(0.72)
    }

    static func outerBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.11)
    }

    static func innerHighlight(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.45)
    }

    static func itemFill(_ scheme: ColorScheme, isFocused: Bool, isActive: Bool) -> Color {
        switch (isFocused, isActive) {
            case (true, _):
                scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
            case (false, true):
                scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.04)
            case (false, false):
                Color.clear
        }
    }

    static func itemBorder(_ scheme: ColorScheme, isFocused: Bool) -> Color {
        guard isFocused else { return Color.clear }
        return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }

    static func separator(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }
}

struct OverlaySurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme: ColorScheme

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    NativeVibrancyBackground(material: .hudWindow, cornerRadius: cornerRadius)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(OverlayDesign.surfaceTint(colorScheme))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                OverlayDesign.innerHighlight(colorScheme),
                                Color.clear,
                            ],
                            startPoint: .top,
                            endPoint: .bottom,
                        ),
                        lineWidth: 0.75,
                    )
                    .padding(0.75),
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(OverlayDesign.outerBorder(colorScheme), lineWidth: 1),
            )
    }
}

extension View {
    func overlaySurface(cornerRadius: CGFloat = OverlayDesign.modalCornerRadius) -> some View {
        modifier(OverlaySurfaceModifier(cornerRadius: cornerRadius))
    }
}

struct OverlayKeycap: View {
    let text: String
    let isActive: Bool
    var size: CGFloat = 24
    var fontSize: CGFloat = 11.5

    @Environment(\.colorScheme) private var colorScheme: ColorScheme

    private var textColor: Color {
        if isActive {
            return colorScheme == .dark ? .black : .white
        }
        return Color.primary.opacity(0.72)
    }

    private var fillColor: Color {
        if isActive {
            return colorScheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.86)
        }
        return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private var strokeColor: Color {
        if isActive { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10)
    }

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold, design: .rounded))
            .foregroundStyle(textColor)
            .frame(minWidth: size, minHeight: size)
            .padding(.horizontal, text.count > 1 ? 6 : 0)
            .background(
                RoundedRectangle(cornerRadius: OverlayDesign.keycapCornerRadius, style: .continuous)
                    .fill(fillColor),
            )
            .overlay(
                RoundedRectangle(cornerRadius: OverlayDesign.keycapCornerRadius, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.5),
            )
    }
}

@MainActor
func aeroRectToAppKit(_ rect: Rect, mainMonitorHeight: CGFloat) -> NSRect {
    NSRect(
        x: rect.topLeftX,
        y: mainMonitorHeight - (rect.topLeftY + rect.height),
        width: rect.width,
        height: rect.height,
    )
}

@MainActor
func appIcon(for pid: Int32?) -> NSImage? {
    guard let pid, pid > 0 else { return nil }
    return NSRunningApplication(processIdentifier: pid)?.icon
}
