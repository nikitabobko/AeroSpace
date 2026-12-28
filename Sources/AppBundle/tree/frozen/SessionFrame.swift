import AppKit

/// A floating window's origin is relative to the usable display area. Its size stays in points.
struct SessionFrame: Codable, Equatable, Sendable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    // Decoding a saved frame bypasses the initializer below.
    fileprivate var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }

    init?(_ rect: Rect, in visible: Rect) {
        guard visible.width > 0, visible.height > 0 else { return nil }

        x = (rect.minX - visible.minX) / visible.width
        y = (rect.minY - visible.minY) / visible.height
        width = rect.width
        height = rect.height

        guard isValid else { return nil }
    }

    func rect(in visible: Rect) -> Rect? {
        guard isValid, visible.width > 0, visible.height > 0 else { return nil }

        let fittedWidth = min(width, visible.width)
        let fittedHeight = min(height, visible.height)

        return Rect(
            topLeftX: visible.minX + (x * visible.width).coerce(in: 0 ... (visible.width - fittedWidth)),
            topLeftY: visible.minY + (y * visible.height).coerce(in: 0 ... (visible.height - fittedHeight)),
            width: fittedWidth,
            height: fittedHeight,
        )
    }
}

extension Window {
    var isFloatingInSession: Bool {
        isFloating || layoutReason == .macos(prevParentKind: .floatingWindowsContainer)
    }

    @MainActor
    func restoreSessionFrame(_ frame: SessionFrame, on workspace: Workspace) {
        guard nodeWorkspace === workspace, isFloatingInSession, frame.isValid else { return }

        // Wait for this workspace's first visible layout. A hidden window may still be parked.
        sessionFrame = frame
        needsSessionFrameRestore = true
    }

    @MainActor
    func rememberSessionFrame(_ rect: Rect, in visible: Rect) {
        // AX may still report a corner immediately after unhideFromCorner requests a move.
        guard !needsSessionFrameRestore, visible.contains(rect.center) else { return }
        guard let frame = SessionFrame(rect, in: visible) else { return }

        sessionFrame = frame
    }
}
