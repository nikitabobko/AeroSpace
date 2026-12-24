@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusAfterWindowDeathTest {
    init() { setUpWorkspacesForTests() }

    // https://github.com/nikitabobko/AeroSpace/issues/2494
    @Test func testUnfocusedDialogDies_keepFocusedWindow() {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let prevFocused = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let focused = TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        assertEquals(prevFocused.focusWindow(), true)
        assertEquals(focused.focusWindow(), true)

        let dialog = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        assertEquals(globalFocus.windowOrNil, focused)
        killWindow(dialog)
        assertEquals(globalFocus.windowOrNil, focused)

        // The dialog must not affect the subsequent fallback either
        killWindow(focused)
        assertEquals(globalFocus.windowOrNil, prevFocused)
    }

    // https://github.com/nikitabobko/AeroSpace/issues/2444
    @Test func testUnfocusedDialogDies_noOtherFloatingWindows() {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let focused = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        assertEquals(focused.focusWindow(), true)

        killWindow(TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer))
        assertEquals(globalFocus.windowOrNil, focused)
    }

    @Test func testFocusedDialogDies_fallbackToMostRecentWindow() {
        let workspace = Workspace.getOrCreate(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let prevFocused = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        let dialog = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        assertEquals(prevFocused.focusWindow(), true)
        assertEquals(dialog.focusWindow(), true)

        killWindow(dialog)
        assertEquals(globalFocus.windowOrNil, prevFocused)
    }

    @Test func testFocusSwitchedWhileDialogIsOpen() {
        let workspace = Workspace.getOrCreate(byName: name)
        let floating = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        assertEquals(TestWindow.new(id: 2, parent: workspace.rootTilingContainer).focusWindow(), true)
        let dialog = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        assertEquals(floating.focusWindow(), true)

        killWindow(dialog)
        assertEquals(globalFocus.windowOrNil, floating)
    }

    // macOS may focus a window on another workspace before AeroSpace notices that the focused window is dead
    @Test func testWindowDiesOnPreviousWorkspace_returnToItsWorkspace() {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        let workspaceB = Workspace.getOrCreate(byName: "b")
        let fallback = TestWindow.new(id: 1, parent: workspaceA.rootTilingContainer)
        let dead = TestWindow.new(id: 2, parent: workspaceA.rootTilingContainer)
        assertEquals(fallback.focusWindow(), true)
        assertEquals(dead.focusWindow(), true)
        assertEquals(TestWindow.new(id: 3, parent: workspaceB.rootTilingContainer).focusWindow(), true)

        killWindow(dead)
        assertEquals(globalFocus.workspace, workspaceA)
        assertEquals(globalFocus.windowOrNil, fallback)
    }
}

/// Mimics MacWindow.garbageCollect
@MainActor private func killWindow(_ window: Window) {
    _ = window.unbindFromParent().parent.nodeWorkspace.orDie().restoreFocusAfterWindowDeath()
}
