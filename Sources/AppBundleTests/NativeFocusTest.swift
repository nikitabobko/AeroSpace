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
                raise: { actions.append("raise") },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain"])
    }

    @Test func testPublicFocusCancellationDuringRaiseSkipsActivate() {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        assertCancellation {
            try performPublicNativeFocus(
                job: job,
                setMain: { actions.append("setMain") },
                raise: {
                    actions.append("raise")
                    job.cancel()
                },
                activate: { actions.append("activate") },
            )
        }

        assertEquals(actions, ["setMain", "raise"])
    }

    @Test func testUncancelledPublicFocusRunsActionsInOrder() throws {
        let job = RunLoopJob(.cancellable)
        var actions: [String] = []

        try performPublicNativeFocus(
            job: job,
            setMain: { actions.append("setMain") },
            raise: { actions.append("raise") },
            activate: { actions.append("activate") },
        )

        assertEquals(actions, ["setMain", "raise", "activate"])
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
                raise: { actions.append("first.raise") },
                activate: { actions.append("first.activate") },
            )
        }

        try performPublicNativeFocus(
            job: secondJob,
            setMain: { actions.append("second.setMain") },
            raise: { actions.append("second.raise") },
            activate: { actions.append("second.activate") },
        )

        assertEquals(actions, ["first.setMain", "second.setMain", "second.raise", "second.activate"])
    }

    @Test func testNonCancellablePublicFocusRunsActionsAfterCancel() throws {
        let job = RunLoopJob(.nonCancellable)
        job.cancel()
        var actions: [String] = []

        try performPublicNativeFocus(
            job: job,
            setMain: { actions.append("setMain") },
            raise: { actions.append("raise") },
            activate: { actions.append("activate") },
        )

        assertFalse(job.isCancelled)
        assertEquals(actions, ["setMain", "raise", "activate"])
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
