@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowIdNativeFlagTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParseWindowIdNativeOnAllWindowIdCommands() {
        let commandsWithWindowId: [(name: String, suffix: String)] = [
            ("close", ""),
            ("debug-windows", ""),
            ("echo", "-- hello"),
            ("focus", ""),
            ("fullscreen", ""),
            ("join-with", "left"),
            ("layout", "floating tiling"),
            ("macos-native-fullscreen", ""),
            ("macos-native-minimize", ""),
            ("move", "left"),
            ("move-node-to-monitor", "next"),
            ("move-node-to-workspace", "2"),
            ("resize", "smart +10"),
            ("run-callback", "on-window-detected"),
            ("split", "horizontal"),
            ("swap", "left"),
        ]

        for (name, suffix) in commandsWithWindowId {
            let cmdStr = suffix.isEmpty
                ? "\(name) --window-id-native 25139"
                : "\(name) --window-id-native 25139 \(suffix)"
            #expect(parseCommand(cmdStr).errorOrNil == nil, "Expected '\(cmdStr)' to parse without error")

            let conflictStr = suffix.isEmpty
                ? "\(name) --window-id 1 --window-id-native 25139"
                : "\(name) --window-id 1 --window-id-native 25139 \(suffix)"
            assertEquals(
                parseCommand(conflictStr).errorOrNil,
                "ERROR: Conflicting flags: --window-id, --window-id-native",
            )

            if case .help(let help) = parseCmdArgs([name, "--help"].slice) {
                #expect(help.contains("--window-id-native"), "Expected '\(name) --help' to mention --window-id-native")
            } else {
                Issue.record("Expected '\(name) --help' to return help text")
            }
        }
    }

    @Test func testParseValidationAndConflicts() {
        assertEquals(
            parseCommand("layout --window-id-native not-a-number floating").errorOrNil,
            "ERROR: Failed to parse 'not-a-number' CLI argument: Can't convert 'not-a-number' to native window ID",
        )
        assertEquals(
            parseCommand("layout --window-id-native 25139 --workspace 2 tiles").errorOrNil,
            "ERROR: Conflicting flags: --window-id-native, --workspace",
        )
        assertEquals(
            parseCommand("layout --for-next-detected-window --window-id-native 25139 floating").errorOrNil,
            "ERROR: Conflicting flags. This flag: '--for-next-detected-window' conflicts with these flags: --window-id-native",
        )
        assertEquals(
            parseCommand("focus --window-id-native 25139 --ignore-floating").errorOrNil,
            "--window-id-native is incompatible with other options",
        )
        assertEquals(
            parseCommand("focus --window-id-native 25139 --wrap-around").errorOrNil,
            "--window-id-native is incompatible with other options",
        )
        assertEquals(
            parseCommand("move-node-to-workspace --window-id-native 25139 next").errorOrNil,
            "--window-id-native is incompatible with (next|prev)",
        )
        assertEquals(
            parseCommand("run-callback --window-id-native 25139 on-focus-changed").errorOrNil,
            "--window-id-native is only allowed with 'on-window-detected'",
        )
        assertEquals(
            parseCommand("run-callback --for-every-window --window-id-native 25139 on-window-detected").errorOrNil,
            "ERROR: Conflicting flags: --for-every-window, --window-id-native",
        )
    }

    @Test func testLayoutByNativeWindowIdWhenOpaqueIdDiffers() async {
        let workspace = Workspace.getOrCreate(byName: name)
        let root = workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, nativeWindowId: 10001, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, nativeWindowId: 25139, parent: $0)
        }

        // Passing native CGWindowID to --window-id fails when opaque ID differs
        let wrongFlag = await parseCommand("layout --window-id 25139 floating tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(wrongFlag.exitCode.rawValue, 2)
        assertEquals(wrongFlag.stderr, ["Invalid <window-id> 25139 passed to --window-id"])

        // Passing native CGWindowID to --window-id-native resolves to opaque window 2
        let rightFlag = await parseCommand("layout --window-id-native 25139 floating tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(rightFlag.exitCode.rawValue, 0)
        assertEquals(workspace.floatingWindows.map(\.windowId), [2])
        assertEquals(root.layoutDescription, .h_tiles([.window(1)]))

        // Unknown native window ID reports a clear error
        let unknown = await parseCommand("layout --window-id-native 99999 floating tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(unknown.exitCode.rawValue, 2)
        assertEquals(unknown.stderr, ["Invalid <window-id-native> 99999 passed to --window-id-native"])
    }

    @Test func testFocusByNativeWindowId() async {
        Workspace.getOrCreate(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, nativeWindowId: 10001, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, nativeWindowId: 25139, parent: $0)
        }

        let result = await parseCommand("focus --window-id-native 25139").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(globalFocus.windowOrNil?.windowId, 2)

        let unknown = await parseCommand("focus --window-id-native 99999").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(unknown.exitCode.rawValue, 2)
        assertEquals(unknown.stderr, ["Invalid <window-id-native> 99999 passed to --window-id-native"])
    }

    @Test func testMoveNodeToWorkspaceByNativeWindowId() async {
        let ws1 = Workspace.getOrCreate(byName: "ws1")
        let ws2 = Workspace.getOrCreate(byName: "ws2")
        ws1.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, nativeWindowId: 10001, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, nativeWindowId: 25139, parent: $0)
        }

        let result = await parseCommand("move-node-to-workspace --window-id-native 25139 ws2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(ws1.allLeafWindowsRecursive.map(\.windowId), [1])
        assertEquals(ws2.allLeafWindowsRecursive.map(\.windowId), [2])
    }
}
