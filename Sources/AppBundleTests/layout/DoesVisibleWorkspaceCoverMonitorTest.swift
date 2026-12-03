@testable import AppBundle
import Common
import Testing

// https://github.com/nikitabobko/AeroSpace/issues/1287
@MainActor
@Suite(.serializedGlobally)
struct DoesVisibleWorkspaceCoverMonitorTest {
    init() { setUpWorkspacesForTests() }

    @Test func testEmptyWorkspace_doesNotCoverMonitor() {
        assertEquals(mainMonitorInfo.doesVisibleWorkspaceCoverMonitor, false)
    }

    @Test func testSingleTilingWindow_coversMonitor() {
        TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        assertEquals(mainMonitorInfo.doesVisibleWorkspaceCoverMonitor, true)
    }

    @Test func testTwoTilingWindows_dontCoverMonitor() {
        globalFocus.workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(mainMonitorInfo.doesVisibleWorkspaceCoverMonitor, false)
    }

    // Floating windows don't affect the coverage: the single tiling window is still laid out
    // over the whole monitor and covers windows of invisible workspaces anyway
    @Test func testSingleTilingWindowWithFloatingWindow_coversMonitor() {
        TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: globalFocus.workspace.floatingWindowsContainer)
        assertEquals(mainMonitorInfo.doesVisibleWorkspaceCoverMonitor, true)
    }
}
