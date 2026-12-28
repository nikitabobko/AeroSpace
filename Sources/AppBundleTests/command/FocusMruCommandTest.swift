import AppKit
@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusMruCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("focus mru-next", FocusCmdArgs(rawArgs: [], mruNextPrev: .mruNext))
        testParseSingleCommandSucc("focus mru-prev", FocusCmdArgs(rawArgs: [], mruNextPrev: .mruPrev))
        assertEquals(parseCommand("focus mru-next --wrap-around").errorOrNil, "(mru-next|mru-prev) is incompatible with other options")
        assertEquals(parseCommand("focus --ignore-floating mru-prev").errorOrNil, "(mru-next|mru-prev) is incompatible with other options")
        assertEquals(parseCommand("focus --window-id 1 mru-next").errorOrNil, "(mru-next|mru-prev) is incompatible with other options")
        assertEquals(parseCommand("focus mru-next left").errorOrNil, "ERROR: Unknown argument 'left'")
        assertNil(parseCommand("focus dfs-next").errorOrNil)
        assertNil(parseCommand("focus left").errorOrNil)
    }

    @Test func testWithoutHotkeyEveryInvocationIsOneStep() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1

        await runMru("focus mru-next")
        assertEquals(focusedId, 2)
        await runMru("focus mru-next")
        assertEquals(focusedId, 3) // toggles between the two most recent windows, like focus-back-and-forth
        await runMru("focus mru-prev")
        assertEquals(focusedId, 1) // prev from [3 2 1] wraps to the least recent window
        assertEquals(isMruCycleActive, false)
    }

    @Test func testCycleWalksFurtherWhileModifiersAreHeld() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option] }

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 2)
        assertEquals(isMruCycleActive, true)
        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 1)
        assertEquals(windowMruIdsForTests, [3, 2, 1]) // Steps inside the cycle don't reorder the history

        endMruCycle() // alt released
        assertEquals(windowMruIdsForTests, [1, 3, 2]) // Only the window the cycle stopped at is committed
        assertEquals(isMruCycleActive, false)

        await runMru("focus mru-next", hotkey: [.option]) // A new cycle starts from the new order
        assertEquals(focusedId, 3)
    }

    @Test func testCycleWrapsAround() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option] }

        await runMru("focus mru-next", hotkey: [.option])
        await runMru("focus mru-next", hotkey: [.option])
        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 3)
    }

    @Test func testShiftBindingContinuesTheSameCycle() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option, .shift] }

        await runMru("focus mru-next", hotkey: [.option]) // alt-tab
        await runMru("focus mru-next", hotkey: [.option]) // alt-tab
        assertEquals(focusedId, 1)
        await runMru("focus mru-prev", hotkey: [.option, .shift]) // alt-shift-tab goes back within the same cycle
        assertEquals(focusedId, 2)
        assertEquals(isMruCycleActive, true)

        endMruCycle()
        assertEquals(windowMruIdsForTests, [2, 3, 1])
    }

    @Test func testQuickTapIsOneStep() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [] } // alt was released before the command ran

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 2)
        assertEquals(isMruCycleActive, false) // Otherwise the cycle would never end
        assertEquals(windowMruIdsForTests, [2, 3, 1])
    }

    @Test func testHotkeyWithoutHoldKeysIsOneStep() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3)
        currentModifierFlags = { [.shift] }

        await runMru("focus mru-next", hotkey: [])
        assertEquals(isMruCycleActive, false)
        await runMru("focus mru-next", hotkey: [.shift]) // shift alone isn't a hold key
        assertEquals(isMruCycleActive, false)
        assertEquals(focusedId, 3)
    }

    @Test func testExternalFocusChangeEndsTheCycle() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option] }

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 2)
        focusAndRecord(w1) // e.g. mouse click while alt is still held
        assertEquals(isMruCycleActive, false)
        assertEquals(windowMruIdsForTests, [1, 2, 3]) // The cycle's window (2) is committed before the clicked one
    }

    @Test func testNeverFocusedWindowsGoLastInDfsOrder() {
        let root = Workspace.getOrCreate(byName: "a").rootTilingContainer
        let w1 = TestWindow.new(id: 1, parent: root)
        _ = TestWindow.new(id: 2, parent: root)
        let w3 = TestWindow.new(id: 3, parent: root)
        _ = TestWindow.new(id: 4, parent: root)
        focusAndRecord(w1, w3)

        assertEquals(mruOrderedWindows(Workspace.getOrCreate(byName: "a")).map(\.windowId), [3, 1, 2, 4])
    }

    @Test func testClosedWindowIsSkippedAndForgotten() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        w2.unbindFromParent() // closed

        await runMru("focus mru-next")
        assertEquals(focusedId, 1)
        assertEquals(windowMruIdsForTests, [1, 3])
    }

    @Test func testWindowClosedDuringCycleIsNotCommitted() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option] }

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 2)
        w2.unbindFromParent() // The window the cycle is on gets closed
        forgetWindowInMru(2) // What MacWindow.garbageCollect does
        focusAndRecord(w1) // AeroSpace moves the focus elsewhere
        assertEquals(isMruCycleActive, false)
        assertEquals(windowMruIdsForTests, [1, 3]) // 2 must not come back
    }

    @Test func testWindowHiddenDuringCycleIsSkipped() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option] }

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 2)
        // The app of window 1 gets hidden (e.g. cmd-alt-h). It stays in the workspace, but can't be focused
        let workspace = Workspace.getOrCreate(byName: "a")
        w1.bind(to: workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 3) // 1 is skipped, the cycle wraps around
    }

    @Test func testOnlyWindowsOfTheFocusedWorkspace() async {
        let a = Workspace.getOrCreate(byName: "a").rootTilingContainer
        let b = Workspace.getOrCreate(byName: "b").rootTilingContainer
        let w1 = TestWindow.new(id: 1, parent: a)
        let w2 = TestWindow.new(id: 2, parent: a)
        let w3 = TestWindow.new(id: 3, parent: b)
        focusAndRecord(w1, w3, w2) // global MRU: 2 3 1, focused workspace: a

        await runMru("focus mru-next")
        assertEquals(focusedId, 1) // not 3, it's on the other workspace
    }

    @Test func testNoOtherWindowLeftDuringCycleIsNoop() async {
        let (w1, w2, w3) = threeWindows()
        focusAndRecord(w1, w2, w3) // MRU: 3 2 1
        currentModifierFlags = { [.option] }

        await runMru("focus mru-next", hotkey: [.option])
        assertEquals(focusedId, 2)
        w1.unbindFromParent() // Every other window of the cycle gets closed
        w3.unbindFromParent()

        assertEquals(await runMru("focus mru-next", hotkey: [.option]), 0) // Same as a single window, not an error
        assertEquals(focusedId, 2)
    }

    @Test func testSingleWindowIsNoop() async {
        let w1 = TestWindow.new(id: 1, parent: Workspace.getOrCreate(byName: "a").rootTilingContainer)
        focusAndRecord(w1)

        assertEquals(await runMru("focus mru-next"), 0)
        assertEquals(focusedId, 1)
    }
}

@MainActor private var focusedId: OpaqueWindowId? { globalFocus.windowOrNil?.windowId }

@MainActor private func threeWindows() -> (Window, Window, Window) {
    let root = Workspace.getOrCreate(byName: "a").rootTilingContainer
    return (TestWindow.new(id: 1, parent: root), TestWindow.new(id: 2, parent: root), TestWindow.new(id: 3, parent: root))
}

/// Unit tests don't run refresh sessions, so do what checkOnFocusChangedCallbacks_nonCancellable does on focus change
@MainActor private func focusAndRecord(_ windows: Window...) {
    for window in windows {
        check(window.focusWindow())
        onFocusChangedUpdateWindowMru(window.windowId)
    }
}

@MainActor @discardableResult
private func runMru(_ command: String, hotkey: NSEvent.ModifierFlags? = nil) async -> Int32 {
    let result = await parseCommand(command).cmdOrDie.run(CmdEnv(hotkeyModifiers: hotkey), .emptyStdin)
    onFocusChangedUpdateWindowMru(focusedId)
    return result.exitCode.rawValue
}
