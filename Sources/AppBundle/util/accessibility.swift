import AppKit
import Common
import PrivateApi

@MainActor
func waitForAccessibilityPermission_nonCancellable() async {
    let promptOptions = axTrustedCheckOptions(prompt: true)
    let pollOptions = axTrustedCheckOptions(prompt: false)
    while true {
        let prompt = TrayMenuModel.shared.axPermissionStatus == .waitingWithPrompt
        if AXIsProcessTrustedWithOptions(prompt ? promptOptions : pollOptions) {
            TrayMenuModel.shared.axPermissionStatus = .granted
            break
        }
        if prompt {
            await resetAccessibility() // Because macOS doesn't reset it for us when the app signature changes...
            if #available(macOS 27.3, *) { // macOS 27.3 doesn't show the prompt itself anymore...
                showAccessibilityPermissionPrompt()
            }
        }
        TrayMenuModel.shared.axPermissionStatus = .waiting
        let poll = Task.startUnstructured { try? await Task.sleep(for: .seconds(1)) }
        TrayMenuModel.shared.axPermissionStatusPoll = poll
        await poll.value
    }
}

@available(macOS 27.3, *)
@MainActor
private func showAccessibilityPermissionPrompt() {
    let alert = NSAlert()
    alert.messageText = "\(aeroSpaceAppName) needs macOS permission to move windows."
    alert.informativeText = """
        Please add \(aeroSpaceAppName.singleQuoted) to the list in 'System & App Protection Override'.

        NOTE: \(aeroSpaceAppName) will effectively be able to control the computer on your behalf. macOS will rightfully scream at you that it's a powerful permission.

        \(aeroSpaceAppName) doesn't read your personal data. \(aeroSpaceAppName) doesn't even have access to the internet. But it's up to you to decide whether you trust \(aeroSpaceAppName).
        """
    alert.addButton(withTitle: "Open 'System Settings'")
    alert.addButton(withTitle: "Close")
    NSApp.activate()
    if alert.runModal() == .alertFirstButtonReturn,
       let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
        NSWorkspace.shared.open(url)
    }
}

private func axTrustedCheckOptions(prompt: Bool) -> CFDictionary {
    var options: [String: Any] = [axTrustedCheckOptionPrompt: prompt]
    if #available(macOS 27.3, *) {
        // #macos27 Resolve the 27.3 constants at runtime for builds made with older SDKs
        func constant(_ name: String) -> String? {
            guard let bundle = CFBundleGetBundleWithIdentifier("com.apple.ApplicationServices" as CFString) else { return nil }
            guard let address = unsafe CFBundleGetDataPointerForName(bundle, name as CFString) else { return nil }
            return unsafe address.load(as: CFString.self) as String
        }
        if let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
           let value = constant("kAXTrustedCheckTargetAllApplications")
        {
            options[key] = value
        }
    }
    return options as CFDictionary
}

private func resetAccessibility() async {
    await withCheckedContinuation { cont in
        let th = Thread {
            let proc = try? Process.run(URL(filePath: "/usr/bin/tccutil"), arguments: ["reset", "Accessibility", aeroSpaceAppId])
            proc?.waitUntilExit()
            cont.resume()
        }
        th.start()
    }
}

protocol ReadableAttr: Sendable {
    associatedtype T
    var getter: @Sendable (AnyObject) -> T? { get }
    var key: String { get }
}

protocol WritableAttr: ReadableAttr, Sendable {
    var setter: @Sendable (T) -> CFTypeRef? { get }
}

// Quick reference:
//
// // informational attributes
// kAXRoleAttribute
// kAXSubroleAttribute
// kAXRoleDescriptionAttribute
// kAXTitleAttribute
// kAXDescriptionAttribute
// kAXHelpAttribute
//
// // hierarchy or relationship attributes
// kAXParentAttribute
// kAXChildrenAttribute
// kAXSelectedChildrenAttribute
// kAXVisibleChildrenAttribute
// kAXWindowAttribute
// kAXTopLevelUIElementAttribute
// kAXTitleUIElementAttribute
// kAXServesAsTitleForUIElementsAttribute
// kAXLinkedUIElementsAttribute
// kAXSharedFocusElementsAttribute
//
// // visual state attributes
// kAXEnabledAttribute
// kAXFocusedAttribute
// kAXPositionAttribute
// kAXSizeAttribute
//
// // value attributes
// kAXValueAttribute
// kAXValueDescriptionAttribute
// kAXMinValueAttribute
// kAXMaxValueAttribute
// kAXValueIncrementAttribute
// kAXValueWrapsAttribute
// kAXAllowedValuesAttribute
//
// // text-specific attributes
// kAXSelectedTextAttribute
// kAXSelectedTextRangeAttribute
// kAXSelectedTextRangesAttribute
// kAXVisibleCharacterRangeAttribute
// kAXNumberOfCharactersAttribute
// kAXSharedTextUIElementsAttribute
// kAXSharedCharacterRangeAttribute
//
// // window, sheet, or drawer-specific attributes
// kAXMainAttribute
// kAXMinimizedAttribute
// kAXCloseButtonAttribute
// kAXZoomButtonAttribute
// kAXMinimizeButtonAttribute
// kAXToolbarButtonAttribute
// kAXProxyAttribute
// kAXGrowAreaAttribute
// kAXModalAttribute
// kAXDefaultButtonAttribute
// kAXCancelButtonAttribute
//
// // menu or menu item-specific attributes
// kAXMenuItemCmdCharAttribute
// kAXMenuItemCmdVirtualKeyAttribute
// kAXMenuItemCmdGlyphAttribute
// kAXMenuItemCmdModifiersAttribute
// kAXMenuItemMarkCharAttribute
// kAXMenuItemPrimaryUIElementAttribute
//
// // application element-specific attributes
// kAXMenuBarAttribute
// kAXWindowsAttribute
// kAXFrontmostAttribute
// kAXHiddenAttribute
// kAXMainWindowAttribute
// kAXFocusedWindowAttribute
// kAXFocusedUIElementAttribute
// kAXExtrasMenuBarAttribute
//
// // date/time-specific attributes
// kAXHourFieldAttribute
// kAXMinuteFieldAttribute
// kAXSecondFieldAttribute
// kAXAMPMFieldAttribute
// kAXDayFieldAttribute
// kAXMonthFieldAttribute
// kAXYearFieldAttribute
//
// // table, outline, or browser-specific attributes
// kAXRowsAttribute
// kAXVisibleRowsAttribute
// kAXSelectedRowsAttribute
// kAXColumnsAttribute
// kAXVisibleColumnsAttribute
// kAXSelectedColumnsAttribute
// kAXSortDirectionAttribute
// kAXColumnHeaderUIElementsAttribute
// kAXIndexAttribute
// kAXDisclosingAttribute
// kAXDisclosedRowsAttribute
// kAXDisclosedByRowAttribute
//
// // matte-specific attributes
// kAXMatteHoleAttribute
// kAXMatteContentUIElementAttribute
//
// // ruler-specific attributes
// kAXMarkerUIElementsAttribute
// kAXUnitsAttribute
// kAXUnitDescriptionAttribute
// kAXMarkerTypeAttribute
// kAXMarkerTypeDescriptionAttribute
//
// // miscellaneous or role-specific attributes
// kAXHorizontalScrollBarAttribute
// kAXVerticalScrollBarAttribute
// kAXOrientationAttribute
// kAXHeaderAttribute
// kAXEditedAttribute
// kAXTabsAttribute
// kAXOverflowButtonAttribute
// kAXFilenameAttribute
// kAXExpandedAttribute
// kAXSelectedAttribute
// kAXSplittersAttribute
// kAXContentsAttribute
// kAXNextContentsAttribute
// kAXPreviousContentsAttribute
// kAXDocumentAttribute
// kAXIncrementorAttribute
// kAXDecrementButtonAttribute
// kAXIncrementButtonAttribute
// kAXColumnTitleAttribute
// kAXURLAttribute
// kAXLabelUIElementsAttribute
// kAXLabelValueAttribute
// kAXShownMenuUIElementAttribute
// kAXIsApplicationRunningAttribute
// kAXFocusedApplicationAttribute
// kAXElementBusyAttribute
// kAXAlternateUIVisibleAttribute
enum Ax {
    struct ReadableAttrImpl<T>: ReadableAttr {
        var key: String
        var getter: @Sendable (AnyObject) -> T?
    }

    struct WritableAttrImpl<T>: WritableAttr {
        var key: String
        var getter: @Sendable (AnyObject) -> T?
        var setter: @Sendable (T) -> CFTypeRef?
    }

    static let parentWindowRecursive = ReadableAttrImpl<AXUIElement>(
        key: kAXWindowAttribute,
        getter: { ($0 as! AXUIElement) },
    )
    static let titleAttr = WritableAttrImpl<String>(
        key: kAXTitleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let roleAttr = WritableAttrImpl<String>(
        key: kAXRoleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let subroleAttr = WritableAttrImpl<String>(
        key: kAXSubroleAttribute,
        getter: { $0 as? String },
        setter: { $0 as CFTypeRef },
    )
    static let childrenAttr = ReadableAttrImpl<[any AxUiElementMock]>(
        key: kAXChildrenAttribute,
        getter: { ($0 as? [AnyObject])?.map(castToAxUiElementMock) ?? [] },
    )
    static let tabsAttr = ReadableAttrImpl<[any AxUiElementMock]>(
        key: kAXTabsAttribute,
        getter: { ($0 as? [AnyObject])?.map(castToAxUiElementMock) ?? [] },
    )
    static let identifierAttr = ReadableAttrImpl<String>(
        key: kAXIdentifierAttribute,
        getter: { $0 as? String },
    )
    // static let modalAttr = ReadableAttrImpl<Bool>(
    //     key: kAXModalAttribute,
    //     getter: { $0 as? Bool },
    // )
    static let enabledAttr = ReadableAttrImpl<Bool>(
        key: kAXEnabledAttribute,
        getter: { $0 as? Bool },
    )
    static let enhancedUserInterfaceAttr = WritableAttrImpl<Bool>(
        key: "AXEnhancedUserInterface",
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let minimizedAttr = WritableAttrImpl<Bool>(
        key: kAXMinimizedAttribute,
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    //static let minimizedAttr = ReadableAttrImpl<Bool>(
    //    key: kAXMinimizedAttribute,
    //    getter: { $0 as? Bool }
    //)
    static let isFullscreenAttr = WritableAttrImpl<Bool>(
        key: "AXFullScreen",
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let isFocused = ReadableAttrImpl<Bool>(
        key: kAXFocusedAttribute,
        getter: { $0 as? Bool },
    )
    static let isMainAttr = WritableAttrImpl<Bool>(
        key: kAXMainAttribute,
        getter: { $0 as? Bool },
        setter: { $0 as CFTypeRef },
    )
    static let sizeAttr = WritableAttrImpl<CGSize>(
        key: kAXSizeAttribute,
        getter: {
            var raw: CGSize = .zero
            check(unsafe AXValueGetValue($0 as! AXValue, .cgSize, &raw))
            return raw
        },
        setter: {
            var size = $0
            return unsafe AXValueCreate(.cgSize, &size) as CFTypeRef
        },
    )
    static let topLeftCornerAttr = WritableAttrImpl<Point>(
        key: kAXPositionAttribute,
        getter: {
            var raw: CGPoint = .zero
            check(unsafe AXValueGetValue($0 as! AXValue, .cgPoint, &raw))
            return raw.asMyPoint
        },
        setter: {
            var size = $0.asCGPoint
            return unsafe AXValueCreate(.cgPoint, &size) as CFTypeRef
        },
    )
    /// Returns windows visible on all monitors
    /// If some windows are located on not active macOS Spaces then they won't be returned
    static let windowsAttr = ReadableAttrImpl<[WindowIdAndAxUiElement]>(
        key: kAXWindowsAttribute,
        getter: { ($0 as? NSArray)?.compactMap(windowOrNil).map { ($0.windowId, $0.ax.cast) } ?? [] },
    )
    static let focusedWindowAttr = ReadableAttrImpl<WindowIdAndAxUiElementMock>(
        key: kAXFocusedWindowAttribute,
        getter: windowOrNil,
    )
    //static let mainWindowAttr = ReadableAttrImpl<AXUIElement>(
    //    key: kAXMainWindowAttribute,
    //    getter: tryGetWindow
    //)
    static let closeButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXCloseButtonAttribute,
        getter: castToAxUiElementMock,
    )
    // Note! fullscreen is not the same as "zoom" (green plus)
    static let fullscreenButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXFullScreenButtonAttribute,
        getter: castToAxUiElementMock,
    )
    // green plus
    static let zoomButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXZoomButtonAttribute,
        getter: castToAxUiElementMock,
    )
    static let minimizeButtonAttr = ReadableAttrImpl<any AxUiElementMock>(
        key: kAXMinimizeButtonAttribute,
        getter: castToAxUiElementMock,
    )
    //static let growAreaAttr = ReadableAttrImpl<AXUIElement>(
    //    key: kAXGrowAreaAttribute,
    //    getter: { ($0 as! AXUIElement) }
    //)
}

let kAXAeroSynthetic = "Aero.synthetic"

private func castToAxUiElementMock(_ a: AnyObject) -> AxUiElementMock {
    if isUnitTest {
        if let str = a as? String, let commaIndex = str.firstIndex(of: ",") {
            let windowId = UInt32.init(String(str.prefix(upTo: commaIndex)).removePrefix("AXUIElement(windowId_native="))
            if let windowId {
                return castToAxUiElementMock([
                    "Aero.windowId_native": Json.int(windowId),
                    kAXAeroSynthetic: Json.bool(true),
                ] as AnyObject)
            }
        }
        if let json = a as? Json, case .dict(let dict) = json { return castToAxUiElementMock(dict as AnyObject) }
        if let dict = a as? [String: Json] { // Convert from _SwiftDeferredNSDictionary<String, Json>
            return dict as? AxUiElementMock ?? dieT("Cannot cast \(type(of: a)) to AxUiElementMock")
        }
        die("Can't convert \(a) to AxUiElementMock")
    }
    return a as! AXUIElement
}

typealias WindowIdAndAxUiElement = (windowId: UInt32, ax: AXUIElement)
typealias WindowIdAndAxUiElementMock = (windowId: UInt32, ax: AxUiElementMock)

private func windowOrNil(_ any: Any?) -> WindowIdAndAxUiElementMock? {
    guard let any else { return nil }
    let potentialWindow = castToAxUiElementMock(any as AnyObject)
    // Filter out non-window objects (e.g. Finder's desktop)
    return switch potentialWindow.containingNativeWindowId() {
        case .res(let windowId?): (windowId, potentialWindow)
        case .res(nil), .timeout: nil
    }
}

extension AXUIElement: AxUiElementMock {
    func getIndividual<Attr: ReadableAttr>(_ attr: Attr) -> ResOrTimeout<Attr.T?> {
        let state = signposter.beginInterval(#function, "attr: \(attr.key) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        var raw: AnyObject?
        return switch unsafe AXUIElementCopyAttributeValue(self, attr.key as CFString, &raw) {
            case .success: .res(raw.flatMap(attr.getter))
            case let error: .init(error)
        }
    }

    func getMultiple<each Attr: ReadableAttr>(_ attr: repeat each Attr, stopOnError: Bool) -> (repeat ResOrTimeout<(each Attr).T?>) {
        var keys: [CFString] = []
        for attr in repeat each attr { keys.append(attr.key as CFString) }
        let state = signposter.beginInterval(#function, "attrs: \(keys) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        var raw: CFArray?
        let error = unsafe AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, stopOnError ? .stopOnError : [], &raw)
        let values: [AnyObject] = error == .success ? raw as [AnyObject]? ?? [] : []
        let axValueTypeId = AXValueGetTypeID()
        let nullType = CFNullGetTypeID()
        var index = 0
        func value<A: ReadableAttr>(_ attr: A) -> ResOrTimeout<A.T?> {
            defer { index += 1 }
            if error != .success { return .init(error) }
            guard let value = values.getOrNil(atIndex: index) else { return .res(nil) }
            let type = CFGetTypeID(value)
            if type == nullType { return .res(nil) } // For confidence
            // See AXUIElementCopyMultipleAttributeValues docs
            if type == axValueTypeId && AXValueGetType(value as! AXValue).rawValue == kAXValueAXErrorType {
                var attrError: AXError = .failure
                return unsafe AXValueGetValue(value as! AXValue, .axError, &attrError) ? .init(attrError) : .res(nil)
            }
            return .res(attr.getter(value))
        }
        return (repeat value(each attr))
    }

    @discardableResult func set<Attr: WritableAttr>(_ attr: Attr, _ value: Attr.T) -> Bool {
        if serverArgs.isReadOnly { return false }
        let state = signposter.beginInterval(#function, "attr: \(attr.key) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        guard let value = attr.setter(value) else { return false }
        return AXUIElementSetAttributeValue(self, attr.key as CFString, value) == .success
    }

    func containingNativeWindowId() -> ResOrTimeout<CGWindowID?> {
        let state = signposter.beginInterval(#function, "axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
        defer { signposter.endInterval(#function, state) }
        var cgWindowId = CGWindowID()
        return switch unsafe _AXUIElementGetWindow(self, &cgWindowId) {
            case .success: .res(cgWindowId != kCGNullWindowID ? cgWindowId : nil)
            case let error: .init(error)
        }
    }
}

enum ResOrTimeout<T> {
    case res(T)
    case timeout

    fileprivate init<U>(_ error: AXError) where T == U? {
        // AXUIElementSetMessagingTimeout docs: "If the timeout is exceeded, kAXErrorCannotComplete is returned"
        self = error == .cannotComplete ? .timeout : .res(nil)
    }

    var valueOrNilIfTimeout: T? {
        switch self {
            case .res(let value): value
            case .timeout: nil
        }
    }

    func valueOrNil<U>() -> U? where T == U? {
        switch self {
            case .res(let value): value
            case .timeout: nil
        }
    }
}

extension ResOrTimeout {
    func map<R>(_ transform: (T) -> R) -> ResOrTimeout<R> {
        switch self {
            case .res(let value): .res(transform(value))
            case .timeout: .timeout
        }
    }

    func flatMap<R>(_ transform: (T) -> ResOrTimeout<R>) -> ResOrTimeout<R> {
        switch self {
            case .res(let value): transform(value)
            case .timeout: .timeout
        }
    }
}

extension ResOrTimeout<Bool> {
    func or(_ other: () -> ResOrTimeout<Bool>) -> ResOrTimeout<Bool> {
        switch self {
            case .res(true), .timeout: self
            case .res(false): other()
        }
    }

    func and(_ other: () -> ResOrTimeout<Bool>) -> ResOrTimeout<Bool> {
        switch self {
            case .res(false), .timeout: self
            case .res(true): other()
        }
    }
}

extension ResOrTimeout: Sendable where T: Sendable {}
extension ResOrTimeout: Equatable where T: Equatable {}

extension AXObserver {
    static func new(_ pid: pid_t, _ handler: AXObserverCallback) -> AXObserver? {
        var observer: AXObserver? = nil
        return unsafe AXObserverCreate(pid, handler, &observer) == .success ? observer : nil
    }
}
