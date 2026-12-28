public struct EchoCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .echo,
        help: echo_help_generated,
        flags: [
            "--stderr": trueBoolFlag(\.isStderr),
            "--window-id": windowIdSubArgParser(),
            "--window-id-native": windowIdNativeSubArgParser(),
        ],
        posArgs: [
            doubleDashArg(mandatory: true),
            newMandatoryPosArgParser(\.args, consumeWholeArrayOfInterpolatedPosArgs, placeholder: "<string>"),
        ],
        conflictingFlags: [],
    )

    public var args: Lateinit<[[InterToken<InterVar>]]> = .uninitialized
    public var isStderr: Bool = false
}

private func consumeWholeArrayOfInterpolatedPosArgs(i: PosArgParserInput) -> ParsedCliArgs<[[InterToken<InterVar>]]> {
    let args = i.args.slice(i.index...).orDie().toArray()
    let interVars = args.mapAllOrFailure { arg in
        arg.interpolationTokens(interpolationChar: "%", ofInterVarType: InterVar.self)
    }
    return .init(interVars, advanceBy: args.count)
}
