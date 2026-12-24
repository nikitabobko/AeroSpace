import AppKit
import Common
import Darwin
import Foundation

struct OnDiskUpdate: Equatable, Sendable {
    let newVersion: String?

    var menuItemTitle: String {
        switch newVersion {
            case let version?: "Restart \(aeroSpaceAppName) to apply update (v\(version))"
            case nil: "Restart \(aeroSpaceAppName) to apply update"
        }
    }
}

// periphery:ignore - Equatable
struct ExecutableFileId: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let mtimeSec: Int
    let mtimeNsec: Int
}

struct BundleSnapshot: Equatable, Sendable {
    let shortVersion: String?
    // periphery:ignore - Equatable
    let executableId: ExecutableFileId
}

private struct BundleInfoPlist: Decodable {
    let executable: String?
    let shortVersion: String?

    enum CodingKeys: String, CodingKey {
        case executable = "CFBundleExecutable"
        case shortVersion = "CFBundleShortVersionString"
    }
}

private struct InspectedBundle {
    let snapshot: BundleSnapshot
    let executableUrl: URL
    let infoPlistUrl: URL
}

func readBundleSnapshot(bundleUrl: URL) -> BundleSnapshot? {
    inspectBundle(at: bundleUrl)?.snapshot
}

private func inspectBundle(at bundleUrl: URL) -> InspectedBundle? {
    let infoPlistUrl = bundleUrl.appending(path: "Contents/Info.plist")
    guard let plistData = try? Data(contentsOf: infoPlistUrl),
          let plist = try? PropertyListDecoder().decode(BundleInfoPlist.self, from: plistData),
          let executableName = plist.executable?.takeIf({ !$0.isEmpty && !$0.contains("/") })
    else { return nil }

    let executableUrl = bundleUrl.appending(path: "Contents/MacOS").appending(component: executableName)
    guard let executableId = readExecutableFileId(url: executableUrl) else { return nil }
    let shortVersion = plist.shortVersion?.takeIf { !$0.isEmpty }
    return InspectedBundle(
        snapshot: BundleSnapshot(shortVersion: shortVersion, executableId: executableId),
        executableUrl: executableUrl,
        infoPlistUrl: infoPlistUrl,
    )
}

private func readExecutableFileId(url: URL) -> ExecutableFileId? {
    var st = stat()
    guard unsafe stat(url.path, &st) == 0 else { return nil }
    guard (st.st_mode & S_IFMT) == S_IFREG else { return nil }
    return ExecutableFileId(
        device: UInt64(bitPattern: Int64(st.st_dev)),
        inode: UInt64(st.st_ino),
        size: Int64(st.st_size),
        mtimeSec: st.st_mtimespec.tv_sec,
        mtimeNsec: st.st_mtimespec.tv_nsec,
    )
}

func detectOnDiskUpdate(initial: BundleSnapshot, current: BundleSnapshot?) -> OnDiskUpdate? {
    guard let current, current != initial else { return nil }
    let newVersion = current.shortVersion != initial.shortVersion ? current.shortVersion : nil
    return OnDiskUpdate(newVersion: newVersion)
}

func relaunchOpenArguments(bundlePath: String, serverArgs: ServerArgs) -> [String] {
    var forwardedArgs: [String] = []
    if let configLocation = serverArgs.configLocation {
        forwardedArgs += ["--config-path", configLocation]
    }
    if serverArgs.isReadOnly {
        forwardedArgs.append("--read-only")
    }
    return forwardedArgs.isEmpty ? [bundlePath] : [bundlePath, "--args"] + forwardedArgs
}

func relaunchScriptArguments(pid: pid_t, bundlePath: String, serverArgs: ServerArgs) -> [String] {
    // Wait up to 10s (100 * 0.1s) for the current PID to exit before opening the updated bundle,
    // otherwise LaunchServices activates the still-running process instead of launching the new one.
    let script = """
        trap '' HUP
        pid="$1"
        shift
        i=0
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 100 ]; do
            sleep 0.1
            i=$((i + 1))
        done
        if ! kill -0 "$pid" 2>/dev/null; then
            exec /usr/bin/open "$@"
        fi
        """
    return ["-c", script, "_", "\(pid)"] + relaunchOpenArguments(bundlePath: bundlePath, serverArgs: serverArgs)
}

private struct FileDescriptorWatcher: ~Copyable {
    private let source: DispatchSourceFileSystemObject
    private let fd: Int32

    init?(url: URL, eventMask: DispatchSource.FileSystemEvent, onChange: @escaping @MainActor () -> Void) {
        fd = unsafe open(url.path, O_EVTONLY | O_CLOEXEC)
        if fd < 0 { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: eventMask,
            queue: .main,
        )
        source.setEventHandler { MainActor.checkIsolated { onChange() } }
        source.setCancelHandler { [fd] in close(fd) }
        source.activate()
    }

    deinit {
        source.cancel()
    }
}

private let bundleWatcherDebounceDelay: Duration = .milliseconds(500)
private let incompleteBundleMaxRetries = 10

@MainActor
final class BundleUpdateWatcher {
    let bundleUrl: URL
    private let initialSnapshot: BundleSnapshot
    private let debounceDelay: Duration
    private let onUpdate: @MainActor (OnDiskUpdate?) -> Void

    private var lastObservedSnapshot: BundleSnapshot?
    // periphery:ignore - keep watchers in memory
    private var parentWatcher: FileDescriptorWatcher? = nil
    // periphery:ignore - keep watchers in memory
    private var executableWatcher: FileDescriptorWatcher? = nil
    // periphery:ignore - keep watchers in memory
    private var infoPlistWatcher: FileDescriptorWatcher? = nil
    private var debounceTask: Task<Void, any Error>? = nil

    init?(
        bundleUrl: URL,
        debounceDelay: Duration = bundleWatcherDebounceDelay,
        onUpdate: @escaping @MainActor (OnDiskUpdate?) -> Void,
    ) {
        guard let initial = inspectBundle(at: bundleUrl) else { return nil }
        self.bundleUrl = bundleUrl
        self.initialSnapshot = initial.snapshot
        self.lastObservedSnapshot = initial.snapshot
        self.debounceDelay = debounceDelay
        self.onUpdate = onUpdate

        armParentWatcher()
        armBundleFileWatchers(inspected: initial)
    }

    deinit {
        debounceTask?.cancel()
    }

    func checkNow() {
        debounceTask?.cancel()
        debounceTask = nil
        performCheck(retriesRemaining: 0)
    }

    private func scheduleCheck() {
        debounceTask?.cancel()
        let delay = debounceDelay
        debounceTask = Task.startUnstructured { [weak self] in
            try await Task.sleep(for: delay)
            self?.performCheck(retriesRemaining: incompleteBundleMaxRetries)
        }
    }

    private func performCheck(retriesRemaining: Int) {
        let inspected = inspectBundle(at: bundleUrl)
        let current = inspected?.snapshot
        if current != lastObservedSnapshot {
            lastObservedSnapshot = current
            armBundleFileWatchers(inspected: inspected)
            onUpdate(detectOnDiskUpdate(initial: initialSnapshot, current: current))
        }
        // A non-atomic copy (e.g. `cp -R`) creates the .app directory before copying Info.plist
        // and the executable into it, so parent directory events stop before the bundle is complete.
        if inspected == nil && retriesRemaining > 0 && FileManager.default.fileExists(atPath: bundleUrl.path) {
            let delay = debounceDelay
            debounceTask = Task.startUnstructured { [weak self] in
                try await Task.sleep(for: delay)
                self?.performCheck(retriesRemaining: retriesRemaining - 1)
            }
        }
    }

    private func armParentWatcher() {
        let parentUrl = bundleUrl.deletingLastPathComponent()
        parentWatcher = FileDescriptorWatcher(
            url: parentUrl,
            eventMask: [.write, .delete, .rename, .revoke],
        ) { [weak self] in
            self?.scheduleCheck()
        }
    }

    private func armBundleFileWatchers(inspected: InspectedBundle?) {
        executableWatcher = nil
        infoPlistWatcher = nil
        guard let inspected else { return }
        let mask: DispatchSource.FileSystemEvent = [.write, .delete, .rename, .revoke]
        executableWatcher = FileDescriptorWatcher(url: inspected.executableUrl, eventMask: mask) { [weak self] in
            self?.scheduleCheck()
        }
        infoPlistWatcher = FileDescriptorWatcher(url: inspected.infoPlistUrl, eventMask: mask) { [weak self] in
            self?.scheduleCheck()
        }
    }
}

@MainActor private var currentBundleUpdateWatcher: BundleUpdateWatcher? = nil

@MainActor
func startBundleUpdateWatcher() {
    if isUnitTest { return }
    let bundleUrl = Bundle.main.bundleURL
    guard bundleUrl.pathExtension == "app" else { return }
    currentBundleUpdateWatcher = BundleUpdateWatcher(bundleUrl: bundleUrl) { update in
        TrayMenuModel.shared.onDiskUpdate = update
    }
}

@MainActor
func checkForOnDiskUpdate() {
    currentBundleUpdateWatcher?.checkNow()
}

@MainActor
func restartApp() {
    guard let bundleUrl = currentBundleUpdateWatcher?.bundleUrl else { return }
    guard readBundleSnapshot(bundleUrl: bundleUrl) != nil else {
        checkForOnDiskUpdate()
        return
    }
    // Run Quit cleanup before starting the 10s relaunch waiter so slow AX calls
    // across open windows cannot exhaust the waiter timeout before exit.
    terminationHandler?.beforeTermination()
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = relaunchScriptArguments(pid: myPid, bundlePath: bundleUrl.path, serverArgs: serverArgs)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else {
        scheduleCancellableCompleteRefreshSession(.menuBarButton)
        return
    }
    terminateApp()
}
