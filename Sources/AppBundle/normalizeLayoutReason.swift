@MainActor func normalizeLayoutReason() async throws {
    for workspace in WorkspaceHandle.all {
        let windows: [WindowHandle] = workspace.allLeafWindowsRecursive
        try await _normalizeLayoutReason(workspace: workspace, windows: windows)
    }
    try await _normalizeLayoutReason(workspace: globalFocus.workspace, windows: globalWorld.minimizedWindows.windowIds.compactMap { WindowHandle.get(byId: $0) })
    try await validateStillPopups()
}

@MainActor private func validateStillPopups() async throws {
    for windowId in globalWorld.popupWindows.windowIds {
        guard let popup = WindowHandle.get(byId: windowId)?.asMacWindowHandle() else { continue }
        let windowLevel = try await getWindowLevel(for: popup.windowId, .cancellable)
        if try await popup.isWindowHeuristic(windowLevel, .cancellable) {
            try await popup.relayoutWindow(on: globalFocus.workspace, .cancellable)
            await tryOnWindowDetected(popup)
        }
    }
}

@MainActor private func _normalizeLayoutReason(workspace: WorkspaceHandle, windows: [WindowHandle]) async throws {
    for window in windows {
        let isMacosFullscreen = try await window.isMacosFullscreen(.cancellable)
        let isMacosMinimized = try await (!isMacosFullscreen).andAsync { @MainActor @Sendable in try await window.isMacosMinimized(.cancellable) }
        let isMacosWindowOfHiddenApp = !isMacosFullscreen && !isMacosMinimized &&
            !config.automaticallyUnhideMacosHiddenApps && window.macAppUnsafe.nsApp.isHidden
        switch window.layoutReason {
            case .standard:
                guard let locationKind = window.location?.kind else { continue }
                switch true {
                    case isMacosFullscreen:
                        window.layoutReason = .macos(prevParentKind: locationKind)
                        globalWorld.bindWindow(window.windowId, to: .macosFullscreen(workspace: workspace.name))
                    case isMacosMinimized:
                        window.layoutReason = .macos(prevParentKind: locationKind)
                        globalWorld.bindWindow(window.windowId, to: .minimized)
                    case isMacosWindowOfHiddenApp:
                        window.layoutReason = .macos(prevParentKind: locationKind)
                        globalWorld.bindWindow(window.windowId, to: .macosHiddenApp(workspace: workspace.name))
                    default: break
                }
            case .macos(let prevParentKind):
                if !isMacosFullscreen && !isMacosMinimized && !isMacosWindowOfHiddenApp {
                    try await exitMacOsNativeUnconventionalState(window: window, prevParentKind: prevParentKind, workspace: workspace, .cancellable)
                }
        }
    }
}

@MainActor func exitMacOsNativeUnconventionalState(
    window: WindowHandle,
    prevParentKind: WindowLocation.Kind,
    workspace: WorkspaceHandle,
    _ cm: CancellationMode,
) async throws {
    window.layoutReason = .standard
    switch prevParentKind {
        case .floating:
            window.bindAsFloatingWindow(to: workspace)
        case .tiling:
            try await window.relayoutWindow(on: workspace, cm, forceTile: true)
        case .popup: // Since the window was minimized/fullscreened it was mistakenly detected as popup. Relayout the window
            try await window.relayoutWindow(on: workspace, cm)
        case .minimized, .macosFullscreen, .macosHiddenApp: // wtf case, should never be possible. But If encounter it, let's just re-layout window
            try await window.relayoutWindow(on: workspace, cm)
    }
}
