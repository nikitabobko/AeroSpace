@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct NormalizeLayoutReasonTest {
    init() {
        setUpWorkspacesForTests()
        config.automaticallyUnhideMacosHiddenApps = true
    }

    @Test func testMinimizedWindowStaysOutOfFocusedWorkspaceUntilRestored() async throws {
        let source = Workspace.getOrCreate(byName: "source")
        let window = TestWindow.new(id: 1, parent: source.rootTilingContainer)
        defer { window.unbindFromParent() }
        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: false, isMinimized: true)
        try await normalizeLayoutReason()
        #expect(window.parent === macosMinimizedWindowsContainer)

        let target = Workspace.getOrCreate(byName: "target")
        let focused = TestWindow.new(id: 2, parent: target.rootTilingContainer)
        #expect(focused.focusWindow())
        for state in [
            MacosWindowNativeState(isFullscreen: nil, isMinimized: nil),
            MacosWindowNativeState(isFullscreen: false, isMinimized: nil),
            MacosWindowNativeState(isFullscreen: false, isMinimized: true),
        ] {
            window.nativeStateForTest = state
            try await normalizeLayoutReason()
            #expect(window.parent === macosMinimizedWindowsContainer)
            #expect(target.rootTilingContainer.children.count == 1)
        }

        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: nil, isMinimized: false)
        try await normalizeLayoutReason()
        #expect(window.parent === target.rootTilingContainer)
        #expect(target.rootTilingContainer.children.count == 2)
    }

    @Test func testMinimizedWindowStaysMinimizedAcrossRepeatedFailedReads() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        defer { window.unbindFromParent() }
        let focused = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(focused.focusWindow())

        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: false, isMinimized: true)
        try await normalizeLayoutReason()
        #expect(window.parent === macosMinimizedWindowsContainer)

        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: nil, isMinimized: nil)
        for refresh in 1 ... 5 {
            try await normalizeLayoutReason()
            #expect(window.parent === macosMinimizedWindowsContainer, "Refresh \(refresh)")
            #expect(workspace.rootTilingContainer.children.singleOrNil() === focused, "Refresh \(refresh)")
        }

        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: nil, isMinimized: false)
        try await normalizeLayoutReason()
        #expect(window.parent === workspace.rootTilingContainer)
        #expect(workspace.rootTilingContainer.children.count == 2)
    }

    @Test func testFullscreenWindowStaysFullscreenUntilExplicitExit() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: true, isMinimized: false)
        try await normalizeLayoutReason()
        #expect(window.parent === workspace.macOsNativeFullscreenWindowsContainer)

        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: nil, isMinimized: false)
        try await normalizeLayoutReason()
        #expect(window.parent === workspace.macOsNativeFullscreenWindowsContainer)

        window.nativeStateForTest = MacosWindowNativeState(isFullscreen: false, isMinimized: nil)
        try await normalizeLayoutReason()
        #expect(window.parent === workspace.rootTilingContainer)
    }
}
