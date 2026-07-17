@testable import AppBundle
import XCTest

@MainActor
final class TreeNodeTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testUnbindWindow() {
        let workspace = WorkspaceHandle.getOrCreate(byName: name)
        let window = TestWindowHandle.new(id: 1, parent: workspace.rootTilingContainer)

        XCTAssertTrue(window.location != nil)
        window.unbindFromParent()
        XCTAssertTrue(window.location == nil)
    }

    func testIsEffectivelyEmpty() {
        let workspace = WorkspaceHandle.getOrCreate(byName: name)

        XCTAssertTrue(workspace.isEffectivelyEmpty)
        let window = TestWindowHandle.new(id: 1, parent: workspace.rootTilingContainer)
        XCTAssertTrue(!workspace.isEffectivelyEmpty)
        window.unbindFromParent()
        XCTAssertTrue(workspace.isEffectivelyEmpty)

        TestWindowHandle.new(id: 2, parent: workspace.rootTilingContainer)
        XCTAssertTrue(!workspace.isEffectivelyEmpty)
    }

    func testNormalizeContainers_dontRemoveRoot() {
        let workspace = WorkspaceHandle.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer
        func test() {
            XCTAssertTrue(root.containerNode.isEffectivelyEmpty)
            workspace.normalizeContainers()
            // The root tiling container survives normalization
            assertEquals(workspace.rootTilingContainer, root)
        }
        test()

        config.enableNormalizationFlattenContainers = true
        test()
    }

    func testNormalizeContainers_singleWindowChild() {
        config.enableNormalizationFlattenContainers = true
        let workspace = WorkspaceHandle.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindowHandle.new(id: 0, parent: $0)
            TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindowHandle.new(id: 1, parent: $0)
            }
        }
        workspace.normalizeContainers()
        assertEquals(
            .h_tiles([.window(0), .window(1)]),
            workspace.rootTilingContainer.layoutDescription,
        )
    }

    func testNormalizeContainers_removeEffectivelyEmpty() {
        let workspace = WorkspaceHandle.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                _ = TilingContainer.newHTiles(parent: $0, adaptiveWeight: 1)
            }
        }
        assertEquals(workspace.rootTilingContainer.childrenCount, 1)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.childrenCount, 0)
    }

    func testNormalizeContainers_flattenContainers() {
        let workspace = WorkspaceHandle.getOrCreate(byName: name)
        workspace.rootTilingContainer.apply {
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindowHandle.new(id: 1, parent: $0, adaptiveWeight: 1)
            }
        }
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.v_tiles([.window(1)])]))

        config.enableNormalizationFlattenContainers = true
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }
}
