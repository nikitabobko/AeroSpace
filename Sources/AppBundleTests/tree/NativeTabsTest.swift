@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct NativeTabsTest {
    private let barA = 1
    private let barB = 2

    @Test func testNewTabAndTabSwitchesKeepTheNode() {
        var tracker = NativeTabTracker()
        tracker.expectStep(listed: [1], lifeStatuses: [1: .alive])

        tracker.expectStep(alive: [1, 2], listed: [2], discovered: [2: (barA, 2)], lifeStatuses: [2: .alive], takeovers: [(1, 2)], wsCalls: 1)

        tracker.expectStep(alive: [1, 2], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 2)], lifeStatuses: [1: .alive], takeovers: [(2, 1)])
        tracker.expectStep(alive: [1, 2], listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 2)], lifeStatuses: [2: .alive], takeovers: [(1, 2)])
    }

    @Test func testTwoTabGroupsSwitchInOneRefresh() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 3], discovered: [1: (barA, 2), 3: (barB, 2)])

        tracker.expectStep(
            alive: [1, 2, 3, 4],
            listed: [2, 4],
            statuses: [barA: .hosted(host: 2, tabCount: 2), barB: .hosted(host: 4, tabCount: 2)],
            lifeStatuses: [2: .alive, 4: .alive],
            takeovers: [(1, 2), (3, 4)],
        )
    }

    @Test func testTwoNewTabsBeforeRefresh() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1])

        tracker.expectStep(alive: [1, 3], listed: [3], discovered: [3: (barA, 3)], lifeStatuses: [3: .alive], takeovers: [(1, 3)], wsCalls: 1)
        tracker.expectStep(alive: [2, 3], listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 3)], lifeStatuses: [2: .alive], takeovers: [(3, 2)])
        tracker.expectStep(alive: [1, 2], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive], takeovers: [(2, 1)])
    }

    @Test func testMergeAllWindows() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 2, 3])

        tracker.expectStep(alive: [1, 2, 3], listed: [1], discovered: [1: (barA, 3)], lifeStatuses: [1: .alive], wsCalls: 1)
        tracker.expectStep(alive: [1, 3], listed: [3], statuses: [barA: .hosted(host: 3, tabCount: 3)], lifeStatuses: [3: .alive], takeovers: [(1, 3)])
    }

    @Test func testMergeWindowIntoTabGroupAndLateMerge() {
        var immediate = NativeTabTracker()
        immediate.step(listed: [1, 3], discovered: [1: (barA, 2)])
        immediate.expectStep(alive: [1, 3], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive], wsCalls: 1)

        var late = NativeTabTracker()
        late.step(listed: [1, 3], discovered: [1: (barA, 2)])
        late.expectStep(listed: [1, 3], statuses: [barA: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive, 3: .alive])
        late.expectStep(alive: [1, 3], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive], wsCalls: 1)
    }

    @Test func testMergeTwoTabGroups() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 3], discovered: [1: (barA, 2), 3: (barB, 2)])

        tracker.expectStep(
            alive: [1, 3],
            listed: [1],
            statuses: [barA: .hosted(host: 1, tabCount: 4), barB: .dissolved(isHostClosed: false)],
            lifeStatuses: [1: .alive],
            wsCalls: 1,
        )

        tracker.expectStep(listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 3)], lifeStatuses: [2: .alive], takeovers: [(1, 2)])
        tracker.expectStep(listed: [4], statuses: [barA: .hosted(host: 4, tabCount: 2)], lifeStatuses: [4: .alive], takeovers: [(2, 4)])
        tracker.expectStep(listed: [3], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [3: .alive], takeovers: [(4, 3)])
    }

    @Test func testWindowsJoinTwoTabGroupsInOneRefresh() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 3, 4, 6], discovered: [1: (barA, 2), 4: (barB, 2)])

        tracker.expectStep(
            alive: [1, 3, 4, 6],
            listed: [3, 4],
            statuses: [barA: .hosted(host: 3, tabCount: 3), barB: .hosted(host: 4, tabCount: 3)],
            lifeStatuses: [3: .alive, 4: .alive],
            takeovers: [(1, 3)],
            wsCalls: 1,
        )
    }

    @Test func testCloseFrontmostAndBackgroundTabs() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1], discovered: [1: (barA, 3)])

        tracker.expectStep(listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 2)], lifeStatuses: [2: .alive], takeovers: [(1, 2)])
        tracker.expectStep(listed: [3], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [3: .alive], takeovers: [(2, 3)])

        var bg = NativeTabTracker()
        bg.step(listed: [1], discovered: [1: (barA, 3)])
        bg.expectStep(listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 2)], lifeStatuses: [1: .alive])
        bg.expectStep(listed: [1], statuses: [barA: .dissolved(isHostClosed: false)], lifeStatuses: [1: .alive])
    }

    @Test func testTearOutFromThreeAndTwoTabGroups() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1], discovered: [1: (barA, 3)])
        tracker.expectStep(listed: [1, 2], statuses: [barA: .hosted(host: 2, tabCount: 2)], lifeStatuses: [1: .alive, 2: .alive], takeovers: [(1, 2)])
        tracker.expectStep(listed: [1, 2, 3], statuses: [barA: .dissolved(isHostClosed: false)], lifeStatuses: [1: .alive, 2: .alive, 3: .alive])

        var twoTab = NativeTabTracker()
        twoTab.step(listed: [1], discovered: [1: (barA, 2)])
        twoTab.expectStep(listed: [1, 2], statuses: [barA: .dissolved(isHostClosed: false)], lifeStatuses: [1: .alive, 2: .alive])
    }

    @Test func testTwoTabGroupDissolutionAndAmbiguousNewWindow() {
        var single = NativeTabTracker()
        single.step(listed: [1, 5], discovered: [1: (barA, 2)])
        single.expectStep(listed: [3, 5], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [3: .alive, 5: .alive], takeovers: [(1, 3)])

        var ambiguous = NativeTabTracker()
        ambiguous.step(listed: [5, 117], discovered: [117: (barA, 2)])
        ambiguous.expectStep(listed: [5, 114, 120], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [5: .alive, 114: .alive, 120: .alive])

        var mergedIntoNew = NativeTabTracker()
        mergedIntoNew.step(listed: [1], discovered: [1: (barA, 2)])
        mergedIntoNew.expectStep(
            alive: [1, 2, 3],
            listed: [2, 3],
            statuses: [barA: .dissolved(isHostClosed: false)],
            discovered: [3: (barB, 2)],
            lifeStatuses: [2: .alive, 3: .alive],
            takeovers: [(1, 2)],
            wsCalls: 1,
        )
    }

    @Test func testTwoTabGroupCloseRacesBetweenReads() {
        var r1 = NativeTabTracker()
        r1.step(listed: [5, 91], discovered: [91: (barA, 2)])
        r1.expectStep(alive: [5, 88, 91], listed: [5, 88], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [5: .alive, 88: .alive], takeovers: [(91, 88)])

        var r2 = NativeTabTracker()
        r2.step(listed: [5, 91], discovered: [91: (barA, 2)])
        r2.expectStep(listed: [5, 91], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [5: .alive, 91: .alive])
        r2.expectStep(listed: [5, 88], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [5: .alive, 88: .alive], takeovers: [(91, 88)])

        var r3 = NativeTabTracker()
        r3.step(listed: [5, 91], discovered: [91: (barA, 2), 5: (barB, 2)])
        r3.expectStep(
            alive: [5, 91],
            listed: [5],
            statuses: [barA: .dissolved(isHostClosed: true), barB: .hosted(host: 5, tabCount: 2)],
            lifeStatuses: [5: .alive, 91: .invisible],
        )
        r3.expectStep(
            listed: [5, 88],
            statuses: [barA: .dissolved(isHostClosed: true), barB: .hosted(host: 5, tabCount: 2)],
            lifeStatuses: [5: .alive, 88: .alive],
            takeovers: [(91, 88)],
        )
    }

    @Test func testDragTabBetweenTabGroups() {
        var multi = NativeTabTracker()
        multi.step(listed: [1, 4], discovered: [1: (barA, 3), 4: (barB, 2)])
        multi.expectStep(alive: [1, 4], listed: [4], statuses: [barA: .hosted(host: 1, tabCount: 3), barB: .hosted(host: 4, tabCount: 2)], lifeStatuses: [1: .invisible, 4: .alive])
        multi.expectStep(alive: [1, 2, 4], listed: [2, 4], statuses: [barA: .hosted(host: 2, tabCount: 2), barB: .hosted(host: 4, tabCount: 2)], lifeStatuses: [2: .alive, 4: .alive], takeovers: [(1, 2)])
        multi.expectStep(alive: [1, 2, 4], listed: [1, 2], statuses: [barA: .hosted(host: 2, tabCount: 2), barB: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive, 2: .alive], takeovers: [(4, 1)])

        var single = NativeTabTracker()
        single.step(listed: [1, 4], discovered: [1: (barA, 3), 4: (barB, 2)])
        single.expectStep(
            alive: [1, 2, 4],
            listed: [1, 2],
            statuses: [barA: .hosted(host: 2, tabCount: 2), barB: .hosted(host: 1, tabCount: 3)],
            lifeStatuses: [1: .alive, 2: .alive],
            takeovers: [(1, 2), (4, 1)],
        )
        single.expectStep(
            alive: [1, 2, 4],
            listed: [2, 4],
            statuses: [barA: .hosted(host: 2, tabCount: 3), barB: .hosted(host: 4, tabCount: 2)],
            lifeStatuses: [2: .alive, 4: .alive],
            takeovers: [(1, 4)],
        )
    }

    @Test func testDragFrontmostTabOfTwoTabGroupIntoAnotherGroup() {
        var intoBg = NativeTabTracker()
        intoBg.step(listed: [1, 3], discovered: [1: (barA, 2), 3: (barB, 2)])
        intoBg.expectStep(
            alive: [1, 2, 3],
            listed: [2, 3],
            statuses: [barA: .dissolved(isHostClosed: false), barB: .hosted(host: 3, tabCount: 3)],
            lifeStatuses: [2: .alive, 3: .alive],
            takeovers: [(1, 2)],
            wsCalls: 1,
        )

        var intoFront = NativeTabTracker()
        intoFront.step(listed: [1, 3], discovered: [1: (barA, 2), 3: (barB, 2)])
        intoFront.expectStep(
            alive: [1, 2, 3],
            listed: [1, 2],
            statuses: [barA: .dissolved(isHostClosed: false), barB: .hosted(host: 1, tabCount: 3)],
            lifeStatuses: [1: .alive, 2: .alive],
            takeovers: [(3, 1), (1, 2)],
        )
    }

    // https://github.com/nikitabobko/AeroSpace/discussions/2414
    @Test func testSeparateWindowsOverlayAndNonNativeFullscreenDontMerge() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 2])

        tracker.expectStep(listed: [1, 3], lifeStatuses: [1: .alive, 3: .alive])

        tracker.expectStep(alive: [1, 3, 4], listed: [3, 4], lifeStatuses: [1: .invisible, 3: .alive, 4: .alive])
        tracker.expectStep(listed: [1, 3], lifeStatuses: [1: .alive, 3: .alive])

        tracker.expectStep(alive: [1, 3, 5, 6], listed: [1, 5, 6], discovered: [5: (barA, 2)], lifeStatuses: [1: .alive, 5: .alive, 6: .alive], takeovers: [(3, 5)], wsCalls: 1)
    }

    @Test func testSpacesAndNativeFullscreenPreservation() {
        var space = NativeTabTracker()
        space.step(listed: [1])
        space.expectStep(alive: [1, 2], listed: [2], discovered: [2: (barA, 2)], orderedIn: [1, 2], lifeStatuses: [1: .invisible, 2: .alive], wsCalls: 1)

        var fs = NativeTabTracker()
        fs.step(listed: [1, 2], discovered: [2: (barA, 2)])
        fs.expectStep(alive: [1, 2, 4], listed: [4], statuses: [barA: .dissolved(isHostClosed: false)], lifeStatuses: [1: .invisible, 2: .invisible, 4: .alive])
        fs.expectStep(alive: [1, 2], listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 2)], lifeStatuses: [1: .invisible, 2: .alive])
        fs.expectStep(alive: [1, 2, 3], listed: [3], statuses: [barA: .hosted(host: 3, tabCount: 2)], lifeStatuses: [1: .invisible, 3: .alive], takeovers: [(2, 3)])
        fs.expectStep(alive: [1, 3], listed: [1], statuses: [barA: .hosted(host: 3, tabCount: 2)], lifeStatuses: [1: .alive, 3: .invisible])

        for status in [TabBarStatus.hosted(host: 2, tabCount: 2), .dissolved(isHostClosed: true)] {
            var otherSpace = NativeTabTracker()
            otherSpace.step(listed: [1, 5], discovered: [1: (barA, 2)])
            otherSpace.expectStep(alive: [1, 5], listed: [], statuses: [barA: .hosted(host: 1, tabCount: 2)], lifeStatuses: [1: .invisible, 5: .invisible])
            otherSpace.expectStep(alive: [2, 5], listed: [2], statuses: [barA: status], lifeStatuses: [2: .alive, 5: .invisible], takeovers: [(1, 2)])
        }
    }

    @Test func testWindowServerUnavailableRecoversOnSwitch() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1])

        tracker.expectStep(alive: [1, 2], listed: [2], discovered: [2: (barA, 2)], orderedIn: nil, lifeStatuses: [1: .invisible, 2: .alive], wsCalls: 1)
        tracker.expectStep(alive: [1, 2], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 2)], lifeStatuses: [1: .alive], takeovers: [(2, 1)])
    }

    @Test func testFinderDetachedTabBar() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1], discovered: [1: (barA, 3)])

        tracker.expectStep(listed: [1], lifeStatuses: [1: .alive])
        tracker.expectStep(alive: [1, 2], listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 3)], lifeStatuses: [2: .alive], takeovers: [(1, 2)])
    }

    @Test func testMinimizedTabGroupFirstSeenAndRestored() {
        var firstSeen = NativeTabTracker()
        firstSeen.step(listed: [1, 2, 3])
        firstSeen.expectStep(alive: [1, 2, 3], listed: [1], discovered: [1: (barA, 3)], lifeStatuses: [1: .alive], wsCalls: 1)
        firstSeen.expectStep(alive: [1, 2], listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 3)], lifeStatuses: [2: .alive], takeovers: [(1, 2)])

        var restored = NativeTabTracker()
        restored.step(listed: [1], discovered: [1: (barA, 3)])
        restored.expectStep(listed: [1, 2, 3], statuses: [barA: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive, 2: .alive, 3: .alive])
        restored.expectStep(alive: [1, 2, 3], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 3)], lifeStatuses: [1: .alive], wsCalls: 1)
    }

    @Test func testXcodeEarlyUnlistAndFocusedUnlistedTab() {
        var early = NativeTabTracker()
        early.step(listed: [1, 5])
        early.expectStep(alive: [1, 5], listed: [5], lifeStatuses: [1: .invisible, 5: .alive])
        early.expectStep(alive: [1, 2, 5], listed: [2, 5], discovered: [2: (barA, 2)], orderedIn: [2, 5], lifeStatuses: [2: .alive, 5: .alive], takeovers: [(1, 2)], wsCalls: 1)

        var focusRace = NativeTabTracker()
        focusRace.step(listed: [1, 2])
        focusRace.step(alive: [1, 2], listed: [1], discovered: [1: (barA, 2)])
        focusRace.expectStep(alive: [1, 2], listed: [1], statuses: [barA: .hosted(host: 1, tabCount: 2)], lifeStatuses: [1: .alive])
        focusRace.expectStep(alive: [1, 2], listed: [2], statuses: [barA: .hosted(host: 2, tabCount: 2)], lifeStatuses: [2: .alive], takeovers: [(1, 2)])
    }

    @Test func testBlankAxRecoveryAfterLockScreen() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 2, 4], discovered: [2: (barA, 2)])

        tracker.expectStep(listed: [], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [:])
        tracker.expectStep(listed: [1, 2, 4], discovered: [2: (barA, 2)], lifeStatuses: [1: .alive, 2: .alive, 4: .alive])
        tracker.expectStep(alive: [1, 2, 3, 4], listed: [1, 3, 4], statuses: [barA: .hosted(host: 3, tabCount: 2)], lifeStatuses: [1: .alive, 3: .alive, 4: .alive], takeovers: [(2, 3)])
    }

    @Test func testApplyTabTakeoversUpdatesMappingAndFocus() {
        let a = OpaqueWindowId(1)
        let b = OpaqueWindowId(2)
        let c = OpaqueWindowId(3)

        var m1 = makeMapping([(a, 1), (b, 2)])
        assertEquals(applyTabTakeovers([(from: 2, to: 1)], to: &m1, focusedWindowId: a), b)
        assertEquals(m1.forward, [b: 1])

        var m2 = makeMapping([(a, 1), (b, 2)])
        assertEquals(applyTabTakeovers([(from: 2, to: 1)], to: &m2, focusedWindowId: b), nil)
        assertEquals(applyTabTakeovers([(from: 1, to: 1)], to: &m2, focusedWindowId: c), nil)
        assertEquals(applyTabTakeovers([(from: 1, to: 2)], to: &m2, focusedWindowId: nil), nil)

        for order in [[(from: UInt32(1), to: UInt32(2)), (3, 1)], [(3, 1), (1, 2)]] {
            var m3 = makeMapping([(a, 1), (b, 3), (c, 2)])
            assertEquals(applyTabTakeovers(order, to: &m3, focusedWindowId: a), b)
            assertEquals(m3.forward, [a: 2, b: 1])
        }
    }

    @Test func testWindowsToSearchForTabBars() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 2, 3], discovered: [1: (barA, 2)])

        let steady = tracker.windowsToSearchForTabBars(aliveWindowIds: [1, 2, 3], listedWindowIds: [1, 2, 3], tabBarStatuses: [barA: .hosted(host: 1, tabCount: 2)])
        assertEquals(steady.windowIds, [])
        assertEquals(steady.activeTabBarIds, [barA])

        let departed = tracker.windowsToSearchForTabBars(aliveWindowIds: [1, 2, 3], listedWindowIds: [1, 2], tabBarStatuses: [barA: .hosted(host: 1, tabCount: 2)])
        assertEquals(departed.windowIds, [2])

        let dissolvedAlive = tracker.windowsToSearchForTabBars(aliveWindowIds: [1, 2, 4], listedWindowIds: [1, 2, 4], tabBarStatuses: [barA: .dissolved(isHostClosed: false)])
        assertEquals(dissolvedAlive.windowIds, [1, 2, 4])
        assertEquals(dissolvedAlive.activeTabBarIds, [])

        let dissolvedClosed = tracker.windowsToSearchForTabBars(aliveWindowIds: [1, 2, 3], listedWindowIds: [1, 2, 3], tabBarStatuses: [barA: .dissolved(isHostClosed: true)])
        assertEquals(dissolvedClosed.windowIds, [])
        assertEquals(dissolvedClosed.activeTabBarIds, [barA])
    }

    @Test func testForgetWindowDropsDissolvedGroup() {
        var tracker = NativeTabTracker()
        tracker.step(listed: [1, 5], discovered: [1: (barA, 2)])
        tracker.forgetWindow(1)
        tracker.expectStep(listed: [3, 5], statuses: [barA: .dissolved(isHostClosed: true)], lifeStatuses: [3: .alive, 5: .alive])
    }
}

extension NativeTabTracker {
    fileprivate mutating func step(
        alive: Set<UInt32>? = nil,
        listed: Set<UInt32>,
        discovered: [UInt32: (tabBarId: Int, tabCount: Int)] = [:],
    ) {
        let snapshot = NativeTabSnapshot(aliveWindowIds: alive ?? listed, listedWindowIds: listed, discoveredTabBars: discovered)
        _ = update(snapshot, orderedInWindowIds: { [] })
    }

    fileprivate mutating func expectStep(
        alive: Set<UInt32>? = nil,
        listed: Set<UInt32>,
        statuses: [Int: TabBarStatus] = [:],
        discovered: [UInt32: (tabBarId: Int, tabCount: Int)] = [:],
        orderedIn: Set<UInt32>? = [],
        lifeStatuses expectedStatuses: [UInt32: WindowLifeStatus],
        takeovers expectedTakeovers: [(UInt32, UInt32)] = [],
        wsCalls expectedWsCalls: Int = 0,
        sourceLocation: SourceLocation = #_sourceLocation,
    ) {
        var calls = 0
        let snapshot = NativeTabSnapshot(
            aliveWindowIds: alive ?? listed,
            listedWindowIds: listed,
            tabBarStatuses: statuses,
            discoveredTabBars: discovered,
        )
        let (lifeStatuses, takeovers) = update(snapshot, orderedInWindowIds: { calls += 1; return orderedIn })
        assertEquals(lifeStatuses, expectedStatuses, sourceLocation: sourceLocation)
        assertEquals(takeovers.map { "\($0.from)->\($0.to)" }.sorted(), expectedTakeovers.map { "\($0.0)->\($0.1)" }.sorted(), sourceLocation: sourceLocation)
        assertEquals(calls, expectedWsCalls, sourceLocation: sourceLocation)
    }
}

private func makeMapping(_ pairs: [(OpaqueWindowId, UInt32)]) -> BiDictionary<OpaqueWindowId, UInt32> {
    var result = BiDictionary<OpaqueWindowId, UInt32>()
    for (node, id) in pairs {
        result.put(node, id)
    }
    return result
}
