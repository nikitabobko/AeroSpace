@testable import AppBundle
import AppKit
import Common
import Testing

private let initialRect = Rect(topLeftX: 10, topLeftY: 10, width: 300, height: 200)

@MainActor
@Suite(.serializedGlobally)
struct LayoutWorkspacesTest {
    let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = globalFocus.workspace
    }

    @Test func testDontRepeatFrameThatWindowDidntAccept() async throws {
        let window = newTilingWindow(1)
        newTilingWindow(2)
        window.minWidthForTest = 1500

        try await layoutWorkspaces()
        #expect(window.setAxFrameCallsForTest == 1)
        #expect(try await window.getAxRect(.cancellable)?.width == 1500)

        try await layoutWorkspaces()
        #expect(window.setAxFrameCallsForTest == 1)
    }

    @Test func testSetFrameWhenLayoutChanges() async throws {
        let window = newTilingWindow(1)
        try await layoutWorkspaces()
        newTilingWindow(2)
        try await layoutWorkspaces()
        #expect(window.setAxFrameCallsForTest == 2)
    }

    @Test func testFloatingPrecisionErrorDoesntTriggerSetFrame() async throws {
        let windows = [671.3, 836.9, 416.0].enumerated().map { newTilingWindow(OpaqueWindowId(UInt64($0.offset + 1)), weight: $0.element) }
        for _ in 1 ... 100 {
            try await layoutWorkspaces()
        }
        #expect(windows.map(\.setAxFrameCallsForTest) == [1, 1, 1])
    }

    @Test func testFullscreen() async throws {
        let window = newTilingWindow(1)
        newTilingWindow(2)
        window.markAsMostRecentChild()
        try await layoutWorkspaces()
        let tiledRect = try await window.getAxRect(.cancellable)

        window.isFullscreen = true
        try await layoutWorkspaces()
        try await layoutWorkspaces()
        #expect(window.setAxFrameCallsForTest == 2)
        #expect(try await window.getAxRect(.cancellable) != tiledRect)

        window.isFullscreen = false
        try await layoutWorkspaces()
        #expect(window.setAxFrameCallsForTest == 3)
        #expect(try await window.getAxRect(.cancellable) == tiledRect)
    }

    @Test func testHideAndUnhideTilingWindow() async throws {
        let window = newTilingWindow(1)
        try await layoutWorkspaces()
        let tiledRect = try await window.getAxRect(.cancellable)
        let layoutRect = window.lastAppliedLayoutPhysicalRect

        #expect(Workspace.getOrCreate(byName: "other").focusWorkspace())
        try await layoutWorkspaces()
        try await layoutWorkspaces()
        #expect(window.isHiddenInCorner)
        #expect(window.setAxFrameCallsForTest == 2)
        #expect(try await window.getAxRect(.cancellable)?.topLeftCorner == Point(x: 1919, y: 1079))
        // 'move-mouse window-lazy-center' in 'on-focus-changed' relies on it, because the callback runs before the layout
        #expect(window.lastAppliedLayoutPhysicalRect == layoutRect)

        #expect(workspace.focusWorkspace())
        try await layoutWorkspaces()
        #expect(!window.isHiddenInCorner)
        #expect(window.setAxFrameCallsForTest == 3)
        #expect(try await window.getAxRect(.cancellable) == tiledRect)
    }

    @Test func testHideAndUnhideFloatingWindow() async throws {
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: initialRect)
        for i in 1 ... 2 {
            #expect(Workspace.getOrCreate(byName: "other").focusWorkspace())
            try await layoutWorkspaces()
            try await layoutWorkspaces()
            #expect(window.setAxFrameCallsForTest == i * 2 - 1)
            #expect(try await window.getAxRect(.cancellable)?.topLeftCorner == Point(x: 1919, y: 1079))

            #expect(workspace.focusWorkspace())
            try await layoutWorkspaces()
            try await layoutWorkspaces()
            #expect(window.setAxFrameCallsForTest == i * 2)
            #expect(try await window.getAxRect(.cancellable)?.topLeftCorner == initialRect.topLeftCorner)
        }
    }

    @Test func testRebindResetsRequestedFrame() async throws {
        let window = newTilingWindow(1)
        try await layoutWorkspaces()
        window.bind(to: workspace.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        try await layoutWorkspaces()
        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        try await layoutWorkspaces()
        #expect(window.setAxFrameCallsForTest == 2)
    }

    @Test func testReenableResetsRequestedFrame() async throws {
        defer { TrayMenuModel.shared.isEnabled = true }
        let window = newTilingWindow(1)
        try await layoutWorkspaces()
        let tiledRect = try await window.getAxRect(.cancellable)

        await parseCommand("enable off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces()
        window.setAxFrame(.zero, CGSize(width: 100, height: 100)) // The user moves the window

        await parseCommand("enable on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces()
        #expect(try await window.getAxRect(.cancellable) == tiledRect)
    }

    @discardableResult
    private func newTilingWindow(_ id: OpaqueWindowId, weight: CGFloat = 1) -> TestWindow {
        TestWindow.new(id: id, parent: workspace.rootTilingContainer, adaptiveWeight: weight, rect: initialRect)
    }
}
