import AppKit
import Common
import Foundation
import os

let signposter = OSSignposter(subsystem: aeroSpaceAppId, category: .pointsOfInterest)

let myPid = NSRunningApplication.current.processIdentifier
let lockScreenAppBundleId = "com.apple.loginwindow" // #lockscreen

@MainActor private var terminationSignalSources: [DispatchSourceSignal] = []

@MainActor
private func interceptTermination(_ sig: Int32) {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler { MainActor.assumeIsolated { quitApp() } }
    source.resume()
    terminationSignalSources.append(source)
}

@MainActor
func initTerminationHandler() {
    unsafe _terminationHandler = AppServerTerminationHandler()
    NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { terminationHandler?.beforeTermination(isDie: false) }
    }
    interceptTermination(SIGTERM)
    interceptTermination(SIGINT)
}

@MainActor
func windowsToRestoreOnTermination<W: Window>(_ windows: some Sequence<W>) -> [W] {
    // macOS popups such as desktop widgets are registered but excluded from layout.
    // Avoid walking parents here because windows may be unbound during crash recovery.
    let popups = macosPopupWindowsContainer.allLeafWindowsRecursive.toSet()
    return windows.filter { !popups.contains($0) }
}

private struct AppServerTerminationHandler: TerminationHandler {
    @MainActor
    func beforeTermination(isDie: Bool) {
        for window in windowsToRestoreOnTermination(MacWindow.allWindowsMap.values) {
            let monitor = window.macApp.getAxRectForTermination(window.windowId)?.center.monitorApproximation ?? mainMonitorInfo
            let monitorVisibleRect = monitor.visibleRect
            let windowSize = window.lastFloatingSize ?? CGSize(width: monitorVisibleRect.width, height: monitorVisibleRect.height)
            let point = Point(
                x: (monitorVisibleRect.width - windowSize.width) / 2,
                y: (monitorVisibleRect.height - windowSize.height) / 2,
            )
            window.macApp.setAxFrameForTermination(window.windowId, point, windowSize)
        }
        // After restoring the windows because the tree may be broken during die, and saving it may die again
        savePersistedWorld(isDie: isDie)
        if isDebug {
            let semaphore = DispatchSemaphore(value: 0)
            // Use Task.detached to avoid inheriting @MainActor.
            // If @MainActor was inherited, it would cause a deadlock
            Task.detached {
                await toggleReleaseServerIfDebug(.on)
                semaphore.signal()
            }
            semaphore.wait()
        }
    }
}

@MainActor func restartApp() -> Never {
    let bundle = Bundle.main.bundleURL
    if bundle.pathExtension == "app" {
        // `open` merely activates the app if it's still running. Wait for this process to exit first
        let script = "while /bin/kill -0 \"$0\" 2> /dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open \"$1\""
        _ = try? Process.run(URL(filePath: "/bin/sh"), arguments: ["-c", script, String(myPid), bundle.path])
    }
    quitApp()
}

@MainActor func quitApp() -> Never {
    NSApplication.shared.terminate(nil)
    die("Unreachable code")
}

extension String {
    func copyToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(self, forType: .string)
    }
}

func - (a: Point, b: Point) -> Point {
    Point(x: a.x - b.x, y: a.y - b.y)
}

func + (a: Point, b: Point) -> Point {
    Point(x: a.x + b.x, y: a.y + b.y)
}

extension Point {
    func distance(toOuterFrame rect: Rect) -> CGFloat {
        // Subtract 1 from maxX/maxY because the right/bottom bounds are
        // exclusive.
        let dx = max(rect.minX - x, 0, x - (rect.maxX - 1))
        let dy = max(rect.minY - y, 0, y - (rect.maxY - 1))
        return Point(x: dx, y: dy).vectorLength
    }

    func coerce(in rect: Rect) -> Point? {
        guard let xRange = rect.minX.until(incl: rect.maxX - 1) else { return nil }
        guard let yRange = rect.minY.until(incl: rect.maxY - 1) else { return nil }
        return Point(x: x.coerce(in: xRange), y: y.coerce(in: yRange))
    }

    func addingXOffset(_ offset: CGFloat) -> Point { Point(x: x + offset, y: y) }
    func addingYOffset(_ offset: CGFloat) -> Point { Point(x: x, y: y + offset) }
    func addingOffset(_ orientation: Orientation, _ offset: CGFloat) -> Point { orientation == .h ? addingXOffset(offset) : addingYOffset(offset) }

    func getProjection(_ orientation: Orientation) -> Double { orientation == .h ? x : y }

    var vectorLength: CGFloat { sqrt(x * x + y * y) }

    var monitorApproximation: MonitorInfo { globalUnsortedMonitorInfos.minByOrDie { distance(toOuterFrame: $0.rect) } }
}

extension CGFloat {
    func div(_ denominator: Int) -> CGFloat? {
        denominator == 0 ? nil : self / CGFloat(denominator)
    }

    func coerce(in range: ClosedRange<CGFloat>) -> CGFloat {
        switch true {
            case self > range.upperBound: range.upperBound
            case self < range.lowerBound: range.lowerBound
            default: self
        }
    }
}

#if DEBUG
    let isDebug = true
#else
    let isDebug = false
#endif
