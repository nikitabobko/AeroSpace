import AppKit
import Common

@MainActor var currentlyManipulatedWithMouseWindowId: OpaqueWindowId? = nil
var isLeftMouseButtonDown: Bool { NSEvent.pressedMouseButtons == 1 }

@MainActor
func isManipulatedWithMouse(_ window: Window) async throws -> Bool {
    try await (!window.isHiddenInCorner && // Don't allow to resize/move windows of hidden workspaces
        isLeftMouseButtonDown &&
        (currentlyManipulatedWithMouseWindowId == nil || window.windowId == currentlyManipulatedWithMouseWindowId))
        .andAsync { @Sendable @MainActor in try await getNativeFocusedWindow(.cancellable) == window }
}

@MainActor var mouseLocationForTests: Point? = nil

/// Same motivation as in monitorFrameNormalized
@MainActor var mouseLocation: Point {
    if isUnitTest, let mouseLocationForTests {
        return mouseLocationForTests
    }
    return NSEvent.mouseLocation.asMyPoint.withYAxisFlipped
}
