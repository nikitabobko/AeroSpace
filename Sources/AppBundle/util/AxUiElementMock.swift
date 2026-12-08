import AppKit
import Common

/// Alternative name: AttrAddressibleStorage
protocol AxUiElementMock {
    func getIndividual<Attr: ReadableAttr>(_ attr: Attr) -> AxResult<Attr.T>
    func containingNativeWindowId() -> AxResult<CGWindowID>
}

extension AxUiElementMock {
    var cast: AXUIElement { self as! AXUIElement }
}
