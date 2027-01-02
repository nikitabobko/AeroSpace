@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MacosNativeFullscreenCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testFloatingWindowStaysFloating_immediateExit() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        assertEquals(window.focusWindow(), true)

        assertEquals((await parseCommand("macos-native-fullscreen on").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        assertEquals(window.parent === workspace.macOsNativeFullscreenWindowsContainer, true)
        assertEquals(window.layoutReason, .macos(prevParentKind: .floatingWindowsContainer))

        assertEquals((await parseCommand("macos-native-fullscreen off").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        assertEquals(window.isFloating, true)
        assertEquals(window.layoutReason, .standard)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [])
    }

    @Test func testFloatingWindowStaysFloating_withNormalizeInBetween() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        assertEquals(window.focusWindow(), true)

        assertEquals((await parseCommand("macos-native-fullscreen").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        try await normalizeLayoutReason()
        assertEquals(window.parent === workspace.macOsNativeFullscreenWindowsContainer, true)
        assertEquals(window.layoutReason, .macos(prevParentKind: .floatingWindowsContainer))

        assertEquals((await parseCommand("macos-native-fullscreen").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        try await normalizeLayoutReason()
        assertEquals(window.isFloating, true)
        assertEquals(window.layoutReason, .standard)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [])
    }

    @Test func testFloatingWindowStaysFloating_commandEnterExternalExit() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        assertEquals(window.focusWindow(), true)

        assertEquals((await parseCommand("macos-native-fullscreen on").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        try await normalizeLayoutReason()
        assertEquals(window.layoutReason, .macos(prevParentKind: .floatingWindowsContainer))

        window.isMacosFullscreenForTest = false
        try await normalizeLayoutReason()
        assertEquals(window.isFloating, true)
        assertEquals(window.layoutReason, .standard)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [])
    }

    @Test func testFloatingWindowStaysFloating_externalEnterAndExit() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        assertEquals(window.focusWindow(), true)

        window.isMacosFullscreenForTest = true
        try await normalizeLayoutReason()
        assertEquals(window.parent === workspace.macOsNativeFullscreenWindowsContainer, true)
        assertEquals(window.layoutReason, .macos(prevParentKind: .floatingWindowsContainer))

        window.isMacosFullscreenForTest = false
        try await normalizeLayoutReason()
        assertEquals(window.isFloating, true)
        assertEquals(window.layoutReason, .standard)
        assertEquals(workspace.floatingWindows.map(\.windowId), [1])
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [])
    }

    @Test func testFloatingWindowInHiddenApp_preservesPrevParentKind() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.macOsNativeHiddenAppsWindowsContainer)
        window.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
        assertEquals(window.focusWindow(), true)

        assertEquals((await parseCommand("macos-native-fullscreen on").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        assertEquals(window.parent === workspace.macOsNativeFullscreenWindowsContainer, true)
        assertEquals(window.layoutReason, .macos(prevParentKind: .floatingWindowsContainer))

        assertEquals((await parseCommand("macos-native-fullscreen off").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        assertEquals(window.isFloating, true)
        assertEquals(window.layoutReason, .standard)
    }

    @Test func testTiledWindowStaysTiled() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        assertEquals(window.focusWindow(), true)

        assertEquals((await parseCommand("macos-native-fullscreen on").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        try await normalizeLayoutReason()
        assertEquals(window.parent === workspace.macOsNativeFullscreenWindowsContainer, true)
        assertEquals(window.layoutReason, .macos(prevParentKind: .tilingContainer))

        assertEquals((await parseCommand("macos-native-fullscreen off").cmdOrDie.run(.defaultEnv, .emptyStdin)).exitCode.rawValue, 0)
        assertEquals(window.isFloating, false)
        assertEquals(window.layoutReason, .standard)
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [1])
        assertEquals(workspace.floatingWindows.map(\.windowId), [])
    }
}
