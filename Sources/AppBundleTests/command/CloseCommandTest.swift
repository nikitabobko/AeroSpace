@testable import AppBundle
import Common
import XCTest

@MainActor
final class CloseCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testSimple() async {
        WorkspaceHandle.getOrCreate(byName: name).rootTilingContainer.apply {
            _ = TestWindowHandle.new(id: 1, parent: $0).focusWindow()
            TestWindowHandle.new(id: 2, parent: $0)
        }

        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace.rootTilingContainer.childrenCount, 2)

        await parseCommand("close").cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(globalFocus.windowOrNil?.windowId, 2)
        assertEquals(globalFocus.workspace.rootTilingContainer.childrenCount, 1)
    }

    func testCloseViaWindowIdFlag() async {
        WorkspaceHandle.getOrCreate(byName: name).rootTilingContainer.apply {
            _ = TestWindowHandle.new(id: 1, parent: $0).focusWindow()
            TestWindowHandle.new(id: 2, parent: $0)
        }

        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace.rootTilingContainer.childrenCount, 2)

        await parseCommand("close --window-id 2").cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace.rootTilingContainer.childrenCount, 1)
    }
}
