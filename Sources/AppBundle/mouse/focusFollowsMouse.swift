import AppKit

@MainActor private var focusFollowsMouseMonitor: Any? = nil
@MainActor private var focusFollowsTask: Task<(), any Error>? = nil

// todo: bug: focus-follows-mouse doesn't work with native fullscreen apps # empty
@MainActor func syncFocusFollowsMouse(_ config: Config) {
    if config.focusFollowsMouse.enabled == (focusFollowsMouseMonitor != nil) {
        return
    }

    if !config.focusFollowsMouse.enabled {
        NSEvent.removeMonitor(focusFollowsMouseMonitor.orDie())
        focusFollowsMouseMonitor = nil
        focusFollowsTask?.cancel()
        focusFollowsTask = nil
        return
    }

    // Interestingly, this callback seems to not fire when the mouse is down which is good,
    // because this is how I want it to work for windows/tabs/files dragging
    focusFollowsMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { @MainActor event in
        let location = event.locationInWindow.withYAxisFlipped
        focusFollowsTask?.cancel()
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        focusFollowsTask = Task.startUnstructured { @MainActor in
            try checkCancellation()
            guard let windowId = try await getWindowUnderMouse(location) else { return }
            try checkCancellation()

            if monitors.allSatisfy({ monitor in !monitor.visibleRect.contains(location) }) { return }

            guard let window = MacWindow.allWindowsMap[windowId] else { return }
            switch window.windowParentCases {
                case .floatingWindowsContainer: break
                case .macosFullscreenWindowsContainer: break
                case .tilingContainer: break

                case .macosHiddenAppsWindowsContainer: throw CancellationError()
                case .macosMinimizedWindowsContainer: throw CancellationError()
                case .macosPopupWindowsContainer: throw CancellationError()
                case .unbound: throw CancellationError()
            }

            try await runLightSession(.focusFollowsMouse, token) {
                _ = window.focusWindow()
            }

            // let macApp = MacApp.getOrRegister(NSRunningApplication.init(processIdentifier: axWindow?.pid()))
            //
            //
            // //NSWorkspace.shared.runn
            // let macApp = MacApp.getOrRegister(NSRunningApplication.init(processIdentifier: pid_t))
            // MacWindow.getOrRegister(windowId:)
            // try checkCancellation()
            // let workspace = location.monitorApproximation.activeWorkspace
            // var window: Window? = nil
            // for child in workspace.floatingWindowsContainer.mruChildren {
            //     try checkCancellation()
            //     guard let child = child as? Window else { continue }
            //     guard let rect = try await child.getAxRect(.cancellable) else { continue }
            //     if rect.contains(location) {
            //         window = child
            //         break
            //     }
            // }
            // if window == nil {
            //     window = location.findWindowRecursively(in: workspace.rootTilingContainer, virtual: false, fullscreenCoversAll: true)
            // }
            // if let window {
            //     let nativeFocusedWindow = try await getNativeFocusedWindow(.cancellable)
            //     if nativeFocusedWindow?.app.pid == pidUnderMouse {
            //     }
            //     try await runLightSession(.focusFollowsMouse, token, nativeFocusedWindow: nativeFocusedWindow) {
            //         c.nativeFocusedWindow?.windowId
            //         _ = window.focusWindow()
            //         window.nativeFocus()
            //     }
            // }
        }
    }
}

@concurrent private nonisolated func getWindowUnderMouse(_ location: CGPoint) async throws -> CGWindowID? {
    let systemwide = AXUIElementCreateSystemWide()
    var element: AXUIElement?
    if unsafe AXUIElementCopyElementAtPosition(systemwide, Float(location.x), Float(location.y), &element) != .success {
        return nil
    }
    return element?.containingWindowId()
}
