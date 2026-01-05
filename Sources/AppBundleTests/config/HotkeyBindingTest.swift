@testable import AppBundle
import AppKit
import Common
import Testing

extension CGEventFlags: @retroactive Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(rawValue)
    }
}

@MainActor
@Suite(.serializedGlobally)
struct HotkeyBindingTest {
    @Test func testExpandCGEventFlagsVariants() {
        assertEquals(
            Set(
                CGEventFlags([.maskShift, .maskCommand])
                    .expandVariants(),
            ),
            Set([
                CGEventFlags([.maskShiftL, .maskCommandL]),
                CGEventFlags([.maskShiftL, .maskCommandR]),
                CGEventFlags([.maskShiftR, .maskCommandL]),
                CGEventFlags([.maskShiftR, .maskCommandR]),
            ]),
        )

        assertEquals(
            Set(
                CGEventFlags([.maskAlphaShift, .maskControl])
                    .expandVariants(),
            ),
            Set([
                CGEventFlags([.maskAlphaShift, .maskControlL]),
                CGEventFlags([.maskAlphaShift, .maskControlR]),
            ]),
        )
    }

    @Test func testToString() {
        assertEquals(
            CGEventFlags([.maskShiftL, .maskControl, .maskCommandR, .maskSecondaryFn]).toString(),
            "ctrl-fn-lshift-rcmd",
        )
    }
}
