@testable import AppBundle
import Common
import XCTest

@MainActor
final class OnWindowDetectedTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testMatcherCommandReceivesDetectedWindowId() async {
        let workspace = WorkspaceHandle.getOrCreate(byName: name)
        let focused = TestWindowHandle.new(id: 1, parent: workspace.rootTilingContainer)
        let detected = TestWindowHandle.new(id: 2, parent: workspace.rootTilingContainer)
        assertEquals(focused.focusWindow(), true)
        assertEquals(focus.windowOrNil?.windowId, 1)

        let callback = WindowDetectedCallback(
            matcher: .command(parseCommand("test %{window-id} = 2").cmdOrDie),
            rawRun: .empty,
        )

        assertEquals(await callback.matches(detected), true)
        assertEquals(await callback.matches(focused), false)
    }

    func testRunCommandReceivesDetectedWindowIdInEnv() async {
        let workspaceA = WorkspaceHandle.getOrCreate(byName: "a")
        let focused = TestWindowHandle.new(id: 1, parent: workspaceA.rootTilingContainer)
        let detected = TestWindowHandle.new(id: 2, parent: workspaceA.rootTilingContainer)
        assertEquals(focused.focusWindow(), true)
        assertEquals(focus.windowOrNil?.windowId, 1)

        config.onWindowDetected = [
            WindowDetectedCallback(
                matcher: .command(.empty), // true
                rawRun: parseCommand("move-node-to-workspace b").cmdOrDie,
            ),
        ]

        await tryOnWindowDetected(detected) // todo: tryOnWindowDetected must not be called manually in tests

        assertEquals((WorkspaceHandle.getOrCreate(byName: "b").rootTilingContainer.children.singleOrNil() as? WindowHandle)?.windowId, 2)
        assertEquals((workspaceA.rootTilingContainer.children.singleOrNil() as? WindowHandle)?.windowId, 1)
    }
}
