@testable import AppBundle
import Common
import CoreGraphics
import Testing

@MainActor
@Suite(.serializedGlobally)
struct BorderLayoutTest {
    init() { setUpWorkspacesForTests() }

    // MARK: - BorderGeometry.insetTiledSlot

    @Test func testInsetTiledSlotDisabledOrZero() {
        let zero = BorderGeometry.insetTiledSlot(
            topLeft: Point(x: 10, y: 20),
            width: 800,
            height: 600,
            borderWidth: 0,
        )
        assertEquals(zero, BorderInsetResult(
            origin: Point(x: 10, y: 20),
            size: CGSize(width: 800, height: 600),
            insetX: 0,
            insetY: 0,
        ))

        let negative = BorderGeometry.insetTiledSlot(
            topLeft: Point(x: 10, y: 20),
            width: 800,
            height: 600,
            borderWidth: -5,
        )
        assertEquals(negative, zero)
    }

    @Test func testInsetTiledSlotNormalAndProportionalGrowth() {
        let small = BorderGeometry.insetTiledSlot(
            topLeft: Point(x: 100, y: 50),
            width: 800,
            height: 600,
            borderWidth: 4,
        )
        assertEquals(small, BorderInsetResult(
            origin: Point(x: 104, y: 54),
            size: CGSize(width: 792, height: 592),
            insetX: 4,
            insetY: 4,
        ))

        let large = BorderGeometry.insetTiledSlot(
            topLeft: Point(x: 100, y: 50),
            width: 800,
            height: 600,
            borderWidth: 12,
        )
        assertEquals(large, BorderInsetResult(
            origin: Point(x: 112, y: 62),
            size: CGSize(width: 776, height: 576),
            insetX: 12,
            insetY: 12,
        ))
        // Increasing border width by 8 shrinks width & height by 16 (2 * delta)
        assertEquals(small.size.width - large.size.width, 16)
        assertEquals(small.size.height - large.size.height, 16)

        // Overlay of inset window exactly equals the original allocated slot
        let overlay = BorderGeometry.overlayFrameCG(
            actualFrameCG: CGRect(origin: large.origin.asCGPoint, size: large.size),
            borderWidth: 12,
        )
        assertEquals(overlay, CGRect(x: 100, y: 50, width: 800, height: 600))
    }

    @Test func testInsetTiledSlotClampsHugeBorderAndTinySlot() {
        let clamped = BorderGeometry.insetTiledSlot(
            topLeft: Point(x: 10, y: 20),
            width: 10,
            height: 6,
            borderWidth: 25,
        )
        assertEquals(clamped, BorderInsetResult(
            origin: Point(x: 14.5, y: 22.5),
            size: CGSize(width: 1, height: 1),
            insetX: 4.5,
            insetY: 2.5,
        ))
        assertTrue(clamped.origin.x + clamped.size.width <= 20)
        assertTrue(clamped.origin.y + clamped.size.height <= 26)

        let zeroSlot = BorderGeometry.insetTiledSlot(
            topLeft: Point(x: 5, y: 5),
            width: 0,
            height: -10,
            borderWidth: 4,
        )
        assertEquals(zeroSlot, BorderInsetResult(
            origin: Point(x: 5, y: 5),
            size: CGSize(width: 0, height: 0),
            insetX: 0,
            insetY: 0,
        ))
    }

    // MARK: - Workspace.layoutWorkspace Integration

    @Test func testSingleTiledWindowShrinksInsideScreenEdgesAndOuterGaps() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        // Disabled borders: no inset (testMonitorInfo is 1920x1080; layoutWorkspace uses height - 1 = 1079)
        config.border.enabled = false
        config.border.width = .constant(6)
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable).map(rectAsCGRect), CGRect(x: 0, y: 0, width: 1920, height: 1079))

        // Enabled borders with zero outer gaps: outer border stays strictly inside visibleRect
        config.border.enabled = true
        config.border.width = .constant(6)
        try await workspace.layoutWorkspace()
        let actualNoGaps = rectAsCGRect(try await window.getAxRect(.nonCancellable).orDie())
        assertEquals(actualNoGaps, CGRect(x: 6, y: 6, width: 1908, height: 1067))
        assertEquals(window.lastAppliedLayoutPhysicalRect.map(rectAsCGRect), actualNoGaps)
        assertEquals(window.lastAppliedLayoutVirtualRect.map(rectAsCGRect), CGRect(x: 0, y: 0, width: 1920, height: 1079))

        let overlayNoGaps = BorderGeometry.overlayFrameCG(actualFrameCG: actualNoGaps, borderWidth: 6)
        assertEquals(overlayNoGaps, CGRect(x: 0, y: 0, width: 1920, height: 1079))

        // Enabled borders with outer gaps: outer border respects all 4 outer gaps
        config.gaps = Gaps(
            inner: .zero,
            outer: .init(left: 10, bottom: 40, top: 30, right: 20),
        )
        try await workspace.layoutWorkspace()
        let actualWithGaps = rectAsCGRect(try await window.getAxRect(.nonCancellable).orDie())
        assertEquals(actualWithGaps, CGRect(x: 16, y: 36, width: 1878, height: 997))
        let overlayWithGaps = BorderGeometry.overlayFrameCG(actualFrameCG: actualWithGaps, borderWidth: 6)
        assertEquals(overlayWithGaps, CGRect(x: 10, y: 30, width: 1890, height: 1009))
    }

    @Test func testTwoHorizontalTiledWindowsNeverOverlapAndShrinkOnWidthIncrease() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let w1 = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let w2 = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)

        config.gaps = .zero
        config.border.enabled = true
        config.border.width = .constant(4)
        try await workspace.layoutWorkspace()

        let r1Small = rectAsCGRect(try await w1.getAxRect(.nonCancellable).orDie())
        let r2Small = rectAsCGRect(try await w2.getAxRect(.nonCancellable).orDie())
        assertEquals(r1Small, CGRect(x: 4, y: 4, width: 952, height: 1071))
        assertEquals(r2Small, CGRect(x: 964, y: 4, width: 952, height: 1071))

        let o1Small = BorderGeometry.overlayFrameCG(actualFrameCG: r1Small, borderWidth: 4)
        let o2Small = BorderGeometry.overlayFrameCG(actualFrameCG: r2Small, borderWidth: 4)
        // [Win1][4][0][4][Win2] -> borders touch cleanly with zero overlap
        assertEquals(o1Small.maxX, o2Small.minX)
        assertEquals(o1Small.minX, 0)
        assertEquals(o2Small.maxX, 1920)

        // Increase border width from 4 to 10 with inner horizontal gap = 12
        config.gaps = Gaps(inner: .init(vertical: 0, horizontal: 12), outer: .zero)
        config.border.width = .constant(10)
        try await workspace.layoutWorkspace()

        let r1Large = rectAsCGRect(try await w1.getAxRect(.nonCancellable).orDie())
        let r2Large = rectAsCGRect(try await w2.getAxRect(.nonCancellable).orDie())
        // Slot 1: [0, 954], inset 10 -> [10, 944] (width 934); Slot 2: [966, 1920], inset 10 -> [976, 1910] (width 934)
        assertEquals(r1Large, CGRect(x: 10, y: 10, width: 934, height: 1059))
        assertEquals(r2Large, CGRect(x: 976, y: 10, width: 934, height: 1059))

        let o1Large = BorderGeometry.overlayFrameCG(actualFrameCG: r1Large, borderWidth: 10)
        let o2Large = BorderGeometry.overlayFrameCG(actualFrameCG: r2Large, borderWidth: 10)
        assertEquals(o2Large.minX - o1Large.maxX, 12)
        // Virtual rects remain un-inset split slots
        assertEquals(w1.lastAppliedLayoutVirtualRect.map(rectAsCGRect), CGRect(x: 0, y: 0, width: 960, height: 1079))
        assertEquals(w2.lastAppliedLayoutVirtualRect.map(rectAsCGRect), CGRect(x: 960, y: 0, width: 960, height: 1079))
    }

    @Test func testTwoVerticalTiledWindowsRespectBorderAndInnerGaps() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.changeOrientation(.v)
        let w1 = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let w2 = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)

        config.gaps = Gaps(inner: .init(vertical: 10, horizontal: 0), outer: .zero)
        config.border.enabled = true
        config.border.width = .constant(5)
        try await workspace.layoutWorkspace()

        let r1 = rectAsCGRect(try await w1.getAxRect(.nonCancellable).orDie())
        let r2 = rectAsCGRect(try await w2.getAxRect(.nonCancellable).orDie())
        let o1 = BorderGeometry.overlayFrameCG(actualFrameCG: r1, borderWidth: 5)
        let o2 = BorderGeometry.overlayFrameCG(actualFrameCG: r2, borderWidth: 5)

        assertEquals(o1.minY, 0)
        assertEquals(o2.minY - o1.maxY, 10)
        assertEquals(o2.maxY, 1079)
        assertEquals(r1.width, 1910)
        assertEquals(r2.width, 1910)
    }

    @Test func testNestedContainersDoNotDoubleInset() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let leftWindow = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let rightColumn = TilingContainer.newVTiles(parent: workspace.rootTilingContainer, adaptiveWeight: 1)
        let topRight = TestWindow.new(id: 2, parent: rightColumn)
        let bottomRight = TestWindow.new(id: 3, parent: rightColumn)

        config.gaps = .zero
        config.border.enabled = true
        config.border.width = .constant(4)
        try await workspace.layoutWorkspace()

        let rLeft = rectAsCGRect(try await leftWindow.getAxRect(.nonCancellable).orDie())
        let rTopRight = rectAsCGRect(try await topRight.getAxRect(.nonCancellable).orDie())
        let rBottomRight = rectAsCGRect(try await bottomRight.getAxRect(.nonCancellable).orDie())

        // All 3 leaves inset exactly once by 4pt
        assertEquals(rLeft, CGRect(x: 4, y: 4, width: 952, height: 1071))
        assertEquals(rTopRight, CGRect(x: 964, y: 4, width: 952, height: 531.5))
        assertEquals(rBottomRight, CGRect(x: 964, y: 543.5, width: 952, height: 531.5))

        let oLeft = BorderGeometry.overlayFrameCG(actualFrameCG: rLeft, borderWidth: 4)
        let oTopRight = BorderGeometry.overlayFrameCG(actualFrameCG: rTopRight, borderWidth: 4)
        let oBottomRight = BorderGeometry.overlayFrameCG(actualFrameCG: rBottomRight, borderWidth: 4)
        assertEquals(oLeft.maxX, oTopRight.minX)
        assertEquals(oTopRight.maxY, oBottomRight.minY)
        assertEquals(oTopRight.maxX, 1920)
        assertEquals(oBottomRight.maxY, 1079)
    }

    @Test func testAccordionContainerInsetsWithinAccordionSlot() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        let w1 = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let w2 = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        w1.markAsMostRecentChild()

        config.accordionPadding = 30
        config.gaps = .zero
        config.border.enabled = true
        config.border.width = .constant(5)
        try await workspace.layoutWorkspace()

        // w1 (index 0, MRU): lPadding = 0, rPadding = 30 -> slot [0, 0, 1890, 1079]
        // w2 (index 1, last): lPadding = 30, rPadding = 0 -> slot [30, 0, 1890, 1079]
        let r1 = rectAsCGRect(try await w1.getAxRect(.nonCancellable).orDie())
        let r2 = rectAsCGRect(try await w2.getAxRect(.nonCancellable).orDie())
        assertEquals(r1, CGRect(x: 5, y: 5, width: 1880, height: 1069))
        assertEquals(r2, CGRect(x: 35, y: 5, width: 1880, height: 1069))

        let o1 = BorderGeometry.overlayFrameCG(actualFrameCG: r1, borderWidth: 5)
        let o2 = BorderGeometry.overlayFrameCG(actualFrameCG: r2, borderWidth: 5)
        assertEquals(o1, CGRect(x: 0, y: 0, width: 1890, height: 1079))
        assertEquals(o2, CGRect(x: 30, y: 0, width: 1890, height: 1079))
    }

    @Test func testFloatingAndFullscreenWindowsAreNotInset() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        assertTrue(workspace.focusWorkspace())
        let tiledFullscreen = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        tiledFullscreen.isFullscreen = true
        tiledFullscreen.noOuterGapsInFullscreen = false
        tiledFullscreen.markAsMostRecentChild()

        let floatingRect = Rect(topLeftX: 200, topLeftY: 150, width: 500, height: 400)
        let floatingWindow = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, rect: floatingRect)

        config.gaps = Gaps(inner: .zero, outer: .init(left: 10, bottom: 10, top: 10, right: 10))
        config.border.enabled = true
        config.border.width = .constant(8)
        try await workspace.layoutWorkspace()

        // Fullscreen uses visibleRectPaddedByOuterGaps with NO border inset
        assertEquals(
            try await tiledFullscreen.getAxRect(.nonCancellable).map(rectAsCGRect),
            CGRect(x: 10, y: 10, width: 1900, height: 1060),
        )
        assertNil(tiledFullscreen.lastAppliedLayoutPhysicalRect)

        // Fullscreen with noOuterGapsInFullscreen uses full visibleRect with NO border inset
        tiledFullscreen.noOuterGapsInFullscreen = true
        try await workspace.layoutWorkspace()
        assertEquals(
            try await tiledFullscreen.getAxRect(.nonCancellable).map(rectAsCGRect),
            CGRect(x: 0, y: 0, width: 1920, height: 1080),
        )

        // Floating window on visible workspace is NOT resized or inset
        assertEquals(
            try await floatingWindow.getAxRect(.nonCancellable).map(rectAsCGRect),
            CGRect(x: 200, y: 150, width: 500, height: 400),
        )
        assertEquals(floatingWindow.setAxFrameCalls.count, 0)
    }

    @Test func testMinimumWindowSizeOverflowOverlayHugsActualFrame() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let constrainedWindow = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        constrainedWindow.minSizeForTest = CGSize(width: 1100, height: 800)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)

        config.gaps = .zero
        config.border.enabled = true
        config.border.width = .constant(4)
        try await workspace.layoutWorkspace()

        // Requested inset frame fits inside 960-wide slot
        let lastCall = constrainedWindow.setAxFrameCalls.last
        assertEquals(lastCall?.topLeft, Point(x: 4, y: 4))
        assertEquals(lastCall?.size, CGSize(width: 952, height: 1071))

        // Actual AX frame reflects macOS minimum size clamp (width = 1100)
        let actualFrame = rectAsCGRect(try await constrainedWindow.getAxRect(.nonCancellable).orDie())
        assertEquals(actualFrame, CGRect(x: 4, y: 4, width: 1100, height: 1071))

        // Overlay derived from actualFrameCG wraps the clamped window without cutting into its content
        let overlay = BorderGeometry.overlayFrameCG(actualFrameCG: actualFrame, borderWidth: 4)
        assertEquals(overlay, CGRect(x: 0, y: 0, width: 1108, height: 1079))
    }

    @Test func testPerMonitorDynamicBorderWidthInLayout() async throws {
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        config.gaps = .zero
        config.border.enabled = true

        // Matches .main monitor (testMonitorInfo)
        config.border.width = .perMonitor([PerMonitorValue(description: .main, value: 8)], default: 2)
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable).map(rectAsCGRect), CGRect(x: 8, y: 8, width: 1904, height: 1063))

        // Matches monitor name regex pattern ("Test Monitor")
        config.border.width = .perMonitor([PerMonitorValue(description: .pattern("test monitor")!, value: 10)], default: 2)
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable).map(rectAsCGRect), CGRect(x: 10, y: 10, width: 1900, height: 1059))

        // Unmatched rule (.secondary) falls back to default (3)
        config.border.width = .perMonitor([PerMonitorValue(description: .secondary, value: 12)], default: 3)
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable).map(rectAsCGRect), CGRect(x: 3, y: 3, width: 1914, height: 1073))
    }

    // MARK: - Coordinate Conversion, Retina Snapping & Concentric Radii

    @Test func testCgToAppKitMultiMonitorArrangements() {
        let primaryHeight: CGFloat = 900

        // Primary display
        assertEquals(
            BorderGeometry.cgToAppKit(CGRect(x: 100, y: 50, width: 400, height: 300), primaryScreenHeight: primaryHeight),
            CGRect(x: 100, y: 550, width: 400, height: 300),
        )
        // Secondary display ABOVE primary (CG y = -1080 ..< 0)
        assertEquals(
            BorderGeometry.cgToAppKit(CGRect(x: 10, y: -1070, width: 500, height: 400), primaryScreenHeight: primaryHeight),
            CGRect(x: 10, y: 1570, width: 500, height: 400),
        )
        // Secondary display BELOW primary (CG y = 900 ..< 1980)
        assertEquals(
            BorderGeometry.cgToAppKit(CGRect(x: 10, y: 920, width: 500, height: 400), primaryScreenHeight: primaryHeight),
            CGRect(x: 10, y: -420, width: 500, height: 400),
        )
        // Secondary display LEFT of primary (negative X)
        assertEquals(
            BorderGeometry.cgToAppKit(CGRect(x: -1900, y: 50, width: 500, height: 400), primaryScreenHeight: primaryHeight),
            CGRect(x: -1900, y: 450, width: 500, height: 400),
        )
        // Secondary display RIGHT of primary (taller monitor extending above CG y = 0)
        assertEquals(
            BorderGeometry.cgToAppKit(CGRect(x: 1450, y: -500, width: 600, height: 400), primaryScreenHeight: primaryHeight),
            CGRect(x: 1450, y: 1000, width: 600, height: 400),
        )
    }

    @Test func testSnapBorderWidthAndAlignToPixelGrid() {
        // Retina 2x
        assertEquals(BorderGeometry.snapBorderWidth(4.0, scale: 2.0), 4.0)
        assertEquals(BorderGeometry.snapBorderWidth(2.3, scale: 2.0), 2.5)
        assertEquals(BorderGeometry.snapBorderWidth(0.1, scale: 2.0), 0.5)
        // Non-Retina 1x
        assertEquals(BorderGeometry.snapBorderWidth(2.3, scale: 1.0), 2.0)
        assertEquals(BorderGeometry.snapBorderWidth(0.1, scale: 1.0), 1.0)
        // Zero / negative / invalid scale fallback
        assertEquals(BorderGeometry.snapBorderWidth(0, scale: 2.0), 0)
        assertEquals(BorderGeometry.snapBorderWidth(-3, scale: 2.0), 0)
        assertEquals(BorderGeometry.snapBorderWidth(2.6, scale: 0), 3.0)
        assertEquals(BorderGeometry.snapBorderWidth(2.6, scale: -2.0), 3.0)

        // Pixel grid alignment on 1x (positive and negative coordinates)
        assertEquals(
            BorderGeometry.alignToPixelGrid(CGRect(x: 10.3, y: 20.7, width: 100.4, height: 50.2), scale: 1.0),
            CGRect(x: 10.0, y: 20.0, width: 101.0, height: 51.0),
        )
        assertEquals(
            BorderGeometry.alignToPixelGrid(CGRect(x: -100.3, y: -50.7, width: 200.6, height: 100.4), scale: 1.0),
            CGRect(x: -101.0, y: -51.0, width: 202.0, height: 101.0),
        )
        // Pixel grid alignment on Retina 2x (0.5pt increments)
        assertEquals(
            BorderGeometry.alignToPixelGrid(CGRect(x: 10.2, y: 20.6, width: 100.1, height: 50.2), scale: 2.0),
            CGRect(x: 10.0, y: 20.5, width: 100.5, height: 50.5),
        )
        assertEquals(
            BorderGeometry.alignToPixelGrid(CGRect(x: -100.5, y: 20.5, width: 300.0, height: 200.5), scale: 2.0),
            CGRect(x: -100.5, y: 20.5, width: 300.0, height: 200.5),
        )
        // Invalid scale falls back to 1x
        assertEquals(
            BorderGeometry.alignToPixelGrid(CGRect(x: 10.2, y: 20.6, width: 100.1, height: 50.2), scale: 0),
            CGRect(x: 10.0, y: 20.0, width: 101.0, height: 51.0),
        )
    }

    @Test func testConcentricRadii() {
        // Rounded normal window
        assertEquals(
            BorderGeometry.concentricRadii(
                innerRadius: 9,
                borderWidth: 4,
                innerSize: CGSize(width: 800, height: 600),
                outerSize: CGSize(width: 808, height: 608),
            ),
            BorderConcentricRadii(inner: 9, outer: 13),
        )
        // Sharp corners (innerRadius == 0 -> outer == 0)
        assertEquals(
            BorderGeometry.concentricRadii(
                innerRadius: 0,
                borderWidth: 4,
                innerSize: CGSize(width: 800, height: 600),
                outerSize: CGSize(width: 808, height: 608),
            ),
            BorderConcentricRadii(inner: 0, outer: 0),
        )
        // Tiny window clamps inner to half min dimension while staying concentric
        assertEquals(
            BorderGeometry.concentricRadii(
                innerRadius: 9,
                borderWidth: 4,
                innerSize: CGSize(width: 10, height: 10),
                outerSize: CGSize(width: 18, height: 18),
            ),
            BorderConcentricRadii(inner: 5, outer: 9),
        )
        // Negative radius clamps to 0
        assertEquals(
            BorderGeometry.concentricRadii(
                innerRadius: -4,
                borderWidth: 4,
                innerSize: CGSize(width: 800, height: 600),
                outerSize: CGSize(width: 808, height: 608),
            ),
            BorderConcentricRadii(inner: 0, outer: 0),
        )
    }

    // MARK: - BorderPlanner & BorderReconciler

    @Test func testBorderPlannerFilteringAndSpecGeneration() {
        let activeColor = BorderColor(red: 1, green: 0, blue: 0, alpha: 1)
        let inactiveColor = BorderColor(red: 0, green: 0, blue: 1, alpha: 0.5)
        let transparent = BorderColor(red: 0, green: 0, blue: 0, alpha: 0)

        let enabledBorder = ResolvedBorder(
            enabled: true,
            width: 4,
            activeColor: activeColor,
            inactiveColor: inactiveColor,
            cornerRadius: 9,
        )
        let activeOnlyBorder = ResolvedBorder(
            enabled: true,
            width: 4,
            activeColor: activeColor,
            inactiveColor: transparent,
            cornerRadius: 9,
        )
        let disabledBorder = ResolvedBorder(
            enabled: false,
            width: 4,
            activeColor: activeColor,
            inactiveColor: inactiveColor,
            cornerRadius: 9,
        )
        let zeroWidthBorder = ResolvedBorder(
            enabled: true,
            width: 0,
            activeColor: activeColor,
            inactiveColor: inactiveColor,
            cornerRadius: 9,
        )

        let mainMenuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let snapshots: [BorderWindowSnapshot] = [
            // 1: Focused normal window -> activeColor
            BorderWindowSnapshot(
                windowId: 1,
                actualFrameCG: CGRect(x: 100, y: 100, width: 400, height: 300),
                isFocused: true,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: 0,
                border: enabledBorder,
                backingScaleFactor: 2.0,
            ),
            // 2: Unfocused floating-level window -> inactiveColor
            BorderWindowSnapshot(
                windowId: 2,
                actualFrameCG: CGRect(x: 600, y: 100, width: 400, height: 300),
                isFocused: false,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: 3,
                border: enabledBorder,
                backingScaleFactor: 1.0,
            ),
            // 3: Unfocused with transparent inactiveColor -> skipped
            BorderWindowSnapshot(
                windowId: 3,
                actualFrameCG: CGRect(x: 100, y: 500, width: 400, height: 300),
                isFocused: false,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: 0,
                border: activeOnlyBorder,
                backingScaleFactor: 2.0,
            ),
            // 4: Fullscreen -> skipped
            BorderWindowSnapshot(
                windowId: 4,
                actualFrameCG: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                isFocused: true,
                isFullscreen: true,
                isOccluded: false,
                windowLevel: 0,
                border: enabledBorder,
                backingScaleFactor: 2.0,
            ),
            // 5: Occluded accordion sibling -> skipped
            BorderWindowSnapshot(
                windowId: 5,
                actualFrameCG: CGRect(x: 100, y: 100, width: 400, height: 300),
                isFocused: false,
                isFullscreen: false,
                isOccluded: true,
                windowLevel: 0,
                border: enabledBorder,
                backingScaleFactor: 2.0,
            ),
            // 6: Window level >= mainMenuWindow -> skipped
            BorderWindowSnapshot(
                windowId: 6,
                actualFrameCG: CGRect(x: 100, y: 100, width: 400, height: 300),
                isFocused: false,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: mainMenuLevel,
                border: enabledBorder,
                backingScaleFactor: 2.0,
            ),
            // 7: Disabled border -> skipped
            BorderWindowSnapshot(
                windowId: 7,
                actualFrameCG: CGRect(x: 100, y: 100, width: 400, height: 300),
                isFocused: true,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: 0,
                border: disabledBorder,
                backingScaleFactor: 2.0,
            ),
            // 8: Zero width -> skipped
            BorderWindowSnapshot(
                windowId: 8,
                actualFrameCG: CGRect(x: 100, y: 100, width: 400, height: 300),
                isFocused: true,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: 0,
                border: zeroWidthBorder,
                backingScaleFactor: 2.0,
            ),
            // 9: Zero-area window -> skipped
            BorderWindowSnapshot(
                windowId: 9,
                actualFrameCG: CGRect(x: 100, y: 100, width: 0, height: 300),
                isFocused: true,
                isFullscreen: false,
                isOccluded: false,
                windowLevel: 0,
                border: enabledBorder,
                backingScaleFactor: 2.0,
            ),
        ]

        let plan = BorderPlanner.plan(snapshots: snapshots, primaryScreenHeight: 1080)
        assertEquals(plan.keys.sorted(), [1, 2])
        assertEquals(plan[1], BorderRenderSpec(
            windowId: 1,
            frameAppKit: CGRect(x: 96, y: 676, width: 408, height: 308),
            borderWidth: 4,
            color: activeColor,
            innerCornerRadius: 9,
            outerCornerRadius: 13,
            windowLevel: 0,
            backingScaleFactor: 2.0,
        ))
        assertEquals(plan[2], BorderRenderSpec(
            windowId: 2,
            frameAppKit: CGRect(x: 596, y: 676, width: 408, height: 308),
            borderWidth: 4,
            color: inactiveColor,
            innerCornerRadius: 9,
            outerCornerRadius: 13,
            windowLevel: 3,
            backingScaleFactor: 1.0,
        ))
    }

    @Test func testBorderReconcilerDiffDeterminism() {
        let active = BorderColor.defaultActive
        let inactive = BorderColor.defaultInactive

        func makeSpec(id: UInt32, color: BorderColor, x: CGFloat = 0) -> BorderRenderSpec {
            BorderRenderSpec(
                windowId: id,
                frameAppKit: CGRect(x: x, y: 0, width: 400, height: 300),
                borderWidth: 4,
                color: color,
                innerCornerRadius: 9,
                outerCornerRadius: 13,
                windowLevel: 0,
                backingScaleFactor: 2.0,
            )
        }

        let spec1Active = makeSpec(id: 1, color: active)
        let spec2Inactive = makeSpec(id: 2, color: inactive)
        let spec3Inactive = makeSpec(id: 3, color: inactive)

        // Initial add: sorted by windowId
        let initial = BorderReconciler.diff(
            previous: [:],
            next: [3: spec3Inactive, 1: spec1Active, 2: spec2Inactive],
        )
        assertEquals(initial, BorderReconcileDiff(remove: [], upsert: [spec1Active, spec2Inactive, spec3Inactive]))

        // Identical state: no-op
        let previous: [UInt32: BorderRenderSpec] = [1: spec1Active, 2: spec2Inactive, 3: spec3Inactive]
        let noOp = BorderReconciler.diff(previous: previous, next: previous)
        assertEquals(noOp, BorderReconcileDiff(remove: [], upsert: []))

        // Focus switch 1 -> 2, remove 3, add 4 (out of order)
        let spec1Inactive = makeSpec(id: 1, color: inactive)
        let spec2Active = makeSpec(id: 2, color: active)
        let spec4Inactive = makeSpec(id: 4, color: inactive, x: 500)
        let diff = BorderReconciler.diff(
            previous: [3: spec3Inactive, 1: spec1Active, 2: spec2Inactive],
            next: [4: spec4Inactive, 2: spec2Active, 1: spec1Inactive],
        )
        assertEquals(diff, BorderReconcileDiff(
            remove: [3],
            upsert: [spec1Inactive, spec2Active, spec4Inactive],
        ))
    }
}

private func rectAsCGRect(_ rect: Rect) -> CGRect {
    CGRect(x: rect.topLeftX, y: rect.topLeftY, width: rect.width, height: rect.height)
}
