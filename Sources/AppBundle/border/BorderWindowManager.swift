import AppKit
import Common
import QuartzCore

@MainActor
final class BorderWindowManager {
    private static let fastSyncDelayMs = 16

    static let shared: BorderWindowManager = BorderWindowManager(
        host: isUnitTest ? NoOpBorderOverlayHost() : AppKitBorderOverlayHost(),
    )

    private struct OnScreenWindowInfo {
        let bounds: CGRect
        let layer: Int
    }

    private let host: any BorderOverlayHost
    private var currentSpecs: [UInt32: BorderRenderSpec] = [:]
    private var fastSyncWorkItem: DispatchWorkItem? = nil

    init(host: any BorderOverlayHost) {
        self.host = host
    }

    func syncBorders() {
        if isUnitTest { return }
        cancelPendingFastSync()
        guard TrayMenuModel.shared.isEnabled, config.border.enabled else {
            if !currentSpecs.isEmpty {
                hideAll()
            }
            return
        }

        let onScreenWindows = Self.queryOnScreenWindows()
        let screens = NSScreen.screens
        let primaryScreenHeight = screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? screens.first?.frame.height
            ?? CGDisplayBounds(CGMainDisplayID()).height
        let focusedWindowId: UInt32? = (globalFocus.windowOrNil as? MacWindow)
            .flatMap { $0.macApp.nativeWindowId(of: $0.windowId) }

        var snapshots: [BorderWindowSnapshot] = []
        var seenWindowIds: Set<UInt32> = []

        for monitorInfo in globalUnsortedMonitorInfos {
            let workspace = monitorInfo.visibleWorkspace
            let resolvedBorder = ResolvedBorder(border: config.border, monitor: monitorInfo)
            if !resolvedBorder.isActive { continue }

            let activeFullscreenWindow = workspace.rootTilingContainer.mostRecentWindowRecursive?
                .takeIf { $0.isFullscreen }
            let candidateWindows = workspace.rootTilingContainer.allLeafWindowsRecursive + workspace.floatingWindows

            for window in candidateWindows {
                guard let macWindow = window as? MacWindow else { continue }
                guard macWindow.lifeStatus == .alive else { continue }
                guard !macWindow.isHiddenInCorner else { continue }
                guard !macWindow.macApp.nsApp.isHidden, !macWindow.macApp.nsApp.isTerminated else { continue }

                switch macWindow.windowParentCases {
                    case .tilingContainer, .floatingWindowsContainer:
                        break
                    case .macosMinimizedWindowsContainer,
                         .macosFullscreenWindowsContainer,
                         .macosPopupWindowsContainer,
                         .macosHiddenAppsWindowsContainer,
                         nil:
                        continue
                }

                guard let nativeId = macWindow.macApp.nativeWindowId(of: macWindow.windowId) else { continue }
                guard seenWindowIds.insert(nativeId).inserted else { continue }
                guard let onScreen = onScreenWindows[nativeId] else { continue }

                let isFullscreen = window === activeFullscreenWindow
                let isOccluded = Self.isWindowOccluded(window, activeFullscreenWindow: activeFullscreenWindow)
                let scale = Self.backingScaleFactor(
                    forCGFrame: onScreen.bounds,
                    screens: screens,
                    primaryScreenHeight: primaryScreenHeight,
                )

                snapshots.append(BorderWindowSnapshot(
                    windowId: nativeId,
                    actualFrameCG: onScreen.bounds,
                    isFocused: nativeId == focusedWindowId,
                    isFullscreen: isFullscreen,
                    isOccluded: isOccluded,
                    windowLevel: onScreen.layer,
                    border: resolvedBorder,
                    backingScaleFactor: scale,
                ))
            }
        }

        sync(
            snapshots: snapshots,
            primaryScreenHeight: primaryScreenHeight,
            focusedWindowId: focusedWindowId,
        )
    }

    func sync(
        snapshots: [BorderWindowSnapshot],
        primaryScreenHeight: CGFloat,
        focusedWindowId: UInt32?,
    ) {
        let nextSpecs = BorderPlanner.plan(
            snapshots: snapshots,
            primaryScreenHeight: primaryScreenHeight,
        )
        let diff = BorderReconciler.diff(
            previous: currentSpecs,
            next: nextSpecs,
        )
        currentSpecs = nextSpecs

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        for windowId in diff.remove {
            host.remove(windowId: windowId)
        }
        for spec in diff.upsert {
            host.apply(spec: spec)
        }
        if let focusedWindowId, let focusedSpec = nextSpecs[focusedWindowId] {
            host.ensureOrderedAbove(windowId: focusedWindowId, windowLevel: focusedSpec.windowLevel)
        }
    }

    func scheduleFastSync() {
        if isUnitTest { return }
        guard TrayMenuModel.shared.isEnabled, config.border.enabled else { return }
        if fastSyncWorkItem != nil { return }
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.fastSyncWorkItem = nil
                self.syncBorders()
            }
        }
        fastSyncWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(Self.fastSyncDelayMs),
            execute: workItem,
        )
    }

    func hideAll() {
        cancelPendingFastSync()
        currentSpecs.removeAll(keepingCapacity: true)
        host.removeAll()
    }

    func teardown() {
        cancelPendingFastSync()
        currentSpecs.removeAll()
        host.teardown()
    }

    private func cancelPendingFastSync() {
        fastSyncWorkItem?.cancel()
        fastSyncWorkItem = nil
    }

    private static func queryOnScreenWindows() -> [UInt32: OnScreenWindowInfo] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let cfArray = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [CFDictionary] else {
            return [:]
        }
        var result: [UInt32: OnScreenWindowInfo] = [:]
        result.reserveCapacity(cfArray.count)
        for elem in cfArray {
            let dict = elem as NSDictionary
            guard let windowIdNumber = dict[kCGWindowNumber] as? NSNumber,
                  let windowLayerNumber = dict[kCGWindowLayer] as? NSNumber,
                  let boundsDict = dict[kCGWindowBounds] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else {
                continue
            }
            result[windowIdNumber.uint32Value] = OnScreenWindowInfo(
                bounds: bounds,
                layer: windowLayerNumber.intValue,
            )
        }
        return result
    }

    private static func isWindowOccluded(_ window: Window, activeFullscreenWindow: Window?) -> Bool {
        if window.isFloating { return false }
        if let activeFullscreenWindow, window !== activeFullscreenWindow {
            return true
        }
        if config.accordionPadding != 0 { return false }
        var node: TreeNode = window
        while let parent = node.parent as? TilingContainer {
            if parent.layout == .accordion && parent.mostRecentInhabitedChild !== node {
                return true
            }
            node = parent
        }
        return false
    }

    private static func backingScaleFactor(
        forCGFrame frameCG: CGRect,
        screens: [NSScreen],
        primaryScreenHeight: CGFloat,
    ) -> CGFloat {
        let appKitRect = BorderGeometry.cgToAppKit(frameCG, primaryScreenHeight: primaryScreenHeight)
        let center = CGPoint(x: appKitRect.midX, y: appKitRect.midY)
        if let matching = screens.first(where: { $0.frame.contains(center) }) {
            return matching.backingScaleFactor > 0 ? matching.backingScaleFactor : 1.0
        }
        var bestScreen: NSScreen? = nil
        var bestArea: CGFloat = 0
        for screen in screens {
            let intersection = screen.frame.intersection(appKitRect)
            if !intersection.isNull {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestScreen = screen
                }
            }
        }
        let scale = bestScreen?.backingScaleFactor ?? screens.first?.backingScaleFactor ?? 1.0
        return scale > 0 ? scale : 1.0
    }
}
