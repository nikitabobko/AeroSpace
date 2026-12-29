nonisolated(unsafe) public var _isCli = true
var isCli: Bool { unsafe _isCli }
var isServer: Bool { unsafe !_isCli }

nonisolated(unsafe) public var _isUnitTest: Bool = true
public var isUnitTest: Bool { unsafe _isUnitTest }

nonisolated(unsafe) public var _terminationHandler: TerminationHandler? = nil
public var terminationHandler: TerminationHandler? { unsafe _terminationHandler }

nonisolated(unsafe) public var _experimentalNativeTabs: Bool? = nil
public var experimentalNativeTabs: Bool { unsafe _experimentalNativeTabs == true }

public protocol TerminationHandler: Sendable {
    @MainActor
    func beforeTermination(isDie: Bool)
}
