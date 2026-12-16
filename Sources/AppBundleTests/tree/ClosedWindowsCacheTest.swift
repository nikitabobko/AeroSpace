@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ClosedWindowsCacheTest {
    init() {
        setUpWorkspacesForTests()
        resetClosedWindowsCache()
    }

    @Test func testCachingKeepsMostRecentWindow() {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let mostRecent = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        #expect(mostRecent.focusWindow())

        cacheClosedWindowIfNeeded()

        #expect(isInClosedWindowsCache(mostRecent.windowId))
        #expect(workspace.toLiveFocus().windowOrNil === mostRecent)
    }

    @Test func testFrozenWorkspaceCapturesExistingContainers() {
        let workspace = Workspace.get(byName: name)
        let floating = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let hidden = TestWindow.new(id: 2, parent: workspace.macOsNativeHiddenAppsWindowsContainer)
        let fullscreen = TestWindow.new(id: 3, parent: workspace.macOsNativeFullscreenWindowsContainer)

        let frozen = FrozenWorkspace(workspace)

        #expect(frozen.floatingWindows.map(\.id) == [floating.windowId])
        #expect(frozen.macosUnconventionalWindows.map(\.id) == [hidden.windowId, fullscreen.windowId])
    }
}
