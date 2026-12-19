@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct LayoutTilesTest {
    init() { setUpWorkspacesForTests() }

    @Test func testNoTombstones_splitTheDifferenceEvenly() async throws {
        let workspace = Workspace.get(byName: name)
        assertEquals(workspace.focusWorkspace(), true)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, adaptiveWeight: 200)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 600)
        }
        try await workspace.layoutWorkspace()
        assertEquals(workspace.rootTilingContainer.children.map { $0.hWeight.rounded() }, [760, 1160])
    }

    @Test func testTombstonesComeBackOneByOne_restoreSizes() async throws {
        let workspace = Workspace.get(byName: name)
        assertEquals(workspace.focusWorkspace(), true)
        var nested: TilingContainer!
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480)
            nested = TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1440).apply {
                TestWindow.new(id: 2, parent: $0, adaptiveWeight: 1080)
                TestWindow.new(id: 3, parent: $0, adaptiveWeight: 360)
            }
        }
        let windows = workspace.allLeafWindowsRecursive

        windows[0].lifeStatus = .invisible
        try await workspace.layoutWorkspace()
        windows[1].lifeStatus = .invisible
        try await workspace.layoutWorkspace()
        assertEquals(nested.hWeight.rounded(), 1920)
        assertEquals(windows[2].hWeight.rounded(), 1920)

        windows[0].lifeStatus = .alive
        try await workspace.layoutWorkspace()
        windows[1].lifeStatus = .alive
        try await workspace.layoutWorkspace()
        assertEquals(workspace.rootTilingContainer.children.map { $0.hWeight.rounded() }, [480, 1440])
        assertEquals(nested.children.map { $0.hWeight.rounded() }, [1080, 360])
    }

    @Test func testAllTilingWindowsAreTombstones_floatingWindowIsAlive() async throws {
        let workspace = Workspace.get(byName: name)
        assertEquals(workspace.focusWorkspace(), true)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480)
            TestWindow.new(id: 2, parent: $0, adaptiveWeight: 1440)
        }
        TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        let windows = workspace.rootTilingContainer.allLeafWindowsRecursive

        for window in windows { window.lifeStatus = .invisible }
        try await workspace.layoutWorkspace()
        for window in windows { window.lifeStatus = .alive }
        try await workspace.layoutWorkspace()
        assertEquals(windows.map { $0.hWeight.rounded() }, [480, 1440])
    }
}
