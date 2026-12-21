public struct WindowSwitcherCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .windowSwitcher,
        help: window_switcher_help_generated,
        flags: [:],
        posArgs: [],
    )
}
