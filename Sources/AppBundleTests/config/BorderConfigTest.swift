@testable import AppBundle
import Common
import CoreGraphics
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct BorderConfigTest {
    @Test func testDefaultConfigBorder() {
        let toml = try! String(contentsOf: projectRoot.appending(component: "docs/config-examples/default-config.toml"), encoding: .utf8)
        let result = parseConfig(toml)
        assertEquals(result.errors, [])
        assertEquals(result.warnings, [])
        assertEquals(result.config.border, BorderConfig())
        assertEquals(result.config.border.enabled, false)
        assertEquals(result.config.border.width, .constant(4))
        assertEquals(result.config.border.activeColor, .defaultActive)
        assertTrue(result.config.border.inactiveColor.isTransparent)
        assertEquals(result.config.border.cornerRadius, 9)

        let emptyResult = parseConfig("config-version = \(ConfigVersion.max)")
        assertEquals(emptyResult.errors, [])
        assertEquals(emptyResult.config.border, BorderConfig())
    }

    @Test func testParseValidBorderTable() {
        let result = parseConfig(
            """
            config-version = 2
            [border]
                enabled = true
                width = 6
                active-color = '#FF8800'
                inactive-color = '0x80223344'
                corner-radius = 12
            """,
        )
        assertEquals(result.errors, [])
        assertEquals(result.warnings, [])
        assertEquals(
            result.config.border,
            BorderConfig(
                enabled: true,
                width: .constant(6),
                activeColor: BorderColor(red: 1.0, green: 0x88 / 255.0, blue: 0.0, alpha: 1.0),
                inactiveColor: BorderColor(red: 0x22 / 255.0, green: 0x33 / 255.0, blue: 0x44 / 255.0, alpha: 0x80 / 255.0),
                cornerRadius: 12,
            ),
        )

        let dottedResult = parseConfig(
            """
            config-version = 2
            border.enabled = true
            border.width = 0
            border.corner-radius = 0
            border.inactive-color = 'none'
            """,
        )
        assertEquals(dottedResult.errors, [])
        assertEquals(dottedResult.config.border.enabled, true)
        assertEquals(dottedResult.config.border.width, .constant(0))
        assertEquals(dottedResult.config.border.cornerRadius, 0)
        assertTrue(dottedResult.config.border.inactiveColor.isTransparent)
    }

    @Test func testParseBorderColorFormats() {
        // #RGB (opaque)
        assertEquals(
            BorderColor.parse("#f0a"),
            BorderColor(red: 1.0, green: 0.0, blue: 0xAA / 255.0, alpha: 1.0),
        )
        assertEquals(BorderColor.parse("#F0A"), BorderColor.parse("#f0a"))
        assertFalse(BorderColor.parse("#F0A")!.isTransparent)

        // #RGBA (CSS RGBA order)
        assertEquals(
            BorderColor.parse("#f0a8"),
            BorderColor(red: 1.0, green: 0.0, blue: 0xAA / 255.0, alpha: 0x88 / 255.0),
        )
        assertTrue(BorderColor.parse("#F0A0")!.isTransparent)

        // #RRGGBB (opaque)
        assertEquals(BorderColor.parse("#E1E3E4"), .defaultActive)
        assertEquals(BorderColor.parse("#e1e3e4"), .defaultActive)

        // #RRGGBBAA (CSS RGBA order)
        let cssRgba = BorderColor(
            red: 0x11 / 255.0,
            green: 0x22 / 255.0,
            blue: 0x33 / 255.0,
            alpha: 0x44 / 255.0,
        )
        assertEquals(BorderColor.parse("#11223344"), cssRgba)
        assertEquals(BorderColor.parse("#11223300")?.isTransparent, true)

        // 0xRRGGBB (opaque, case-insensitive 0x/0X)
        let opaque = BorderColor(red: 0x49 / 255.0, green: 0x4D / 255.0, blue: 0x64 / 255.0)
        assertEquals(BorderColor.parse("0x494D64"), opaque)
        assertEquals(BorderColor.parse("0X494d64"), opaque)

        // 0xAARRGGBB (JankyBorders/macOS ARGB order)
        assertEquals(BorderColor.parse("0x44112233"), cssRgba)
        assertEquals(BorderColor.parse("0XFFe1E3e4"), .defaultActive)
        assertEquals(BorderColor.parse("0x00112233")?.isTransparent, true)

        // none / transparent (case-insensitive)
        let zeroColor = BorderColor(red: 0, green: 0, blue: 0, alpha: 0)
        assertEquals(BorderColor.parse("none"), zeroColor)
        assertEquals(BorderColor.parse("NONE"), zeroColor)
        assertEquals(BorderColor.parse("transparent"), zeroColor)
        assertEquals(BorderColor.parse("Transparent"), zeroColor)
        assertTrue(zeroColor.isTransparent)
    }

    @Test func testParseBorderColorInvalidFormats() {
        let invalidInputs = [
            "",
            " ",
            " #fff",
            "#fff ",
            " none",
            "none ",
            "#",
            "#1",
            "#12",
            "#12345",
            "#1234567",
            "#123456789",
            "0x",
            "0xfff",
            "0x1234",
            "0x12345",
            "0x1234567",
            "0x123456789",
            "E1E3E4",
            "red",
            "#GGGGGG",
            "#12345z",
            "0x+112233",
            "#11_22_33",
            "#\u{0661}\u{0662}\u{0663}\u{0664}\u{0665}\u{0666}",
        ]
        for input in invalidInputs {
            assertNil(BorderColor.parse(input))
        }
    }

    @Test func testParsePerMonitorBorderWidth() {
        let result = parseConfig(
            """
            config-version = 2
            [border]
                enabled = true
                width = [{ monitor."main" = 6 }, { monitor."secondary" = 2 }, { monitor."built-in" = 0 }, 4]
            """,
        )
        assertEquals(result.errors, [])
        assertEquals(
            result.config.border.width,
            .perMonitor(
                [
                    PerMonitorValue(description: .main, value: 6),
                    PerMonitorValue(description: .secondary, value: 2),
                    PerMonitorValue(description: .pattern("built-in")!, value: 0),
                ],
                default: 4,
            ),
        )
        let resolved = ResolvedBorder(border: result.config.border, monitor: mainMonitorInfo)
        assertEquals(resolved.width, 6)
        assertTrue(resolved.isActive)
    }

    @Test func testInvalidBorderWidthErrors() {
        let negativeConstant = parseConfig(
            """
            config-version = 2
            [border]
                width = -1
            """,
        )
        assertTrue(negativeConstant.allowReloadConfig)
        assertEquals(
            negativeConstant.strErrors,
            ["[ERROR] border.width: Border width must be non-negative, got -1"],
        )
        assertEquals(negativeConstant.config.border.width, .constant(4))

        let negativePerMonitor = parseConfig(
            """
            config-version = 2
            [border]
                width = [{ monitor."main" = -2 }, { monitor."secondary" = 3 }, -5]
            """,
        )
        assertEquals(
            negativePerMonitor.strErrors,
            [
                "[ERROR] border.width: Border width must be non-negative, got -2",
                "[ERROR] border.width: Border width must be non-negative, got -5",
            ],
        )
        assertEquals(
            negativePerMonitor.config.border.width,
            .perMonitor([PerMonitorValue(description: .secondary, value: 3)], default: 4),
        )

        let wrongTypes = parseConfig(
            """
            config-version = 2
            [border]
                width = '4'
            """,
        )
        assertEquals(
            wrongTypes.strErrors,
            ["[ERROR] border.width: Unsupported type: string, expected: Int or array"],
        )

        let badArray = parseConfig(
            """
            config-version = 2
            [border]
                width = [4]
            """,
        )
        assertEquals(
            badArray.strErrors,
            ["[ERROR] border.width: The array must contain at least one monitor pattern"],
        )

        let floatWidth = parseConfig(
            """
            config-version = 2
            [border]
                enabled = true
                width = 4.5
            """,
        )
        assertEquals(
            floatWidth.strErrors,
            ["[ERROR] border.width: Unsupported TOML type: Double"],
        )
    }

    @Test func testInvalidBorderCornerRadiusErrors() {
        let negativeRadius = parseConfig(
            """
            config-version = 2
            [border]
                corner-radius = -3
            """,
        )
        assertEquals(
            negativeRadius.strErrors,
            ["[ERROR] border.corner-radius: Border corner-radius must be non-negative, got -3"],
        )
        assertEquals(negativeRadius.config.border.cornerRadius, 9)

        let wrongType = parseConfig(
            """
            config-version = 2
            [border]
                corner-radius = '9'
            """,
        )
        assertEquals(
            wrongType.strErrors,
            ["[ERROR] border.corner-radius: Expected type is 'Int'. But actual type is 'String'"],
        )
    }

    @Test func testInvalidBorderColorsAndTableErrors() {
        let invalidColors = parseConfig(
            """
            config-version = 2
            [border]
                active-color = 'not-a-color'
                inactive-color = 0xFFE1E3E4
            """,
        )
        assertEquals(
            invalidColors.strErrors,
            [
                "[ERROR] border.active-color: Can't parse color 'not-a-color'. Expected '#RGB', '#RGBA', '#RRGGBB', '#RRGGBBAA', '0xRRGGBB', '0xAARRGGBB', 'none', or 'transparent'",
                "[ERROR] border.inactive-color: Expected type is 'String'. But actual type is 'Int'",
            ],
        )
        assertEquals(invalidColors.config.border.activeColor, .defaultActive)
        assertEquals(invalidColors.config.border.inactiveColor, .defaultInactive)

        let unknownKey = parseConfig(
            """
            config-version = 2
            [border]
                unknown-key = true
            """,
        )
        assertEquals(unknownKey.strErrors, ["[ERROR] border.unknown-key: Unknown key"])

        let emptyTable = parseConfig(
            """
            config-version = 2
            [border]
            """,
        )
        assertEquals(emptyTable.strErrors, ["[ERROR] border: empty table is not allowed here"])

        let nonTable = parseConfig(
            """
            config-version = 2
            border = true
            """,
        )
        assertEquals(
            nonTable.strErrors,
            ["[ERROR] border: Expected type is 'Table'. But actual type is 'Bool'"],
        )
    }

    @Test func testResolvedBorder() {
        let disabled = ResolvedBorder(
            enabled: false,
            width: 6,
            activeColor: .defaultActive,
            inactiveColor: .defaultInactive,
            cornerRadius: 9,
        )
        assertEquals(disabled.enabled, false)
        assertEquals(disabled.width, 0)
        assertFalse(disabled.isActive)
        assertEquals(disabled.cornerRadius, 9)

        let zeroWidth = ResolvedBorder(
            enabled: true,
            width: 0,
            activeColor: .defaultActive,
            inactiveColor: .defaultInactive,
            cornerRadius: 0,
        )
        assertEquals(zeroWidth.width, 0)
        assertFalse(zeroWidth.isActive)
        assertEquals(zeroWidth.cornerRadius, 0)

        let active = ResolvedBorder(
            enabled: true,
            width: 5,
            activeColor: .defaultActive,
            inactiveColor: .defaultInactive,
            cornerRadius: 12,
        )
        assertEquals(active.width, 5)
        assertTrue(active.isActive)
        assertEquals(active.cornerRadius, 12)

        let clamped = ResolvedBorder(
            enabled: true,
            width: -4,
            activeColor: .defaultActive,
            inactiveColor: .defaultInactive,
            cornerRadius: -7,
        )
        assertEquals(clamped.width, 0)
        assertFalse(clamped.isActive)
        assertEquals(clamped.cornerRadius, 0)

        let disabledConfig = BorderConfig(
            enabled: false,
            width: .constant(8),
            activeColor: .defaultActive,
            inactiveColor: .defaultInactive,
            cornerRadius: 10,
        )
        let resolvedDisabled = ResolvedBorder(border: disabledConfig, monitor: mainMonitorInfo)
        assertEquals(resolvedDisabled.width, 0)
        assertFalse(resolvedDisabled.isActive)
    }
}
