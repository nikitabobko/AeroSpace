@testable import AppBundle
import AppKit

final class TestWindowHandle: WindowHandle, CustomStringConvertible {
    private var _rect: Rect?
    var isMacosFullscreenForTest = false

    @MainActor
    private init(_ id: UInt32, _ rect: Rect?) {
        _rect = rect
        super.init(id: id, TestApp.shared, lastFloatingSize: nil)
    }

    @discardableResult
    @MainActor
    static func new(id: UInt32, parent: TestWindowBindTarget, adaptiveWeight: CGFloat = 1, rect: Rect? = nil) -> TestWindowHandle {
        let wi = TestWindowHandle(id, rect)
        WindowHandle.testRegistry[id] = wi
        TestApp.shared._windows.append(wi)
        globalWorld.bindWindow(id, to: parent.bindTarget(adaptiveWeight: adaptiveWeight))
        return wi
    }

    nonisolated var description: String { "TestWindowHandle(\(windowId))" }

    @MainActor
    override func nativeFocus() {
        appForTests = TestApp.shared
        TestApp.shared.focusedWindow = self
    }

    @MainActor
    override func closeAxWindow() {
        unbindFromParent()
    }

    override func getTitle(_ cm: CancellationMode) async throws -> String { description }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? { // todo change to not Optional
        _rect
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        _rect.map { CGSize(width: $0.width, height: $0.height) }
    }

    override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { isMacosFullscreenForTest }
}
