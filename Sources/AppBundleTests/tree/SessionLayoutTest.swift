@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SessionLayoutTest {
    init() { setUpWorkspacesForTests() }

    private func key(
        _ nativeId: UInt32,
        pid: Int32 = 8,
        launch: TimeInterval = 123.25,
        bundle: String = "test.app",
    ) -> SessionIdentity {
        let launched = Date(timeIntervalSinceReferenceDate: launch)
        return SessionIdentity(nativeId: nativeId, pid: pid, launched: launched, bundle: bundle)
    }

    private func identify(_ window: Window) -> SessionIdentity? {
        key(UInt32(window.windowId.rawId))
    }

    private func roundTrip() throws -> SessionLayout {
        let captured = try #require(SessionLayout.capture(identify: identify))
        let saved = try JSONDecoder().decode(SessionLayout.self, from: JSONEncoder().encode(captured))
        #expect(saved == captured)
        try #require(saved.isValid)

        // Simulate a fresh app process. No window or container is reused across the restart.
        setUpWorkspacesForTests()
        return saved
    }

    @Test func testDecodesVersionOneWindowIdentity() throws {
        // A round trip alone would miss a change to the keys or the date encoding.
        let json = #"{"nativeId":23,"pid":42,"launched":123.25,"bundle":"test.app"}"#

        let identity = try JSONDecoder().decode(SessionIdentity.self, from: Data(json.utf8))

        #expect(identity.nativeId == 23)
        #expect(identity.pid == 42)
        #expect(identity.launched == Date(timeIntervalSinceReferenceDate: 123.25))
        #expect(identity.bundle == "test.app")
    }

    @Test(arguments: [Orientation.h, .v])
    func testVersionOneSplitOrientation(_ orientation: Orientation) throws {
        let value = orientation == .h ? #"{"h":{}}"# : #"{"v":{}}"#
        let json = """
            {"children":[],"childIndicesInMruOrder":[],"layout":"tiles","orientation":\(value),"weight":1}
            """
        let data = Data(json.utf8)

        let saved = try JSONDecoder().decode(FrozenContainer.self, from: data)
        #expect(saved.orientation == orientation)

        let encoded = try JSONEncoder().encode(saved)
        let original = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        #expect(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary == original)
    }

    @Test func testRestoresTreeWeightsFocusAndFloatingFrameWithNewOpaqueIDs() throws {
        let first = Workspace.getOrCreate(byName: "1").rootTilingContainer
        TestWindow.new(id: 1, parent: first, adaptiveWeight: 2000)
        let stack = TilingContainer(parent: first, adaptiveWeight: 1200, .v, .accordion, index: INDEX_BIND_LAST)
        let front = TestWindow.new(id: 2, parent: stack)
        TestWindow.new(id: 3, parent: stack)
        front.isFullscreen = true
        front.noOuterGapsInFullscreen = true

        let second = Workspace.getOrCreate(byName: "2")
        second.rootTilingContainer.changeOrientation(.v)
        TestWindow.new(id: 4, parent: second.rootTilingContainer)
        TestWindow.new(id: 5, parent: second.rootTilingContainer)
        let floating = TestWindow.new(id: 6, parent: second.floatingWindowsContainer)
        let screen = Rect(topLeftX: 0, topLeftY: 30, width: 3200, height: 1600)
        let frame = try #require(SessionFrame(Rect(topLeftX: 800, topLeftY: 430, width: 700, height: 500), in: screen))
        floating.sessionFrame = frame
        try #require(floating.focusWindow())
        try #require(front.focusWindow())
        let saved = try roundTrip()

        // Startup detection order differs from both the tree and the saved MRU order.
        let startup = globalFocus.workspace.rootTilingContainer
        for id: OpaqueWindowId in [106, 103, 105, 101, 102, 104] {
            TestWindow.new(id: id, parent: startup)
        }

        let restored = saved.restore(TestApp.shared.windows) { key(UInt32($0.windowId.rawId) - 100) }
        try #require(restored)

        #expect(startup.children.isEmpty)
        let root = Workspace.getOrCreate(byName: "1").rootTilingContainer
        assertEquals(root.layoutDescription, .h_tiles([.window(101), .v_accordion([.window(102), .window(103)])]))
        // 2000:1200 on the external display should become 1200:720 on the 1920-point test display.
        #expect(root.children.map { $0.hWeight } == [1200, 720])
        let nested = try #require(root.children.last as? TilingContainer)
        #expect(nested.mostRecentWindowRecursive?.windowId == 102)
        #expect(globalFocus.workspace.name == "1")
        #expect(globalFocus.windowOrNil?.windowId == 102)
        #expect(globalFocus.windowOrNil?.isFullscreen == true)
        #expect(globalFocus.windowOrNil?.noOuterGapsInFullscreen == true)
        #expect(mainMonitorInfo.visibleWorkspace.name == "1")

        let other = Workspace.getOrCreate(byName: "2")
        assertEquals(other.rootTilingContainer.layoutDescription, .v_tiles([.window(104), .window(105)]))
        #expect(other.mostRecentWindowRecursive?.windowId == 106)
        #expect(other.floatingWindows.map(\.windowId) == [106])
        #expect(other.floatingWindows.first?.sessionFrame == frame)
        #expect(other.floatingWindows.first?.needsSessionFrameRestore == true)
    }

    @Test func testPrunesMissingMiddleChildWithoutShiftingMRUAndKeepsNewWindows() throws {
        let first = Workspace.getOrCreate(byName: "1").rootTilingContainer
        let left = TestWindow.new(id: 1, parent: first, adaptiveWeight: 800)
        let missing = TestWindow.new(id: 2, parent: first, adaptiveWeight: 800)
        TestWindow.new(id: 3, parent: first, adaptiveWeight: 1600)
        TestWindow.new(id: 4, parent: Workspace.getOrCreate(byName: "2").rootTilingContainer)
        try #require(left.focusWindow())
        try #require(missing.focusWindow()) // Saved MRU is 2, 1, 3. The next surviving window is 1.
        let saved = try roundTrip()

        let startup = Workspace.getOrCreate(byName: "2").rootTilingContainer
        for id: OpaqueWindowId in [3, 4, 1] {
            TestWindow.new(id: id, parent: startup)
        }
        let newWindow = TestWindow.new(id: 9, parent: startup)

        try #require(saved.restore(TestApp.shared.windows, identify: identify))

        let root = Workspace.getOrCreate(byName: "1").rootTilingContainer
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(3)]))
        #expect(root.children.map { $0.hWeight } == [640, 1280])
        #expect(globalFocus.windowOrNil?.windowId == 1)
        assertEquals(startup.layoutDescription, .h_tiles([.window(4), .window(9)]))
        #expect(newWindow.nodeWorkspace?.name == "2")
        #expect(startup.mostRecentWindowRecursive?.windowId == 4)
    }

    @Test(arguments: [true, false])
    func testNewWindowGroupsSurviveRestore(hasSavedTile: Bool) throws {
        TestWindow.new(id: 1, parent: Workspace.getOrCreate(byName: "1").rootTilingContainer)
        let previous = Workspace.getOrCreate(byName: "2").rootTilingContainer
        previous.layout = .accordion
        TestWindow.new(id: 2, parent: previous)
        let saved = try roundTrip()

        let root = Workspace.getOrCreate(byName: "2").rootTilingContainer
        let stack = TilingContainer(parent: root, adaptiveWeight: 1, .v, .accordion, index: INDEX_BIND_LAST)
        TestWindow.new(id: 3, parent: stack)
        TestWindow.new(id: 4, parent: stack)
        TestWindow.new(id: 1, parent: root)
        if hasSavedTile { TestWindow.new(id: 2, parent: root) }

        try #require(saved.restore(TestApp.shared.windows, identify: identify))

        let group = LayoutDescription.v_accordion([.window(3), .window(4)])
        let expected: LayoutDescription = hasSavedTile ? .h_accordion([.window(2), group]) : .h_tiles([group])
        assertEquals(root.layoutDescription, expected)
        #expect(stack.parent === root)
    }

    @Test func testInvisibleStackDoesNotTakeWidthFromVisibleTiles() throws {
        let root = Workspace.getOrCreate(byName: "1").rootTilingContainer
        TestWindow.new(id: 1, parent: root, adaptiveWeight: 1200)
        TestWindow.new(id: 2, parent: root, adaptiveWeight: 400)
        let stack = TilingContainer(parent: root, adaptiveWeight: 1600, .v, .accordion, index: INDEX_BIND_LAST)
        TestWindow.new(id: 3, parent: stack)
        TestWindow.new(id: 4, parent: stack)
        let saved = try roundTrip()

        let startup = globalFocus.workspace.rootTilingContainer
        let left = TestWindow.new(id: 1, parent: startup)
        let right = TestWindow.new(id: 2, parent: startup)
        TestWindow.new(id: 3, parent: startup).lifeStatus = .invisible
        TestWindow.new(id: 4, parent: startup).lifeStatus = .invisible

        try #require(saved.restore(TestApp.shared.windows, identify: identify))

        #expect(left.hWeight == 1440)
        #expect(right.hWeight == 480)
    }

    @Test func testReusedIDsAndPopupsAreSkippedEvenWhenAnotherWindowMatches() throws {
        let original = Workspace.getOrCreate(byName: "1").rootTilingContainer
        for id: OpaqueWindowId in [1, 2, 3, 4, 5, 6] {
            TestWindow.new(id: id, parent: original)
        }
        let saved = try roundTrip()
        let startup = Workspace.getOrCreate(byName: "9").rootTilingContainer
        for id: OpaqueWindowId in [1, 2, 3, 4, 5] {
            TestWindow.new(id: id, parent: startup)
        }
        let popups = macosPopupWindowsContainer
        let popup = TestWindow.new(id: 6, parent: popups)
        defer { popup.unbindFromParent() }

        let restored = saved.restore(TestApp.shared.windows) { window in
            switch window.windowId.rawId {
                case 1: key(1, pid: 9)
                case 2: key(2, launch: 123.5)
                case 3: key(3, bundle: "other.app")
                case 4: key(44)
                default: identify(window)
            }
        }
        try #require(restored)

        assertEquals(Workspace.getOrCreate(byName: "1").rootTilingContainer.layoutDescription, .h_tiles([.window(5)]))
        assertEquals(startup.layoutDescription, .h_tiles([.window(1), .window(2), .window(3), .window(4)]))
        #expect(popup.parent === popups)
        #expect(popup.nodeWorkspace == nil)
    }

    @Test func testEmptyAndUnmatchedSessionsLeaveLiveTreeUntouched() throws {
        #expect(SessionLayout.capture(identify: identify) == nil)
        TestWindow.new(id: 1, parent: Workspace.getOrCreate(byName: "1").rootTilingContainer)
        let saved = try roundTrip()
        let live = Workspace.getOrCreate(byName: "9")
        let current = TestWindow.new(id: 1, parent: live.floatingWindowsContainer)
        try #require(current.focusWindow())
        let empty = SessionLayout(version: saved.version, focusedWorkspace: "1", monitors: saved.monitors, windows: [:])
        #expect(!empty.restore([current], identify: identify))
        let matched = saved.restore([current]) { _ in key(1, pid: 99) }
        #expect(!matched)
        #expect(current.parent === live.floatingWindowsContainer)
        #expect(globalFocus.windowOrNil === current)
        #expect(!Workspace.all.contains { $0.name == "1" })
    }

    @Test func testHiddenAppKeepsItsFloatingFrameUntilUnhidden() async throws {
        let hidden = Workspace.getOrCreate(byName: "2").macOsNativeHiddenAppsWindowsContainer
        let original = TestWindow.new(id: 1, parent: hidden)
        original.layoutReason = .macos(prevParentKind: .floatingWindowsContainer)
        let rect = Rect(topLeftX: 80, topLeftY: 120, width: 400, height: 300)
        let frame = try #require(SessionFrame(rect, in: mainMonitorInfo.visibleRect))
        original.sessionFrame = frame
        let saved = try roundTrip()

        let live = TestWindow.new(id: 1, parent: globalFocus.workspace.macOsNativeHiddenAppsWindowsContainer)
        try #require(saved.restore([live], identify: identify))
        let workspace = Workspace.getOrCreate(byName: "2")
        #expect(live.parent === workspace.macOsNativeHiddenAppsWindowsContainer)
        try #require(live.layoutReason == .macos(prevParentKind: .floatingWindowsContainer))
        try await exitMacOsNativeUnconventionalState(
            window: live, prevParentKind: .floatingWindowsContainer, workspace: workspace, .nonCancellable,
        )
        #expect(live.parent === workspace.floatingWindowsContainer)
        #expect(live.sessionFrame == frame)
        #expect(live.needsSessionFrameRestore)
    }

    @Test func testDuplicateIdentityIsRejectedBeforeDetachingLiveWindows() throws {
        let root = Workspace.getOrCreate(byName: "1").rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        let saved = try roundTrip()
        let entry = try #require(saved.windows[1])
        let invalid = SessionLayout(
            version: saved.version,
            focusedWorkspace: saved.focusedWorkspace,
            monitors: saved.monitors,
            windows: [1: entry, 2: entry],
        )
        let live = globalFocus.workspace.rootTilingContainer
        TestWindow.new(id: 2, parent: live)
        TestWindow.new(id: 1, parent: live)
        #expect(!invalid.isValid)
        #expect(!invalid.restore(TestApp.shared.windows, identify: identify))
        assertEquals(live.layoutDescription, .h_tiles([.window(2), .window(1)]))
    }
}
