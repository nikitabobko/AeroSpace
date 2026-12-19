@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SubscribeCmdArgsTest {
    @Test func testParseValidEvents() {
        let result = parseSubscribeCmdArgs(["focus-changed", "mode-changed"].slice)
        switch result {
            case .cmd(let args):
                assertEquals(args.events, Set([.focusChanged, .modeChanged]))
            case .help, .failure:
                Issue.record(Comment(rawValue: "Expected success"))
        }
    }

    @Test func testParseAllFlag() {
        let result = parseSubscribeCmdArgs(["--all"].slice)
        switch result {
            case .cmd(let args):
                assertEquals(args.events, Set(ServerEventType.allCases))
            case .help, .failure:
                Issue.record(Comment(rawValue: "Expected success"))
        }
    }

    @Test func testParseMonitorAndConfigEvents() {
        let result = parseSubscribeCmdArgs(["monitor-changed", "config-reloaded"].slice)
        switch result {
            case .cmd(let args):
                assertEquals(args.events, Set([.monitorChanged, .configReloaded]))
            case .help, .failure:
                Issue.record(Comment(rawValue: "Expected success"))
        }
    }

    @Test func testSerializeMonitorChanged() throws {
        let event = ServerEvent.monitorChanged(monitors: [
            .init(monitorId: 1, monitorName: "Built-in"),
            .init(monitorId: 2, monitorName: "DELL"),
        ])
        assertEquals(event.eventType, .monitorChanged)
        assertEquals(
            try encode(event),
            #"{"_event":"monitor-changed","monitors":[{"monitorId":1,"monitorName":"Built-in"},{"monitorId":2,"monitorName":"DELL"}]}"#,
        )
    }

    @Test func testSerializeConfigReloaded() throws {
        assertEquals(ServerEvent.configReloaded(ok: true).eventType, .configReloaded)
        assertEquals(try encode(.configReloaded(ok: true)), #"{"_event":"config-reloaded","ok":true}"#)
        assertEquals(try encode(.configReloaded(ok: false)), #"{"_event":"config-reloaded","ok":false}"#)
    }

    @Test func testParseUnknownEvent() {
        let result = parseSubscribeCmdArgs(["unknown-event"].slice)
        switch result {
            case .cmd, .help:
                Issue.record(Comment(rawValue: "Expected failure"))
            case .failure(let err):
                let expectedMsg = """
                    ERROR: Can't parse 'unknown-event'.
                           Possible values: (focus-changed|focused-monitor-changed|focused-workspace-changed|mode-changed|window-detected|binding-triggered|monitor-changed|config-reloaded)
                    """
                assertEquals(err, .init(expectedMsg, 2))
        }
    }

    @Test func testParseDuplicateEvent() {
        let result = parseSubscribeCmdArgs(["focus-changed", "focus-changed"].slice)
        switch result {
            case .cmd, .help:
                Issue.record(Comment(rawValue: "Expected failure"))
            case .failure(let err):
                assertEquals(err, .init("ERROR: Duplicate event 'focus-changed'", 2))
        }
    }

    @Test func testParseNoEvents() {
        let result = parseSubscribeCmdArgs([String]().slice)
        switch result {
            case .cmd, .help:
                Issue.record(Comment(rawValue: "Expected failure"))
            case .failure(let err):
                assertEquals(err, .init("Either --all or at least one <event> must be specified", 2))
        }
    }

    @Test func testParseAllWithEventsConflict() {
        let result = parseSubscribeCmdArgs(["--all", "focus-changed"].slice)
        switch result {
            case .cmd, .help:
                Issue.record(Comment(rawValue: "Expected failure"))
            case .failure(let err):
                assertEquals(err, .init("--all conflicts with specifying individual events", 2))
        }
    }

    private func encode(_ event: ServerEvent) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return String(decoding: try encoder.encode(event), as: UTF8.self)
    }
}
