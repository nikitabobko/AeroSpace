import AppKit
import Common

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
    private let tabBars: ThreadGuardedValue<AxTabBars> = .init(.init())
    @MainActor private var nativeTabs = NativeTabTracker()
    @MainActor private var untrackedWindowIds: Set<UInt32> = []
    @MainActor private var refreshWip: AwaitableOneTimeBroadcastLatch? = nil
    private var windowsCount = 0
    var lastFocusedNativeWindowOpaqueId: OpaqueWindowId? = nil
    private var thread: Thread?
    private var setFrameJobs: [OpaqueWindowId: RunLoopJob] = [:]
    private var windowIdMapping = BiDictionary<OpaqueWindowId, UInt32>()
    @MainActor private static var focusJob: RunLoopJob? = nil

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
                // Merging windows into native tabs only fires kAXTitleChangedNotification on tab buttons
                let optionalHandlers: HandlerToNotifKeyMapping = unsafe [(nativeTabButtonObs, [kAXTitleChangedNotification])]
                let job = RunLoopJob(.cancellable)
                let subscriptions = (try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, handlers)) ?? []
                let isGood = !subscriptions.isEmpty
                let optionalSubscriptions = isGood && experimentalNativeTabs ? (try? unsafe AxSubscription.bulkSubscribe(nsApp, axApp, job, optionalHandlers)) ?? [] : []
                let app = isGood ? MacApp(nsApp, axApp, subscriptions + optionalSubscriptions, Thread.current) : nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let windowsThreadGuarded = app?.windows
                let tabBarsThreadGuarded = app?.tabBars
                let axAppThreadGuarded = app?.axApp

                Task.startUnstructured { @MainActor in
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    appAxSubscriptionsThreadGuarded?.destroy()
                    tabBarsThreadGuarded?.destroy()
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

    @MainActor func closeAndUnregisterAxWindow(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return }
        nativeTabs.forgetWindow(nativeWindowId)
        _ = withWindowAsync(windowId, .cancellable) { [windows] window, job in
            guard let closeButton = window.getIndividual(Ax.closeButtonAttr).valueOrNil else { return }
            if AXUIElementPerformAction(closeButton.cast, kAXPressAction as CFString) == .success {
                windows.threadGuarded.removeValue(forKey: nativeWindowId)
            }
        }
    }

    func getAxSize(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> CGSize? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.sizeAttr).valueOrNil
        }
    }

    // todo merge together with detectNewWindows
    func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let nativeWindowId = try await thread?.runInLoop(cm) { [nsApp, axApp, windows] job in
            try axApp.threadGuarded.getIndividual(Ax.focusedWindowAttr).valueOrNil
                .flatMap { try windows.threadGuarded.getOrRegisterAxWindow(windowId: $0.windowId, $0.ax.cast, nsApp, job) }?
                .windowId
        }
        guard let nativeWindowId else { return nil }
        // macOS can focus a newly-frontmost native tab before a refresh pairs it with its tab group
        if experimentalNativeTabs, opaqueWindowId(of: nativeWindowId).flatMap({ MacWindow.allWindowsMap[$0] }) == nil {
            guard case .succ(let lifeStatuses) = try await refreshAndGetAliveWindowIds(frontmostAppBundleId: NSWorkspace.shared.frontmostApplication?.bundleIdentifier, cm),
                  let windowId = opaqueWindowId(of: nativeWindowId),
                  lifeStatuses[windowId] != nil
            else { return nil }
        }
        return try await MacWindow.getOrRegister(windowId: getOrRegisterOpaqueWindowId(nativeWindowId), macApp: self)
    }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.isReadOnly { return }
        MacApp.focusJob?.cancel()
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        // Beware of the macOS bug: https://github.com/nikitabobko/AeroSpace/issues/101
        if (!NSScreen.screensHaveSeparateSpaces || globalUnsortedMonitorInfos.count == 1) &&
            (lastFocusedNativeWindowOpaqueId == windowId || windowsCount == 1)
        {
            if #available(macOS 14, *) {
                nsApp.activate()
            } else {
                // Deprecated since #macos14
                nsApp.activate(options: .activateIgnoringOtherApps)
            }
        } else {
            MacApp.focusJob = withWindowAsync(windowId, .cancellable) { [nsApp] window, job in
                // Raise firstly to make sure that by the time we activate the app, the window would be already on top
                window.set(Ax.isMainAttr, true)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                if #available(macOS 14, *) {
                    nsApp.activate()
                } else {
                    // Deprecated since #macos14
                    nsApp.activate(options: .activateIgnoringOtherApps)
                }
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
        let semaphore = DispatchSemaphore(value: 0)
        let job = withWindowAsync(windowId, .nonCancellable) { [axApp] window, job in
            try? disableAnimations(app: axApp.threadGuarded, job) {
                try setFrame(window, topLeft, size, job)
            }
            semaphore.signal()
        }
        switch job.isCancelled {
            case true: return
            case false: semaphore.wait()
        }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.getIndividual(Ax.windowsAttr).valueOrNil?.count
        }
    }

    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await withWindow(windowId, cm) { window, _ in
            AppBundle::getAxRect(window: window)
        }
    }

    func getAxRectForTermination(_ windowId: OpaqueWindowId) -> Rect? {
        let future = CompletableFuture<Rect?>()
        let job = withWindowAsync(windowId, .nonCancellable) { window, _ in
            future.complete(AppBundle::getAxRect(window: window))
        }
        return switch job.isCancelled {
            case true: nil
            case false: future.blockingGet()
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .succ(false)
    }

    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<AxUiElementWindowType> {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } ?? .succ(.window)
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> ResOrTimeout<Bool> {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } ?? .succ(false)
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
            window.getIndividual(Ax.titleAttr).valueOrNil
        }
    }

    func isMacosNativeFullscreen(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.isFullscreenAttr).valueOrNil
        }
    }

    func isMacosNativeMinimized(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await withWindow(windowId, cm) { window, job in
            window.getIndividual(Ax.minimizedAttr).valueOrNil
        }
    }

    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await withWindow(windowId, cm) { window, job in
            let (isFullscreen, isMinimized) = window.getMultiple(Ax.isFullscreenAttr, Ax.minimizedAttr)
            if isFullscreen.valueOrNil == true { return .nativeFullscreen }
            if isMinimized.valueOrNil == true { return .nativeMinimized }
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
                    return (MainActorRef.init(app), try await app.refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId, .cancellable))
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

    @MainActor private func refreshAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
        _ cm: CancellationMode,
    ) async throws -> ResOrTimeout<[OpaqueWindowId: WindowLifeStatus]> {
        while let wip = refreshWip {
            try await wip.await(cm)
        }
        if nsApp.isTerminated {
            await destroy()
            return .succ([:])
        }
        guard let thread else { return .succ([:]) }
        let latch = AwaitableOneTimeBroadcastLatch()
        refreshWip = latch
        defer {
            refreshWip = nil
            await latch.signalToAll()
        }
        // Second line of defence against lock screen. See the first line of defence: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        let isScreenLocked = frontmostAppBundleId == lockScreenAppBundleId
        let prunedWindowIds = untrackedWindowIds
        let previousTracker = nativeTabs
        let refreshed: ResOrTimeout<AxRefreshResult> = try await thread.runInLoop(cm) { [nsApp, windows, axApp, tabBars] job in
            try job.checkCancellation()
            let axWindows: [WindowIdAndAxUiElement]
            switch axApp.threadGuarded.getIndividual(Ax.windowsAttr) {
                case .succ(let it): axWindows = it
                case .fail: axWindows = []
                case .timeout: return .timeout
            }
            var aliveOrInvisible = windows.threadGuarded.filter { !prunedWindowIds.contains($0.key) }
            var localTabBars = tabBars.threadGuarded
            if !isScreenLocked {
                aliveOrInvisible = try aliveOrInvisible.filter {
                    try job.checkCancellation()
                    return switch $0.value.ax.containingNativeWindowId() {
                        case .succ, .timeout: true
                        case .fail: false
                    }
                }
            }

            var listedWindowIds: Set<UInt32> = []
            for (id, window) in axWindows {
                try job.checkCancellation()
                if try aliveOrInvisible.getOrRegisterAxWindow(windowId: id, window, nsApp, job) != nil {
                    listedWindowIds.insert(id)
                }
            }

            let result: AxRefreshResult
            if experimentalNativeTabs && !isScreenLocked {
                switch try readNativeTabSnapshot(
                    windows: aliveOrInvisible,
                    listedWindowIds: listedWindowIds,
                    previousTracker: previousTracker,
                    tabBars: &localTabBars,
                    job,
                ) {
                    case .timeout: return .timeout
                    case .succ(let snapshot): result = .nativeTabs(snapshot)
                }
            } else {
                result = .plain(aliveOrInvisible.keys.associate { !experimentalNativeTabs || listedWindowIds.contains($0) ? .alive : .invisible })
            }

            try job.checkCancellation()
            windows.threadGuarded = aliveOrInvisible
            tabBars.threadGuarded = localTabBars
            return .succ(result)
        }
        try checkCancellation(cm)
        guard case .succ(let axResult) = refreshed else { return .timeout }
        untrackedWindowIds.subtract(prunedWindowIds)

        let lifeStatuses: [UInt32: WindowLifeStatus]
        let takeovers: [(from: UInt32, to: UInt32)]
        switch axResult {
            case .plain(let statuses):
                lifeStatuses = statuses
                takeovers = []
            case .nativeTabs(let snapshot):
                (lifeStatuses, takeovers) = nativeTabs.update(snapshot) {
                    NSWindow.windowNumbers(options: [.allApplications, .allSpaces])?.map(\.uint32Value).toSet()
                }
                untrackedWindowIds.formUnion(snapshot.aliveWindowIds.subtracting(lifeStatuses.keys))
        }
        windowsCount = lifeStatuses.count

        if !takeovers.isEmpty {
            if let node = applyTabTakeovers(takeovers, to: &windowIdMapping, focusedWindowId: globalFocus.windowOrNil?.windowId) {
                _ = Window.get(byId: node)?.focusWindow()
            }
        }

        var aliveOrInvisibleMap: [OpaqueWindowId: WindowLifeStatus] = [:]
        for (id, lifeStatus) in lifeStatuses {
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
        return .succ(aliveOrInvisibleMap)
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

    private func withWindowAsync(_ windowId: OpaqueWindowId, _ cm: CancellationMode, _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> ()) -> RunLoopJob {
        guard let nativeWindowId = nativeWindowId(of: windowId) else { return .cancelled }
        return thread?.runInLoopAsync(job: RunLoopJob(cm)) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return }
            try? body(window.ax, job)
        } ?? .cancelled
    }
}

private final class AxWindow {
    let windowId: UInt32
    let ax: AXUIElement
    // periphery:ignore
    private let axSubscriptions: [AxSubscription] // keep subscriptions in memory

    private init(windowId: UInt32, _ ax: AXUIElement, _ axSubscriptions: [AxSubscription]) {
        self.windowId = windowId
        self.ax = ax
        assert(!axSubscriptions.isEmpty)
        self.axSubscriptions = axSubscriptions
    }

    static func new(windowId: UInt32, _ ax: AXUIElement, _ nsApp: NSRunningApplication, _ job: RunLoopJob) throws -> AxWindow? {
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        let subscriptions = try unsafe AxSubscription.bulkSubscribe(nsApp, ax, job, handlers)
        return !subscriptions.isEmpty ? AxWindow(windowId: windowId, ax, subscriptions) : nil
    }
}

private struct AxTabBars {
    private var nextId = 1
    private var tabBars = BiDictionary<Int, AXUIElement>()

    subscript(id: Int) -> AXUIElement? { tabBars.forward[id] }

    mutating func id(for tabBar: AXUIElement) -> Int {
        if let id = tabBars.backward[tabBar] { return id }
        defer { nextId += 1 }
        tabBars.put(nextId, tabBar)
        return nextId
    }

    mutating func retain(_ ids: Set<Int>) {
        tabBars.removeAll { id, _ in !ids.contains(id) }
    }
}

private enum AxRefreshResult: Sendable {
    case plain([UInt32: WindowLifeStatus])
    case nativeTabs(NativeTabSnapshot)
}

private func readNativeTabSnapshot(
    windows: [UInt32: AxWindow],
    listedWindowIds: Set<UInt32>,
    previousTracker: NativeTabTracker,
    tabBars: inout AxTabBars,
    _ job: RunLoopJob,
) throws -> ResOrTimeout<NativeTabSnapshot> {
    let aliveWindowIds = windows.keys.toSet()
    tabBars.retain(previousTracker.tabGroups.keys.toSet())

    var statuses: [Int: TabBarStatus] = [:]
    for (id, group) in previousTracker.tabGroups {
        guard let tabBar = tabBars[id] else { continue }
        try job.checkCancellation()
        switch tabBar.containingNativeWindowId() {
            case .timeout: return .timeout
            case .succ(let host) where host == group.host || listedWindowIds.contains(host):
                try job.checkCancellation()
                switch tabBar.getIndividual(Ax.tabsAttr) {
                    case .timeout: return .timeout
                    case .succ(let tabs): statuses[id] = .hosted(host: host, tabCount: tabs.count)
                    case .fail: statuses[id] = .hosted(host: host, tabCount: group.tabCount)
                }
            case .succ:
                break
            case .fail:
                try job.checkCancellation()
                switch tabBar.getIndividual(Ax.tabsAttr) {
                    case .timeout: return .timeout
                    case .succ(let tabs) where tabs.count >= 2:
                        // Finder detaches the tab bar from its host for a moment during a tab switch while keeping its tabs
                        break
                    case .succ, .fail:
                        try job.checkCancellation()
                        let isHostClosed: Bool
                        switch windows[group.host]?.ax.containingNativeWindowId() {
                            case .timeout: return .timeout
                            case .succ: isHostClosed = false
                            case .fail, nil: isHostClosed = true
                        }
                        statuses[id] = .dissolved(isHostClosed: isHostClosed)
                }
        }
    }

    var (windowIds, activeTabBars) = previousTracker.windowsToSearchForTabBars(
        aliveWindowIds: aliveWindowIds,
        listedWindowIds: listedWindowIds,
        tabBarStatuses: statuses,
    )
    var discovered: [UInt32: (tabBarId: Int, tabCount: Int)] = [:]
    for id in windowIds {
        guard let window = windows[id]?.ax else { continue }
        switch try findTabBar(of: window, job) {
            case .timeout: return .timeout
            case .succ(nil): continue
            case .succ(let (tabBar, tabCount)?):
                let tabBarId = tabBars.id(for: tabBar.cast)
                if activeTabBars.insert(tabBarId).inserted {
                    discovered[id] = (tabBarId, tabCount)
                }
        }
    }
    return .succ(NativeTabSnapshot(
        aliveWindowIds: aliveWindowIds,
        listedWindowIds: listedWindowIds,
        tabBarStatuses: statuses,
        discoveredTabBars: discovered,
    ))
}

func findTabBar(of window: any AxUiElementMock, _ job: RunLoopJob) throws -> ResOrTimeout<(any AxUiElementMock, Int)?> {
    try job.checkCancellation()
    switch window.getIndividual(Ax.subroleAttr) {
        case .timeout: return .timeout
        case .succ(kAXStandardWindowSubrole): break
        case .succ, .fail: return .succ(nil)
    }
    try job.checkCancellation()
    let children: [any AxUiElementMock]
    switch window.getIndividual(Ax.childrenAttr) {
        case .timeout: return .timeout
        case .succ(let it): children = it
        case .fail: return .succ(nil)
    }
    for child in children {
        try job.checkCancellation()
        switch child.getIndividual(Ax.roleAttr) {
            case .timeout: return .timeout
            case .succ(kAXTabGroupRole): break
            case .succ, .fail: continue
        }
        try job.checkCancellation()
        switch child.getIndividual(Ax.tabsAttr) {
            case .timeout: return .timeout
            case .succ(let tabs) where tabs.count >= 2: return .succ((child, tabs.count))
            case .succ, .fail: continue
        }
    }
    return .succ(nil)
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
    let (topLeftCorner, size) = window.getMultiple(Ax.topLeftCornerAttr, Ax.sizeAttr)
    guard let topLeftCorner = topLeftCorner.valueOrNil, let size = size.valueOrNil else { return nil }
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
    let wasEnabled = app.getIndividual(Ax.enhancedUserInterfaceAttr).valueOrNil == true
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
