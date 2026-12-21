@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct DoubleTapModifierBindingTest {
    init() { setUpWorkspacesForTests() }

    @Test func testDoubleTapModifierBindingParsingAndDetector() {
        let parsed = parseConfig(
            """
            config-version = 2
            [mode.main.binding]
            alt-alt = 'workspace-back-and-forth'
            """,
        )
        assertEquals(parsed.errors, [])
        assertEquals(parsed.config.modes[mainModeId]?.bindings["alt-alt"]?.trigger, .doubleTapModifier(.option))

        var detector = DoubleTapModifierState()
        // Two clean Option taps within 350ms trigger .option
        assertNil(detector.handleFlagsChanged(.option, at: 1.00))
        assertNil(detector.handleFlagsChanged([], at: 1.08))
        assertNil(detector.handleFlagsChanged(.option, at: 1.22))
        assertEquals(detector.handleFlagsChanged([], at: 1.30), .option)

        // Pressing another key while Option is held cancels double-tap (e.g. Option+1 -> Option+2)
        assertNil(detector.handleFlagsChanged(.option, at: 2.00))
        detector.handleKeyDown()
        assertNil(detector.handleFlagsChanged([], at: 2.08))
        assertNil(detector.handleFlagsChanged(.option, at: 2.15))
        assertNil(detector.handleFlagsChanged([], at: 2.22))

        // Slow second tap (> 350ms) does not trigger
        assertNil(detector.handleFlagsChanged(.option, at: 3.00))
        assertNil(detector.handleFlagsChanged([], at: 3.05))
        assertNil(detector.handleFlagsChanged(.option, at: 3.55))
        assertNil(detector.handleFlagsChanged([], at: 3.60))

        // Multi-modifier combo (Option+Shift) does not trigger
        assertNil(detector.handleFlagsChanged(.option, at: 4.00))
        assertNil(detector.handleFlagsChanged([.option, .shift], at: 4.04))
        assertNil(detector.handleFlagsChanged([], at: 4.10))
    }
}
