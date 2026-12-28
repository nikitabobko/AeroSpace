import AppKit
import Common
import Foundation
import HotKey

@MainActor private var hotkeys: [String: HotKey] = [:]
@MainActor private var activeDoubleTapBindings: [UInt: HotkeyBinding] = [:]

@MainActor func resetHotKeys() {
    // Explicitly unregister all hotkeys. We cannot always rely on destruction of the HotKey object to trigger
    // unregistration because we might be running inside a hotkey handler that is keeping its HotKey object alive.
    for (_, key) in hotkeys {
        key.isEnabled = false
    }
    hotkeys = [:]
    activeDoubleTapBindings = [:]
    DoubleTapModifierMonitor.shared.updateActive(hasBindings: false)
}

extension HotKey {
    var isEnabled: Bool {
        get { !isPaused }
        set {
            if isEnabled != newValue {
                isPaused = !newValue
            }
        }
    }
}

@MainActor var activeMode: String? = mainModeId
@MainActor func activateMode_nonCancellable(_ targetMode: String?) async {
    let targetBindings = targetMode.flatMap { config.modes[$0] }?.bindings ?? [:]
    var doubleTapBindings: [UInt: HotkeyBinding] = [:]
    for binding in targetBindings.values {
        switch binding.trigger {
            case .keyCombo(let modifiers, let keyCode):
                if !hotkeys.keys.contains(binding.descriptionWithKeyCode) {
                    hotkeys[binding.descriptionWithKeyCode] = HotKey(key: keyCode, modifiers: modifiers, keyDownHandler: {
                        triggerHotkeyBinding(binding)
                    })
                }
            case .doubleTapModifier(let modifier):
                doubleTapBindings[modifier.rawValue] = binding
        }
    }
    for (binding, key) in hotkeys {
        key.isEnabled = targetBindings.keys.contains(binding)
    }
    activeDoubleTapBindings = doubleTapBindings
    DoubleTapModifierMonitor.shared.updateActive(hasBindings: !doubleTapBindings.isEmpty)
    let oldMode = activeMode
    activeMode = targetMode
    if oldMode != targetMode {
        broadcastEvent(.modeChanged(mode: targetMode))
        _ = await config.onModeChanged.run(.defaultEnv, .emptyStdin)
    }
}

@MainActor private func triggerHotkeyBinding(_ binding: HotkeyBinding) {
    Task.startUnstructured {
        if let activeMode {
            broadcastEvent(.bindingTriggered(
                mode: activeMode,
                binding: binding.descriptionWithKeyNotation,
            ))
            try await runLightSession(.hotkeyBinding, .checkServerIsEnabledOrDie()) { () throws in
                _ = await config.modes[activeMode]?.bindings[binding.descriptionWithKeyCode]?.commands
                    .run(.defaultEnv, .emptyStdin)
            }
        }
    }
}

enum HotkeyTrigger: Equatable, Sendable {
    case keyCombo(modifiers: NSEvent.ModifierFlags, keyCode: Key)
    case doubleTapModifier(NSEvent.ModifierFlags)
}

struct HotkeyBinding: Equatable, Sendable {
    let trigger: HotkeyTrigger
    let commands: Shell<any Command>
    let descriptionWithKeyCode: String
    let descriptionWithKeyNotation: String

    init(_ modifiers: NSEvent.ModifierFlags, _ keyCode: Key, _ commands: Shell<any Command>, descriptionWithKeyNotation: String) {
        self.trigger = .keyCombo(modifiers: modifiers, keyCode: keyCode)
        self.commands = commands
        self.descriptionWithKeyCode = modifiers.isEmpty
            ? keyCode.toString()
            : modifiers.toString() + "-" + keyCode.toString()
        self.descriptionWithKeyNotation = descriptionWithKeyNotation
    }

    init(doubleTapModifier: NSEvent.ModifierFlags, _ commands: Shell<any Command>, descriptionWithKeyNotation: String) {
        self.trigger = .doubleTapModifier(doubleTapModifier)
        self.commands = commands
        let modStr = doubleTapModifier.toString()
        self.descriptionWithKeyCode = "\(modStr)-\(modStr)"
        self.descriptionWithKeyNotation = descriptionWithKeyNotation
    }

    static func == (lhs: HotkeyBinding, rhs: HotkeyBinding) -> Bool {
        lhs.trigger == rhs.trigger &&
            lhs.descriptionWithKeyCode == rhs.descriptionWithKeyCode &&
            lhs.commands.strictEquals(rhs.commands)
    }
}

func parseBindings(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext, _ mapping: [String: Key]) -> [String: HotkeyBinding] {
    guard let rawTable = raw.asDictOrNil else {
        c.errors += [expectedActualTypeDiagnostic(expected: .table, actual: raw.tomlType, backtrace)]
        return [:]
    }
    var result: [String: HotkeyBinding] = [:]
    for (binding, rawCommand): (String, OrderedJson) in rawTable {
        let backtrace = backtrace + .key(binding)
        let parsedBinding = parseBinding(binding, backtrace, mapping)
            .map { trigger -> HotkeyBinding in
                let commands = parseShellOfCommandsForConfig(rawCommand, backtrace, &c)
                return switch trigger {
                    case .keyCombo(let modifiers, let key):
                        HotkeyBinding(modifiers, key, commands, descriptionWithKeyNotation: binding)
                    case .doubleTapModifier(let modifier):
                        HotkeyBinding(doubleTapModifier: modifier, commands, descriptionWithKeyNotation: binding)
                }
            }
            .getOrNil(appendErrorTo: &c.errors)
        if let parsedBinding {
            if result.keys.contains(parsedBinding.descriptionWithKeyCode) {
                c.errors.append(.init(backtrace, "'\(parsedBinding.descriptionWithKeyCode)' Binding redeclaration"))
            }
            result[parsedBinding.descriptionWithKeyCode] = parsedBinding
        }
    }
    return result
}

func parseBinding(_ raw: String, _ backtrace: ConfigBacktrace, _ mapping: [String: Key]) -> ResOrConfigParseDiagnostic<HotkeyTrigger> {
    let rawKeys = raw.split(separator: "-")
    if rawKeys.count == 2, rawKeys[0] == rawKeys[1], let modifier = modifiersMap[String(rawKeys[0])] {
        return .success(.doubleTapModifier(modifier))
    }
    let modifiers: ResOrConfigParseDiagnostic<NSEvent.ModifierFlags> = rawKeys.dropLast()
        .mapAllOrFailure {
            modifiersMap[String($0)].toResult(.init(backtrace, "Can't parse modifiers in '\(raw)' binding"))
        }
        .map { NSEvent.ModifierFlags($0) }
    let key: ResOrConfigParseDiagnostic<Key> = rawKeys.last.flatMap { mapping[String($0)] }
        .toResult(.init(backtrace, "Can't parse the key in '\(raw)' binding"))
    return modifiers.flatMap { modifiers -> ResOrConfigParseDiagnostic<HotkeyTrigger> in
        key.flatMap { key -> ResOrConfigParseDiagnostic<HotkeyTrigger> in
            .success(.keyCombo(modifiers: modifiers, keyCode: key))
        }
    }
}

struct DoubleTapModifierState: Equatable {
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    var threshold: TimeInterval = 0.35

    private var pendingModifier: NSEvent.ModifierFlags? = nil
    private var pressedAlone: Bool = false
    private var lastTapModifier: NSEvent.ModifierFlags? = nil
    private var lastTapTime: TimeInterval = 0

    mutating func handleKeyDown() {
        pressedAlone = false
        lastTapModifier = nil
    }

    mutating func handleFlagsChanged(
        _ rawFlags: NSEvent.ModifierFlags,
        at timestamp: TimeInterval,
    ) -> NSEvent.ModifierFlags? {
        let flags = rawFlags.intersection(Self.relevantModifiers)
        if flags.isEmpty {
            defer {
                pendingModifier = nil
                pressedAlone = false
            }
            guard let pending = pendingModifier, pressedAlone else {
                return nil
            }
            if lastTapModifier == pending, timestamp - lastTapTime <= threshold {
                lastTapModifier = nil
                return pending
            }
            lastTapModifier = pending
            lastTapTime = timestamp
            return nil
        }

        if pendingModifier == nil, isSingleModifier(flags) {
            pendingModifier = flags
            pressedAlone = true
        } else {
            pressedAlone = false
            lastTapModifier = nil
        }
        return nil
    }

    private func isSingleModifier(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags == .command || flags == .option || flags == .control || flags == .shift
    }
}

@MainActor
private final class DoubleTapModifierMonitor {
    static let shared = DoubleTapModifierMonitor()

    private var state = DoubleTapModifierState()
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    private init() {}

    func updateActive(hasBindings: Bool) {
        if isUnitTest { return }
        if hasBindings {
            installIfNeeded()
        } else {
            uninstall()
        }
    }

    private func installIfNeeded() {
        guard globalFlagsMonitor == nil else { return }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            let timestamp = event.timestamp
            Task.startUnstructured { @MainActor in
                self?.handleFlagsChanged(flags, at: timestamp)
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event.modifierFlags, at: event.timestamp)
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            Task.startUnstructured { @MainActor in
                self?.state.handleKeyDown()
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.state.handleKeyDown()
            return event
        }
    }

    private func uninstall() {
        for monitor in [globalFlagsMonitor, localFlagsMonitor, globalKeyMonitor, localKeyMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        globalFlagsMonitor = nil
        localFlagsMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
        state = DoubleTapModifierState()
    }

    private func handleFlagsChanged(_ flags: NSEvent.ModifierFlags, at timestamp: TimeInterval) {
        guard let triggered = state.handleFlagsChanged(flags, at: timestamp),
              let binding = activeDoubleTapBindings[triggered.rawValue]
        else { return }
        triggerHotkeyBinding(binding)
    }
}
