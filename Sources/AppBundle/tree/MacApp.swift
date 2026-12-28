import AppKit
import Common
import os

// Potential alternative implementation
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0392-custom-actor-executors.md
// (only available since #macos14)
final class MacApp: AbstractApp {
    /*conforms*/ let pid: Int32
    /*conforms*/ let rawAppBundleId: String?
    let appId: KnownBundleId?
    let nsApp: NSRunningApplication
    private let axApp: ThreadGuardedValue<AXUIElement>
    private let appAxSubscriptions: ThreadGuardedValue<[AxSubscription]> // keep subscriptions in memory
    private let windows: ThreadGuardedValue<[UInt32: AxWindow]> = .init([:])
    private var windowsCount = 0
    var lastFocusedNativeWindowOpaqueId: OpaqueWindowId? = nil
    private var thread: Thread?
    private var setFrameJobs: [OpaqueWindowId: RunLoopJob] = [:]
    private var windowIdMapping = BiDictionary<OpaqueWindowId, UInt32>()
    @MainActor private static var focusJob: RunLoopJob? = nil
    @MainActor private static var initialFocusJobInFlightLock: OSAllocatedUnfairLock<Bool>? = nil
    @MainActor private static var focusVerificationTask: Task<Void, Never>? = nil
    @MainActor static var isInitialFocusJobInFlight: Bool {
        focusJob?.isCancelled != true && (initialFocusJobInFlightLock?.withLock { $0 } ?? false)
    }

    /*conforms*/ var name: String? { nsApp.localizedName }
    /*conforms*/ var execPath: String? { nsApp.executableURL?.path }
    /*conforms*/ var bundlePath: String? { nsApp.bundleURL?.path }

    // todo think if it's possible to integrate this global mutable state to https://github.com/nikitabobko/AeroSpace/issues/1215
    //      and make deinitialization automatic in deinit
    @MainActor static var allAppsMap: [pid_t: MacApp] = [:]
    @MainActor private static var wipPids: [pid_t: AwaitableOneTimeBroadcastLatch] = [:]

    private init(
        _ nsApp: NSRunningApplication,
        _ axApp: AXUIElement,
        _ axSubscriptions: [AxSubscription],
        _ thread: Thread,
    ) {
        self.nsApp = nsApp
        self.axApp = .init(axApp)
        self.pid = nsApp.processIdentifier
        self.rawAppBundleId = nsApp.bundleIdentifier
        self.appId = nsApp.bundleIdentifier.flatMap { KnownBundleId.init(rawValue: $0) }
        assert(!axSubscriptions.isEmpty)
        self.appAxSubscriptions = .init(axSubscriptions)
        self.thread = thread
    }

    @MainActor @discardableResult static func getOrRegister(_ nsApp: NSRunningApplication) async throws -> MacApp? {
        // Don't perceive any of the lock screen windows as real windows
        // Otherwise, false positive ax notifications might trigger that lead to gcWindows
        if nsApp.bundleIdentifier == lockScreenAppBundleId { return nil }
        let pid = nsApp.processIdentifier
        // AX requests crash if you send them to yourself
        if pid == myPid { return nil }

        if let existing = allAppsMap[pid] { return existing }
        try checkCancellation(.cancellable)
        if let wip = wipPids[pid] {
            try await wip.await(.cancellable)
            return allAppsMap[pid]
        }
        let wip = AwaitableOneTimeBroadcastLatch()
        wipPids[pid] = wip

        let thread = Thread {
            $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: pid, idForDebug: nsApp.idForDebug)) {
                let axApp = AXUIElementCreateApplication(nsApp.processIdentifier)
                let handlers: HandlerToNotifKeyMapping = unsafe [
                    (refreshObs, [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification] + (experimentalNativeTabs ? [kAXMainWindowChangedNotification] : [])),
                ]
                let job = RunLoopJob(.cancellable)
                let (app, isApiDisabled): (MacApp?, Bool) = switch try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers) {
                    case .success(let subscriptions): (MacApp(nsApp, axApp, subscriptions, Thread.current), false)
                    // AXIsProcessTrusted() keeps returning true in this state. E.g. after the app bundle is replaced on disk
                    case .failure(let error): (nil, error == .apiDisabled)
                    case nil: (nil, false)
                }
                let isGood = app != nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let windowsThreadGuarded = app?.windows
                let axAppThreadGuarded = app?.axApp

                Task.startUnstructured { @MainActor in
                    if isApiDisabled { TrayMenuModel.shared.isAxApiDisabled = true }
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    appAxSubscriptionsThreadGuarded?.destroy()
                    windowsThreadGuarded?.destroy()
                    axAppThreadGuarded?.destroy()
                }
            }
        }
        thread.name = "AxAppThread \(nsApp.idForDebug)"
        thread.start()

        try await wip.await(.cancellable)
        return allAppsMap[pid]
    }

    func nativeWindowId(of windowId: OpaqueWindowId) -> UInt32? { experimentalNativeTabs ? windowIdMapping.forward[windowId] : UInt32.init(windowId.rawId) }

    func opaqueWindowId(of nativeWindowId: UInt32) -> OpaqueWindowId? { experimentalNativeTabs ? windowIdMapping.backward[nativeWindowId] : OpaqueWindowId(UInt64(nativeWindowId)) }

    @MainActor private func getOrRegisterOpaqueWindowId(_ nativeWindowId: UInt32) -> OpaqueWindowId {
        if !experimentalNativeTabs { return OpaqueWindowId(UInt64(nativeWindowId)) }
        if let existing = windowIdMapping.backward[nativeWindowId] { return existing }
        let windowId = OpaqueWindowId.nextUniqId()
        windowIdMapping.put(windowId, nativeWindowId)
        return windowId
    }

    func closeAndUnregisterAxWindow(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return }
        _ = withWindowAsync(windowId, .cancellable) { [windows] window, job in
            guard let closeButton = window.getIndividual(Ax.closeButtonAttr).valueOrNil() else { return }
            if AXUIElementPerformAction(closeButton.cast, kAXPressAction as CFString) == .success {
                windows.threadGuarded.removeValue(forKey: nativeWindowId)
            }
        }
    }

    func getAxSize(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> CGSize? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.sizeAttr).valueOrNil()
        }
    }

    // todo merge together with detectNewWindows
    func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let nativeWindowId = try await thread?.runInLoop(cm) { [nsApp, axApp, windows] job in
            try axApp.threadGuarded.getIndividual(Ax.focusedWindowAttr).valueOrNil()
                .flatMap { try windows.threadGuarded.getOrRegisterAxWindow(windowId: $0.windowId, $0.ax.cast, nsApp, job) }?
                .windowId
        }
        guard let nativeWindowId else { return nil }
        return try await MacWindow.getOrRegister(windowId: getOrRegisterOpaqueWindowId(nativeWindowId), macApp: self)
    }

    private func getFocusedNativeWindowId(_ cm: CancellationMode) async throws -> UInt32? {
        try await thread?.runInLoop(cm) { [axApp] _ in
            axApp.threadGuarded.getIndividual(Ax.focusedWindowAttr).valueOrNil()?.windowId
        }
    }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        MacApp.focusJob?.cancel()
        MacApp.initialFocusJobInFlightLock = nil
        MacApp.focusVerificationTask?.cancel()
        MacApp.focusVerificationTask = nil
        NativeFocusReboundGuard.shared.clear()
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        //
        // Beware of the macOS bug: https://github.com/nikitabobko/AeroSpace/issues/101
        // On multi-monitor setups, even with "Displays have separate Spaces" disabled, an app's own
        // key window can drift across monitors (or remain on an off-screen window on another monitor)
        // relative to AeroSpace's last observation. Only single-window apps can safely skip per-window
        // targeting across monitors when "Displays have separate Spaces" is off.
        let isMultiMonitor = globalUnsortedMonitorInfos.count > 1
        if shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: NSScreen.screensHaveSeparateSpaces,
            isMultiMonitor: isMultiMonitor,
            windowsCount: windowsCount,
            isLastFocusedWindow: lastFocusedNativeWindowOpaqueId == windowId,
        ) {
            activateApp(nsApp)
        } else {
            let inFlightLock = OSAllocatedUnfairLock(initialState: true)
            let job = withWindowAsync(windowId, .cancellable, onComplete: {
                inFlightLock.withLock { $0 = false }
            }) { [nsApp] window, job in
                // Raise firstly to make sure that by the time we activate the app, the window would be already on top
                try performPublicNativeFocus(
                    job: job,
                    setMain: { window.set(Ax.isMainAttr, true) },
                    setFocused: { window.set(Ax.isFocused, true) },
                    raise: { AXUIElementPerformAction(window, kAXRaiseAction as CFString) },
                    activate: { activateApp(nsApp) },
                )
            }
            MacApp.focusJob = job
            if !job.isCancelled {
                MacApp.initialFocusJobInFlightLock = inFlightLock
                if shouldArmNativeFocusReboundGuard(isMultiMonitor: isMultiMonitor, windowsCount: windowsCount) {
                    let knownWindowIds: Set<OpaqueWindowId>? = windowsCount > 0
                        ? MacWindow.allWindows.filter { $0.app.pid == pid }.map(\.windowId).toSet()
                        : nil
                    NativeFocusReboundGuard.shared.arm(
                        targetWindowId: windowId,
                        pid: pid,
                        knownWindowIds: knownWindowIds,
                    )
                    scheduleFocusVerification(for: windowId)
                }
            }
        }
    }

    @MainActor func reassertWindowFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        MacApp.focusJob?.cancel()
        MacApp.initialFocusJobInFlightLock = nil
        MacApp.focusJob = withWindowAsync(windowId, .cancellable) { window, job in
            // Skip destroyed windows (e.g. closed via Cmd-W before refresh GC removes them).
            if case .res(nil) = window.containingNativeWindowId() { return }
            // Target app is already frontmost, so omit activateApp() to avoid triggering another
            // LaunchServices SETFRONT activation cycle that could restore its old key window again.
            try performPublicNativeFocus(
                job: job,
                setMain: { window.set(Ax.isMainAttr, true) },
                setFocused: { window.set(Ax.isFocused, true) },
                raise: { AXUIElementPerformAction(window, kAXRaiseAction as CFString) },
                activate: {},
            )
        }
    }

    @MainActor private func scheduleFocusVerification(for windowId: OpaqueWindowId) {
        MacApp.focusVerificationTask = Task.startUnstructured { @MainActor [weak self] in
            try? await Task.sleep(for: NativeFocusReboundGuard.defaultVerificationDelay)
            guard let self, !Task.isCancelled else { return }

            if NativeFocusReboundGuard.shared.isPending(targetWindowId: windowId, pid: self.pid) {
                if globalFocus.windowOrNil?.windowId != windowId {
                    NativeFocusReboundGuard.shared.clear()
                    return
                }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == self.pid,
                   let targetNativeId = self.nativeWindowId(of: windowId),
                   let landedNativeId = try? await self.getFocusedNativeWindowId(.cancellable),
                   !Task.isCancelled,
                   landedNativeId != targetNativeId
                {
                    let landedOpaqueId = self.opaqueWindowId(of: landedNativeId)
                    let isPopup = landedOpaqueId.flatMap { Window.get(byId: $0)?.parent is MacosPopupWindowsContainer } == true
                    if !isPopup,
                       NativeFocusReboundGuard.shared.consumeReassertionIfPending(
                           targetWindowId: windowId,
                           pid: self.pid,
                           observedSiblingWindowId: landedOpaqueId,
                           globalFocusedWindowId: globalFocus.windowOrNil?.windowId,
                           isTargetWindowAliveAndVisible: NativeFocusReboundGuard.isTargetWindowAliveAndVisible,
                           isMouseButtonDown: NativeFocusReboundGuard.isAnyMouseButtonDown,
                       )
                    {
                        self.reassertWindowFocus(windowId)
                    }
                }
            }

            guard let deadline = NativeFocusReboundGuard.shared.deadline(forTargetWindowId: windowId, pid: self.pid) else {
                return
            }
            let targetWake = deadline + NativeFocusReboundGuard.defaultPostDeadlineRefreshDelay
            let remaining = ContinuousClock.now.duration(to: targetWake)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
            guard !Task.isCancelled else { return }
            if NativeFocusReboundGuard.shared.consumePostDeadlineRefreshIfNeeded(
                targetWindowId: windowId,
                pid: self.pid,
            ) {
                scheduleCancellableCompleteRefreshSession(.ax(kAXFocusedWindowChangedNotification))
            }
        }
    }

    func setAxFrame(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { [axApp] window, job in
            try disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, topLeft, size, job)
            }
        }
    }

    func setAxFrameForTermination(_ windowId: OpaqueWindowId, _ topLeft: Point?, _ size: CGSize?) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        withWindowBlocking(windowId) { [axApp] window, job in
            try? disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, topLeft, size, job)
            }
        }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil()?.count
        }
    }

    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await withWindow(windowId, cm) { window, _ in
            AppBundle::getAxRect(window: window)
        }
    }

    func getAxRectForTermination(_ windowId: OpaqueWindowId) -> Rect? {
        withWindowBlocking(windowId) { window, _ in
            AppBundle::getAxRect(window: window)
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .res(false)
    }

    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .res(.window)
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } ?? .res(false)
    }

    func setNativeFullscreen(_ windowId: OpaqueWindowId, _ value: Bool) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.isFullscreenAttr, value)
        }
    }

    func setNativeMinimized(_ windowId: OpaqueWindowId, _ value: Bool) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable) { window, job in
            window.set(Ax.minimizedAttr, value)
        }
    }

    func dumpWindowAxInfo(windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> [String: Json] {
        try await withWindow(windowId, cm) { window, job in
            dumpAxRecursive(window, .window)
        } ?? [:]
    }

    func dumpAppAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await thread?.runInLoop(cm) { [axApp] job in
            dumpAxRecursive(axApp.threadGuarded, .app)
        } ?? [:]
    }

    func getAxTitle(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.titleAttr).valueOrNil()
        }
    }

    func isMacosNativeFullscreen(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.isFullscreenAttr).valueOrNil()
        }
    }

    func isMacosNativeMinimized(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.minimizedAttr).valueOrNil()
        }
    }

    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await withWindow(windowId, cm) { window, job in
            let (isFullscreen, isMinimized) = window.getMultiple(Ax.isFullscreenAttr, Ax.minimizedAttr, stopOnError: false)
            if isFullscreen.valueOrNil() == true { return .nativeFullscreen }
            if isMinimized.valueOrNil() == true { return .nativeMinimized }
            return .normal
        }
    }

    @MainActor func getWindowLevel(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacOsWindowLevel? {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return nil }
        return try await AppBundle::getWindowLevel(forNativeId: nativeWindowId, cm)
    }

    @MainActor static func refreshAllAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
    ) async throws -> [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>] {
        for app in MacApp.allAppsMap.values { // gc dead apps
            try checkCancellation(.cancellable)
            if app.nsApp.isTerminated {
                await app.destroy()
            }
        }
        return try await withThrowingTaskGroup(
            of: (MainActorRef<MacApp>, ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>).self,
            returning: [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>].self,
        ) { group in
            @MainActor func refreshTheApp(_ app: MacApp) {
                group.addTask { @Sendable @MainActor in
                    return (MainActorRef.init(app), try await app.refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId))
                }
            }
            // Register new apps
            for nsApp in NSWorkspace.shared.runningApplications {
                try checkCancellation(.cancellable)
                if nsApp.activationPolicy == .regular, let app = try await MacApp.getOrRegister(nsApp) {
                    refreshTheApp(app)
                }
            }
            for app in MacApp.allAppsMap.values {
                try checkCancellation(.cancellable)
                // "About this Mac" window, TouchID, and a lot of other utility windows
                // We don't monitor them actively as we do for regular apps, but if a window of one of those utility
                // apps got focused it will end up in allAppsMap
                if app.nsApp.activationPolicy != .regular {
                    refreshTheApp(app)
                }
            }
            var result: [MacApp: ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]>] = [:]
            for try await (macAppRef, windowIds) in group {
                result[macAppRef.value] = windowIds
            }
            return result
        }
    }

    @MainActor private func refreshAndGetAliveWindowIds(frontmostAppBundleId: String?) async throws -> ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]> {
        if nsApp.isTerminated {
            await destroy()
            return .res([:])
        }
        guard let thread else { return .res([:]) }
        let refreshed = try await thread
            .runInLoop(.cancellable) { [nsApp, windows, axApp, bgTabsScheduledForPrune] (job) -> ResOrTimeout<([UInt32: WindowLifeStatus], [UInt32: AxNativeTabGroupFingerprint])> in
                let axWindows: [WindowIdAndAxUiElement]
                switch axApp.threadGuarded.getIndividual(Ax.windowsAttr) {
                    case .res(let it): axWindows = it ?? []
                    case .timeout: return .timeout
                }
                var aliveOrInvisible: [UInt32: AxWindow] = windows.threadGuarded.filter { !bgTabsScheduledForPrune.contains($0.key) }
                // #lockscreen
                // Second line of defence against lock screen. See the first line of defence: closedWindowsCache
                // Second and third lines of defence are technically needed only to avoid potential flickering
                if frontmostAppBundleId != lockScreenAppBundleId {
                    aliveOrInvisible = try aliveOrInvisible.filter {
                        try job.checkCancellation()
                        return switch $0.value.ax.containingNativeWindowId() {
                            case .res(_?), .timeout: true
                            case .res(nil): false
                        }
                    }
                }

                var aliveWindowIds: Set<UInt32> = []
                for (id, window) in axWindows {
                    try job.checkCancellation()
                    try aliveOrInvisible.getOrRegisterAxWindow(windowId: id, window, nsApp, job)
                    aliveWindowIds.insert(id)
                }

                windows.threadGuarded = aliveOrInvisible
                return .res((
                    aliveOrInvisible.keys.associate(with: { it in !experimentalNativeTabs || aliveWindowIds.contains(it) ? .alive : .invisible }),
                    aliveOrInvisible.mapValues(\.fingerprint),
                ))
            }
        guard case .res((var aliveOrInvisible, let fingerprints)) = refreshed else { return .timeout }
        bgTabsScheduledForPrune = []
        windowsCount = aliveOrInvisible.count

        nonidempotentNativeTabSwapHeuristic(&aliveOrInvisible, fingerprints)

        var aliveOrInvisibleMap: [OpaqueWindowId: WindowLifeStatus] = [:]
        for (id, lifeStatus) in aliveOrInvisible {
            aliveOrInvisibleMap[getOrRegisterOpaqueWindowId(id)] = lifeStatus
        }
        for windowId in setFrameJobs.keys {
            if !aliveOrInvisibleMap.keys.contains(windowId) {
                setFrameJobs.removeValue(forKey: windowId)?.cancel()
            }
        }
        windowIdMapping.removeAll { windowId, _ in
            aliveOrInvisibleMap[windowId] == nil && MacWindow.allWindowsMap[windowId] == nil && !isInClosedWindowsCache(windowId)
        }
        return .res(aliveOrInvisibleMap)
    }

    private var bgTabsScheduledForPrune: Set<UInt32> = []
    private var lifeStatusesOfLastRefresh: [UInt32: WindowLifeStatus] = [:]
    private var fingerprintsOfLastRefresh: [UInt32: AxNativeTabGroupFingerprint] = [:]
    @MainActor private func nonidempotentNativeTabSwapHeuristic(
        _ aliveOrInvisible: inout [UInt32: WindowLifeStatus],
        _ fingerprints: [UInt32: AxNativeTabGroupFingerprint],
    ) {
        if !experimentalNativeTabs { return }
        let noLongerAlive = lifeStatusesOfLastRefresh.filter { (id, lifeStatus) in lifeStatus == .alive && aliveOrInvisible[id] != .alive }
        let becameAlive = aliveOrInvisible.filter { (id, lifeStatus) in lifeStatus == .alive && lifeStatusesOfLastRefresh[id] != .alive }
        if let backgroundTabId = noLongerAlive.singleOrNil()?.key,
           let frontmostTabId = becameAlive.singleOrNil()?.key,
           let backgroundTabFingerprint = fingerprintsOfLastRefresh[backgroundTabId],
           backgroundTabFingerprint == fingerprints[frontmostTabId]
        {
            let tabGroupWindowId = getOrRegisterOpaqueWindowId(backgroundTabId)
            windowIdMapping.put(tabGroupWindowId, frontmostTabId)
            aliveOrInvisible[backgroundTabId] = nil
            bgTabsScheduledForPrune.insert(backgroundTabId)
        }

        lifeStatusesOfLastRefresh = aliveOrInvisible
        fingerprintsOfLastRefresh = fingerprints
    }

    private func destroy() async {
        _ = await Task.startUnstructured { @MainActor [pid] in _ = MacApp.allAppsMap.removeValue(forKey: pid) }.result
        for (_, job) in setFrameJobs {
            job.cancel()
        }
        setFrameJobs = [:]
        thread?.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { job in CFRunLoopStop(CFRunLoopGetCurrent()) }
        thread = nil // Disallow all future job submissions
    }

    private func withWindow<T>(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> T?,
    ) async throws -> T? {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return nil }
        return try await thread?.runInLoop(cm) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return nil }
            return try body(window.ax, job)
        }
    }

    private func withWindowAsync(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        onComplete: (@Sendable () -> ())? = nil,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> (),
    ) -> RunLoopJob {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return .cancelled }
        return thread?.runInLoopAsync(job: RunLoopJob(cm)) { [windows] job in
            defer { onComplete?() }
            guard let window = windows.threadGuarded[nativeWindowId] else { return }
            try? body(window.ax, job)
        } ?? .cancelled
    }

    @discardableResult
    private func withWindowBlocking<T>(_ windowId: OpaqueWindowId, _ body: @Sendable @escaping (AXUIElement, RunLoopJob) -> T?) -> T? {
        guard let nativeWindowId = nativeWindowId(of: windowId), let thread else { return nil }
        let future = CompletableFuture<T?>()
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { [windows] job in
            future.complete(windows.threadGuarded[nativeWindowId].flatMap { body($0.ax, job) })
        }
        return future.blockingGet()
    }
}

// periphery:ignore - Equatable
private struct AxNativeTabGroupFingerprint: Equatable, Sendable {
    var axSubrole: String
    var hasCloseButton: Bool
    var hasFullscreenButton: Bool
    var hasMinimizeButton: Bool
}

private final class AxWindow {
    let windowId: UInt32
    let ax: AXUIElement
    let fingerprint: AxNativeTabGroupFingerprint
    // periphery:ignore
    private let axSubscriptions: [AxSubscription] // keep subscriptions in memory

    private init(windowId: UInt32, _ ax: AXUIElement, _ fingerprint: AxNativeTabGroupFingerprint, _ axSubscriptions: [AxSubscription]) {
        self.windowId = windowId
        self.ax = ax
        self.fingerprint = fingerprint
        assert(!axSubscriptions.isEmpty)
        self.axSubscriptions = axSubscriptions
    }

    static func new(windowId: UInt32, _ ax: AXUIElement, _ nsApp: NSRunningApplication, _ job: RunLoopJob) throws -> AxWindow? {
        let (subrole, closeButton, fullscreenButton, minimizeButton) = ax.getMultiple(
            Ax.subroleAttr,
            Ax.closeButtonAttr,
            Ax.fullscreenButtonAttr,
            Ax.minimizeButtonAttr,
            stopOnError: false,
        )
        guard case .res(let subrole) = subrole,
              case .res(let closeButton) = closeButton,
              case .res(let fullscreenButton) = fullscreenButton,
              case .res(let minimizeButton) = minimizeButton
        else { return nil }
        let fingerprint = AxNativeTabGroupFingerprint(
            axSubrole: subrole ?? "",
            hasCloseButton: closeButton != nil,
            hasFullscreenButton: fullscreenButton != nil,
            hasMinimizeButton: minimizeButton != nil,
        )
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        return switch try unsafe AxSubscription.bulkSubscribe(nsApp, ax, job, handlers) {
            case .success(let subscriptions): AxWindow(windowId: windowId, ax, fingerprint, subscriptions)
            case .failure: nil
        }
    }
}

extension [UInt32: AxWindow] {
    @discardableResult fileprivate mutating func getOrRegisterAxWindow(
        windowId id: UInt32,
        _ axWindow: AXUIElement,
        _ nsApp: NSRunningApplication,
        _ job: RunLoopJob,
    ) throws -> AxWindow? {
        if let existing = self[id] { return existing }
        // Delay new window detection if mouse is down
        // It helps with apps that allow dragging their tabs out to create new windows
        // https://github.com/nikitabobko/AeroSpace/issues/1001
        if isLeftMouseButtonDown { return nil }

        if let window = try AxWindow.new(windowId: id, axWindow, nsApp, job) {
            self[id] = window
            return window
        } else {
            return nil
        }
    }
}

private func getAxRect(window: AXUIElement) -> Rect? {
    let (topLeftCorner, size) = window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr, stopOnError: true)
    guard let topLeftCorner = topLeftCorner.valueOrNil(), let size = size.valueOrNil() else { return nil }
    return Rect(topLeftX: topLeftCorner.x, topLeftY: topLeftCorner.y, width: size.width, height: size.height)
}

private func setFrame(_ window: AXUIElement, _ topLeft: Point?, _ size: CGSize?, _ job: RunLoopJob) throws {
    // Set size and then the position. The order is important https://github.com/nikitabobko/AeroSpace/issues/143
    //                                                        https://github.com/nikitabobko/AeroSpace/issues/335
    if let size { window.set(Ax.sizeAttr, size) }
    try job.checkCancellation()
    if let topLeft { window.set(Ax.topLeftCornerAttr, topLeft) } else { return }
    try job.checkCancellation()
    if let size { window.set(Ax.sizeAttr, size) }
}

// Some undocumented magic
// References: https://github.com/koekeishiya/yabai/commit/3fe4c77b001e1a4f613c26f01ea68c0f09327f3a
//             https://github.com/rxhanson/Rectangle/pull/285
private func disableAnimations<T>(app: AXUIElement, _ job: RunLoopJob, _ body: () throws -> T) throws -> T {
    let wasEnabled = app.getIndividual(Ax.enhancedUserInterfaceAttr).valueOrNil() == true
    if wasEnabled {
        app.set(Ax.enhancedUserInterfaceAttr, false)
    }
    defer {
        if wasEnabled {
            app.set(Ax.enhancedUserInterfaceAttr, true)
        }
    }
    try job.checkCancellation()
    return try body()
}

private func activateApp(_ nsApp: NSRunningApplication) {
    if #available(macOS 14, *) {
        nsApp.activate()
    } else {
        // Deprecated since #macos14
        nsApp.activate(options: .activateIgnoringOtherApps)
    }
}

func shouldUseFastNativeFocus(
    screensHaveSeparateSpaces: Bool,
    isMultiMonitor: Bool,
    windowsCount: Int,
    isLastFocusedWindow: Bool,
) -> Bool {
    guard !screensHaveSeparateSpaces || !isMultiMonitor else { return false }
    if windowsCount == 1 { return true }
    return !isMultiMonitor && isLastFocusedWindow
}

func shouldArmNativeFocusReboundGuard(
    isMultiMonitor: Bool,
    windowsCount: Int,
) -> Bool {
    isMultiMonitor && windowsCount != 1
}

func performPublicNativeFocus(
    job: RunLoopJob,
    setMain: () -> (),
    setFocused: () -> (),
    raise: () -> (),
    activate: () -> (),
) throws {
    try job.checkCancellation()
    setMain()
    // AX calls can block while another focus request cancels this job.
    try job.checkCancellation()
    setFocused()
    try job.checkCancellation()
    raise()
    try job.checkCancellation()
    activate()
}
