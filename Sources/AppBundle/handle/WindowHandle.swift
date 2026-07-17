import AppKit
import Common

open class WindowHandle: Hashable, AeroAny {
    let windowId: WindowId
    let app: any AbstractApp
    var lastFloatingSize: CGSize?
    var isFullscreen: Bool = false
    var noOuterGapsInFullscreen: Bool = false
    var layoutReason: LayoutReason = .standard
    // Usages:
    // - resize with mouse
    // - makeFloatingWindowsSeenAsTiling in focus command
    var lastAppliedLayoutVirtualRect: Rect? = nil  // as if inner gaps were always zero
    // Usages:
    // - resize with mouse
    // - drag window with mouse
    // - move-mouse command
    // - focus-follows-mouse
    var lastAppliedLayoutPhysicalRect: Rect? = nil // with real inner gaps

    init(id: WindowId, _ app: any AbstractApp, lastFloatingSize: CGSize?) {
        self.windowId = id
        self.app = app
        self.lastFloatingSize = lastFloatingSize
    }

    /// Registry for windows in unit tests. Production windows live in MacWindow.allWindowsMap
    @MainActor static var testRegistry: [UInt32: WindowHandle] = [:]

    @MainActor static func get(byId windowId: WindowId) -> WindowHandle? { // todo make non optional
        isUnitTest
            ? testRegistry[windowId]
            : MacWindowHandle.allWindowsMap[windowId]
    }

    nonisolated public static func == (lhs: WindowHandle, rhs: WindowHandle) -> Bool {
        lhs === rhs
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(windowId)
    }

    @MainActor func closeAxWindow() { die("Not implemented") }

    func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { die("Not implemented") }
    func getTitle(_ cm: CancellationMode) async throws -> String { die("Not implemented") }
    func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { false }
    func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { false } // todo replace with enum MacOsWindowNativeState { normal, fullscreen, invisible }
    var isHiddenInCorner: Bool { die("Not implemented") }
    @MainActor func nativeFocus() { die("Not implemented") }
    func getAxRect(_ cm: CancellationMode) async throws -> Rect? { die("Not implemented") }
    func getCenter(_ cm: CancellationMode) async throws -> CGPoint? { try await getAxRect(cm)?.center }

    func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) { die("Not implemented") }
}

struct WindowId: Hashable, Sendable {
    private let id: UInt32

    public static let nullWindowId = WindowId(id: 0)
    @MainActor static var counter: UInt32 = 0
    @MainActor static func next() -> WindowId {
        counter &+= 1
        return .init(id: counter)
    }
}

enum LayoutReason: Equatable {
    case standard
    /// Reason for the cur temp layout is macOS native fullscreen, minimize, or hide
    case macos(prevParentKind: WindowLocation.Kind)
}

extension WindowHandle {
    @MainActor var location: WindowLocation? { world.location(ofWindow: windowId) }

    @MainActor var tilingZipper: WindowZipper? { world.tilingZipper(ofWindow: windowId) }

    /// Also see visualWorkspace
    @MainActor var nodeWorkspace: WorkspaceHandle? {
        location?.workspaceName.map { WorkspaceHandle.getUnregistered($0) }
    }

    /// Also see: nodeWorkspace
    @MainActor var visualWorkspace: WorkspaceHandle? { nodeWorkspace }

    @MainActor var nodeMonitorInfo: MonitorInfo? {
        nodeWorkspace?.workspaceMonitorInfo
    }

    @MainActor var isFloating: Bool { // todo drop. It will be a source of bugs when sticky is introduced
        location?.kind == .floating
    }

    @MainActor func markAsMostRecentChild() {
        world.markAsMostRecent(windowId: windowId)
    }

    @MainActor func bindAsFloatingWindow(to workspace: WorkspaceHandle) {
        world.bindWindow(windowId, to: .floating(workspace: workspace.name))
    }

    func asMacWindowHandle() -> MacWindowHandle { self as! MacWindowHandle }
}
