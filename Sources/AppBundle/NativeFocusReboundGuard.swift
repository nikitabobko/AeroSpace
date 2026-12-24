import AppKit
import Common
import Foundation

enum NativeFocusObservationDecision: Equatable, Sendable {
    case adoptNormally
    case suppressAndReassert(targetWindowId: OpaqueWindowId)
    case suppressOnly
}

// Guards against cross-monitor same-app activation rebounds (#1 / #101) using only public APIs.
//
// When AeroSpace activates a multi-window app on a multi-monitor setup via nsApp.activate(),
// LaunchServices/AppKit can asynchronously restore that app's previous key window (often an
// off-screen window on another monitor) ~35-100ms later. While this guard is armed for that
// target window and PID, observing a sibling window of the same PID suppresses workspace
// hijacking in updateFocusCache and re-asserts the target window without re-activating the app.
struct NativeFocusReboundGuard: Sendable {
    @MainActor static var shared = NativeFocusReboundGuard()

    static let defaultReboundWindow: Duration = .milliseconds(300)
    static let defaultInitialGracePeriod: Duration = .milliseconds(50)
    static let defaultReassertCooldown: Duration = .milliseconds(50)
    static let defaultVerificationDelay: Duration = .milliseconds(150)
    static let defaultPostDeadlineRefreshDelay: Duration = .milliseconds(20)
    static let defaultMaxReassertions = 2

    @MainActor
    static func isTargetWindowAliveAndVisible(_ windowId: OpaqueWindowId) -> Bool {
        Window.get(byId: windowId)?.visualWorkspace?.isVisible == true
    }

    static var isAnyMouseButtonDown: Bool {
        !isUnitTest && NSEvent.pressedMouseButtons != 0
    }

    private struct Pending: Sendable {
        let targetWindowId: OpaqueWindowId
        let pid: pid_t
        let startedAt: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
        let initialGracePeriod: Duration
        let reassertCooldown: Duration
        let knownWindowIds: Set<OpaqueWindowId>?
        var lastReassertedAt: ContinuousClock.Instant?
        var remainingReassertions: Int
        var hadSuppressedRebound: Bool
    }

    private var pending: Pending? = nil

    mutating func arm(
        targetWindowId: OpaqueWindowId,
        pid: pid_t,
        knownWindowIds: Set<OpaqueWindowId>? = nil,
        now: ContinuousClock.Instant = .now,
        reboundWindow: Duration = defaultReboundWindow,
        initialGracePeriod: Duration = defaultInitialGracePeriod,
        reassertCooldown: Duration = defaultReassertCooldown,
        maxReassertions: Int = defaultMaxReassertions,
    ) {
        pending = Pending(
            targetWindowId: targetWindowId,
            pid: pid,
            startedAt: now,
            deadline: now + reboundWindow,
            initialGracePeriod: initialGracePeriod,
            reassertCooldown: reassertCooldown,
            knownWindowIds: knownWindowIds,
            lastReassertedAt: nil,
            remainingReassertions: maxReassertions,
            hadSuppressedRebound: false,
        )
    }

    mutating func clear() {
        pending = nil
    }

    mutating func clearIfTarget(_ windowId: OpaqueWindowId) {
        if pending?.targetWindowId == windowId {
            pending = nil
        }
    }

    func isPending(
        targetWindowId: OpaqueWindowId,
        pid: pid_t,
        now: ContinuousClock.Instant = .now,
    ) -> Bool {
        guard let pending else { return false }
        return pending.targetWindowId == targetWindowId &&
            pending.pid == pid &&
            now < pending.deadline
    }

    func deadline(
        forTargetWindowId targetWindowId: OpaqueWindowId,
        pid: pid_t,
    ) -> ContinuousClock.Instant? {
        guard let pending, pending.targetWindowId == targetWindowId, pending.pid == pid else {
            return nil
        }
        return pending.deadline
    }

    mutating func observeNativeFocus(
        nativeFocusedWindowId: OpaqueWindowId?,
        nativeFocusedPid: pid_t?,
        lastKnownNativeFocusedWindowId: OpaqueWindowId?,
        globalFocusedWindowId: OpaqueWindowId?,
        isTargetWindowAliveAndVisible: (OpaqueWindowId) -> Bool,
        isMouseButtonDown: Bool,
        isInitialFocusInFlight: Bool = false,
        now: ContinuousClock.Instant = .now,
    ) -> NativeFocusObservationDecision {
        guard var current = pending else { return .adoptNormally }
        if isMouseButtonDown ||
            now >= current.deadline ||
            globalFocusedWindowId != current.targetWindowId ||
            !isTargetWindowAliveAndVisible(current.targetWindowId)
        {
            pending = nil
            return .adoptNormally
        }
        if nativeFocusedWindowId == current.targetWindowId {
            // Stay armed until `deadline` so a late snap-back after briefly reporting the target
            // window is still caught, and clear `hadSuppressedRebound` since focus converged.
            current.hadSuppressedRebound = false
            pending = current
            return .adoptNormally
        }
        if nativeFocusedPid == current.pid {
            // Adopt brand-new windows opened by the user (e.g. Cmd-N / Cmd-T) instead of pulling
            // focus back from them.
            if let knownWindowIds = current.knownWindowIds,
               let nativeFocusedWindowId,
               !knownWindowIds.contains(nativeFocusedWindowId)
            {
                pending = nil
                return .adoptNormally
            }
            let isGracePassed = if nativeFocusedWindowId == lastKnownNativeFocusedWindowId {
                !isInitialFocusInFlight && now >= current.startedAt + current.initialGracePeriod
            } else {
                true
            }
            let isCooldownPassed = current.lastReassertedAt.map { now >= $0 + current.reassertCooldown } ?? true
            current.hadSuppressedRebound = true
            if isGracePassed && current.remainingReassertions > 0 && isCooldownPassed {
                current.remainingReassertions -= 1
                current.lastReassertedAt = now
                pending = current
                return .suppressAndReassert(targetWindowId: current.targetWindowId)
            }
            pending = current
            return .suppressOnly
        }
        if nativeFocusedWindowId == lastKnownNativeFocusedWindowId {
            // macOS has not finished SETFRONT away from the previous app yet; keep waiting.
            return .adoptNormally
        }
        // Focus moved externally to a different app (or a windowless app such as Finder).
        pending = nil
        return .adoptNormally
    }

    mutating func consumeReassertionIfPending(
        targetWindowId: OpaqueWindowId,
        pid: pid_t,
        observedSiblingWindowId: OpaqueWindowId? = nil,
        globalFocusedWindowId: OpaqueWindowId?,
        isTargetWindowAliveAndVisible: (OpaqueWindowId) -> Bool,
        isMouseButtonDown: Bool,
        now: ContinuousClock.Instant = .now,
    ) -> Bool {
        guard var current = pending,
              current.targetWindowId == targetWindowId,
              current.pid == pid
        else { return false }
        if isMouseButtonDown ||
            now >= current.deadline ||
            globalFocusedWindowId != targetWindowId ||
            !isTargetWindowAliveAndVisible(targetWindowId)
        {
            pending = nil
            return false
        }
        if let knownWindowIds = current.knownWindowIds {
            guard let observedSiblingWindowId, knownWindowIds.contains(observedSiblingWindowId) else {
                // Unregistered or newly created window (e.g. Cmd-N / Cmd-T); stop fighting it.
                pending = nil
                return false
            }
        }
        current.hadSuppressedRebound = true
        let isCooldownPassed = current.lastReassertedAt.map { now >= $0 + current.reassertCooldown } ?? true
        guard current.remainingReassertions > 0 && isCooldownPassed else {
            pending = current
            return false
        }
        current.remainingReassertions -= 1
        current.lastReassertedAt = now
        pending = current
        return true
    }

    mutating func consumePostDeadlineRefreshIfNeeded(
        targetWindowId: OpaqueWindowId,
        pid: pid_t,
        now: ContinuousClock.Instant = .now,
    ) -> Bool {
        guard let current = pending,
              current.targetWindowId == targetWindowId,
              current.pid == pid,
              now >= current.deadline
        else { return false }
        pending = nil
        return current.hadSuppressedRebound
    }
}
