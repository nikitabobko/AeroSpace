@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusCacheTest {
    init() { setUpWorkspacesForTests() }

    @Test func testUnminimizeUpdatesFocusWhenCacheUpdatedBeforeNormalize() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let windowA = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let windowB = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil, windowA)

        // Minimize windowB while windowA stays focused
        windowB.layoutReason = .macos(prevParentKind: .tilingContainer)
        windowB.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        assertEquals(globalFocus.windowOrNil, windowA)

        // Unminimize windowB: refresh session updates focus cache before normalizeLayoutReason moves windowB back
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil, windowA)

        try await exitMacOsNativeUnconventionalState(
            window: windowB,
            prevParentKind: .tilingContainer,
            workspace: workspace,
            .cancellable,
        )

        // Subsequent updateFocusCache (post-normalize or next command session) must focus windowB, not stay stuck on windowA
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil, windowB)
    }

    @Test func testUnminimizeFloatingWindowUpdatesFocus() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let windowA = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let windowB = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil, windowA)

        windowB.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
        windowB.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)

        updateFocusCache(windowB)
        try await exitMacOsNativeUnconventionalState(
            window: windowB,
            prevParentKind: .floatingWindowsContainer,
            workspace: workspace,
            .cancellable,
        )
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil, windowB)
    }

    @Test func testRepeatedMinimizeAndUnminimizeUpdatesFocus() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let windowA = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let windowB = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        updateFocusCache(windowB)
        assertEquals(globalFocus.windowOrNil, windowB)

        for _ in 1 ... 2 {
            // Minimize focused windowB; macOS shifts native focus to windowA
            windowB.layoutReason = .macos(prevParentKind: .tilingContainer)
            windowB.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            updateFocusCache(windowA)
            assertEquals(globalFocus.windowOrNil, windowA)

            // Unminimize windowB; focus cache sees windowB before normalizeLayoutReason restores it
            updateFocusCache(windowB)
            try await exitMacOsNativeUnconventionalState(
                window: windowB,
                prevParentKind: .tilingContainer,
                workspace: workspace,
                .cancellable,
            )
            updateFocusCache(windowB)
            assertEquals(globalFocus.windowOrNil, windowB)
        }
    }

    @Test func testUpdateFocusCacheNilResetsCache() {
        let workspace = Workspace.getOrCreate(byName: name)
        let windowA = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let windowB = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)

        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil, windowA)

        updateFocusCache(nil)
        assertEquals(windowB.focusWindow(), true)
        assertEquals(globalFocus.windowOrNil, windowB)

        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil, windowA)
    }

    @Test func testUpdateFocusCacheIgnoresPopupWindows() {
        let workspace = Workspace.getOrCreate(byName: name)
        let windowA = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let windowB = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let popup = TestWindow.new(id: 3, parent: macosPopupWindowsContainer)

        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil, windowA)

        updateFocusCache(popup)
        assertEquals(globalFocus.windowOrNil, windowA)

        assertEquals(windowB.focusWindow(), true)
        updateFocusCache(windowA)
        assertEquals(globalFocus.windowOrNil, windowB)
    }
}
