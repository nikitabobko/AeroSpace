@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FlattenWorkspaceTreeCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testSimple() async {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 2, parent: $0)
                }
            }
            TestWindow.new(id: 3, parent: $0.floatingWindowsContainer) // floating
        }
        assertEquals(workspace.focusWorkspace(), true)

        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2)]), .floatingWindowsContainer([.window(3)])]))
    }

    @Test func testFlattenThenResize_behavesLikeResizeAlone() async {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, adaptiveWeight: 480).focusWindow(), true)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1440).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }

        // Both commands run within a single session, so no layout pass normalizes the weights in between
        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        await parseCommand("resize width 960").cmdOrDie.run(.defaultEnv, .emptyStdin)

        // flatten-workspace-tree makes it 640, 640, 640. Then diff = 960 - 640 = 320, childDiff = 160
        assertEquals(workspace.rootTilingContainer.children.map(\.hWeight), [960, 480, 480])
    }
}
