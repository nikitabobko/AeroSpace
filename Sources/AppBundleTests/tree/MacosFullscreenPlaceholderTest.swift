@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MacosFullscreenPlaceholderTest {
    init() {
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.automaticallyUnhideMacosHiddenApps = true
    }

    @Test func testPreservePositionAndSize() async throws {
        let workspace = Workspace.get(byName: name)
        var nested: TilingContainer!
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480)
            nested = TilingContainer.newVTiles(parent: $0, adaptiveWeight: 960).apply {
                TestWindow.new(id: 2, parent: $0, adaptiveWeight: 100)
                TestWindow.new(id: 3, parent: $0, adaptiveWeight: 300)
            }
            TestWindow.new(id: 4, parent: $0, adaptiveWeight: 480)
        }
        try await refresh(workspace)
        let vWeights = nested.children.map { $0.vWeight.rounded() }

        for window in workspace.allLeafWindowsRecursive {
            try await setMacosFullscreen(window, true, workspace)
            assertEquals(workspace.macOsNativeFullscreenWindowsContainer.children, [window])
            assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.count, 3)
            try await setMacosFullscreen(window, false, workspace)
            assertEquals(workspace.rootTilingContainer.layoutDescription,
                         .h_tiles([.window(1), .v_tiles([.window(2), .window(3)]), .window(4)]))
            assertEquals(workspace.rootTilingContainer.children.map { $0.hWeight.rounded() }, [480, 960, 480])
            assertEquals(nested.children.map { $0.vWeight.rounded() }, vWeights)
        }
    }

    @Test func testPreservePositionAndSize_siblingsAreOnInactiveMacosSpace() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 1440)
        }
        let windows = workspace.allLeafWindowsRecursive
        try await setMacosFullscreen(windows[0], true, workspace)
        windows[1].lifeStatus = .invisible
        try await refresh(workspace)
        try await setMacosFullscreen(windows[0], false, workspace)
        windows[1].lifeStatus = .alive
        try await refresh(workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertEquals(windows.map { $0.hWeight.rounded() }, [480, 1440])
    }

    @Test func testAllWindowsAreFullscreen() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        let windows = workspace.allLeafWindowsRecursive
        for window in windows { try await setMacosFullscreen(window, true, workspace) }
        #expect(workspace.rootTilingContainer.isEffectivelyEmpty)
        for window in windows { try await setMacosFullscreen(window, false, workspace) }
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    @Test func testMoveSiblingWhileWindowIsFullscreen() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }
        let windows = workspace.allLeafWindowsRecursive
        try await setMacosFullscreen(windows[1], true, workspace)
        assertEquals(windows[2].focusWindow(), true)
        await parseCommand("move left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await setMacosFullscreen(windows[1], false, workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(1), .window(2)]))
    }

    @Test func testOpenNewWindowWhileWindowIsFullscreen() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 1440)
        }
        let window = workspace.allLeafWindowsRecursive[0]
        try await setMacosFullscreen(window, true, workspace)
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO)
        try await refresh(workspace)
        try await setMacosFullscreen(window, false, workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        // The same sizes as if the window never entered fullscreen
        assertEquals(workspace.rootTilingContainer.children.map { $0.hWeight.rounded() }, [160, 1120, 640])
    }

    @Test func testPreserveMru_windowEntersFullscreenInBackground() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        let windows = workspace.allLeafWindowsRecursive
        assertEquals(windows[0].focusWindow(), true)
        try await setMacosFullscreen(windows[1], true, workspace)
        assertEquals(workspace.rootTilingContainer.mostRecentWindowRecursive, windows[0])
    }

    @Test func testRemovePlaceholder_fullscreenWindowIsClosed() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        let window = workspace.allLeafWindowsRecursive[1]
        try await setMacosFullscreen(window, true, workspace)
        assertEquals(workspace.rootTilingContainer.children.count, 2)
        window.unbindFromParent()
        try await refresh(workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    @Test func testRemovePlaceholder_fullscreenWindowIsMovedToAnotherWorkspace() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        let window = workspace.allLeafWindowsRecursive[1]
        try await setMacosFullscreen(window, true, workspace)
        await parseCommand("move-node-to-workspace --window-id 2 b").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await setMacosFullscreen(window, false, workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(Workspace.get(byName: "b").rootTilingContainer.layoutDescription, .h_tiles([.window(2)]))
    }

    @Test func testFloatingWindow() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        try await setMacosFullscreen(window, true, workspace)
        try await setMacosFullscreen(window, false, workspace)
        assertEquals(workspace.floatingWindows, [window])
    }
}

@MainActor private func refresh(_ workspace: Workspace) async throws {
    assertEquals(workspace.focusWorkspace(), true)
    workspace.normalizeContainers()
    try await normalizeLayoutReason()
    workspace.normalizeContainers()
    try await workspace.layoutWorkspace()
}

@MainActor private func setMacosFullscreen(_ window: Window, _ value: Bool, _ workspace: Workspace) async throws {
    (window as! TestWindow).isMacosFullscreenForTest = value
    try await refresh(workspace)
}
