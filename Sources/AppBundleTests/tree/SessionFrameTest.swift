@testable import AppBundle
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SessionFrameTest {
    private let external = Rect(topLeftX: -3200, topLeftY: -120, width: 3200, height: 1600)
    private let laptop = Rect(topLeftX: 0, topLeftY: 33, width: 1728, height: 1084)

    @Test func testRelativeOriginAndPointSizeSurviveEncoding() throws {
        let window = Rect(topLeftX: -2400, topLeftY: 280, width: 640, height: 480)
        let frame = try #require(SessionFrame(window, in: external))
        let decoded = try JSONDecoder().decode(SessionFrame.self, from: JSONEncoder().encode(frame))
        #expect(decoded == frame)
        #expect(decoded.rect(in: external)?.topLeftCorner == window.topLeftCorner)
        let restored = try #require(decoded.rect(in: laptop))
        #expect(restored.topLeftCorner == Point(x: 432, y: 304))
        #expect(restored.size == window.size)
    }

    @Test func testClampsPositionAndSizeToUsableArea() throws {
        let window = Rect(topLeftX: -800, topLeftY: 1080, width: 640, height: 400)
        let frame = try #require(SessionFrame(window, in: external))
        let restored = try #require(frame.rect(in: laptop))
        #expect(restored.bottomRightCorner == laptop.bottomRightCorner)
        #expect(restored.size == window.size)

        let oversized = try #require(SessionFrame(external, in: external))
        let fitted = try #require(oversized.rect(in: laptop))
        #expect(fitted.topLeftCorner == laptop.topLeftCorner)
        #expect(fitted.size == laptop.size)
    }

    @Test func testRejectsEmptyDisplay() throws {
        let empty = Rect(topLeftX: 0, topLeftY: 0, width: 0, height: 0)
        #expect(SessionFrame(laptop, in: empty) == nil)
        let frame = try #require(SessionFrame(laptop, in: laptop))
        #expect(frame.rect(in: empty) == nil)
    }

    @Test func testInvalidSavedSizeDoesNotBlockNormalUnhide() throws {
        setUpWorkspacesForTests()
        let workspace = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let data = Data(#"{"x":0,"y":0,"width":0,"height":480}"#.utf8)
        let frame = try JSONDecoder().decode(SessionFrame.self, from: data)

        window.restoreSessionFrame(frame, on: workspace)

        #expect(!window.needsSessionFrameRestore)
    }

    @Test func testParkedWindowDoesNotOverwriteSavedPosition() throws {
        setUpWorkspacesForTests()
        let workspace = Workspace.getOrCreate(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let visible = Rect(topLeftX: 100, topLeftY: 80, width: 640, height: 480)
        let parked = Rect(topLeftX: 1688, topLeftY: 1085, width: 640, height: 480)
        window.rememberSessionFrame(visible, in: laptop)
        let saved = try #require(window.sessionFrame)
        window.rememberSessionFrame(parked, in: laptop)
        #expect(window.sessionFrame == saved)

        window.restoreSessionFrame(saved, on: workspace)
        window.rememberSessionFrame(laptop, in: laptop)
        #expect(window.sessionFrame == saved)
        #expect(window.needsSessionFrameRestore)
    }
}
