@testable import AppBundle
import CoreGraphics
import Testing

@MainActor
@Suite(.serializedGlobally)
struct BorderManagerTest {
    private let activeColor = BorderColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 1.0)
    private let inactiveColor = BorderColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1.0)
    private let transparentColor = BorderColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)

    private func makeBorder(
        enabled: Bool = true,
        width: Int = 4,
        activeColor: BorderColor? = nil,
        inactiveColor: BorderColor? = nil,
        cornerRadius: Int = 9,
    ) -> ResolvedBorder {
        ResolvedBorder(
            enabled: enabled,
            width: width,
            activeColor: activeColor ?? self.activeColor,
            inactiveColor: inactiveColor ?? self.inactiveColor,
            cornerRadius: cornerRadius,
        )
    }

    private func makeSnapshot(
        windowId: UInt32,
        frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 600),
        isFocused: Bool = false,
        isFullscreen: Bool = false,
        isOccluded: Bool = false,
        windowLevel: Int = 0,
        border: ResolvedBorder? = nil,
        scale: CGFloat = 2.0,
    ) -> BorderWindowSnapshot {
        BorderWindowSnapshot(
            windowId: windowId,
            actualFrameCG: frame,
            isFocused: isFocused,
            isFullscreen: isFullscreen,
            isOccluded: isOccluded,
            windowLevel: windowLevel,
            border: border ?? makeBorder(),
            backingScaleFactor: scale,
        )
    }

    @Test func testInitialSyncAddsActiveAndInactiveBorders() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        let snapshots = [
            makeSnapshot(windowId: 10, frame: CGRect(x: 10, y: 40, width: 600, height: 500), isFocused: true),
            makeSnapshot(windowId: 20, frame: CGRect(x: 620, y: 40, width: 600, height: 500), isFocused: false),
        ]

        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 10)

        assertEquals(host.activeSpecs.count, 2)
        assertEquals(host.activeSpecs[10]?.color, activeColor)
        assertEquals(host.activeSpecs[20]?.color, inactiveColor)
        assertEquals(host.appliedSpecs.map(\.windowId), [10, 20])
        assertEquals(host.removedIds, [])
        assertEquals(host.orderCalls.count, 1)
        assertEquals(host.orderCalls.first?.windowId, 10)
        assertEquals(host.orderCalls.first?.windowLevel, 0)
    }

    @Test func testFocusChangeUpdatesOnlyAffectedWindowsAndReordersFocused() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        let initial = [
            makeSnapshot(windowId: 1, isFocused: true),
            makeSnapshot(windowId: 2, isFocused: false),
            makeSnapshot(windowId: 3, isFocused: false),
        ]
        manager.sync(snapshots: initial, primaryScreenHeight: 1080, focusedWindowId: 1)
        host.resetEvents()

        let afterFocusChange = [
            makeSnapshot(windowId: 1, isFocused: false),
            makeSnapshot(windowId: 2, isFocused: true, windowLevel: 3),
            makeSnapshot(windowId: 3, isFocused: false),
        ]
        manager.sync(snapshots: afterFocusChange, primaryScreenHeight: 1080, focusedWindowId: 2)

        assertEquals(host.appliedSpecs.map(\.windowId), [1, 2])
        assertEquals(host.activeSpecs[1]?.color, inactiveColor)
        assertEquals(host.activeSpecs[2]?.color, activeColor)
        assertEquals(host.activeSpecs[3]?.color, inactiveColor)
        assertEquals(host.removedIds, [])
        assertEquals(host.orderCalls.count, 1)
        assertEquals(host.orderCalls.first?.windowId, 2)
        assertEquals(host.orderCalls.first?.windowLevel, 3)
    }

    @Test func testNoOpSyncSkipsRedundantApplyWhileRefreshingFocusedZOrder() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        let snapshots = [
            makeSnapshot(windowId: 10, isFocused: true),
            makeSnapshot(windowId: 20, isFocused: false),
        ]
        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 10)
        host.resetEvents()

        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 10)

        assertEquals(host.appliedSpecs, [])
        assertEquals(host.removedIds, [])
        assertEquals(host.orderCalls.count, 1)
        assertEquals(host.orderCalls.first?.windowId, 10)
        assertEquals(host.orderCalls.first?.windowLevel, 0)
    }

    @Test func testRemovalFullscreenAndOcclusionRemoveCorrespondingBorders() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        let initial = [
            makeSnapshot(windowId: 1, isFocused: true),
            makeSnapshot(windowId: 2, isFocused: false),
            makeSnapshot(windowId: 3, isFocused: false),
            makeSnapshot(windowId: 4, isFocused: false),
        ]
        manager.sync(snapshots: initial, primaryScreenHeight: 1080, focusedWindowId: 1)
        host.resetEvents()

        // Window 1 goes fullscreen, window 2 is occluded, window 3 closed/hidden (omitted), window 4 remains visible
        let updated = [
            makeSnapshot(windowId: 1, isFocused: true, isFullscreen: true),
            makeSnapshot(windowId: 2, isFocused: false, isOccluded: true),
            makeSnapshot(windowId: 4, isFocused: false),
        ]
        manager.sync(snapshots: updated, primaryScreenHeight: 1080, focusedWindowId: 1)

        assertEquals(host.removedIds, [1, 2, 3])
        assertEquals(host.appliedSpecs, [])
        assertEquals(Array(host.activeSpecs.keys), [4])
        assertEquals(host.orderCalls, [])
    }

    @Test func testHideAllClearsBordersAndSubsequentSyncReAddsThem() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        let snapshots = [
            makeSnapshot(windowId: 10, isFocused: true),
            makeSnapshot(windowId: 20, isFocused: false),
        ]
        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 10)
        assertEquals(host.activeSpecs.count, 2)

        host.resetEvents()
        manager.hideAll()
        assertEquals(host.removeAllCount, 1)
        assertEquals(host.activeSpecs.count, 0)

        host.resetEvents()
        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 10)
        assertEquals(host.appliedSpecs.map(\.windowId), [10, 20])
        assertEquals(host.activeSpecs.count, 2)
    }

    @Test func testTeardownCallsHostTeardownAndClearsState() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        let snapshots = [makeSnapshot(windowId: 42, isFocused: true)]
        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 42)
        assertEquals(host.activeSpecs.count, 1)

        host.resetEvents()
        manager.teardown()
        assertEquals(host.teardownCount, 1)
        assertEquals(host.activeSpecs.count, 0)

        host.resetEvents()
        manager.sync(snapshots: snapshots, primaryScreenHeight: 1080, focusedWindowId: 42)
        assertEquals(host.appliedSpecs.map(\.windowId), [42])
    }

    @Test func testDynamicConfigReloadDisableWidthChangeAndTransparentInactive() {
        let host = MockBorderOverlayHost()
        let manager = BorderWindowManager(host: host)

        // 1. Enabled with width = 4
        let border4 = makeBorder(enabled: true, width: 4)
        manager.sync(
            snapshots: [
                makeSnapshot(windowId: 1, isFocused: true, border: border4),
                makeSnapshot(windowId: 2, isFocused: false, border: border4),
            ],
            primaryScreenHeight: 1080,
            focusedWindowId: 1,
        )
        assertEquals(host.activeSpecs[1]?.borderWidth, 4)
        assertEquals(host.activeSpecs[2]?.borderWidth, 4)

        // 2. Width increases to 8
        host.resetEvents()
        let border8 = makeBorder(enabled: true, width: 8)
        manager.sync(
            snapshots: [
                makeSnapshot(windowId: 1, isFocused: true, border: border8),
                makeSnapshot(windowId: 2, isFocused: false, border: border8),
            ],
            primaryScreenHeight: 1080,
            focusedWindowId: 1,
        )
        assertEquals(host.appliedSpecs.map(\.windowId), [1, 2])
        assertEquals(host.activeSpecs[1]?.borderWidth, 8)
        assertEquals(host.activeSpecs[2]?.borderWidth, 8)

        // 3. Active-only mode (transparent inactive color) removes inactive window border
        host.resetEvents()
        let activeOnly = makeBorder(enabled: true, width: 8, inactiveColor: transparentColor)
        manager.sync(
            snapshots: [
                makeSnapshot(windowId: 1, isFocused: true, border: activeOnly),
                makeSnapshot(windowId: 2, isFocused: false, border: activeOnly),
            ],
            primaryScreenHeight: 1080,
            focusedWindowId: 1,
        )
        assertEquals(host.removedIds, [2])
        assertEquals(Array(host.activeSpecs.keys), [1])

        // 4. Disable borders removes remaining border
        host.resetEvents()
        let disabled = makeBorder(enabled: false, width: 8)
        manager.sync(
            snapshots: [
                makeSnapshot(windowId: 1, isFocused: true, border: disabled),
                makeSnapshot(windowId: 2, isFocused: false, border: disabled),
            ],
            primaryScreenHeight: 1080,
            focusedWindowId: 1,
        )
        assertEquals(host.removedIds, [1])
        assertEquals(host.activeSpecs.count, 0)
    }
}

@MainActor
private final class MockBorderOverlayHost: BorderOverlayHost {
    struct OrderCall: Equatable {
        let windowId: UInt32
        let windowLevel: Int
    }

    var activeSpecs: [UInt32: BorderRenderSpec] = [:]
    var appliedSpecs: [BorderRenderSpec] = []
    var orderCalls: [OrderCall] = []
    var removedIds: [UInt32] = []
    var removeAllCount = 0
    var teardownCount = 0

    func resetEvents() {
        appliedSpecs.removeAll()
        orderCalls.removeAll()
        removedIds.removeAll()
        removeAllCount = 0
        teardownCount = 0
    }

    func apply(spec: BorderRenderSpec) {
        activeSpecs[spec.windowId] = spec
        appliedSpecs.append(spec)
    }

    func ensureOrderedAbove(windowId: UInt32, windowLevel: Int) {
        orderCalls.append(OrderCall(windowId: windowId, windowLevel: windowLevel))
    }

    func remove(windowId: UInt32) {
        activeSpecs.removeValue(forKey: windowId)
        removedIds.append(windowId)
    }

    func removeAll() {
        activeSpecs.removeAll()
        removeAllCount += 1
    }

    func teardown() {
        activeSpecs.removeAll()
        teardownCount += 1
    }
}
