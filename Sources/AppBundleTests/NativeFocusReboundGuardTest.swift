@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct NativeFocusReboundGuardTest {
    @Test func testShouldArmNativeFocusReboundGuardTruthTable() {
        for windowsCount in [0, 1, 2] {
            assertFalse(shouldArmNativeFocusReboundGuard(isMultiMonitor: false, windowsCount: windowsCount))
        }
        assertTrue(shouldArmNativeFocusReboundGuard(isMultiMonitor: true, windowsCount: 0))
        assertFalse(shouldArmNativeFocusReboundGuard(isMultiMonitor: true, windowsCount: 1))
        assertTrue(shouldArmNativeFocusReboundGuard(isMultiMonitor: true, windowsCount: 2))
    }

    @Test func testUnarmedGuardAdoptsNormally() {
        var guardState = NativeFocusReboundGuard()
        let windowA = OpaqueWindowId(1)
        let windowC = OpaqueWindowId(3)

        let decision = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowC,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: .now,
        )

        assertEquals(decision, .adoptNormally)
    }

    @Test func testPreSetFrontRefreshOfPreviousAppKeepsGuardArmed() {
        var guardState = NativeFocusReboundGuard()
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)

        let beforeSetFront = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowC,
            nativeFocusedPid: 200,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(10),
        )
        assertEquals(beforeSetFront, .adoptNormally)
        assertTrue(guardState.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(10)))

        let rebound = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(35),
        )
        assertEquals(rebound, .suppressAndReassert(targetWindowId: windowB))
    }

    @Test func testSamePidReboundCooldownAndRetryBound() {
        var guardState = NativeFocusReboundGuard()
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)

        let first = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(40),
        )
        assertEquals(first, .suppressAndReassert(targetWindowId: windowB))

        // Duplicate AX notification inside the 50ms cooldown does not burn the second retry.
        let duplicate = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(60),
        )
        assertEquals(duplicate, .suppressOnly)

        let second = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(90),
        )
        assertEquals(second, .suppressAndReassert(targetWindowId: windowB))

        // Third rebound exceeds maxReassertions (2) and stays suppressed until deadline.
        let third = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(150),
        )
        assertEquals(third, .suppressOnly)
    }

    @Test func testSameAppSwitchRespectsInitialGracePeriodBeforeReasserting() {
        var guardState = NativeFocusReboundGuard()
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)

        let withinGrace = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowA,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(20),
        )
        assertEquals(withinGrace, .suppressOnly)

        let afterGrace = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowA,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(55),
        )
        assertEquals(afterGrace, .suppressAndReassert(targetWindowId: windowB))
    }

    @Test func testTargetWindowObservationKeepsGuardArmedForLateSnapBack() {
        var guardState = NativeFocusReboundGuard()
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)

        let onTarget = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowB,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(25),
        )
        assertEquals(onTarget, .adoptNormally)
        assertTrue(guardState.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(25)))

        let lateRebound = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowB,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(80),
        )
        assertEquals(lateRebound, .suppressAndReassert(targetWindowId: windowB))
    }

    @Test func testExternalAppOrWindowlessAppClearsGuardAndAdoptsNormally() {
        let t0 = ContinuousClock.now
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)
        let windowD = OpaqueWindowId(4)

        var otherAppGuard = NativeFocusReboundGuard()
        otherAppGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        let otherApp = otherAppGuard.observeNativeFocus(
            nativeFocusedWindowId: windowD,
            nativeFocusedPid: 300,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(40),
        )
        assertEquals(otherApp, .adoptNormally)
        assertFalse(otherAppGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(40)))

        var windowlessGuard = NativeFocusReboundGuard()
        windowlessGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        let windowless = windowlessGuard.observeNativeFocus(
            nativeFocusedWindowId: nil,
            nativeFocusedPid: nil,
            lastKnownNativeFocusedWindowId: windowC,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(40),
        )
        assertEquals(windowless, .adoptNormally)
        assertFalse(windowlessGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(40)))
    }

    @Test func testMouseDownDeadlineAndInvalidTargetClearGuard() {
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)

        var mouseGuard = NativeFocusReboundGuard()
        mouseGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            mouseGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: true,
                now: t0 + .milliseconds(40),
            ),
            .adoptNormally,
        )
        assertFalse(mouseGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(40)))

        var expiredGuard = NativeFocusReboundGuard()
        expiredGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            expiredGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(300),
            ),
            .adoptNormally,
        )
        assertFalse(expiredGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(300)))

        var invisibleGuard = NativeFocusReboundGuard()
        invisibleGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            invisibleGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in false },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(40),
            ),
            .adoptNormally,
        )
        assertFalse(invisibleGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(40)))

        var changedFocusGuard = NativeFocusReboundGuard()
        changedFocusGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            changedFocusGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowC,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(40),
            ),
            .adoptNormally,
        )
        assertFalse(changedFocusGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(40)))
    }

    @Test func testConsumeReassertionIfPendingRespectsBoundsAndClearsOnInvalidState() {
        var guardState = NativeFocusReboundGuard()
        let t0 = ContinuousClock.now
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)

        assertFalse(guardState.consumeReassertionIfPending(
            targetWindowId: windowC,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(150),
        ))
        assertTrue(guardState.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(150),
        ))
        // Inside 50ms cooldown after first consumption.
        assertFalse(guardState.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(170),
        ))
        // After cooldown: uses 2nd retry.
        assertTrue(guardState.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(210),
        ))
        // Retry budget exhausted.
        assertFalse(guardState.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(270),
        ))

        // Mouse down or expiration clears pending state.
        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertFalse(guardState.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: true,
            now: t0 + .milliseconds(150),
        ))
        assertFalse(guardState.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(150)))

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertFalse(guardState.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(300),
        ))
        assertFalse(guardState.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(300)))
    }

    @Test func testPostDeadlineRefreshTriggeredOnlyWhenSuppressedAndUnconverged() {
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)

        // Happy path (no rebound suppressed): no post-deadline refresh needed.
        var cleanGuard = NativeFocusReboundGuard()
        cleanGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertFalse(cleanGuard.consumePostDeadlineRefreshIfNeeded(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(320)))

        // Budget exhausted after suppression without target convergence -> triggers refresh after deadline.
        var suppressedGuard = NativeFocusReboundGuard()
        suppressedGuard.arm(targetWindowId: windowB, pid: 100, now: t0, maxReassertions: 1)
        assertEquals(
            suppressedGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(40),
            ),
            .suppressAndReassert(targetWindowId: windowB),
        )
        assertEquals(
            suppressedGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(100),
            ),
            .suppressOnly,
        )
        assertFalse(suppressedGuard.consumePostDeadlineRefreshIfNeeded(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(250)))
        assertTrue(suppressedGuard.consumePostDeadlineRefreshIfNeeded(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(320)))
        assertFalse(suppressedGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(320)))

        // Suppression followed by target convergence -> no post-deadline refresh needed.
        var convergedGuard = NativeFocusReboundGuard()
        convergedGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            convergedGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(40),
            ),
            .suppressAndReassert(targetWindowId: windowB),
        )
        assertEquals(
            convergedGuard.observeNativeFocus(
                nativeFocusedWindowId: windowB,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(90),
            ),
            .adoptNormally,
        )
        assertFalse(convergedGuard.consumePostDeadlineRefreshIfNeeded(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(320)))
    }

    @Test func testNewWindowOutsideKnownSetAdoptsNormallyAndClearIfTargetRespectsTarget() {
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)
        let windowC = OpaqueWindowId(3)
        let newWindow = OpaqueWindowId(4)

        var obsGuard = NativeFocusReboundGuard()
        obsGuard.arm(targetWindowId: windowB, pid: 100, knownWindowIds: [windowA, windowB], now: t0)
        assertEquals(
            obsGuard.observeNativeFocus(
                nativeFocusedWindowId: newWindow,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowC,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(40),
            ),
            .adoptNormally,
        )
        assertFalse(obsGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(40)))

        // Known sibling inside verification consumes retry; unregistered or new window clears guard.
        var verifyGuard = NativeFocusReboundGuard()
        verifyGuard.arm(targetWindowId: windowB, pid: 100, knownWindowIds: [windowA, windowB], now: t0)
        assertTrue(verifyGuard.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            observedSiblingWindowId: windowA,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(150),
        ))
        assertFalse(verifyGuard.consumeReassertionIfPending(
            targetWindowId: windowB,
            pid: 100,
            observedSiblingWindowId: nil,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            now: t0 + .milliseconds(220),
        ))
        assertFalse(verifyGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(220)))

        var targetClearGuard = NativeFocusReboundGuard()
        targetClearGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        targetClearGuard.clearIfTarget(windowA)
        assertTrue(targetClearGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(10)))
        targetClearGuard.clearIfTarget(windowB)
        assertFalse(targetClearGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(10)))
    }

    @Test func testInitialFocusInFlightDelaysSameAppReassertionWithoutBurningRetry() {
        var guardState = NativeFocusReboundGuard()
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)

        guardState.arm(targetWindowId: windowB, pid: 100, now: t0, maxReassertions: 1)

        let whileInFlight = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowA,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            isInitialFocusInFlight: true,
            now: t0 + .milliseconds(120),
        )
        assertEquals(whileInFlight, .suppressOnly)

        let afterFlight = guardState.observeNativeFocus(
            nativeFocusedWindowId: windowA,
            nativeFocusedPid: 100,
            lastKnownNativeFocusedWindowId: windowA,
            globalFocusedWindowId: windowB,
            isTargetWindowAliveAndVisible: { _ in true },
            isMouseButtonDown: false,
            isInitialFocusInFlight: false,
            now: t0 + .milliseconds(130),
        )
        assertEquals(afterFlight, .suppressAndReassert(targetWindowId: windowB))
    }

    @Test func testWindowlessPreviousAppPreSetFrontAndLateReboundAfterTargetAndFocusCacheRouting() {
        let t0 = ContinuousClock.now
        let windowA = OpaqueWindowId(1)
        let windowB = OpaqueWindowId(2)

        // Pre-SETFRONT when previously focused app was windowless (nil == nil) keeps guard armed.
        var windowlessPrevGuard = NativeFocusReboundGuard()
        windowlessPrevGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            windowlessPrevGuard.observeNativeFocus(
                nativeFocusedWindowId: nil,
                nativeFocusedPid: nil,
                lastKnownNativeFocusedWindowId: nil,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(10),
            ),
            .adoptNormally,
        )
        assertTrue(windowlessPrevGuard.isPending(targetWindowId: windowB, pid: 100, now: t0 + .milliseconds(10)))

        // Reasserted once -> target observed -> late rebound uses 2nd retry.
        var lateReboundGuard = NativeFocusReboundGuard()
        lateReboundGuard.arm(targetWindowId: windowB, pid: 100, now: t0)
        assertEquals(
            lateReboundGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: nil,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(35),
            ),
            .suppressAndReassert(targetWindowId: windowB),
        )
        assertEquals(
            lateReboundGuard.observeNativeFocus(
                nativeFocusedWindowId: windowB,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: nil,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(70),
            ),
            .adoptNormally,
        )
        assertEquals(
            lateReboundGuard.observeNativeFocus(
                nativeFocusedWindowId: windowA,
                nativeFocusedPid: 100,
                lastKnownNativeFocusedWindowId: windowB,
                globalFocusedWindowId: windowB,
                isTargetWindowAliveAndVisible: { _ in true },
                isMouseButtonDown: false,
                now: t0 + .milliseconds(120),
            ),
            .suppressAndReassert(targetWindowId: windowB),
        )

        // Verify focusCache routing helper skips adoption on suppressAndReassert / suppressOnly.
        var adopted = 0
        var reasserted: [OpaqueWindowId] = []
        applyFocusCacheObservation(
            decision: .suppressAndReassert(targetWindowId: windowB),
            adopt: { adopted += 1 },
            reassert: { reasserted.append($0) },
        )
        applyFocusCacheObservation(
            decision: .suppressOnly,
            adopt: { adopted += 1 },
            reassert: { reasserted.append($0) },
        )
        applyFocusCacheObservation(
            decision: .adoptNormally,
            adopt: { adopted += 1 },
            reassert: { reasserted.append($0) },
        )
        assertEquals(adopted, 1)
        assertEquals(reasserted, [windowB])
    }
}
