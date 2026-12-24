@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct JoinWithCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testMoveIn() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0)
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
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

    @Test func testJoinWithContainer_movesIntoContainer() async {
        var window3: Window!
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                window3 = TestWindow.new(id: 3, parent: $0)
                TestWindow.new(id: 4, parent: $0)
            }
        }
        window3.markAsMostRecentChild()

        await parseCommand("join-with right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([
            .window(1),
            .v_tiles([
                .window(3),
                .window(2),
                .window(4),
            ]),
        ]))
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
    }

    @Test func testJoinWithContainer_fromNestedWindow() async {
        var window4: Window!
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 1, parent: $0)
                    TestWindow.new(id: 2, parent: $0)
                }
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    window4 = TestWindow.new(id: 4, parent: $0)
                    TestWindow.new(id: 5, parent: $0)
                }
            }
            assertEquals(TestWindow.new(id: 6, parent: $0).focusWindow(), true)
        }
        window4.markAsMostRecentChild()

        await parseCommand("join-with left").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([
            .v_tiles([
                .h_tiles([.window(1), .window(2)]),
                .h_tiles([.window(6), .window(4), .window(5)]),
            ]),
        ]))
    }

    @Test func testJoinWithMustBeFlattenedContainerOfWindow_joinsWithWindow() async {
        let root = Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0).lifeStatus = .dead
                TestWindow.new(id: 3, parent: $0)
                $0.lifeStatus = .mustBeFlattened
            }
        }

        await parseCommand("join-with right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([
            .v_tiles([
                .window(1),
                .v_tiles([.window(2), .window(3)]),
            ]),
        ]))
    }
}
