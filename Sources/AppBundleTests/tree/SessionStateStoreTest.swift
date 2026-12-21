@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SessionStateStoreTest {
    init() { setUpWorkspacesForTests() }

    @Test func testSessionStateSaveAndRestorePreserves2x2GridAndAccordion() throws {
        // Build a 2x2 grid in workspace 1 and an accordion in workspace 2
        let ws1 = Workspace.get(byName: "1")
        ws1.rootTilingContainer.layout = .tiles
        ws1.rootTilingContainer.changeOrientation(.h)
        let leftCol = TilingContainer.newVTiles(parent: ws1.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let rightCol = TilingContainer.newVTiles(parent: ws1.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let w1 = TestWindow.new(id: 101, parent: leftCol)
        let w2 = TestWindow.new(id: 102, parent: leftCol)
        let w3 = TestWindow.new(id: 103, parent: rightCol)
        let w4 = TestWindow.new(id: 104, parent: rightCol)

        let ws2 = Workspace.get(byName: "2")
        ws2.rootTilingContainer.layout = .accordion
        let w5 = TestWindow.new(id: 105, parent: ws2.rootTilingContainer)
        let w6 = TestWindow.new(id: 106, parent: ws2.rootTilingContainer)
        assertTrue(w5.focusWindow())

        let captured = captureSessionState(
            workspaces: Workspace.all,
            focusedWorkspace: ws2,
            focusedWindow: w5,
        )
        let encoded = try JSONEncoder().encode(captured)
        let decoded = try JSONDecoder().decode(SavedSessionState.self, from: encoded)
        assertEquals(decoded, captured)

        // Simulate fresh startup: dump all windows flat into a single workspace
        let wsFresh = Workspace.get(byName: "9")
        for w in [w1, w2, w3, w4, w5, w6] {
            w.bind(to: wsFresh.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        }
        ws1.rootTilingContainer.children.forEach { $0.unbindFromParent() }
        ws2.rootTilingContainer.children.forEach { $0.unbindFromParent() }
        ws2.rootTilingContainer.layout = .tiles
        assertTrue(wsFresh.focusWorkspace())

        let restored = restoreSessionState(decoded, availableWindows: [w1, w2, w3, w4, w5, w6])
        assertTrue(restored)

        // Verify workspace 1 restored its 2x2 grid (2 vertical columns of 2 windows each)
        assertEquals(ws1.rootTilingContainer.orientation, .h)
        assertEquals(ws1.rootTilingContainer.children.count, 2)
        let rLeft = ws1.rootTilingContainer.children[0] as? TilingContainer
        let rRight = ws1.rootTilingContainer.children[1] as? TilingContainer
        assertEquals(rLeft?.orientation, .v)
        assertEquals(rRight?.orientation, .v)
        assertEquals(rLeft?.children.compactMap { ($0 as? Window)?.windowId }, [101, 102])
        assertEquals(rRight?.children.compactMap { ($0 as? Window)?.windowId }, [103, 104])

        // Verify workspace 2 restored accordion layout and focus
        assertEquals(ws2.rootTilingContainer.layout, .accordion)
        assertEquals(ws2.rootTilingContainer.children.compactMap { ($0 as? Window)?.windowId }, [105, 106])
        assertEquals(globalFocus.workspace.name, "2")
        assertEquals(globalFocus.windowOrNil?.windowId, 105)
    }
}
