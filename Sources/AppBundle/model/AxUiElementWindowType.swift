import AppKit

enum AxUiElementWindowType: String {
    case window
    case dialog
    /// Not even a real window
    case popup

    static func new(isWindow: Bool, isDialog: () -> Bool) -> AxUiElementWindowType {
        switch true {
            case !isWindow: .popup
            case isDialog(): .dialog
            default: .window
        }
    }
}

// Covered by tests in ./axDumps in the repo root
extension AxUiElementMock {
    // 'isDialogHeuristic' function name is referenced in the guide
    func isDialogHeuristic(
        _ id: KnownBundleId?,
        _ windowLevel: MacOsWindowLevel?,
    ) -> ResOrTimeout<Bool> {
        // Note: a lot of windows don't have title on startup. So please don't rely on the title

        if id == ._1password && windowLevel != .normalWindow {
            return .succ(true)
        }

        if id == .iphonesimulator {
            return .succ(true)
        }

        // Don't tile:
        // - Chrome cmd+f window ("AXUnknown" value)
        // - login screen (Yes fuck, it's also a window from Apple's API perspective) ("AXUnknown" value)
        // - XCode "Build succeeded" popup
        // - IntelliJ tooltips, context menus, drop downs
        // - macOS native file picker (IntelliJ -> "Open...") (kAXDialogSubrole value)
        //
        // Minimized windows or windows of a hidden app have subrole "AXDialog"
        guard case .succ(let subrole) = getIndividual(Ax.subroleAttr).asResOrTimeout else { return .timeout }
        if subrole != kAXStandardWindowSubrole &&
            id != .qutebrowser // qutebrowser regular window has AXDialog subrole when decorations are disabled
        {
            return .succ(true)
        }
        // Firefox: Picture in Picture window doesn't have minimize button.
        // todo. bug: when firefox shows non-native fullscreen, minimize button is disabled for all other non-fullscreen windows
        if id?.isFirefox == true {
            guard case .succ(let isMinimizeButtonEnabled) = isButtonEnabled(Ax.minimizeButtonAttr) else { return .timeout }
            if !isMinimizeButtonEnabled { return .succ(true) }
        }
        if id == .photoBooth { return .succ(true) }
        if id == .ghostty {
            return isButtonEnabled(Ax.fullscreenButtonAttr).map { !$0 }
                .and { isButtonEnabled(Ax.closeButtonAttr) }
        }
        if id == .rex {
            return getIndividual(Ax.fullscreenButtonAttr).asResOrTimeout.flatMap { fullscreenButton in
                guard let fullscreenButton else { return .succ(true) }
                return fullscreenButton.getIndividual(Ax.enabledAttr).asResOrTimeout.map { $0 != true }
                    .and { isButtonEnabled(Ax.closeButtonAttr) }
            }
        }
        // Heuristic: float windows without fullscreen button (such windows are not designed to be big)
        // - IntelliJ various dialogs (Rebase..., Edit commit message, Settings, Project structure)
        // - Finder copy file dialog
        // - System Settings
        // - Apple logo -> About this Mac
        // - Calculator
        // - Battle.net login dialog
        // Fullscreen button is presented but disabled:
        // - Safari -> Pinterest -> Log in with Google
        // - Kap screen recorder https://github.com/wulkano/Kap
        // - flameshot? https://github.com/nikitabobko/AeroSpace/issues/112
        // - Drata Agent https://github.com/nikitabobko/AeroSpace/issues/134
        guard case .succ(let isFullscreenButtonEnabled) = isButtonEnabled(Ax.fullscreenButtonAttr) else { return .timeout }
        if !isFullscreenButtonEnabled &&
            id != .gimp && // Gimp doesn't show fullscreen button

            // "Drag out" a tab out of Chrome window. Technically, it shouldn't be necessary, but
            // apparently there is some sort of race condition between users releasing mouse up and
            // Chrome reactivating the fullscreen button
            // todo: consider checking for fullscreen cirteria periodically (downside: will affect performance)
            id != .chrome &&

            id != .activityMonitor && // Activity Monitor doesn't show fullscreen button

            // Terminal apps and Emacs have an option to hide their title bars
            id != .alacritty && // ~/.alacritty.toml: window.decorations = "Buttonless"
            id != .kitty && // ~/.config/kitty/kitty.conf: hide_window_decorations titlebar-and-corners
            id != .wezterm &&
            id != .qutebrowser && // :set window.hide_decoration
            id != .iterm2 &&
            id != .emacs &&
            id?.isVscode != true && // "window.nativeFullScreen": false
            id != .steam
        {
            return .succ(true)
        }
        return .succ(false)
    }

    private func isButtonEnabled(_ buttonAttr: Ax.ReadableAttrImpl<any AxUiElementMock>) -> ResOrTimeout<Bool> {
        getIndividual(buttonAttr).asResOrTimeout.flatMap { button in
            button?.getIndividual(Ax.enabledAttr).asResOrTimeout.map { $0 == true } ?? .succ(false)
        }
    }

    /// Alternative name: !isPopup
    ///
    /// Why do we need to filter out non-windows?
    /// - "floating by default" workflow
    /// - It's annoying that the focus command treats these popups as floating windows
    func isWindowHeuristic(
        axApp: AxUiElementMock,
        _ id: KnownBundleId?,
        _ activationPolicy: NSApplication.ActivationPolicy,
        _ windowLevel: MacOsWindowLevel?,
    ) -> ResOrTimeout<Bool> {
        if windowLevel != .normalWindow &&
            // todo: Slowly roll out windowLevel for applications for which we have the appropriate dumps
            (id == .slack || id == .chrome || id?.isFirefox == true || id == .braveBrowser || id == .screenstudio || id == .cleanshotx || id == .iterm2 || id == .outlook || id == .codex || id == .wisprFlow || id == .finder)
        {
            return .succ(false)
        }

        // FL Studio draws its own title bars. Its windows don't have AX title bar buttons, and their subrole is AXUnknown,
        // so the heuristics below treat all of them as popups. https://github.com/nikitabobko/AeroSpace/discussions/1234
        // - Main window, "Welcome to FL Studio" window: normal level (the welcome window is modal panel level while FL Studio is active)
        // - Mixer, settings: floating level
        // - "Save changes?" dialog: modal panel level
        // - FL Studio's own menus (File menu, right click menus): pop up menu level. These are the only popups
        if id == .flStudio {
            return windowLevel == .normalWindow ||
                windowLevel == .alwaysOnTopWindow ||
                windowLevel == .unknown(windowLevel: Int(CGWindowLevelForKey(.modalPanelWindow)))
        }

        // Just don't do anything with "Ghostty Quick Terminal" windows.
        // Its position and size are managed by the Ghostty itself
        // https://github.com/nikitabobko/AeroSpace/issues/103
        // https://github.com/ghostty-org/ghostty/discussions/3512
        if id == .ghostty {
            guard case .succ(let identifier) = getIndividual(Ax.identifierAttr).asResOrTimeout else { return .timeout }
            if identifier == "com.mitchellh.ghostty.quickTerminal" { return .succ(false) }
        }

        lazy var fullscreenButton = getIndividual(Ax.fullscreenButtonAttr)

        if id == .xcode {
            guard case .succ(let identifier) = getIndividual(Ax.identifierAttr).asResOrTimeout else { return .timeout }
            if identifier == "open_quickly" { return .succ(false) }
        }

        if id == .iterm2 {
            guard case .succ(let button) = fullscreenButton.asResOrTimeout else { return .timeout }
            if button == nil { return .succ(false) }
        }

        if activationPolicy == .accessory {
            guard case .succ(let closeButton) = getIndividual(Ax.closeButtonAttr).asResOrTimeout else { return .timeout }
            if closeButton == nil && id != .steam { return .succ(false) }
        }

        // Emacs child frames (posframes, corfu completion popups, etc.)
        // These are transient UI elements that should not be managed as windows.
        // https://github.com/nikitabobko/AeroSpace/issues/776
        if id == .emacs {
            guard case .succ(let subrole) = getIndividual(Ax.subroleAttr).asResOrTimeout else { return .timeout }
            if subrole == kAXFloatingWindowSubrole { return .succ(false) }
        }

        if id?.isFirefox != true {
            return isWindowHeuristicOld(axApp: axApp)
        }

        // Try to filter out incredibly weird popup like AXWindows without any buttons.
        // E.g.
        // - Sonoma (macOS 14) keyboard layout switch (AXSubrole == AXDialog)
        // - IntelliJ context menu (right mouse click)
        // - Telegram context menu (right mouse click)
        // - Share window purple "pill" indicator https://github.com/nikitabobko/AeroSpace/issues/1101. Title is not empty
        // - Tooltips on links mouse hover in browsers (Chrome, Firefox)
        // - Tooltips on buttons (e.g. new tab, Extensions) mouse hover in browsers (Chrome, Firefox). Title is not empty
        // Make sure that the following AXWindow remain windows:
        // - macOS native file picker ("Open..." menu) (subrole == kAXDialogSubrole)
        // - telegram image viewer (subrole == kAXFloatingWindowSubrole)
        // - Finder preview (hit space) (subrole == "Quick Look")
        // - Firefox non-native video fullscreen (about:config -> full-screen-api.macos-native-full-screen -> false, subrole == AXUnknown)
        return getIndividual(Ax.closeButtonAttr).asResOrTimeout.map { $0 != nil }
            .or { fullscreenButton.asResOrTimeout.map { $0 != nil } }
            .or { getIndividual(Ax.zoomButtonAttr).asResOrTimeout.map { $0 != nil } }
            .or { getIndividual(Ax.minimizeButtonAttr).asResOrTimeout.map { $0 != nil } }

            .or { getIndividual(Ax.isFocused).asResOrTimeout.map { $0 == true } } // 3 different ways to detect if the window is focused
            .or { getIndividual(Ax.isMainAttr).asResOrTimeout.map { $0 == true } }
            .or { isFocusedWindowOfApp(axApp) }

            .or { getIndividual(Ax.subroleAttr).asResOrTimeout.map { $0 == kAXStandardWindowSubrole } }
    }

    private func isFocusedWindowOfApp(_ axApp: AxUiElementMock) -> ResOrTimeout<Bool> {
        axApp.getIndividual(Ax.focusedWindowAttr).asResOrTimeout.flatMap { focusedWindow in
            containingNativeWindowId().asResOrTimeout.map { focusedWindow?.windowId == $0 }
        }
    }

    private func isWindowHeuristicOld(axApp: AxUiElementMock) -> ResOrTimeout<Bool> { // 0.18.3 hotfix
        lazy var subrole = getIndividual(Ax.subroleAttr)

        // Try to filter out incredibly weird popup like AXWindows without any buttons.
        // E.g.
        // - Sonoma (macOS 14) keyboard layout switch
        // - IntelliJ context menu (right mouse click)
        // - Telegram context menu (right mouse click)
        let isWeirdPopup = getIndividual(Ax.closeButtonAttr).asResOrTimeout.map { $0 == nil }
            .and { getIndividual(Ax.fullscreenButtonAttr).asResOrTimeout.map { $0 == nil } }
            .and { getIndividual(Ax.zoomButtonAttr).asResOrTimeout.map { $0 == nil } }
            .and { getIndividual(Ax.minimizeButtonAttr).asResOrTimeout.map { $0 == nil } }

            .and { getIndividual(Ax.isFocused).asResOrTimeout.map { $0 == false } } // Three different ways to detect if the window is not focused
            .and { getIndividual(Ax.isMainAttr).asResOrTimeout.map { $0 == false } }
            .and { isFocusedWindowOfApp(axApp).map { !$0 } }

            .and { subrole.asResOrTimeout.map { $0 != kAXStandardWindowSubrole } }
            // Share window purple "pill" indicator has "Window" title https://github.com/nikitabobko/AeroSpace/issues/1101
            .and { getIndividual(Ax.titleAttr).asResOrTimeout.map { ($0 ?? "").isEmpty || $0 == "Window" } } // Maybe it doesn't work in non-English locale
        guard case .succ(let isWeirdPopup) = isWeirdPopup else { return .timeout }
        if isWeirdPopup {
            return .succ(false)
        }
        return subrole.asResOrTimeout.map {
            $0 == kAXStandardWindowSubrole ||
                $0 == kAXDialogSubrole || // macOS native file picker ("Open..." menu) (kAXDialogSubrole value)
                $0 == kAXFloatingWindowSubrole // telegram image viewer
        }
    }

    func getWindowType(
        axApp: AxUiElementMock,
        _ id: KnownBundleId?,
        _ activationPolicy: NSApplication.ActivationPolicy,
        _ windowLevel: MacOsWindowLevel?,
    ) -> ResOrTimeout<AxUiElementWindowType> {
        isWindowHeuristic(axApp: axApp, id, activationPolicy, windowLevel).flatMap { isWindow in
            isWindow
                ? isDialogHeuristic(id, windowLevel).map { $0 ? .dialog : .window }
                : .succ(.popup)
        }
    }
}
