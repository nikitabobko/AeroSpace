public struct QuitServerCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .quitServer,
        help: quit_server_help_generated,
        flags: [:],
        posArgs: [],
    )
}
