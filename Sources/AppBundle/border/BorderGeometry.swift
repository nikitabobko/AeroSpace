import CoreGraphics
import Foundation

struct BorderInsetResult: Equatable, Sendable {
    let origin: Point
    let size: CGSize
    // periphery:ignore - Used by Equatable conformance
    let insetX: CGFloat
    // periphery:ignore - Used by Equatable conformance
    let insetY: CGFloat
}

struct BorderConcentricRadii: Equatable, Sendable {
    let inner: CGFloat
    let outer: CGFloat
}

struct BorderWindowSnapshot: Equatable, Sendable {
    let windowId: UInt32
    let actualFrameCG: CGRect
    let isFocused: Bool
    let isFullscreen: Bool
    let isOccluded: Bool
    let windowLevel: Int
    let border: ResolvedBorder
    let backingScaleFactor: CGFloat
}

struct BorderRenderSpec: Equatable, Sendable {
    let windowId: UInt32
    let frameAppKit: CGRect
    let borderWidth: CGFloat
    let color: BorderColor
    let innerCornerRadius: CGFloat
    let outerCornerRadius: CGFloat
    let windowLevel: Int
    let backingScaleFactor: CGFloat
}

struct BorderReconcileDiff: Equatable, Sendable {
    let remove: [UInt32]
    let upsert: [BorderRenderSpec]
}

enum BorderGeometry {
    static func insetTiledSlot(
        topLeft: Point,
        width: CGFloat,
        height: CGFloat,
        borderWidth: CGFloat,
    ) -> BorderInsetResult {
        guard borderWidth.isFinite, borderWidth > 0 else {
            return BorderInsetResult(
                origin: topLeft,
                size: CGSize(width: max(0, width), height: max(0, height)),
                insetX: 0,
                insetY: 0,
            )
        }

        let insetX = min(borderWidth, max(0, (width - 1) / 2))
        let insetY = min(borderWidth, max(0, (height - 1) / 2))
        let insetWidth: CGFloat = width <= 0 ? 0 : max(1, width - 2 * insetX)
        let insetHeight: CGFloat = height <= 0 ? 0 : max(1, height - 2 * insetY)

        return BorderInsetResult(
            origin: Point(x: topLeft.x + insetX, y: topLeft.y + insetY),
            size: CGSize(width: insetWidth, height: insetHeight),
            insetX: insetX,
            insetY: insetY,
        )
    }

    static func overlayFrameCG(
        actualFrameCG: CGRect,
        borderWidth: CGFloat,
    ) -> CGRect {
        let w = borderWidth.isFinite ? max(0, borderWidth) : 0
        let rect = actualFrameCG.standardized
        return CGRect(
            x: rect.minX - w,
            y: rect.minY - w,
            width: rect.width + 2 * w,
            height: rect.height + 2 * w,
        )
    }

    static func cgToAppKit(
        _ rectCG: CGRect,
        primaryScreenHeight: CGFloat,
    ) -> CGRect {
        CGRect(
            x: rectCG.origin.x,
            y: primaryScreenHeight - (rectCG.origin.y + rectCG.size.height),
            width: rectCG.size.width,
            height: rectCG.size.height,
        )
    }

    static func snapBorderWidth(
        _ width: CGFloat,
        scale: CGFloat,
    ) -> CGFloat {
        guard width.isFinite, width > 0 else { return 0 }
        let s = normalizeScale(scale)
        return max(1 / s, Foundation.round(width * s) / s)
    }

    static func alignToPixelGrid(
        _ rect: CGRect,
        scale: CGFloat,
    ) -> CGRect {
        guard !rect.isNull, !rect.isInfinite else { return rect }
        let r = rect.standardized
        let s = normalizeScale(scale)
        let minX = Foundation.floor(r.minX * s) / s
        let minY = Foundation.floor(r.minY * s) / s
        let width: CGFloat = r.width > 0 ? max(0, Foundation.ceil(r.maxX * s) / s - minX) : 0
        let height: CGFloat = r.height > 0 ? max(0, Foundation.ceil(r.maxY * s) / s - minY) : 0
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    static func concentricRadii(
        innerRadius: CGFloat,
        borderWidth: CGFloat,
        innerSize: CGSize,
        outerSize: CGSize,
    ) -> BorderConcentricRadii {
        let rawInner = innerRadius.isFinite ? max(0, innerRadius) : 0
        let w = borderWidth.isFinite ? max(0, borderWidth) : 0
        let maxInner = max(0, min(innerSize.width, innerSize.height) / 2)
        let maxOuter = max(0, min(outerSize.width, outerSize.height) / 2)
        let inner = min(rawInner, maxInner)
        let rawOuter: CGFloat = inner > 0 ? inner + w : 0
        let outer = min(rawOuter, maxOuter)
        return BorderConcentricRadii(inner: inner, outer: outer)
    }
}

enum BorderPlanner {
    static func plan(
        snapshots: [BorderWindowSnapshot],
        primaryScreenHeight: CGFloat,
    ) -> [UInt32: BorderRenderSpec] {
        let mainMenuLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var result: [UInt32: BorderRenderSpec] = [:]

        for snapshot in snapshots {
            guard snapshot.border.isActive else { continue }
            guard !snapshot.isFullscreen, !snapshot.isOccluded else { continue }
            guard !snapshot.actualFrameCG.isNull, !snapshot.actualFrameCG.isInfinite else { continue }
            guard snapshot.actualFrameCG.size.width > 0, snapshot.actualFrameCG.size.height > 0 else { continue }
            guard snapshot.windowLevel < mainMenuLevel else { continue }

            let color = snapshot.isFocused ? snapshot.border.activeColor : snapshot.border.inactiveColor
            guard !color.isTransparent else { continue }

            let scale = normalizeScale(snapshot.backingScaleFactor)
            let w = BorderGeometry.snapBorderWidth(snapshot.border.width, scale: scale)
            guard w > 0 else { continue }

            let overlayCG = BorderGeometry.overlayFrameCG(
                actualFrameCG: snapshot.actualFrameCG,
                borderWidth: w,
            )
            let frameAppKit = BorderGeometry.alignToPixelGrid(
                BorderGeometry.cgToAppKit(overlayCG, primaryScreenHeight: primaryScreenHeight),
                scale: scale,
            )
            let radii = BorderGeometry.concentricRadii(
                innerRadius: snapshot.border.cornerRadius,
                borderWidth: w,
                innerSize: snapshot.actualFrameCG.size,
                outerSize: frameAppKit.size,
            )

            result[snapshot.windowId] = BorderRenderSpec(
                windowId: snapshot.windowId,
                frameAppKit: frameAppKit,
                borderWidth: w,
                color: color,
                innerCornerRadius: radii.inner,
                outerCornerRadius: radii.outer,
                windowLevel: snapshot.windowLevel,
                backingScaleFactor: scale,
            )
        }

        return result
    }
}

enum BorderReconciler {
    static func diff(
        previous: [UInt32: BorderRenderSpec],
        next: [UInt32: BorderRenderSpec],
    ) -> BorderReconcileDiff {
        let remove = previous.keys.filter { next[$0] == nil }.sorted()
        let upsert = next.values
            .filter { previous[$0.windowId] != $0 }
            .sorted { $0.windowId < $1.windowId }
        return BorderReconcileDiff(remove: remove, upsert: upsert)
    }
}

private func normalizeScale(_ scale: CGFloat) -> CGFloat {
    scale.isFinite && scale > 0 ? scale : 1.0
}
