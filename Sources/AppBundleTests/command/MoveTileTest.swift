@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveTileTest {
    init() {
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.gaps = .zero
    }

    @Test func testOrdinaryEmptyContainersAndExternalFrameChanges() async throws {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let terminal = TestWindow.new(id: 1, parent: root)
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        TestWindow.new(id: 2, parent: stack)
        TestWindow.new(id: 3, parent: stack)
        assertTrue(terminal.focusWindow())

        config.enableNormalizationFlattenContainers = false
        let empty = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        workspace.normalizeContainers()
        assertFalse(empty.isBound)
        config.enableNormalizationFlattenContainers = true

        // A frame change from outside AeroSpace cannot reserve space on the next layout pass.
        terminal.setAxFrame(Point(x: 0, y: 540), CGSize(width: 960, height: 539))
        try await workspace.layoutWorkspace()
        try await checkFrame(terminal, 0, 0, 960, 1079)

        // Ordinary "move down" still creates an implicit split across the workspace.
        await parseCommand("move down").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        try await checkFrame(terminal, 0, 539.5, 1920, 539.5)
    }

    @Test func testOptionArrows() async throws {
        let parsed = parseConfig("""
            config-version = 2
            [mode.main.binding]
            alt-down = 'move --within-tile down'
            alt-up = 'move --within-tile up'
            alt-left = 'move --to-edge left'
            alt-right = 'move --to-edge right'
            """)
        try #require(parsed.errors.isEmpty, "\(parsed.strErrors)")
        config.modes = parsed.config.modes
        config.gaps.inner = .init(vertical: 10, horizontal: 10)
        config.gaps.outer = .init(left: 10, bottom: 10, top: 5, right: 10)

        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let terminal = TestWindow.new(id: 1, parent: root)
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        let browser = TestWindow.new(id: 2, parent: stack)
        let editor = TestWindow.new(id: 3, parent: stack)
        assertTrue(terminal.focusWindow())

        func press(_ direction: String) async throws {
            let result = await parseCommand("trigger-binding --mode main alt-\(direction)").cmdOrDie.run(.defaultEnv, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 0)
            for _ in 0 ..< 2 {
                workspace.normalizeContainers()
                try await workspace.layoutWorkspace()
            }
            assertEquals(globalFocus.windowOrNil, terminal)
            assertFalse(terminal.isFloating)
            assertEquals(root.allLeafWindowsRecursive.count, 3)
        }

        // The test monitor is 1920 x 1080. layoutWorkspace leaves one point at the bottom.
        try await workspace.layoutWorkspace()
        try await checkFrame(terminal, 10, 5, 945, 1064)
        try await checkFrame(browser, 965, 5, 945, 527)
        try await checkFrame(editor, 965, 542, 945, 527)
        for _ in 0 ..< 2 {
            try await press("down")
            try await checkFrame(terminal, 10, 542, 945, 527)
            try await checkFrame(browser, 965, 5, 945, 527)
            try await checkFrame(editor, 965, 542, 945, 527)
            for virtual in [false, true] {
                assertNil(Point(x: 300, y: 200).findWindowRecursively(in: root, virtual: virtual, fullscreenCoversAll: false))
            }
        }
        let focusUp = await parseCommand("focus --boundaries-action fail up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(focusUp.exitCode.rawValue, 2)
        assertEquals(globalFocus.windowOrNil, terminal)
        try await press("up")
        try await checkFrame(terminal, 10, 5, 945, 527)
        try await checkFrame(browser, 965, 5, 945, 527)
        try await checkFrame(editor, 965, 542, 945, 527)

        try await press("left")
        try await checkFrame(terminal, 10, 5, 945, 1064)
        try await press("down")
        try await press("right")
        try await checkFrame(terminal, 965, 5, 945, 1064)
        try await checkFrame(browser, 10, 5, 945, 527)
        try await checkFrame(editor, 10, 542, 945, 527)
        try await press("left")
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    @Test func testWithinTilePreservesUnequalSplitsAndFocus() async throws {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let left = TestWindow.new(id: 1, parent: root, adaptiveWeight: 800)
        let right = TestWindow.new(id: 2, parent: root, adaptiveWeight: 1120)
        assertTrue(right.focusWindow())
        try await workspace.layoutWorkspace()

        let result = await parseCommand("move --window-id 1 --within-tile down").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        try await workspace.layoutWorkspace()
        try await checkFrame(left, 0, 539.5, 800, 539.5)
        try await checkFrame(right, 800, 0, 1120, 1079)
        assertEquals(globalFocus.windowOrNil, right)

        await parseCommand("resize width +40").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        try await checkFrame(left, 0, 539.5, 760, 539.5)
        try await checkFrame(right, 760, 0, 1160, 1079)
        left.closeAxWindow()
        workspace.normalizeContainers()
        try await workspace.layoutWorkspace()
        try await checkFrame(right, 0, 0, 1920, 1079)
    }

    @Test func testLoneWindowLeavesBottomHalfEmpty() async throws {
        config.defaultRootContainerOrientation = .vertical
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root)
        assertTrue(window.focusWindow())

        let result = await parseCommand("move --within-tile up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        for _ in 0 ..< 2 {
            await refreshModel_nonCancellable()
            try await workspace.layoutWorkspace()
            try await checkFrame(window, 0, 0, 1920, 539.5)
            assertEquals(root.layoutDescription, .v_tiles([.window(1)]))
            assertNil(Point(x: 960, y: 800).findWindowRecursively(in: root, virtual: false, fullscreenCoversAll: false))
        }
        await parseCommand("move --reset-tile").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        try await checkFrame(window, 0, 0, 1920, 1079)
    }

    @Test func testSingleWindowAndCacheRestore() async throws {
        defer { resetClosedWindowsCache() }
        let workspace = Workspace.get(byName: name)
        let original = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        assertTrue(original.focusWindow())
        await parseCommand("move --within-tile right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        cacheClosedWindowIfNeeded()
        original.closeAxWindow()
        // The test lookup scans bound windows. Keep the rediscovered ID outside the root being replaced.
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        assertTrue(try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window))
        assertFalse(window.isFloating)
        assertTrue(window.focusWindow())
        try await workspace.layoutWorkspace()
        try await checkFrame(window, 960, 0, 960, 1079)

        await parseCommand("move --within-tile left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        try await checkFrame(window, 0, 0, 960, 1079)
        await parseCommand("move --reset-tile").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        try await checkFrame(window, 0, 0, 1920, 1079)
    }

    @Test func testLoneWindowKeepsCornerAcrossRefreshAndWorkspaceSwitch() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        assertTrue(window.focusWindow())
        config.gaps.inner = .init(vertical: 10, horizontal: 10)
        config.gaps.outer = .init(left: 10, bottom: 10, top: 5, right: 10)
        func move(_ placement: String) async throws {
            let result = await parseCommand("move " + placement).cmdOrDie.run(.defaultEnv, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 0)
            workspace.normalizeContainers()
            try await workspace.layoutWorkspace()
            assertFalse(window.isFloating)
            assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive, [window])
        }
        try await move("--to-edge left")
        try await checkFrame(window, 10, 5, 945, 1064)
        try await move("--within-tile down")
        try await checkFrame(window, 10, 542, 945, 527)
        assertTrue(Workspace.get(byName: name + "-other").focusWorkspace())
        assertTrue(window.focusWindow())
        for _ in 0 ..< 3 {
            await refreshModel_nonCancellable()
            try await workspace.layoutWorkspace()
            try await checkFrame(window, 10, 542, 945, 527)
        }
        try await move("--within-tile down")
        try await checkFrame(window, 10, 542, 945, 527)
        try await move("--within-tile up")
        try await checkFrame(window, 10, 5, 945, 527)
        try await move("--to-edge left")
        try await checkFrame(window, 10, 5, 945, 1064)
        try await move("--to-edge right")
        try await checkFrame(window, 965, 5, 945, 1064)
        try await move("--within-tile down")
        try await checkFrame(window, 965, 542, 945, 527)
        try await move("--reset-tile")
        try await checkFrame(window, 10, 5, 1900, 1064)
        try await move("--within-tile down")
        try await move("--within-tile left")
        try await checkFrame(window, 10, 542, 945, 527)
    }

    @Test func testEdgeExtractsNestedWindowAndReusesRoot() async throws {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1)
        TestWindow.new(id: 1, parent: stack)
        let window = TestWindow.new(id: 2, parent: stack)
        TestWindow.new(id: 3, parent: root)
        assertTrue(window.focusWindow())
        for _ in 0 ..< 2 {
            await parseCommand("move --to-edge left").cmdOrDie.run(.defaultEnv, .emptyStdin)
            try await workspace.layoutWorkspace()
            assertEquals(root.layoutDescription, .h_tiles([.window(2), .window(1), .window(3)]))
            try await checkFrame(window, 0, 0, 640, 1079)
        }
        await parseCommand("move --to-edge down").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .v_tiles([.h_tiles([.window(1), .window(3)]), .window(2)]))
        try await checkFrame(window, 0, 539.5, 1920, 539.5)
    }

    @Test func testRejectConflictsAndUnsupportedTargets() async {
        assertNotNil(parseCommand("move --to-edge --within-tile left").errorOrNil)
        assertNotNil(parseCommand("move --within-tile --boundaries workspace up").errorOrNil)
        assertNotNil(parseCommand("move --to-edge --boundaries-action stop left").errorOrNil)
        assertNotNil(parseCommand("move").errorOrNil)
        assertNotNil(parseCommand("move --within-tile").errorOrNil)
        assertNotNil(parseCommand("move --reset-tile left").errorOrNil)
        assertNotNil(parseCommand("move --reset-tile --to-edge").errorOrNil)
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root)
        assertTrue(window.focusWindow())
        window.isFullscreen = true
        let fail = await parseCommand("move --within-tile --fail-if-fullscreen up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(fail.exitCode.rawValue, 2)
        assertTrue(window.isFullscreen)
        assertTrue(window.tilePlacement.isEmpty)
        await parseCommand("move --within-tile up").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertFalse(window.isFullscreen)
        assertEquals(window.tilePlacement, [.v: .up])

        root.layout = .accordion
        let accordion = await parseCommand("move --to-edge left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(accordion.exitCode.rawValue, 2)
        assertEquals(window.tilePlacement, [.v: .up])
        window.bindAsFloatingWindow(to: workspace)
        let floating = await parseCommand("move --within-tile down").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(floating.exitCode.rawValue, 2)
        assertTrue(window.tilePlacement.isEmpty)
        assertTrue(window.isFloating)
    }

    private func checkFrame(
        _ window: TestWindow, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
        sourceLocation: SourceLocation = #_sourceLocation,
    ) async throws {
        let rect = try await window.getAxRect(.nonCancellable)
        assertEquals(rect?.topLeftCorner, Point(x: x, y: y), sourceLocation: sourceLocation)
        assertEquals(rect?.size, CGSize(width: width, height: height), sourceLocation: sourceLocation)
    }
}
