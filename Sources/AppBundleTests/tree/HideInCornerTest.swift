@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct HideInCornerTest {
    init() { setUpWorkspacesForTests() }

    @Test func testMirroringSnapBack() async throws {
        let workspace = Workspace.get(byName: name)
        let rect = Rect(topLeftX: 1494, topLeftY: 823, width: 322, height: 718)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: rect)
        let target = Point(x: 1511, y: 898)
        let mirroring = KnownBundleId(rawValue: "com.apple.ScreenContinuity")

        assertTrue(try await window.isAlreadyInCorner(target, appId: mirroring))
        assertFalse(try await window.isAlreadyInCorner(Point(x: 1511, y: 1000), appId: mirroring))
        assertFalse(try await window.isAlreadyInCorner(target, appId: .zoom))
        assertFalse(try await window.isAlreadyInCorner(target, appId: nil))
        assertFalse(try await window.isAlreadyInCorner(Point(x: -321, y: 898), appId: mirroring))

        let left = Rect(topLeftX: -304, topLeftY: 823, width: 322, height: 718)
        let other = TestWindow.new(id: 2, parent: workspace.rootTilingContainer, rect: left)
        assertTrue(try await other.isAlreadyInCorner(Point(x: -321, y: 898), appId: mirroring))
    }
}
