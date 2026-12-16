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

    @concurrent
    static func read(_ file: URL) async -> SessionLayout? {
        guard let data = try? Data(contentsOf: file), data.count <= 8 * 1024 * 1024 else { return nil }
        guard let layout = try? JSONDecoder().decode(SessionLayout.self, from: data), layout.isValid else { return nil }

        return layout
    }

    @discardableResult
    func submit(_ snapshot: SessionLayout) -> Bool {
        guard snapshot != submitted, snapshot.isValid else { return false }

        submitted = snapshot
        queue.async { [file] in
            do {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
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

    private enum Phase { case starting, running, stopped }

    private let file: URL
    private let writer: SessionWriter
    private let identify: @MainActor (Window) -> SessionIdentity?
    private let isLocked: @MainActor () -> Bool

    private var phase = Phase.starting
    private var refreshDepth = 0
    private var scanComplete = false

    private var pendingLayout: SessionLayout?
    private var unmatched = [SessionIdentity: (workspace: String, entry: SessionLayout.Entry)]()
    private var lateWindowDeadline: ContinuousClock.Instant?

    private var timer: Task<Void, Never>?
    private var interval = 0

    var isRestoring: Bool { pendingLayout != nil }
    var canRetry: Bool { phase == .running && isRestoring }

    init(
        file: URL,
        identify: @escaping @MainActor (Window) -> SessionIdentity? = SessionIdentity.identify,
        isLocked: @escaping @MainActor () -> Bool = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == lockScreenAppBundleId
        },
    ) {
        self.identify = identify
        self.isLocked = isLocked
        self.file = file
        self.writer = SessionWriter(file: file)
    }

    private var enabled: Bool {
        config.restoreLayoutOnStartup && !serverArgs.isReadOnly && TrayMenuModel.shared.isEnabled && phase != .stopped
    }

    func prepare() async {
        guard enabled, let layout = await SessionWriter.read(file) else { return }

        pendingLayout = layout
        for workspace in layout.monitors.lazy.flatMap(\.workspaces) {
            for id in workspace.windowIds {
                guard let entry = layout.windows[id] else { continue }
                unmatched[entry.identity] = (workspace.name, entry)
            }
        }
    }

    private func clearRestoreState() {
        pendingLayout = nil
        unmatched.removeAll()
        lateWindowDeadline = nil
    }

    func restoreAtStartup(_ windows: [Window]) -> Bool {
        guard enabled else {
            clearRestoreState()
            return false
        }

        guard let layout = pendingLayout, !isLocked(), Self.displaysReady(globalUnsortedMonitorInfos) else {
            return false
        }

        let restored = layout.restore(windows, identify: identify)
        guard restored || scanComplete else { return false }

        // AX can miss windows even on a successful scan. Keep only the missing
        // entries so that subsequent arrivals never replay the entire tree.
        pendingLayout = nil
        for window in windows {
            if let identity = identify(window) { unmatched[identity] = nil }
        }
        if !unmatched.isEmpty { lateWindowDeadline = .now + .seconds(30) }

        return restored
    }

    // At startup a match is restored with its workspace. Later, move just this window.
    func handleDetectedWindow(_ window: Window) -> Bool {
        guard !unmatched.isEmpty, enabled, window.nodeWorkspace != nil, let identity = identify(window) else {
            return false
        }

        if isRestoring { return unmatched[identity] != nil }
        guard waitingForLateWindows, let saved = unmatched.removeValue(forKey: identity) else { return false }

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
        guard phase == .starting else { return }

        phase = .running
        scheduleAutosave()
    }

    func beginRefresh() { refreshDepth += 1 }

    func endRefresh() {
        refreshDepth -= 1
        if refreshDepth == 0 { scheduleAutosave() }
    }

    func didScanWindows(complete: Bool) {
        scanComplete = complete
        if let lateWindowDeadline, .now >= lateWindowDeadline {
            clearRestoreState()
        }
    }

    private var waitingForLateWindows: Bool {
        guard let lateWindowDeadline else { return false }
        return !unmatched.isEmpty && .now < lateWindowDeadline
    }

    private func scheduleAutosave() {
        guard phase == .running else { return }

        let seconds = enabled ? config.layoutAutosaveInterval : 0
        if seconds == 0 { clearRestoreState() }

        if interval != seconds {
            timer?.cancel()
            timer = nil
            interval = seconds
        }

        // Keep the first deadline even during a continuous stream of refreshes.
        guard seconds > 0, timer == nil else { return }

        timer = Task.startUnstructured { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard let self else { return }

            self.timer = nil

            // Retry even if no AX events arrive before the grace period expires.
            if self.waitingForLateWindows {
                self.scheduleAutosave()
            } else {
                self.saveIfSafe()
            }
        }
    }

    private func saveIfSafe() {
        guard phase == .running, enabled, scanComplete, refreshDepth == 0 else { return }
        guard !isRestoring, !waitingForLateWindows, currentlyManipulatedWithMouseWindowId == nil else { return }
        guard !isLocked(), Self.displaysReady(globalUnsortedMonitorInfos) else { return }
        guard let snapshot = SessionLayout.capture(identify: identify) else { return }

        writer.submit(snapshot)
    }

    static func displaysReady(_ screens: [MonitorInfo]) -> Bool {
        let monitors = Monitor.all
        guard !screens.isEmpty, monitors.count == screens.count else { return false }

        return screens.allSatisfy { screen in
            guard screen.visibleRect.width > 0, screen.visibleRect.height > 0 else { return false }

            return monitors.contains { monitor in
                let info = monitor.info
                return info.name == screen.name &&
                    info.rect.topLeftCorner == screen.rect.topLeftCorner &&
                    info.rect.size == screen.rect.size &&
                    info.visibleRect.topLeftCorner == screen.visibleRect.topLeftCorner &&
                    info.visibleRect.size == screen.visibleRect.size
            }
        }
    }

    func quit() {
        guard phase != .stopped else { return }

        timer?.cancel()
        timer = nil
        saveIfSafe()

        phase = .stopped
        writer.drain()
    }
}
