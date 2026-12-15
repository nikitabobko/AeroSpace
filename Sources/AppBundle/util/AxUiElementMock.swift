import AppKit
import Common

/// Alternative name: AttrAddressibleStorage
protocol AxUiElementMock {
    func getIndividual<Attr: ReadableAttr>(_ attr: Attr) -> ResOrTimeout<Attr.T?>
    func containingNativeWindowId() -> ResOrTimeout<CGWindowID?>
}

extension AxUiElementMock {
    var cast: AXUIElement { self as! AXUIElement }
}
