import AppKit
import Common
import QuartzCore

@MainActor
protocol BorderOverlayHost: AnyObject {
    func apply(spec: BorderRenderSpec)
    func ensureOrderedAbove(windowId: UInt32, windowLevel: Int)
    func remove(windowId: UInt32)
    func removeAll()
    func teardown()
}

@MainActor
final class NoOpBorderOverlayHost: BorderOverlayHost {
    func apply(spec: BorderRenderSpec) {}
    func ensureOrderedAbove(windowId: UInt32, windowLevel: Int) {}
    func remove(windowId: UInt32) {}
    func removeAll() {}
    func teardown() {}
}

@MainActor
final class AppKitBorderOverlayHost: BorderOverlayHost {
    private static let maxPoolSize = 16

    private var activePanels: [UInt32: BorderPanel] = [:]
    private var reusablePool: [BorderPanel] = []

    func apply(spec: BorderRenderSpec) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let panel: BorderPanel
        if let existing = activePanels[spec.windowId] {
            panel = existing
        } else {
            panel = reusablePool.popLast() ?? BorderPanel()
            activePanels[spec.windowId] = panel
        }
        panel.apply(spec: spec)
    }

    func ensureOrderedAbove(windowId: UInt32, windowLevel: Int) {
        guard let panel = activePanels[windowId] else { return }
        panel.ensureOrderedAbove(windowId: windowId, windowLevel: windowLevel)
    }

    func remove(windowId: UInt32) {
        guard let panel = activePanels.removeValue(forKey: windowId) else { return }
        recycleOrClose(panel)
    }

    func removeAll() {
        for panel in activePanels.values {
            recycleOrClose(panel)
        }
        activePanels.removeAll(keepingCapacity: true)
    }

    func teardown() {
        for panel in activePanels.values {
            panel.orderOut(nil)
            panel.close()
        }
        activePanels.removeAll()
        for panel in reusablePool {
            panel.orderOut(nil)
            panel.close()
        }
        reusablePool.removeAll()
    }

    private func recycleOrClose(_ panel: BorderPanel) {
        panel.orderOut(nil)
        if reusablePool.count < Self.maxPoolSize {
            reusablePool.append(panel)
        } else {
            panel.close()
        }
    }
}

final class BorderPanel: NSPanel {
    private static let frameEpsilon: CGFloat = 0.01

    private let shapeView: BorderShapeView

    init() {
        let shapeView = BorderShapeView(frame: .zero)
        self.shapeView = shapeView
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false,
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.hidesOnDeactivate = false
        self.isReleasedWhenClosed = false
        self.isMovable = false
        self.isMovableByWindowBackground = false
        self.isExcludedFromWindowsMenu = true
        self.animationBehavior = .none
        self.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
        self.contentView = shapeView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    func apply(spec: BorderRenderSpec) {
        let targetFrame = spec.frameAppKit
        let needsFrameUpdate = abs(frame.origin.x - targetFrame.origin.x) > Self.frameEpsilon ||
            abs(frame.origin.y - targetFrame.origin.y) > Self.frameEpsilon ||
            abs(frame.size.width - targetFrame.size.width) > Self.frameEpsilon ||
            abs(frame.size.height - targetFrame.size.height) > Self.frameEpsilon
        if needsFrameUpdate {
            setFrame(targetFrame, display: false, animate: false)
        }
        shapeView.update(spec: spec)
        ensureOrderedAbove(windowId: spec.windowId, windowLevel: spec.windowLevel)
    }

    func ensureOrderedAbove(windowId: UInt32, windowLevel: Int) {
        let targetLevel = NSWindow.Level(rawValue: windowLevel)
        if level != targetLevel {
            level = targetLevel
        }
        order(.above, relativeTo: Int(windowId))
    }
}

final class BorderShapeView: NSView {
    private struct PathKey: Equatable {
        let size: CGSize
        let borderWidth: CGFloat
        let innerCornerRadius: CGFloat
        let outerCornerRadius: CGFloat
        let scale: CGFloat
    }

    private let shapeLayer = CAShapeLayer()
    private var lastPathKey: PathKey? = nil
    private var lastColor: BorderColor? = nil

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let disabledActions: [String: any CAAction] = [
            "bounds": NSNull(),
            "position": NSNull(),
            "path": NSNull(),
            "fillColor": NSNull(),
            "strokeColor": NSNull(),
            "lineWidth": NSNull(),
            "opacity": NSNull(),
            "contentsScale": NSNull(),
        ]
        let rootLayer = CALayer()
        rootLayer.actions = disabledActions
        self.layer = rootLayer
        self.wantsLayer = true

        shapeLayer.actions = disabledActions
        shapeLayer.fillRule = .evenOdd
        shapeLayer.strokeColor = nil
        rootLayer.addSublayer(shapeLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        die("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let scale = unsafe window?.backingScaleFactor, scale > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeLayer.contentsScale = scale
        CATransaction.commit()
    }

    func update(spec: BorderRenderSpec) {
        let size = spec.frameAppKit.size
        let scale = spec.backingScaleFactor > 0 ? spec.backingScaleFactor : 1.0
        let localBounds = CGRect(origin: .zero, size: size)

        if shapeLayer.frame != localBounds {
            shapeLayer.frame = localBounds
        }
        let pathKey = PathKey(
            size: size,
            borderWidth: spec.borderWidth,
            innerCornerRadius: spec.innerCornerRadius,
            outerCornerRadius: spec.outerCornerRadius,
            scale: scale,
        )
        if shapeLayer.contentsScale != pathKey.scale {
            shapeLayer.contentsScale = pathKey.scale
        }
        if lastPathKey != pathKey {
            lastPathKey = pathKey
            shapeLayer.path = makeEvenOddRingPath(for: pathKey)
        }

        if lastColor != spec.color {
            lastColor = spec.color
            shapeLayer.fillColor = CGColor(
                srgbRed: spec.color.red,
                green: spec.color.green,
                blue: spec.color.blue,
                alpha: spec.color.alpha,
            )
        }
    }

    private func makeEvenOddRingPath(for key: PathKey) -> CGPath {
        let outerRect = CGRect(origin: .zero, size: key.size)
        let path = CGMutablePath()
        guard outerRect.width > 0 && outerRect.height > 0 else { return path }

        let clampedOuterRadius = max(0, min(key.outerCornerRadius, min(outerRect.width, outerRect.height) / 2))
        if clampedOuterRadius > 0 {
            path.addRoundedRect(in: outerRect, cornerWidth: clampedOuterRadius, cornerHeight: clampedOuterRadius)
        } else {
            path.addRect(outerRect)
        }

        let innerRect = outerRect.insetBy(dx: key.borderWidth, dy: key.borderWidth)
        if innerRect.width > 0 && innerRect.height > 0 {
            let clampedInnerRadius = max(0, min(key.innerCornerRadius, min(innerRect.width, innerRect.height) / 2))
            if clampedInnerRadius > 0 {
                path.addRoundedRect(in: innerRect, cornerWidth: clampedInnerRadius, cornerHeight: clampedInnerRadius)
            } else {
                path.addRect(innerRect)
            }
        }

        return path
    }
}
