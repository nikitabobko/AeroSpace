@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveMouseCommandTest {
    init() {
        setUpWorkspacesForTests()
    }

    @Test func testFloatingWindowHiddenInCorner_onFocusChanged() async {
        let workspaceA = Workspace.getOrCreate(byName: "a")
        TestWindow.new(id: 1, parent: workspaceA.rootTilingContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))
        assertTrue(workspaceA.focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()

        let workspaceB = Workspace.getOrCreate(byName: "b")
        // Floating window originally at (200, 150) with size 800x600 on 1920x1080 monitor,
        // currently hidden in the bottom-right corner before layoutWorkspaces() runs unhideFromCorner().
        let floatingWindow = TestWindow.new(
            id: 2,
            parent: workspaceB.floatingWindowsContainer,
            rect: Rect(topLeftX: 1919, topLeftY: 1079, width: 800, height: 600),
        )
        floatingWindow.prevUnhiddenProportionalPositionInsideWorkspaceRect = Point(x: 200.0 / 1920.0, y: 150.0 / 1080.0)
        floatingWindow.lastFloatingSize = CGSize(width: 800, height: 600)

        var movedTo: [Point] = []
        mouseLocationForTests = Point(x: 50, y: 50)
        moveMouseForTests = { movedTo.append($0) }
        config.onFocusChanged = parseCommand("move-mouse window-lazy-center").cmdOrDie

        let result = await parseCommand("workspace b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        // Mirrors runLightSession: checkOnFocusChangedCallbacks_nonCancellable runs BEFORE layoutWorkspaces()/unhideFromCorner()
        await checkOnFocusChangedCallbacks_nonCancellable()

        assertEquals(movedTo, [Point(x: 600, y: 450)])
    }

    @Test func testVisibleFloatingWindowDragged_usesLiveAxRect() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let floatingWindow = TestWindow.new(
            id: 1,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 500, topLeftY: 300, width: 800, height: 600),
        )
        floatingWindow.lastFloatingSize = CGSize(width: 800, height: 600)
        assertTrue(workspace.focusWorkspace())

        var movedTo: [Point] = []
        mouseLocationForTests = Point(x: 10, y: 10)
        moveMouseForTests = { movedTo.append($0) }

        let result1 = await parseCommand("move-mouse window-lazy-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result1.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 900, y: 600)])

        // User drags the visible floating window to a new position
        floatingWindow._rect = Rect(topLeftX: 100, topLeftY: 200, width: 800, height: 600)
        let result2 = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result2.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 900, y: 600), Point(x: 500, y: 500)])
    }

    @Test func testFloatingWindowHiddenInCorner_clampedToWorkspaceRect() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let floatingWindow = TestWindow.new(
            id: 1,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 1919, topLeftY: 1079, width: 800, height: 600),
        )
        // Proportional position near bottom-right that unhideFromCorner() clamps to (1920 - 800, 1080 - 600) = (1120, 480)
        floatingWindow.prevUnhiddenProportionalPositionInsideWorkspaceRect = Point(x: 0.9, y: 0.9)
        floatingWindow.lastFloatingSize = CGSize(width: 800, height: 600)
        assertTrue(workspace.focusWorkspace())

        var movedTo: [Point] = []
        mouseLocationForTests = Point(x: 10, y: 10)
        moveMouseForTests = { movedTo.append($0) }

        let result = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 1520, y: 780)])
    }

    @Test func testFloatingWindowHiddenInCorner_fallsBackToAxSizeWhenLastFloatingSizeIsNil() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let floatingWindow = TestWindow.new(
            id: 1,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 1919, topLeftY: 1079, width: 800, height: 600),
        )
        floatingWindow.prevUnhiddenProportionalPositionInsideWorkspaceRect = Point(x: 200.0 / 1920.0, y: 150.0 / 1080.0)
        floatingWindow.lastFloatingSize = nil
        assertTrue(workspace.focusWorkspace())

        var movedTo: [Point] = []
        mouseLocationForTests = Point(x: 10, y: 10)
        moveMouseForTests = { movedTo.append($0) }

        let result = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 600, y: 450)])
    }

    @Test func testFullscreenTiledWindowHiddenInCorner() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let window = TestWindow.new(
            id: 1,
            parent: workspace.rootTilingContainer,
            rect: Rect(topLeftX: 1919, topLeftY: 1079, width: 1920, height: 1080),
        )
        // layoutRecursive sets lastAppliedLayoutPhysicalRect = nil for fullscreen windows
        window.isFullscreen = true
        window.noOuterGapsInFullscreen = true
        window.lastAppliedLayoutPhysicalRect = nil
        window.prevUnhiddenProportionalPositionInsideWorkspaceRect = Point(x: 0, y: 0)
        assertTrue(workspace.focusWorkspace())

        var movedTo: [Point] = []
        mouseLocationForTests = Point(x: 10, y: 10)
        moveMouseForTests = { movedTo.append($0) }

        let result1 = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result1.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 960, y: 540)])

        // With outer gaps enabled in fullscreen (asymmetric left=40, right=0 -> rect x=40, width=1880, center x=980)
        window.noOuterGapsInFullscreen = false
        config.gaps.outer.left = .constant(40)
        let result2 = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result2.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 960, y: 540), Point(x: 980, y: 540)])
    }

    @Test func testNormalTiledWindow_usesLastAppliedLayoutPhysicalRect() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let window = TestWindow.new(
            id: 1,
            parent: workspace.rootTilingContainer,
            rect: Rect(topLeftX: 1919, topLeftY: 1079, width: 960, height: 1080),
        )
        window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 960, height: 1080)
        assertTrue(workspace.focusWorkspace())

        var movedTo: [Point] = []
        mouseLocationForTests = Point(x: 10, y: 10)
        moveMouseForTests = { movedTo.append($0) }

        let result = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 480, y: 540)])
    }

    @Test func testWindowLazyCenterVsForceCenter_mouseAlreadyInsideUnhiddenFloatingRect() async {
        let workspace = Workspace.getOrCreate(byName: "a")
        let floatingWindow = TestWindow.new(
            id: 1,
            parent: workspace.floatingWindowsContainer,
            rect: Rect(topLeftX: 1919, topLeftY: 1079, width: 800, height: 600),
        )
        floatingWindow.prevUnhiddenProportionalPositionInsideWorkspaceRect = Point(x: 200.0 / 1920.0, y: 150.0 / 1080.0)
        floatingWindow.lastFloatingSize = CGSize(width: 800, height: 600)
        assertTrue(workspace.focusWorkspace())

        var movedTo: [Point] = []
        // Mouse is already inside unhidden rect (200, 150, 800, 600)
        mouseLocationForTests = Point(x: 400, y: 300)
        moveMouseForTests = { movedTo.append($0) }

        let lazyResult = await parseCommand("move-mouse window-lazy-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(lazyResult.exitCode.rawValue, 0)
        assertEquals(movedTo, [])

        let lazyFailNoop = await parseCommand("move-mouse --fail-if-noop window-lazy-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(lazyFailNoop.exitCode.rawValue, 2)
        assertEquals(movedTo, [])

        let forceResult = await parseCommand("move-mouse window-force-center").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(forceResult.exitCode.rawValue, 0)
        assertEquals(movedTo, [Point(x: 600, y: 450)])
    }
}
