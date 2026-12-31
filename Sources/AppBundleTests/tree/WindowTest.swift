@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowTest {
    init() { setUpWorkspacesForTests() }

    @Test func testUnhideFromCorner_preservesPositionForHiddenAppFloatingWindow() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let originalRect = Rect(topLeftX: 400, topLeftY: 300, width: 600, height: 400)
        let window = TestWindow.new(id: 1, parent: workspace.macOsNativeHiddenAppsWindowsContainer, rect: originalRect)
        window.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
        #expect(window.lastFloatingSize == nil)

        try await window.hideInCorner(.bottomRightCorner)
        #expect(window.isHiddenInCorner)
        assertEquals(window.lastFloatingSize, originalRect.size)
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftCorner, Point(x: 1919, y: 1079))

        // Workspace becomes visible while the app is still hidden (or during optimistic pre-layout before normalizeLayoutReason)
        window.unhideFromCorner()
        #expect(window.isHiddenInCorner)

        // Switching away and hiding again must not overwrite the saved position with the corner coordinates
        try await window.hideInCorner(.bottomRightCorner)
        #expect(window.isHiddenInCorner)

        // App is unhidden and rebound back to floatingWindowsContainer
        window.layoutReason = .standard
        window.bindAsFloatingWindow(to: workspace)
        window.unhideFromCorner()
        #expect(!window.isHiddenInCorner)
        let restoredRect = try await window.getAxRect(.cancellable)
        assertEquals(restoredRect?.topLeftCorner, originalRect.topLeftCorner)
        assertEquals(restoredRect?.size, originalRect.size)
    }

    @Test func testUnhideFromCorner_preservesPositionForNativeFullscreenWindow() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let originalRect = Rect(topLeftX: 400, topLeftY: 300, width: 600, height: 400)
        let window = TestWindow.new(id: 1, parent: workspace.macOsNativeFullscreenWindowsContainer, rect: originalRect)
        window.lastFloatingSize = originalRect.size

        try await window.hideInCorner(.bottomRightCorner)
        #expect(window.isHiddenInCorner)

        window.unhideFromCorner()
        #expect(window.isHiddenInCorner)

        window.bindAsFloatingWindow(to: workspace)
        window.unhideFromCorner()
        #expect(!window.isHiddenInCorner)
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftCorner, originalRect.topLeftCorner)
    }

    @Test func testUnhideFromCorner_clearsHiddenStateForTilingWindow() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let tiledRect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: tiledRect)

        try await window.hideInCorner(.bottomRightCorner)
        #expect(window.isHiddenInCorner)

        window.unhideFromCorner()
        #expect(!window.isHiddenInCorner)

        // After converting to floating and moving, a subsequent hideInCorner must capture the new position
        let newFloatingRect = Rect(topLeftX: 480, topLeftY: 270, width: 400, height: 300)
        window.bindAsFloatingWindow(to: workspace)
        window.setAxFrame(newFloatingRect.topLeftCorner, newFloatingRect.size)

        try await window.hideInCorner(.bottomRightCorner)
        #expect(window.isHiddenInCorner)
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftCorner, Point(x: 1919, y: 1079))

        window.unhideFromCorner()
        #expect(!window.isHiddenInCorner)
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftCorner, newFloatingRect.topLeftCorner)
    }
}
