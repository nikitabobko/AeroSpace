public struct ReloadConfigCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .reloadConfig,
        help: reload_config_help_generated,
        flags: [
            "--no-gui": trueBoolFlag(\.noGui),
            "--dry-run": trueBoolFlag(\.dryRun),
            "--warnings-as-errors": trueBoolFlag(\.warningsAsErrors),
            "--config-path": singleValueSubArgParser(\.configPath, "<path>", parseConfigPath),
        ],
        posArgs: [],
    )

    public var noGui: Bool = false
    public var dryRun: Bool = false
    public var warningsAsErrors: Bool = false
    public var configPath: String?
}

public func parseReloadConfigCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ReloadConfigCmdArgs> {
    parseSpecificCmdArgs(ReloadConfigCmdArgs(rawArgs: args), args)
        .filter("--config-path requires --dry-run") { ($0.configPath != nil).implies($0.dryRun) }
}

// The server resolves the path, and its working directory differs from the one of the CLI
private func parseConfigPath(_ str: String) -> ResOrStr<String> {
    str.hasPrefix("/") ? .success(str) : .failure("Path must be absolute")
}
