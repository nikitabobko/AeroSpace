@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ReloadConfigCommandTest {
    @Test func testParseReloadConfigCommand() {
        testParseSingleCommandSucc("reload-config", ReloadConfigCmdArgs(rawArgs: []))
        testParseSingleCommandSucc("reload-config --dry-run", ReloadConfigCmdArgs(rawArgs: []).with(\.dryRun, true))
        testParseSingleCommandSucc(
            "reload-config --dry-run --config-path /tmp/aerospace.toml",
            ReloadConfigCmdArgs(rawArgs: []).with(\.dryRun, true).with(\.configPath, "/tmp/aerospace.toml"),
        )
        testParseSingleCommandSucc(
            "reload-config --config-path /tmp/aerospace.toml --dry-run --no-gui",
            ReloadConfigCmdArgs(rawArgs: []).with(\.dryRun, true).with(\.noGui, true).with(\.configPath, "/tmp/aerospace.toml"),
        )
    }

    @Test func testParseConfigPathFailures() {
        assertEquals(parseCommand("reload-config --config-path /tmp/aerospace.toml").errorOrNil, "--config-path requires --dry-run")
        assertEquals(parseCommand("reload-config --dry-run --config-path").errorOrNil, "ERROR: '--config-path' must be followed by '<path>'")
        assertEquals(
            parseCommand("reload-config --dry-run --config-path aerospace.toml").errorOrNil,
            "ERROR: Failed to parse 'aerospace.toml' CLI argument: Path must be absolute",
        )
    }
}
