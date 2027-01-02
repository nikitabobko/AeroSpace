@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct PersistedWorldTest {
    init() { setUpWorkspacesForTests() }

    @Test func testEncodeDecodeRoundTrip() throws {
        Workspace.getOrCreate(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                    TestWindow.new(id: 2, parent: $0)
                    TestWindow.new(id: 3, parent: $0)
                }
            }
            TestWindow.new(id: 4, parent: $0.floatingWindowsContainer)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = try encoder.encode(PersistedWorld(isDie: false))
        let decoded = try JSONDecoder().decode(PersistedWorld.self, from: encoded)
        assertEquals(try encoder.encode(decoded), encoded)
    }

    @Test func testRestore() async throws {
        let a = Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TilingContainer(parent: $0, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST).apply {
                    TestWindow.new(id: 2, parent: $0)
                    TestWindow.new(id: 3, parent: $0)
                }
            }
            TestWindow.new(id: 4, parent: $0.floatingWindowsContainer)
        }
        let b = Workspace.getOrCreate(byName: "b").apply {
            TestWindow.new(id: 5, parent: $0.rootTilingContainer)
        }
        let world = PersistedWorld(isDie: false)
        let expectedA = a.layoutDescription
        let expectedB = b.layoutDescription

        let startup = Workspace.getOrCreate(byName: "startup")
        for window in (a.allLeafWindowsRecursive + b.allLeafWindowsRecursive).sortedBy(\.windowId.rawId) {
            window.bind(to: startup.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        }
        assertEquals(startup.focusWorkspace(), true)

        try await world.restore()
        assertEquals(a.layoutDescription, expectedA)
        assertEquals(b.layoutDescription, expectedB)
    }

    @Test func testRestoreSkipsMissingWindowsAndKeepsUnknownWindows() async throws {
        let a = Workspace.getOrCreate(byName: "a").apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        let world = PersistedWorld(isDie: false)

        let startup = Workspace.getOrCreate(byName: "startup")
        Window.get(byId: 1).orDie().bind(to: startup.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        Window.get(byId: 2).orDie().unbindFromParent()
        Window.get(byId: 3).orDie().bind(to: startup.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestWindow.new(id: 4, parent: startup.rootTilingContainer)
        TestWindow.new(id: 5, parent: a.rootTilingContainer)
        assertEquals(startup.focusWorkspace(), true)

        try await world.restore()
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(3), .window(5)]))
        assertEquals(startup.rootTilingContainer.layoutDescription, .h_tiles([.window(4)]))
    }
}
