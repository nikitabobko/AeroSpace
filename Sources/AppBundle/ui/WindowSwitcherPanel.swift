import AppKit
import Common
import SwiftUI

let windowSwitcherQuickKeys: [Character] = Array("123456789")

struct WindowSwitcherItem: Equatable, Identifiable {
    var id: OpaqueWindowId { windowId }
    let windowId: OpaqueWindowId
    let hotkey: Character?
    let workspaceName: String
    let isWorkspaceFocused: Bool
    let isWindowFocused: Bool
    let appName: String
    let appPid: Int32?
    let windowTitle: String
}

struct WindowSwitcherGroup: Equatable, Identifiable {
    var id: String { workspaceName }
    let workspaceName: String
    let isWorkspaceFocused: Bool
    let items: [WindowSwitcherItem]
}

@MainActor
func buildWindowSwitcherItems(
    workspaces: [Workspace],
    focusedWindow: Window?,
    focusedWorkspace: Workspace,
    titles: [OpaqueWindowId: String],
) -> [WindowSwitcherItem] {
    var rawItems: [WindowSwitcherItem] = []
    let sortedWorkspaces = workspaces
        .filter { !$0.isEffectivelyEmpty }
        .sorted()

    for workspace in sortedWorkspaces {
        for window in workspace.allLeafWindowsRecursive {
            let appName = window.app.name?.takeIf { !$0.isEmpty } ?? "Window"
            let title = titles[window.windowId]?.trim() ?? ""
            rawItems.append(
                WindowSwitcherItem(
                    windowId: window.windowId,
                    hotkey: nil,
                    workspaceName: workspace.name,
                    isWorkspaceFocused: workspace == focusedWorkspace,
                    isWindowFocused: window == focusedWindow,
                    appName: appName,
                    appPid: window.app.pid,
                    windowTitle: title,
                ),
            )
        }
    }
    return assignWindowSwitcherHotkeys(rawItems)
}

func assignWindowSwitcherHotkeys(_ items: [WindowSwitcherItem]) -> [WindowSwitcherItem] {
    items.enumerated().map { index, item in
        let key: Character? = index < windowSwitcherQuickKeys.count
            ? windowSwitcherQuickKeys[index]
            : nil
        return WindowSwitcherItem(
            windowId: item.windowId,
            hotkey: key,
            workspaceName: item.workspaceName,
            isWorkspaceFocused: item.isWorkspaceFocused,
            isWindowFocused: item.isWindowFocused,
            appName: item.appName,
            appPid: item.appPid,
            windowTitle: item.windowTitle,
        )
    }
}

func filterWindowSwitcherItems(_ items: [WindowSwitcherItem], query: String) -> [WindowSwitcherItem] {
    let tokens = query
        .trim()
        .split(whereSeparator: \.isWhitespace)
        .map { normalizeSearchText(String($0)) }
        .filter { !$0.isEmpty }
    guard !tokens.isEmpty else {
        return assignWindowSwitcherHotkeys(items)
    }
    let matched = items.filter { item in
        let haystack = normalizeSearchText("\(item.appName) \(item.windowTitle) workspace \(item.workspaceName)")
        return tokens.allSatisfy { haystack.contains($0) }
    }
    return assignWindowSwitcherHotkeys(matched)
}

private func normalizeSearchText(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
}

func groupWindowSwitcherItems(_ items: [WindowSwitcherItem]) -> [WindowSwitcherGroup] {
    var groups: [WindowSwitcherGroup] = []
    for item in items {
        if let lastIndex = groups.indices.last, groups[lastIndex].workspaceName == item.workspaceName {
            let existing = groups[lastIndex]
            groups[lastIndex] = WindowSwitcherGroup(
                workspaceName: existing.workspaceName,
                isWorkspaceFocused: existing.isWorkspaceFocused,
                items: existing.items + [item],
            )
        } else {
            groups.append(
                WindowSwitcherGroup(
                    workspaceName: item.workspaceName,
                    isWorkspaceFocused: item.isWorkspaceFocused,
                    items: [item],
                ),
            )
        }
    }
    return groups
}

func resolveWindowSwitcherKey(_ char: Character, in items: [WindowSwitcherItem]) -> WindowSwitcherItem? {
    let lower = Character(char.lowercased())
    return items.first { $0.hotkey == lower }
}

@MainActor
final class WindowSwitcherState: ObservableObject {
    @Published var query: String = ""
    @Published var items: [WindowSwitcherItem] = []
    @Published var groups: [WindowSwitcherGroup] = []
    @Published var selectedIndex: Int = 0
}

@MainActor
final class WindowSwitcherPanel: NSPanel {
    static let shared = WindowSwitcherPanel()

    private let state = WindowSwitcherState()
    private var allItems: [WindowSwitcherItem] = []
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var globalClickMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var hostingView: NSHostingView<WindowSwitcherView>?

    private init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
        )
        self.level = .popUpMenu
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false
        self.hidesOnDeactivate = false
        self.isMovableByWindowBackground = false
        self.alphaValue = 1
        self.hasShadow = true
        self.backgroundColor = .clear
        self.isOpaque = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func toggle() {
        if isUnitTest { return }
        if isVisible {
            dismiss(restoreFocus: true)
            return
        }
        presentAsync()
    }

    func dismiss(restoreFocus: Bool) {
        if isUnitTest { return }
        uninstallInputMonitors()
        let appToRestore = previousApp
        previousApp = nil
        if isVisible {
            close()
        }
        if restoreFocus {
            appToRestore?.activate()
        }
    }

    private func presentAsync() {
        previousApp = NSWorkspace.shared.frontmostApplication
        let workspaces = Workspace.all
        let focusedWindow = globalFocus.windowOrNil
        let focusedWorkspace = globalFocus.workspace
        let monitorRect = focusedWorkspace.workspaceMonitorInfo.rect
        let allWindows = workspaces.flatMap(\.allLeafWindowsRecursive)

        Task.startUnstructured { @MainActor in
            var titles: [OpaqueWindowId: String] = [:]
            for window in allWindows {
                if let title = try? await window.getTitle(.cancellable) {
                    titles[window.windowId] = title
                }
            }
            let items = buildWindowSwitcherItems(
                workspaces: workspaces,
                focusedWindow: focusedWindow,
                focusedWorkspace: focusedWorkspace,
                titles: titles,
            )
            self.allItems = items
            self.state.query = ""
            self.state.items = items
            self.state.groups = groupWindowSwitcherItems(items)
            self.state.selectedIndex = items.firstIndex(where: \.isWindowFocused) ?? 0
            self.showPanel(on: monitorRect)
        }
    }

    private func applyQuery(_ newQuery: String) {
        state.query = newQuery
        let filtered = filterWindowSwitcherItems(allItems, query: newQuery)
        state.items = filtered
        state.groups = groupWindowSwitcherItems(filtered)
        if newQuery.isEmpty {
            state.selectedIndex = filtered.firstIndex(where: \.isWindowFocused) ?? 0
        } else {
            state.selectedIndex = 0
        }
    }

    private func showPanel(on monitorRect: Rect) {
        let view = WindowSwitcherView(
            state: state,
            onSelect: { [weak self] item in
                self?.select(item)
            },
            onClearQuery: { [weak self] in
                self?.applyQuery("")
            },
        )
        let hosting: NSHostingView<WindowSwitcherView>
        if let existing = hostingView {
            existing.rootView = view
            hosting = existing
        } else {
            let created = NSHostingView(rootView: view)
            self.contentView = created
            self.hostingView = created
            hosting = created
        }

        let width: CGFloat = min(620, max(440, monitorRect.width - 80))
        let searchBarHeight: CGFloat = 52
        let rowHeight: CGFloat = 44
        let sectionHeaderHeight: CGFloat = 32
        let footerHeight: CGFloat = 38
        let verticalPadding: CGFloat = 22
        let contentHeight: CGFloat = state.items.isEmpty
            ? searchBarHeight + 100
            : searchBarHeight + CGFloat(state.items.count) * rowHeight + CGFloat(state.groups.count) * sectionHeaderHeight + footerHeight + verticalPadding
        let height: CGFloat = min(monitorRect.height - 140, max(190, contentHeight))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)

        let topLeftX = monitorRect.topLeftX + (monitorRect.width - width) / 2
        let topLeftY = monitorRect.topLeftY + (monitorRect.height - height) / 2
        let frame = aeroRectToAppKit(
            Rect(topLeftX: topLeftX, topLeftY: topLeftY, width: width, height: height),
            mainMonitorHeight: mainMonitorInfo.height,
        )
        self.setFrame(frame, display: true)
        installInputMonitors()
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        self.makeKeyAndOrderFront(nil)
        self.orderFrontRegardless()
    }

    private func installInputMonitors() {
        uninstallInputMonitors()

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let tap = unsafe CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: windowSwitcherEventTapCallback,
            userInfo: nil,
        )
        if let tap {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            self.eventTap = tap
            self.eventTapSource = source
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task.startUnstructured { @MainActor in
                guard let self, self.isVisible else { return }
                let mouseLoc = NSEvent.mouseLocation
                if !self.frame.contains(mouseLoc) {
                    self.dismiss(restoreFocus: false)
                }
            }
        }
    }

    private func uninstallInputMonitors() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = eventTapSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            self.eventTap = nil
            self.eventTapSource = nil
        }
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            self.globalClickMonitor = nil
        }
    }

    fileprivate func handleKeyInput(
        keyCode: Int64,
        hasCommand: Bool,
        hasControl: Bool,
        hasOption: Bool,
        hasShift: Bool,
        typedChars: String?,
        unmodifiedChar: Character?,
    ) -> Bool {
        guard isVisible else { return false }

        // Cmd + 1..9 always jumps directly to that result (Raycast-style)
        if hasCommand && !hasControl && !hasOption {
            if keyCode == 51 { // Cmd + Backspace clears search
                applyQuery("")
                return true
            }
            if let unmodifiedChar, let matched = resolveWindowSwitcherKey(unmodifiedChar, in: state.items) {
                select(matched)
                return true
            }
            return false
        }

        // Let other Option/Control shortcuts (like Option+O toggle) pass through to AeroSpace hotkeys
        if hasControl || hasOption { return false }

        switch keyCode {
            case 53: // Escape
                if !state.query.isEmpty {
                    applyQuery("")
                } else {
                    dismiss(restoreFocus: true)
                }
                return true
            case 51: // Backspace
                if !state.query.isEmpty {
                    applyQuery(String(state.query.dropLast()))
                }
                return true
            case 125: // Down arrow
                moveSelection(by: 1)
                return true
            case 126: // Up arrow
                moveSelection(by: -1)
                return true
            case 48: // Tab / Shift+Tab
                moveSelection(by: hasShift ? -1 : 1)
                return true
            case 36, 76: // Return / Keypad Enter
                if let item = state.items.getOrNil(atIndex: state.selectedIndex) {
                    select(item)
                } else {
                    dismiss(restoreFocus: true)
                }
                return true
            default:
                break
        }

        if let typedChars, !typedChars.isEmpty {
            let printable = typedChars.filter { ch in
                ch.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }
            }
            if !printable.isEmpty {
                applyQuery(state.query + printable)
                return true
            }
        }
        return false
    }

    private func moveSelection(by delta: Int) {
        guard !state.items.isEmpty else { return }
        let count = state.items.count
        state.selectedIndex = (state.selectedIndex + delta + count) % count
    }

    private func select(_ item: WindowSwitcherItem) {
        dismiss(restoreFocus: false)
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        Task.startUnstructured {
            try await runLightSession(.menuBarButton, token) {
                _ = Window.get(byId: item.windowId)?.focusWindow()
            }
        }
    }
}

private func windowSwitcherEventTapCallback(
    _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    _: UnsafeMutableRawPointer?,
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        return unsafe Unmanaged.passUnretained(event)
    }
    guard type == .keyDown else {
        return unsafe Unmanaged.passUnretained(event)
    }
    let flags = event.flags
    let hasCommand = flags.contains(.maskCommand)
    let hasControl = flags.contains(.maskControl)
    let hasOption = flags.contains(.maskAlternate)
    let hasShift = flags.contains(.maskShift)
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let nsEvent = NSEvent(cgEvent: event)
    let typedChars = nsEvent?.characters
    let unmodifiedChar = nsEvent?.charactersIgnoringModifiers?.first
    let consumed = MainActor.assumeIsolated {
        WindowSwitcherPanel.shared.handleKeyInput(
            keyCode: keyCode,
            hasCommand: hasCommand,
            hasControl: hasControl,
            hasOption: hasOption,
            hasShift: hasShift,
            typedChars: typedChars,
            unmodifiedChar: unmodifiedChar,
        )
    }
    return consumed ? nil : unsafe Unmanaged.passUnretained(event)
}

private struct WindowSwitcherView: View {
    @ObservedObject var state: WindowSwitcherState
    let onSelect: (WindowSwitcherItem) -> Void
    let onClearQuery: () -> Void

    @Environment(\.colorScheme) private var colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)

                ZStack(alignment: .leading) {
                    if state.query.isEmpty {
                        Text("Search windows, apps, or workspace…")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: 1) {
                        if !state.query.isEmpty {
                            Text(state.query)
                                .font(.system(size: 15, weight: .regular))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Rectangle()
                            .fill(Color.primary.opacity(0.65))
                            .frame(width: 1.5, height: 17)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !state.query.isEmpty {
                    Button(action: onClearQuery) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 51)

            Rectangle()
                .fill(OverlayDesign.separator(colorScheme))
                .frame(height: 1)

            if state.items.isEmpty {
                VStack(spacing: 6) {
                    Text(state.query.isEmpty ? "No open windows" : "No matches for \"\(state.query)\"")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(state.groups) { group in
                                HStack {
                                    Text("WORKSPACE \(group.workspaceName)")
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                        .tracking(0.8)
                                        .foregroundStyle(
                                            group.isWorkspaceFocused
                                                ? Color.primary.opacity(0.75)
                                                : Color.secondary.opacity(0.62),
                                        )
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, group.id == state.groups.first?.id ? 6 : 14)
                                .padding(.bottom, 4)

                                ForEach(group.items) { item in
                                    let flatIndex = state.items.firstIndex(where: { $0.id == item.id }) ?? -1
                                    WindowSwitcherRow(
                                        item: item,
                                        isSelected: flatIndex == state.selectedIndex,
                                    ) {
                                        onSelect(item)
                                    }
                                    .id(item.id)
                                }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    }
                    .onChangeCompat(of: state.selectedIndex) { newIndex in
                        if let item = state.items.getOrNil(atIndex: newIndex) {
                            proxy.scrollTo(item.id, anchor: .center)
                        }
                    }
                }
            }

            Rectangle()
                .fill(OverlayDesign.separator(colorScheme))
                .frame(height: 1)

            HStack(spacing: 16) {
                SwitcherFooterHint(keys: "⌘1–9", label: "Jump")
                SwitcherFooterHint(keys: "↑↓", label: "Select")
                SwitcherFooterHint(keys: "↵", label: "Focus")
                Spacer()
                SwitcherFooterHint(keys: "Esc", label: state.query.isEmpty ? "Close" : "Clear")
            }
            .padding(.horizontal, 16)
            .frame(height: 37)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlaySurface(cornerRadius: OverlayDesign.modalCornerRadius)
    }
}

private struct SwitcherFooterHint: View {
    let keys: String
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            OverlayKeycap(text: keys, isActive: false, size: 18, fontSize: 10)
            Text(label)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.secondary)
        }
    }
}

private struct WindowSwitcherRow: View {
    let item: WindowSwitcherItem
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme: ColorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon = appIcon(for: item.appPid) {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 20, height: 20)
                        .opacity(isSelected ? 1.0 : 0.88)
                }

                HStack(spacing: 8) {
                    Text(item.appName)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !item.windowTitle.isEmpty, item.windowTitle != item.appName {
                        Text(item.windowTitle)
                            .font(.system(size: 12.5, weight: .regular))
                            .foregroundStyle(.secondary.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 12)

                if item.isWindowFocused {
                    Text("Active")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(0.07)),
                        )
                }

                if let hotkey = item.hotkey {
                    OverlayKeycap(
                        text: "⌘\(hotkey)",
                        isActive: isSelected,
                        size: 26,
                        fontSize: 11,
                    )
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: OverlayDesign.itemCornerRadius, style: .continuous)
                    .fill(OverlayDesign.itemFill(colorScheme, isFocused: isSelected, isActive: item.isWindowFocused)),
            )
            .overlay(
                RoundedRectangle(cornerRadius: OverlayDesign.itemCornerRadius, style: .continuous)
                    .strokeBorder(OverlayDesign.itemBorder(colorScheme, isFocused: isSelected), lineWidth: 0.75),
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
