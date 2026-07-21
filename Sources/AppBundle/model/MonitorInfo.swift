import AppKit
import Common

struct MonitorInfo: AeroAny {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool

    var height: CGFloat { rect.height }
    var width: CGFloat { rect.width }
}

// Note to myself: Don't use NSScreen.main, it's garbage
// 1. The name is misleading, it's supposed to be called "focusedScreen"
// 2. It's inaccurate because NSScreen.main doesn't work correctly from NSWorkspace.didActivateApplicationNotification &
//    kAXFocusedWindowChangedNotification callbacks.
extension NSScreen {
    fileprivate func toMonitorInfo(monitorAppKitNsScreenScreensId: Int, mainMonitorHeight: CGFloat) -> MonitorInfo {
        MonitorInfo(
            monitorAppKitNsScreenScreensId: monitorAppKitNsScreenScreensId,
            name: localizedName,
            rect: rect(mainMonitorHeight: mainMonitorHeight),
            visibleRect: visibleRect(mainMonitorHeight: mainMonitorHeight),
            isMain: isMainScreen,
        )
    }

    fileprivate var isMainScreen: Bool {
        frame.minX == 0 && frame.minY == 0
    }

    /// The property is a replacement for Apple's crazy ``frame``
    ///
    /// - For ``MacWindow.topLeftCorner``, (0, 0) is main screen top left corner, and positive y-axis goes down.
    /// - For ``frame``, (0, 0) is main screen bottom left corner, and positive y-axis goes up (which is crazy).
    ///
    /// The property "normalizes" ``frame``
    fileprivate func rect(mainMonitorHeight: CGFloat) -> Rect { frame.withYAxisFlipped(mainMonitorHeight: mainMonitorHeight) }

    /// Same as ``rect`` but for ``visibleFrame``
    fileprivate func visibleRect(mainMonitorHeight: CGFloat) -> Rect { visibleFrame.withYAxisFlipped(mainMonitorHeight: mainMonitorHeight) }
}

private let testMonitorInfoRect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
private let testMonitorInfo = MonitorInfo(
    monitorAppKitNsScreenScreensId: 1,
    name: "Test Monitor",
    rect: testMonitorInfoRect,
    visibleRect: testMonitorInfoRect,
    isMain: true,
)

var mainMonitorInfo: MonitorInfo {
    if isUnitTest { return testMonitorInfo }
    let screens = NSScreen.screens
    // Fallback: If main screen can't be found (e.g., during display reconfiguration),
    // return screens.first or testMonitor to avoid crash
    let screen = screens.withIndex.singleOrNil(where: \.value.isMainScreen) ?? screens.first.map { (0, $0) }
    guard let screen else { return testMonitorInfo }
    return screen.value.toMonitorInfo(
        monitorAppKitNsScreenScreensId: screen.index + 1,
        mainMonitorHeight: screen.value.frame.height,
    )
}

var globalUnsortedMonitorInfos: [MonitorInfo] {
    if isUnitTest {
        return [testMonitorInfo]
    } else {
        let mainMonitorInfo = mainMonitorInfo
        return NSScreen.screens.enumerated().map {
            $0.element.toMonitorInfo(monitorAppKitNsScreenScreensId: $0.offset + 1, mainMonitorHeight: mainMonitorInfo.height)
        }
    }
}

var globalSortedMonitorInfos: [MonitorInfo] {
    globalUnsortedMonitorInfos.sortedBy([\.rect.minX, \.rect.minY])
}

extension MonitorInfo {
    @MainActor var visibleWorkspace: WorkspaceHandle { // todo revisit this API
        let monitorIndex = globalWorld.monitorIndexOrRearrange(for: self).orDie()
        return WorkspaceHandle.getUnregistered(globalWorld.getVisibleWorkspaceOrCreate(monitorIndex: monitorIndex).name)
    }

    @MainActor func setVisibleWorkspace(_ workspace: WorkspaceHandle) -> Bool {
        guard let monitorIndex = globalWorld.monitorIndexOrRearrange(for: self) else { return false }
        return globalWorld.setVisibleWorkspace(workspace.name, monitorIndex: monitorIndex)
    }

    @MainActor func bindWorkspace(_ workspace: WorkspaceHandle) -> Bool {
        guard let monitorIndex = globalWorld.monitorIndexOrRearrange(for: self) else { return false }
        return globalWorld.bindWorkspace(workspace.name, toMonitorAt: monitorIndex)
    }
}

// The returned workspace must be invisible and it must belong to the requested monitor
@MainActor func getStubWorkspace(for monitor: MonitorInfo) -> WorkspaceHandle { // todo revisit this API
    let monitorIndex = globalWorld.monitorIndexOrRearrange(for: monitor).orDie()
    return WorkspaceHandle.getUnregistered(globalWorld.getStubWorkspaceOrCreate(monitorIndex: monitorIndex).name)
}
