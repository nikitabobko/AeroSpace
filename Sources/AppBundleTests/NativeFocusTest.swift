@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct NativeFocusTest {
    @Test func testPreCancelledPublicFocusRunsNoActions() {
        let job = RunLoopJob(.cancellable)
        job.cancel()
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                setFocused: { actions.append("setFocused") },
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, [])
    }

    @Test func testPublicFocusCancellationDuringSetMainSkipsRaiseAndActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: {
                    actions.append("setMain")
                    job.cancel()
                },
                setFocused: { actions.append("setFocused") },
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain"])
    }

    @Test func testPublicFocusCancellationDuringSetFocusedSkipsRaiseAndActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                setFocused: {
                    actions.append("setFocused")
                    job.cancel()
                },
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain", "setFocused"])
    }

    @Test func testPublicFocusCancellationDuringRaiseSkipsActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                setFocused: { actions.append("setFocused") },
                raise: {
                    actions.append("raise")
                    job.cancel()
                },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain", "setFocused", "raise"])
    }

    @Test func testUncancelledPublicFocusRunsActionsInOrder() throws {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        try performPublicNativeFocus(
            job: job,
            setMain: { actions.append("setMain") },
            setFocused: { actions.append("setFocused") },
            raise: { actions.append("raise") },
            activate: { actions.append("activate") },
        )

        assertEquals(actions, ["setMain", "setFocused", "raise", "activate"])
    }

    @Test func testSupersededPublicFocusStopsAndReplacementCompletes() throws {
        let firstJob = RunLoopJob(.cancellable)
        let secondJob = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: firstJob,
                setMain: {
                    actions.append("first.setMain")
                    firstJob.cancel()
                },
                setFocused: { actions.append("first.setFocused") },
                raise: { actions.append("first.raise") },
                activate: { actions.append("first.activate") },
            )
        }

        try performPublicNativeFocus(
            job: secondJob,
            setMain: { actions.append("second.setMain") },
            setFocused: { actions.append("second.setFocused") },
            raise: { actions.append("second.raise") },
            activate: { actions.append("second.activate") },
        )

        assertEquals(actions, ["first.setMain", "second.setMain", "second.setFocused", "second.raise", "second.activate"])
    }

    @Test func testNonCancellablePublicFocusRunsActionsAfterCancel() throws {
        let job = RunLoopJob(.nonCancellable)
        job.cancel()
        var actions: [String] = []

        try performPublicNativeFocus(
            job: job,
            setMain: { actions.append("setMain") },
            setFocused: { actions.append("setFocused") },
            raise: { actions.append("raise") },
            activate: { actions.append("activate") },
        )

        assertFalse(job.isCancelled)
        assertEquals(actions, ["setMain", "setFocused", "raise", "activate"])
    }

    @Test func testFastNativeFocusOnSingleMonitorUnchanged() {
        for screensHaveSeparateSpaces in [false, true] {
            assertTrue(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 1,
                isLastFocusedWindow: false,
            ))
            assertTrue(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 2,
                isLastFocusedWindow: true,
            ))
            assertFalse(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 2,
                isLastFocusedWindow: false,
            ))
            assertFalse(shouldUseFastNativeFocus(
                screensHaveSeparateSpaces: screensHaveSeparateSpaces,
                isMultiMonitor: false,
                windowsCount: 0,
                isLastFocusedWindow: false,
            ))
        }
    }

    @Test func testFastNativeFocusOnMultiMonitorWithSeparateSpacesOffRequiresSingleWindow() {
        assertTrue(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 1,
            isLastFocusedWindow: false,
        ))
        assertTrue(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 1,
            isLastFocusedWindow: true,
        ))
        assertFalse(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 2,
            isLastFocusedWindow: true,
        ))
        assertFalse(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 2,
            isLastFocusedWindow: false,
        ))
        assertFalse(shouldUseFastNativeFocus(
            screensHaveSeparateSpaces: false,
            isMultiMonitor: true,
            windowsCount: 0,
            isLastFocusedWindow: true,
        ))
    }

    @Test func testFastNativeFocusDisabledOnMultiMonitorWithSeparateSpacesOn() {
        for windowsCount in [0, 1, 2] {
            for isLastFocusedWindow in [false, true] {
                assertFalse(shouldUseFastNativeFocus(
                    screensHaveSeparateSpaces: true,
                    isMultiMonitor: true,
                    windowsCount: windowsCount,
                    isLastFocusedWindow: isLastFocusedWindow,
                ))
            }
        }
    }

    private func assertCancellation(
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> (),
    ) {
        do {
            try body()
            failExpectedActual("CancellationError", "no error thrown", sourceLocation: sourceLocation)
        } catch is CancellationError {
            // expected
        } catch {
            failExpectedActual("CancellationError", error, sourceLocation: sourceLocation)
        }
    }
}
