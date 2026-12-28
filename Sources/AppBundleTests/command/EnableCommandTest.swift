@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct EnableCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("enable off --keep-windows-hidden", EnableCmdArgs(rawArgs: [], targetState: .off).with(\.keepWindowsHidden, true))
        testParseSingleCommandSucc("enable --keep-windows-hidden toggle", EnableCmdArgs(rawArgs: [], targetState: .toggle).with(\.keepWindowsHidden, true))
        assertEquals(parseCommand("enable on --keep-windows-hidden").errorOrNil, "--keep-windows-hidden is incompatible with 'on' argument")
        assertEquals(parseCommand("enable toggle --fail-if-noop").errorOrNil, "--fail-if-noop is incompatible with 'toggle' argument")
    }

    @Test func testKeepWindowsHidden() async {
        await parseCommand("enable off --keep-windows-hidden").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(TrayMenuModel.shared.enabledState, .off(keepWindowsHidden: true))

        // Not a noop. Windows must be unhidden
        let result = await parseCommand("enable off --fail-if-noop").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(TrayMenuModel.shared.enabledState, .off(keepWindowsHidden: false))

        await parseCommand("enable on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(TrayMenuModel.shared.enabledState, .on)

        await parseCommand("enable toggle --keep-windows-hidden").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(TrayMenuModel.shared.enabledState, .off(keepWindowsHidden: true))

        await parseCommand("enable toggle --keep-windows-hidden").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(TrayMenuModel.shared.enabledState, .on)

        await parseCommand("enable toggle").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(TrayMenuModel.shared.enabledState, .off(keepWindowsHidden: false))

        await parseCommand("enable on").cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    @Test func testNoop() async {
        assertEquals(await parseCommand("enable on --fail-if-noop").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 2)
        await parseCommand("enable off --keep-windows-hidden").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(await parseCommand("enable off --keep-windows-hidden --fail-if-noop").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 2)
        await parseCommand("enable on").cmdOrDie.run(.defaultEnv, .emptyStdin)
    }
}
