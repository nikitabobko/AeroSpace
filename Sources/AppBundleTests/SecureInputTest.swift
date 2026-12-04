@testable import AppBundle
import Testing

struct SecureInputTest {
    @Test func reportsOnlyTheConsoleSessionOwner() {
        #expect(secureInputOwnerPid(in: [
            ["kCGSSessionOnConsoleKey": false, "kCGSSessionSecureInputPID": 12],
            ["kCGSSessionOnConsoleKey": true, "kCGSSessionSecureInputPID": 34],
        ]) == 34)
    }

    @Test func ignoresMissingOrInvalidOwners() {
        #expect(secureInputOwnerPid(in: [["kCGSSessionOnConsoleKey": true]]) == nil)
        #expect(secureInputOwnerPid(in: [
            ["kCGSSessionOnConsoleKey": true, "kCGSSessionSecureInputPID": 0],
        ]) == nil)
    }
}
