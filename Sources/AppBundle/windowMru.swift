import AppKit
import Common

// Flat "most recently used" window history and cycling for 'focus mru-next|mru-prev'.
//
// Why not TreeNode._mruChildren: it's hierarchical (every container ranks only its own children), so flattening it
// doesn't give the order in which individual windows were used. E.g. windows A, B in container X and C in container Y,
// focused in order A, C, B: the real order is B, C, A, but the flattened tree MRU gives B, A, C.
//
// The history is global. The per-workspace order is obtained by filtering it: filtering preserves the relative order,
// and windows moved between workspaces need no extra bookkeeping.

@MainActor private var windowMru = MruStack<OpaqueWindowId>()

/// A cycle is a series of 'focus mru-next|mru-prev' invocations while the hotkey's "hold keys" stay pressed
/// (think of holding alt and pressing tab several times). Steps inside a cycle don't reorder the history; only the window
/// the cycle stops at is committed as the most recent one. Like ctrl-tab in browsers.
private struct MruCycle {
    let workspaceName: String
    /// Snapshot of the MRU order taken at the cycle start. order[0] is the window that was focused at the start
    let order: [OpaqueWindowId]
    var index: Int
    /// Hotkey modifiers except shift. Shift is conventionally used to reverse the direction (alt-shift-tab),
    /// so releasing it must not end the cycle
    let holdKeys: NSEvent.ModifierFlags

    var current: OpaqueWindowId { order[index] }
}

@MainActor private var activeMruCycle: MruCycle? = nil
/// NSEvent monitors that observe the release of the hold keys. They exist only while a cycle is active
@MainActor private var mruReleaseMonitors: [Any] = []
/// Fallback for a release event that never arrives (see startMruReleaseObserversIfNeeded)
@MainActor private var mruReleasePollTask: Task<Void, Never>? = nil

private let holdKeyCandidates: NSEvent.ModifierFlags = [.command, .control, .option]

/// Current state of the hardware modifier keys. Replaced in tests
@MainActor var currentModifierFlags: () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }

/// Must be called on every focus change (see checkOnFocusChangedCallbacks_nonCancellable)
@MainActor func onFocusChangedUpdateWindowMru(_ newWindowId: OpaqueWindowId?) {
    if let cycle = activeMruCycle {
        // The cycle's own step. It's committed only when the cycle ends
        if newWindowId == cycle.current { return }
        // Something else changed the focus (mouse click, app activation, another command)
        endMruCycle()
    }
    if let newWindowId { windowMru.pushOrRaise(newWindowId) }
}

/// Ends the active cycle (if any). The window the cycle stopped at becomes the most recent one
@MainActor func endMruCycle() {
    for monitor in mruReleaseMonitors { NSEvent.removeMonitor(monitor) }
    mruReleaseMonitors = []
    mruReleasePollTask?.cancel()
    mruReleasePollTask = nil
    guard let cycle = activeMruCycle else { return }
    activeMruCycle = nil
    // The window could be closed during the cycle. Don't bring its id back into the history
    if Window.get(byId: cycle.current) != nil {
        windowMru.pushOrRaise(cycle.current)
    }
}

/// Must be called when a window is closed, so the history doesn't grow with ids of closed windows
/// (macOS doesn't reuse window ids). Matters even if 'focus mru-next|mru-prev' is never used,
/// because every focus change is recorded
@MainActor func forgetWindowInMru(_ windowId: OpaqueWindowId) {
    windowMru.remove(windowId)
}

@MainActor var isMruCycleActive: Bool { activeMruCycle != nil }

/// Windows of the workspace that 'focus mru-next|mru-prev' cycles through, most recently used first.
/// Windows that have never been focused (e.g. right after AeroSpace startup) go last, in DFS order
@MainActor func mruOrderedWindows(_ workspace: Workspace) -> [Window] {
    let candidates = workspace.allLeafWindowsRecursive.filter { isMruCandidate($0, workspace) }
    let candidatesById = Dictionary(candidates.map { ($0.windowId, $0) }, uniquingKeysWith: { first, _ in first })
    var result: [Window] = []
    var deadIds: [OpaqueWindowId] = []
    for id in windowMru {
        if let window = candidatesById[id] {
            result.append(window)
        } else if Window.get(byId: id) == nil {
            deadIds.append(id)
        }
    }
    for id in deadIds { windowMru.remove(id) } // Safety net. Closed windows are normally removed by forgetWindowInMru
    let inHistory = result.map(\.windowId).toSet()
    return result + candidates.filter { !inHistory.contains($0.windowId) }
}

/// Tiling and floating windows of the workspace. Windows of hidden apps and macOS native fullscreen windows stay in
/// the workspace, but focusWindow() can't really focus them (it would succeed only in AeroSpace's model).
/// Checked both when the cycle snapshot is taken and on every step: the window could change since the snapshot
@MainActor private func isMruCandidate(_ window: Window, _ workspace: Workspace) -> Bool {
    window.lifeStatus.isInhabited &&
        window.nodeWorkspace == workspace &&
        (window.parent is TilingContainer || window.parent is FloatingWindowsContainer)
}

@MainActor func focusMruRelative(_ nextPrev: MruNextPrev, _ target: LiveFocus, _ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
    let workspace = target.workspace
    if let cycle = activeMruCycle, cycle.workspaceName != workspace.name {
        endMruCycle()
    }

    var cycle: MruCycle
    let isMultiStepCycle: Bool
    if let active = activeMruCycle {
        cycle = active
        isMultiStepCycle = true
    } else {
        var order = mruOrderedWindows(workspace).map(\.windowId)
        if let current = target.windowOrNil?.windowId {
            order.removeAll { $0 == current }
            order.insert(current, at: 0)
        }
        let holdKeys = (env.hotkeyModifiers ?? []).intersection(holdKeyCandidates)
        cycle = MruCycle(workspaceName: workspace.name, order: order, index: 0, holdKeys: holdKeys)
        // Not triggered by a hotkey (CLI, scripts), a hotkey without modifiers, or the modifiers were released before
        // the command ran (quick tap): there is no release left to wait for, so it's a one-step cycle,
        // the same as 'focus-back-and-forth'
        isMultiStepCycle = !holdKeys.isEmpty && currentModifierFlags().isSuperset(of: holdKeys)
    }

    let count = cycle.order.count
    if count < 2 { return .succ }
    var hasOtherWindow = false
    for _ in 1 ..< count { // Every other window is tried at most once. Closed/moved windows are skipped
        cycle.index = (cycle.index + (nextPrev == .mruNext ? 1 : count - 1)) % count
        guard let window = Window.get(byId: cycle.current), isMruCandidate(window, workspace) else { continue }
        hasOtherWindow = true
        if window.focusWindow() {
            // Registering the cycle after the focus change is fine: focus changes are processed later, at the end of
            // the refresh session, where onFocusChangedUpdateWindowMru recognizes the step as the cycle's own.
            // Registering it only on success keeps the cycle pointing at the actually focused window if all steps fail
            if isMultiStepCycle {
                activeMruCycle = cycle
                startMruReleaseObserversIfNeeded()
            }
            return .succ
        }
    }
    // No other window (e.g. all of them were closed during the cycle) is a no-op, the same as a single window.
    // Only a window that exists but can't be focused is an error
    return hasOtherWindow ? .fail(io.err("Can't find a window to focus")) : .succ
}

@MainActor private func endMruCycleIfHoldKeysReleased(_ flags: NSEvent.ModifierFlags) {
    if let cycle = activeMruCycle, !flags.isSuperset(of: cycle.holdKeys) {
        endMruCycle()
    }
}

/// A missed release would leave the cycle active, and the next hotkey press would continue the stale cycle instead of
/// starting a new one. That's why there are three observers:
/// 1. Global monitor: modifier changes sent to other apps. The primary one, it's exact
/// 2. Local monitor: modifier changes sent to AeroSpace itself (the global monitor doesn't see them),
///    e.g. when AeroSpace's config error window is frontmost
/// 3. Polling: a safety net for events neither monitor receives. It's not enough alone: a release and re-press
///    faster than the poll interval would be missed, and two quick alt-tab presses would walk instead of toggling
@MainActor private func startMruReleaseObserversIfNeeded() {
    if activeMruCycle == nil { return }
    if mruReleaseMonitors.isEmpty && !isUnitTest {
        guard let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { event in
            MainActor.assumeIsolated { endMruCycleIfHoldKeysReleased(event.modifierFlags) }
        }) else {
            endMruCycle() // Can't observe the release. Don't leave a cycle that would never end
            return
        }
        mruReleaseMonitors.append(global)
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { event in
            MainActor.assumeIsolated { endMruCycleIfHoldKeysReleased(event.modifierFlags) }
            return event
        }) {
            mruReleaseMonitors.append(local)
        }
        mruReleasePollTask = Task.startUnstructured { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                endMruCycleIfHoldKeysReleased(currentModifierFlags())
            }
        }
    }
    // The keys could be released between the isMultiStepCycle check and the observers installation
    endMruCycleIfHoldKeysReleased(currentModifierFlags())
}

@MainActor func resetWindowMruForTests() {
    endMruCycle()
    windowMru = MruStack()
    currentModifierFlags = { NSEvent.modifierFlags }
}

@MainActor var windowMruIdsForTests: [OpaqueWindowId] { Array(windowMru) }
