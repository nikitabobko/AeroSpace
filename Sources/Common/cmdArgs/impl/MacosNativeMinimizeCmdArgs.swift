public struct MacosNativeMinimizeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .macosNativeMinimize,
        help: macos_native_minimize_help_generated,
        flags: [
            "--window-id": windowIdSubArgParser(),
            "--window-id-native": windowIdNativeSubArgParser(),
        ],
        posArgs: [],
    )
}
