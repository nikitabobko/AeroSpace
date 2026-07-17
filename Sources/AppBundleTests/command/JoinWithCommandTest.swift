@testable import AppBundle
import Common
import XCTest

@MainActor
final class JoinWithCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testMoveIn() async {
        let root = WorkspaceHandle.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindowHandle.new(id: 0, parent: $0)
            assertEquals(TestWindowHandle.new(id: 1, parent: $0).focusWindow(), true)
            TestWindowHandle.new(id: 2, parent: $0)
        }

        await parseCommand("join-with right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([
            .window(0),
            .v_tiles([
                .window(1),
                .window(2),
            ]),
        ]))
    }
}
