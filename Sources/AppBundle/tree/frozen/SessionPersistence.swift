import AppKit
import Common
import os

// Only immutable snapshots cross the queue boundary. A slow write can't overtake
// the final save, and draining the queue never waits for the main actor.
@MainActor
final class SessionWriter {
    private let file: URL
    private let queue = DispatchQueue(label: "aerospace.layout", qos: .utility)
    private var submitted: SessionLayout?

    init(file: URL) { self.file = file }

    @concurrent static func read(_ file: URL) async -> SessionLayout? {
        guard let data = try? Data(contentsOf: file), data.count <= 8 * 1024 * 1024,
              let layout = try? JSONDecoder().decode(SessionLayout.self, from: data),
              layout.isValid else { return nil }
        return layout
    }

    @discardableResult
    func submit(_ snapshot: SessionLayout) -> Bool {
        guard snapshot != submitted, snapshot.isValid else { return false }
        submitted = snapshot
        queue.async { [file] in
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700],
                )
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: file, options: .atomic)
            } catch {
                Logger(subsystem: aeroSpaceAppId, category: "layout").error("Could not save layout: \(error)")
                Task.startUnstructured { @MainActor in
                    if self.submitted == snapshot { self.submitted = nil }
                }
            }
        }
        return true
    }

    func drain() { queue.sync {} }
}

@MainActor
final class SessionPersistence {
    static let shared = SessionPersistence(
        file: URL.applicationSupportDirectory.appending(path: "\(aeroSpaceAppName)/layout.json"),
    )

    private let file: URL
    private let writer: SessionWriter
    private let identify: @MainActor (Window) -> SessionIdentity?
    private let isLocked: @MainActor () -> Bool
    private var pending: SessionLayout?
    private var late = [SessionIdentity: (workspace: String, entry: SessionLayout.Entry)]()
    private var acceptLateUntil: ContinuousClock.Instant?
    var isRestoring: Bool { pending != nil }
    var canRetry: Bool { started && pending != nil && complete }
    private var timer: Task<Void, Never>?
    private var interval = 0
    private var started = false
    private var refreshing = 0
    private var complete = false
    private var stopped = false

    init(
        file: URL,
        identify: @escaping @MainActor (Window) -> SessionIdentity? = SessionIdentity.identify,
        isLocked: @escaping @MainActor () -> Bool = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == lockScreenAppBundleId },
    ) {
        self.identify = identify
        self.isLocked = isLocked
        self.file = file
        self.writer = SessionWriter(file: file)
    }

    private var enabled: Bool {
        config.restoreLayoutOnStartup && !serverArgs.isReadOnly && TrayMenuModel.shared.isEnabled && !stopped
    }

    func prepare() async {
        if enabled { pending = await SessionWriter.read(file) }
    }

    func recognizes(_ window: Window) -> Bool {
        guard let pending, enabled, window.nodeWorkspace != nil, let identity = identify(window) else { return false }
        return pending.windows.values.contains { $0.identity == identity }
    }

    func restoreAtStartup(_ windows: [Window]) -> Bool {
        guard enabled else {
            pending = nil
            return false
        }
        guard let layout = pending, !isLocked(), Self.displaysReady(globalUnsortedMonitorInfos) else { return false }
        let restored = layout.restore(windows, identify: identify)
        // AX can return an empty list even on a successful scan. Allow late
        // arrivals briefly, without replaying the tree over subsequent user moves.
        guard restored || complete else { return false }
        let present = Set(windows.compactMap { identify($0) })
        for workspace in layout.monitors.flatMap(\.workspaces) {
            for id in workspace.windowIDs {
                if let entry = layout.windows[id], !present.contains(entry.identity) {
                    late[entry.identity] = (workspace.name, entry)
                }
            }
        }
        if !late.isEmpty { acceptLateUntil = .now + .seconds(30) }
        pending = nil
        return restored
    }

    func restoreLateWindow(_ window: Window) -> Bool {
        guard !late.isEmpty, enabled, let acceptLateUntil, .now < acceptLateUntil,
              window.nodeWorkspace != nil, let key = identify(window),
              let saved = late.removeValue(forKey: key) else { return false }
        let workspace = Workspace.getOrCreate(byName: saved.workspace)
        if saved.entry.floating {
            window.bindAsFloatingWindow(to: workspace)
            if let frame = saved.entry.frame { window.restoreSessionFrame(frame, on: workspace) }
        } else {
            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        return true
    }

    func didStart() {
        started = true
        schedule()
    }

    func beginRefresh() { refreshing += 1 }

    func endRefresh() {
        refreshing -= 1
        if refreshing == 0 { schedule() }
    }

    func didScanWindows(complete: Bool) {
        self.complete = complete
        if let acceptLateUntil, .now >= acceptLateUntil {
            late.removeAll()
            self.acceptLateUntil = nil
        }
    }

    private var waitingForLateWindows: Bool {
        guard let acceptLateUntil else { return false }
        return !late.isEmpty && .now < acceptLateUntil
    }

    private func schedule() {
        guard started else { return }
        let seconds = enabled ? config.layoutAutosaveInterval : 0
        if seconds == 0 {
            pending = nil
            late.removeAll()
        }
        if interval != seconds {
            timer?.cancel()
            timer = nil
            interval = seconds
        }
        // Throttle rather than debounce: a stream of events must not starve autosave.
        guard seconds > 0, timer == nil else { return }
        timer = Task.startUnstructured { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }
            self.timer = nil
            // Retry even if no AX events arrive before the grace period expires.
            if self.waitingForLateWindows {
                self.schedule()
            } else {
                self.saveIfSafe()
            }
        }
    }

    private func saveIfSafe() {
        guard started, enabled, complete, !isRestoring, !waitingForLateWindows,
              refreshing == 0, currentlyManipulatedWithMouseWindowId == nil,
              !isLocked(), Self.displaysReady(globalUnsortedMonitorInfos),
              let snapshot = SessionLayout.capture(identify: identify) else { return }
        writer.submit(snapshot)
    }

    static func displaysReady(_ screens: [MonitorInfo]) -> Bool {
        let monitors = Monitor.all
        return !screens.isEmpty && monitors.count == screens.count && screens.allSatisfy { screen in
            screen.visibleRect.width > 0 && screen.visibleRect.height > 0 && monitors.contains { monitor in
                let info = monitor.info
                return info.name == screen.name && info.rect.topLeftCorner == screen.rect.topLeftCorner &&
                    info.rect.size == screen.rect.size && info.visibleRect.topLeftCorner == screen.visibleRect.topLeftCorner &&
                    info.visibleRect.size == screen.visibleRect.size
            }
        }
    }

    func quit() {
        guard !stopped else { return }
        timer?.cancel()
        timer = nil
        saveIfSafe()
        stopped = true
        writer.drain()
    }
}
