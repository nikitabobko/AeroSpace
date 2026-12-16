import Common
import CoreGraphics

private let defaultBorderWidth = 4

struct BorderColor: Equatable, Hashable, Sendable {
    let red: CGFloat // 0.0 ... 1.0
    let green: CGFloat // 0.0 ... 1.0
    let blue: CGFloat // 0.0 ... 1.0
    let alpha: CGFloat // 0.0 ... 1.0

    var isTransparent: Bool { alpha <= 0 }

    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Supports (case-insensitive):
    /// - "none" / "transparent" -> alpha 0 (0, 0, 0, 0)
    /// - "#RGB" (opaque), "#RGBA"
    /// - "#RRGGBB" (opaque), "#RRGGBBAA" (CSS RGBA order)
    /// - "0xRRGGBB" (opaque), "0xAARRGGBB" (JankyBorders/macOS ARGB order)
    /// Returns nil on invalid format, whitespace, wrong length, or non-hex chars.
    static func parse(_ raw: String) -> BorderColor? {
        if raw.isEmpty { return nil }
        let bytes = Array(raw.utf8)
        if bytes.contains(where: { $0 >= 0x80 }) { return nil }

        let lowered = raw.lowercased()
        if lowered == "none" || lowered == "transparent" {
            return BorderColor(red: 0, green: 0, blue: 0, alpha: 0)
        }

        if bytes.first == UInt8(ascii: "#") {
            guard let digits = parseHexNibbles(bytes.dropFirst()) else { return nil }
            switch digits.count {
                case 3:
                    return BorderColor(
                        red: CGFloat(digits[0] * 17) / 255.0,
                        green: CGFloat(digits[1] * 17) / 255.0,
                        blue: CGFloat(digits[2] * 17) / 255.0,
                        alpha: 1.0,
                    )
                case 4:
                    return BorderColor(
                        red: CGFloat(digits[0] * 17) / 255.0,
                        green: CGFloat(digits[1] * 17) / 255.0,
                        blue: CGFloat(digits[2] * 17) / 255.0,
                        alpha: CGFloat(digits[3] * 17) / 255.0,
                    )
                case 6:
                    return BorderColor(
                        red: CGFloat((digits[0] << 4) | digits[1]) / 255.0,
                        green: CGFloat((digits[2] << 4) | digits[3]) / 255.0,
                        blue: CGFloat((digits[4] << 4) | digits[5]) / 255.0,
                        alpha: 1.0,
                    )
                case 8:
                    return BorderColor(
                        red: CGFloat((digits[0] << 4) | digits[1]) / 255.0,
                        green: CGFloat((digits[2] << 4) | digits[3]) / 255.0,
                        blue: CGFloat((digits[4] << 4) | digits[5]) / 255.0,
                        alpha: CGFloat((digits[6] << 4) | digits[7]) / 255.0,
                    )
                default:
                    return nil
            }
        }

        if bytes.count >= 2,
           bytes[0] == UInt8(ascii: "0"),
           bytes[1] == UInt8(ascii: "x") || bytes[1] == UInt8(ascii: "X")
        {
            guard let digits = parseHexNibbles(bytes.dropFirst(2)) else { return nil }
            switch digits.count {
                case 6:
                    return BorderColor(
                        red: CGFloat((digits[0] << 4) | digits[1]) / 255.0,
                        green: CGFloat((digits[2] << 4) | digits[3]) / 255.0,
                        blue: CGFloat((digits[4] << 4) | digits[5]) / 255.0,
                        alpha: 1.0,
                    )
                case 8:
                    return BorderColor(
                        red: CGFloat((digits[2] << 4) | digits[3]) / 255.0,
                        green: CGFloat((digits[4] << 4) | digits[5]) / 255.0,
                        blue: CGFloat((digits[6] << 4) | digits[7]) / 255.0,
                        alpha: CGFloat((digits[0] << 4) | digits[1]) / 255.0,
                    )
                default:
                    return nil
            }
        }

        return nil
    }

    private static func parseHexNibbles(_ bytes: ArraySlice<UInt8>) -> [UInt8]? {
        var nibbles: [UInt8] = []
        nibbles.reserveCapacity(bytes.count)
        for byte in bytes {
            let nibble: UInt8
            switch byte {
                case UInt8(ascii: "0") ... UInt8(ascii: "9"):
                    nibble = byte - UInt8(ascii: "0")
                case UInt8(ascii: "a") ... UInt8(ascii: "f"):
                    nibble = byte - UInt8(ascii: "a") + 10
                case UInt8(ascii: "A") ... UInt8(ascii: "F"):
                    nibble = byte - UInt8(ascii: "A") + 10
                default:
                    return nil
            }
            nibbles.append(nibble)
        }
        return nibbles
    }

    static let defaultActive = BorderColor(red: 0xE1 / 255.0, green: 0xE3 / 255.0, blue: 0xE4 / 255.0, alpha: 1.0) // #E1E3E4
    static let defaultInactive = BorderColor(red: 0x49 / 255.0, green: 0x4D / 255.0, blue: 0x64 / 255.0, alpha: 1.0) // #494D64
}

struct BorderConfig: Withable, Equatable, Sendable {
    var enabled: Bool = false
    var width: DynamicConfigValue<Int> = .constant(defaultBorderWidth)
    var activeColor: BorderColor = .defaultActive
    var inactiveColor: BorderColor = .defaultInactive
    var cornerRadius: Int = 9
}

struct ResolvedBorder: Equatable, Sendable {
    let enabled: Bool
    let width: CGFloat // 0 when !enabled, else CGFloat(max(0, rawWidth))
    let activeColor: BorderColor
    let inactiveColor: BorderColor
    let cornerRadius: CGFloat // CGFloat(max(0, cornerRadius))

    var isActive: Bool { enabled && width > 0 }

    init(
        enabled: Bool,
        width: Int,
        activeColor: BorderColor,
        inactiveColor: BorderColor,
        cornerRadius: Int,
    ) {
        self.enabled = enabled
        self.width = enabled ? CGFloat(max(0, width)) : 0
        self.activeColor = activeColor
        self.inactiveColor = inactiveColor
        self.cornerRadius = CGFloat(max(0, cornerRadius))
    }

    @MainActor init(border: BorderConfig, monitor: any MonitorInfo) {
        self.init(
            enabled: border.enabled,
            width: border.width.getValue(for: monitor),
            activeColor: border.activeColor,
            inactiveColor: border.inactiveColor,
            cornerRadius: border.cornerRadius,
        )
    }
}

private let borderParser: [String: any ParserProtocol<BorderConfig>] = [
    "enabled": Parser(\.enabled, parseBool),
    "width": Parser(\.width, parseBorderWidth),
    "active-color": Parser(\.activeColor, parseBorderColor),
    "inactive-color": Parser(\.inactiveColor, parseBorderColor),
    "corner-radius": Parser(\.cornerRadius, parseBorderCornerRadius),
]

func parseBorder(_ raw: OrderedJson, _ backtrace: ConfigBacktrace, _ c: inout ConfigParserContext) -> BorderConfig {
    parseNonEmptyTable(raw, BorderConfig(), borderParser, backtrace, &c)
}

private func parseBorderWidth(
    _ raw: OrderedJson,
    _ backtrace: ConfigBacktrace,
    _ c: inout ConfigParserContext,
) -> DynamicConfigValue<Int> {
    let parsed = parseDynamicValue(raw, ofType: Int.self, defaultBorderWidth, backtrace, &c)
    switch parsed {
        case .constant(let value):
            if value < 0 {
                c.errors.append(.init(backtrace, "Border width must be non-negative, got \(value)"))
                return .constant(defaultBorderWidth)
            }
            return parsed
        case .perMonitor(let rules, let defaultValue):
            var validRules: [PerMonitorValue<Int>] = []
            for rule in rules {
                if rule.value < 0 {
                    c.errors.append(.init(backtrace, "Border width must be non-negative, got \(rule.value)"))
                } else {
                    validRules.append(rule)
                }
            }
            let sanitizedDefault: Int
            if defaultValue < 0 {
                c.errors.append(.init(backtrace, "Border width must be non-negative, got \(defaultValue)"))
                sanitizedDefault = defaultBorderWidth
            } else {
                sanitizedDefault = defaultValue
            }
            return .perMonitor(validRules, default: sanitizedDefault)
    }
}

private func parseBorderColor(_ raw: OrderedJson, _ backtrace: ConfigBacktrace) -> ResOrConfigParseDiagnostic<BorderColor> {
    parseString(raw, backtrace).flatMap { rawColor in
        BorderColor.parse(rawColor).toResult(
            .init(
                backtrace,
                "Can't parse color \(rawColor.singleQuoted). Expected '#RGB', '#RGBA', '#RRGGBB', '#RRGGBBAA', '0xRRGGBB', '0xAARRGGBB', 'none', or 'transparent'",
            ),
        )
    }
}

private func parseBorderCornerRadius(_ raw: OrderedJson, _ backtrace: ConfigBacktrace) -> ResOrConfigParseDiagnostic<Int> {
    parseInt(raw, backtrace).flatMap { value in
        value >= 0
            ? .success(value)
            : .failure(.init(backtrace, "Border corner-radius must be non-negative, got \(value)"))
    }
}
