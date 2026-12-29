@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct LayoutCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testSwitchToVerticalAfterResize() async throws {
        config.gaps = .zero
        let workspace = Workspace.getOrCreate(byName: name)
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(first.focusWindow())
        try await workspace.layoutWorkspace()
        await parseCommand("resize width 1560").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        #expect(first.hWeight == 1560)
        #expect(second.hWeight == 360)

        await parseCommand("layout tiles horizontal vertical").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()

        let height = try #require(workspace.lastAppliedLayoutPhysicalRect).height
        let position = try #require(second.requestedPosition)
        let size = try #require(second.requestedSize)
        #expect(workspace.workspaceMonitorInfo.visibleRect.contains(position))
        #expect(size.height == height * 360 / 1920)
        #expect(position.y + size.height == height)
    }

    @Test func testParse() {
        assertNil(parseCommand("layout v_tiles h_tiles").errorOrNil)
        assertNil(parseCommand("layout tiling").errorOrNil)
        assertNil(parseCommand("layout floating tiling").errorOrNil)
        assertNil(parseCommand("layout --window-id 1 horizontal vertical").errorOrNil)

        testParseCommandFail(
            "layout --root accordion tiling",
            msg: "layout command: --root and tiling|floating are incompatible",
            exitCode: 2,
        )
        testParseSingleCommandSucc(
            "layout --root accordion tiles",
            LayoutCmdArgs(rawArgs: [], toggleBetween: [.accordion, .tiles]).with(\.root, true),
        )
        testParseCommandFail(
            "layout --workspace 2 tiles",
            msg: "--workspace flag requires using an explicit --root flag",
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --workspace 2 --window-id 2 tiles",
            msg: "ERROR: Conflicting flags: --window-id, --workspace",
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --fail-if-noop accordion tiling",
            msg: "--fail-if-noop allows only one <target-layout> argument",
            exitCode: 2,
        )

        testParseSingleCommandSucc(
            "layout --for-next-detected-window floating",
            LayoutCmdArgs(rawArgs: [], toggleBetween: [.floating]).with(\.forNextDetectedWindow, true),
        )
        testParseCommandFail(
            "layout --for-next-detected-window floating tiling",
            msg: layoutCommandForNextDetectedWindowFlagIncompatibilityMsg,
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --for-next-detected-window accordion",
            msg: layoutCommandForNextDetectedWindowFlagIncompatibilityMsg,
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --for-next-detected-window --window-id 1 floating",
            msg: "ERROR: Conflicting flags. This flag: '--for-next-detected-window' conflicts with these flags: --window-id",
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --for-next-detected-window --workspace 2 floating",
            msg: "ERROR: Conflicting flags. This flag: '--for-next-detected-window' conflicts with these flags: --workspace",
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --for-next-detected-window --root floating",
            msg: "ERROR: Conflicting flags. This flag: '--for-next-detected-window' conflicts with these flags: --root",
            exitCode: 2,
        )
        testParseCommandFail(
            "layout --for-next-detected-window --fail-if-noop floating",
            msg: "ERROR: Conflicting flags. This flag: '--for-next-detected-window' conflicts with these flags: --fail-if-noop",
            exitCode: 2,
        )
    }

    @Test func testForNextDetectedWindow_doesNotTouchExistingWindows() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        let result = await parseCommand("layout floating --for-next-detected-window").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(workspace.floatingWindows, [])
    }

    @Test func testForNextDetectedWindow_appliesToTheNextDetectedWindow() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        await parseCommand("layout floating --for-next-detected-window").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await runOnWindowDetected(ifConventional: TestWindow.new(id: 2, parent: root))

        assertEquals(workspace.floatingWindows.map(\.windowId), [2])
        assertEquals(root.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testForNextDetectedWindow_isConsumedOnlyOnce() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        await parseCommand("layout floating --for-next-detected-window").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await runOnWindowDetected(ifConventional: TestWindow.new(id: 2, parent: root))
        await runOnWindowDetected(ifConventional: TestWindow.new(id: 3, parent: root))

        assertEquals(workspace.floatingWindows.map(\.windowId), [2])
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(3)]))
    }

    @Test func testForNextDetectedWindow_secondInvocationReplacesTheScheduledLayout() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        await parseCommand("layout floating --for-next-detected-window").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await parseCommand("layout tiling --for-next-detected-window").cmdOrDie.run(.defaultEnv, .emptyStdin)
        // The window is detected as floating. The replaced 'floating' would have been a noop, 'tiling' tiles it
        await runOnWindowDetected(ifConventional: TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer))

        assertEquals(workspace.floatingWindows, [])
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testForNextDetectedWindow_appliedBeforeAndAfterOnWindowDetectedCallbacks() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        config.onWindowDetected = [
            WindowDetectedCallback(
                matcher: .command(.empty), // true
                rawRun: parseCommand("layout floating tiling").cmdOrDie,
            ),
        ]

        await parseCommand("layout floating --for-next-detected-window").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await runOnWindowDetected(ifConventional: TestWindow.new(id: 2, parent: root))

        assertEquals(workspace.floatingWindows.singleOrNil()?.windowId, 2)
        assertEquals(root.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testChangeOrientation() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(root.orientation, .h)

        await parseCommand("layout vertical").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.orientation, .v)
        assertEquals(root.layoutDescription, .v_tiles([.window(1), .window(2)]))
    }

    @Test func testChangeLayoutToAccordion() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(root.layout, .tiles)

        await parseCommand("layout accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layout, .accordion)
        assertEquals(root.layoutDescription, .h_accordion([.window(1), .window(2)]))
    }

    @Test func testChangeBothLayoutAndOrientation() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        await parseCommand("layout v_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layout, .accordion)
        assertEquals(root.orientation, .v)
        assertEquals(root.layoutDescription, .v_accordion([.window(1), .window(2)]))
    }

    @Test func testToggleBetween_skipsMatching() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        await parseCommand("layout h_tiles h_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layout, .accordion)
        assertEquals(root.orientation, .h)
    }

    @Test func testToggleBetween_allMatch_fails() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("layout h_tiles").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testEmptyWorkspace_changeOrientation() async {
        let workspace = Workspace.getOrCreate(byName: name)
        assertTrue(workspace.isEffectivelyEmpty)

        let result = await parseCommand("layout v_tiles").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.rootTilingContainer.orientation, .v)
        assertEquals(workspace.rootTilingContainer.layout, .tiles)
    }

    @Test func testEmptyWorkspace_changeLayout() async {
        let workspace = Workspace.getOrCreate(byName: name)
        assertTrue(workspace.isEffectivelyEmpty)

        let result = await parseCommand("layout accordion").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.rootTilingContainer.layout, .accordion)
        assertEquals(workspace.rootTilingContainer.orientation, .h)
    }

    @Test func testEmptyWorkspace_alreadyMatches_fails() async {
        let workspace = Workspace.getOrCreate(byName: name)
        assertTrue(workspace.isEffectivelyEmpty)

        let result = await parseCommand("layout h_tiles").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.rootTilingContainer.layout, .tiles)
        assertEquals(workspace.rootTilingContainer.orientation, .h)
    }

    @Test func testEmptyWorkspace_floating_fails() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let result = await parseCommand("layout floating").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [noWindowIsFocused])
        assertTrue(workspace.isEffectivelyEmpty)
    }

    @Test func testEmptyWorkspace_tiling_fails() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let result = await parseCommand("layout tiling").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, ["Already in the requested tiling mode. Tip: use --fail-if-noop to exit with non-zero exit code"])
        assertTrue(workspace.isEffectivelyEmpty)
    }

    @Test func testEmptyWorkspace_tiling_failIfNoop() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let result = await parseCommand("layout tiling --fail-if-noop").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, [])
        assertTrue(workspace.isEffectivelyEmpty)
    }

    @Test func testTilingToFloating() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        await parseCommand("layout floating").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(2)]))
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
        assertEquals(globalFocus.windowOrNil?.windowId, 1)
    }

    @Test func testFloatingToTiling() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.floatingWindowsContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])

        await parseCommand("layout tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.floatingWindows, [])
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testLayoutTilingOnTiledWindow_isNoop() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        let result = await parseCommand("layout tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testLayoutFloatingOnFloatingWindow_isNoop() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.floatingWindowsContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        let result = await parseCommand("layout floating").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
    }

    @Test func testChangeTilingLayoutOnFloatingWindow_fails() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.floatingWindowsContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        let result = await parseCommand("layout v_tiles").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["The window is non-tiling"])
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
    }

    @Test func testTogglesAcrossFloatingAndTiling() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.floatingWindowsContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        // The window is floating, so [.floating, .tiling] picks .tiling
        await parseCommand("layout floating tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))

        // Now it's tiled, so the same toggle picks .floating
        await parseCommand("layout floating tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
    }

    @Test func testRoot_changesRootInsteadOfNestedParent() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            }
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(root.orientation, .h)
        assertEquals(root.layout, .tiles)

        await parseCommand("layout --root v_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layout, .accordion)
        assertEquals(root.orientation, .v)
        assertEquals(root.layoutDescription, .v_accordion([
            .v_tiles([.window(1)]),
            .window(2),
        ]))
    }

    @Test func testRoot_emptyWorkspace_changeLayout() async {
        let workspace = Workspace.getOrCreate(byName: name)
        assertTrue(workspace.isEffectivelyEmpty)

        let result = await parseCommand("layout --root accordion").cmdOrDie
            .run(.defaultEnv.withWorkspaceName(name), .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(workspace.rootTilingContainer.layout, .accordion)
        assertEquals(workspace.rootTilingContainer.orientation, .h)
    }

    @Test func testRoot_floatingFocusedWindow_changesRootTilingContainer() async {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.floatingWindowsContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }

        await parseCommand("layout --root v_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.rootTilingContainer.layout, .accordion)
        assertEquals(workspace.rootTilingContainer.orientation, .v)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
    }

    @Test func testRoot_macosFullscreenFocusedWindow_changesRootTilingContainer() async {
        let workspace = Workspace.getOrCreate(byName: name)
        assertEquals(TestWindow.new(id: 1, parent: workspace.macOsNativeFullscreenWindowsContainer).focusWindow(), true)

        // Without --root this would fail with "Can't change layout for macOS minimized, fullscreen…".
        await parseCommand("layout --root v_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.rootTilingContainer.layout, .accordion)
        assertEquals(workspace.rootTilingContainer.orientation, .v)
    }

    @Test func testTiling_mruInsideMustBeFlattenedContainer_bindsOutsideOfIt() async {
        let workspace = Workspace.getOrCreate(byName: name)
        var mruWindow: Window!
        let root = workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
                mruWindow = TestWindow.new(id: 3, parent: $0)
                $0.lifeStatus = .mustBeFlattened
            }
        }
        TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        mruWindow.markAsMostRecentChild()

        await parseCommand("layout tiling --window-id 4").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .h_tiles([.window(2), .window(3)]), .window(4)]))
    }

    @Test func testWindowInsideMustBeFlattenedContainer_targetsAliveAncestor() async {
        config.enableNormalizationFlattenContainers = true

        var mustBeFlattened: TilingContainer!
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            mustBeFlattened = TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
                assertEquals(TestWindow.new(id: 3, parent: $0).focusWindow(), true)
                $0.lifeStatus = .mustBeFlattened
            }
        }

        let noop = await parseCommand("layout horizontal --fail-if-noop").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(noop.exitCode.rawValue, 2)
        assertEquals(mustBeFlattened.orientation, .v)

        await parseCommand("layout vertical").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.orientation, .v)
        assertEquals(mustBeFlattened.orientation, .v)

        await parseCommand("layout accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layout, .accordion)
        assertEquals(mustBeFlattened.layout, .tiles)
    }

    @Test func testRoot_withWindowIdFlag_targetsThatWindowsWorkspaceRoot() async {
        let focusedRoot = Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }
        let otherRoot = Workspace.getOrCreate(byName: "b").rootTilingContainer.apply {
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(focusedRoot.layout, .tiles)
        assertEquals(otherRoot.layout, .tiles)

        await parseCommand("layout --root --window-id 2 v_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(otherRoot.layout, .accordion)
        assertEquals(otherRoot.orientation, .v)
        assertEquals(focusedRoot.layout, .tiles) // Focused workspace must be untouched
    }

    @Test func testRoot_withWorkspaceFlag_targetsThatWorkspace() async {
        let focusedRoot = Workspace.getOrCreate(byName: "a").rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }
        let otherRoot = Workspace.getOrCreate(byName: "b").rootTilingContainer.apply {
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(focusedRoot.layout, .tiles)
        assertEquals(otherRoot.layout, .tiles)

        await parseCommand("layout --root --workspace b v_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(otherRoot.layout, .accordion)
        assertEquals(otherRoot.orientation, .v)
        assertEquals(focusedRoot.layout, .tiles) // Focused workspace must be untouched
    }

    @Test func testRoot_toggleBetween_skipsMatching() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            }
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(root.layoutDescription, .h_tiles([
            .v_tiles([.window(1)]),
            .window(2),
        ]))

        await parseCommand("layout --root h_tiles h_accordion").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layout, .accordion)
        assertEquals(root.orientation, .h)
        assertEquals(root.layoutDescription, .h_accordion([
            .v_tiles([.window(1)]),
            .window(2),
        ]))
    }

    @Test func testRoot_alreadyMatches_fails() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))

        let result = await parseCommand("layout --root h_tiles").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }
}
