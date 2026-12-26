@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct SessionPersistenceTest {
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString + "/layout.json")

    init() {
        setUpWorkspacesForTests()
        config.restoreLayoutOnStartup = true
        let workspace = Workspace.getOrCreate(byName: "1")
        TestWindow.new(id: 7, parent: workspace.rootTilingContainer)
        _ = workspace.focusWorkspace()
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        config.restoreLayoutOnStartup = false
    }

    private func identify(_ window: Window) -> SessionIdentity? {
        let launched = Date(timeIntervalSince1970: 123.123456)
        return SessionIdentity(nativeId: UInt32(window.windowId.rawId), pid: 321, launched: launched, bundle: nil)
    }

    private func session(locked: Bool = false) -> SessionPersistence {
        SessionPersistence(file: file, identify: identify, isLocked: { locked })
    }

    private func saveOnQuit() {
        let store = session()
        store.didScanWindows(complete: true)
        store.didStart()
        store.quit()
    }

    private func restart() async -> SessionPersistence {
        setUpWorkspacesForTests()
        config.restoreLayoutOnStartup = true

        let store = session()
        let world = await prepareStartupLayout(nil, session: store)
        #expect(world == nil)
        return store
    }

    @Test(arguments: [true, false])
    func testCrashRecoveryNeverReplaysAnOlderAutosave(accept: Bool) async throws {
        defer { cleanUp() }
        saveOnQuit()
        try #require(await SessionWriter.read(file) != nil)

        let store = session()
        let world = await prepareStartupLayout(PersistedWorld(isDie: true), session: store) { accept }

        #expect((world != nil) == accept)
        #expect(!store.isRestoring)
    }

    @Test func testRegularQuitTakesPrecedenceWhenEnablingAutosave() async throws {
        defer { cleanUp() }
        saveOnQuit()
        try #require(await SessionWriter.read(file) != nil)

        let store = session()
        let world = await prepareStartupLayout(PersistedWorld(isDie: false), session: store) {
            Issue.record("A regular quit must not ask about crash recovery")
            return false
        }

        #expect(world != nil)
        #expect(!store.isRestoring)
    }

    @Test func testWritesInOrderAndSkipsIdenticalState() async throws {
        defer { cleanUp() }
        let writer = SessionWriter(file: file)
        let first = try #require(SessionLayout.capture(identify: identify))

        #expect(writer.submit(first))
        #expect(!writer.submit(first))

        Workspace.getOrCreate(byName: "1").rootTilingContainer.layout = .accordion
        let second = try #require(SessionLayout.capture(identify: identify))
        #expect(writer.submit(second))
        writer.drain()

        #expect(await SessionWriter.read(file) == second)
        #expect(!writer.submit(second))
    }

    @Test func testQuitDuringStartupIsFinal() {
        defer { cleanUp() }
        let store = session()
        store.didScanWindows(complete: true)

        store.quit()
        store.didStart()
        store.quit()

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func testSaveOnQuitAndRestoreOnlyOnce() async throws {
        defer { cleanUp() }
        saveOnQuit() // The ten-second autosave interval hasn't elapsed yet.

        let saved = try #require(await SessionWriter.read(file))
        #expect(saved.focusedWorkspace == "1")

        let restarted = await restart()
        let root = Workspace.getOrCreate(byName: "9").rootTilingContainer
        let new = TestWindow.new(id: 15, parent: root)
        let old = TestWindow.new(id: 7, parent: root)

        #expect(!restarted.handleDetectedWindow(new))
        #expect(restarted.handleDetectedWindow(old))
        #expect(restarted.restoreAtStartup([new, old]))

        #expect(!restarted.handleDetectedWindow(old))
        #expect(!restarted.restoreAtStartup([new, old]))
        #expect(old.nodeWorkspace?.name == "1")
        #expect(new.nodeWorkspace?.name == "9")
        #expect(globalFocus.workspace.name == "1")
    }

    @Test func testAutosaveCombinesRefreshesAndUsesLatestLayout() async throws {
        defer { cleanUp() }
        config.layoutAutosaveInterval = 1
        let store = session()
        store.didStart()
        store.didScanWindows(complete: true)
        for _ in 1 ... 5 {
            store.beginRefresh()
            store.endRefresh()
        }

        let latest = Workspace.getOrCreate(byName: "2")
        TestApp.shared.windows[0].bindAsFloatingWindow(to: latest)
        _ = latest.focusWorkspace()
        #expect(!FileManager.default.fileExists(atPath: file.path))

        for _ in 0 ..< 60 {
            if FileManager.default.fileExists(atPath: file.path) { break }
            try await Task.sleep(for: .milliseconds(50))
        }

        let saved = try #require(await SessionWriter.read(file))
        #expect(saved.focusedWorkspace == "2")
        #expect(saved.windows[7]?.floating == true)

        _ = Workspace.getOrCreate(byName: "1").focusWorkspace()
        store.quit()
        #expect(await SessionWriter.read(file)?.focusedWorkspace == "1")
    }

    enum SaveBlocker: CaseIterable {
        case disabled, locked, timeout, refreshing, starting, empty
    }

    @Test(arguments: SaveBlocker.allCases)
    func testUnsafeSavePreservesFile(_ blocker: SaveBlocker) throws {
        defer { cleanUp() }
        saveOnQuit()
        let saved = try Data(contentsOf: file)

        _ = Workspace.getOrCreate(byName: "2").focusWorkspace()
        config.restoreLayoutOnStartup = blocker != .disabled
        let next = session(locked: blocker == .locked)
        next.didScanWindows(complete: blocker != .timeout)
        if blocker != .starting { next.didStart() }
        if blocker == .refreshing { next.beginRefresh() }
        if blocker == .empty { TestApp.shared.windows[0].unbindFromParent() }

        next.quit()

        #expect(try Data(contentsOf: file) == saved)
    }

    @Test func testRequiresConnectedDisplay() {
        defer { cleanUp() }
        #expect(!SessionPersistence.displaysReady([]))
        #expect(SessionPersistence.displaysReady(globalUnsortedMonitorInfos))
    }

    @Test(arguments: [true, false])
    func testLateWindowDoesNotUndoUserMoves(firstScanComplete: Bool) async {
        defer { cleanUp() }
        TestWindow.new(id: 8, parent: Workspace.getOrCreate(byName: "2").floatingWindowsContainer)
        saveOnQuit()

        let restored = await restart()
        let root = Workspace.getOrCreate(byName: "9").rootTilingContainer
        let early = TestWindow.new(id: 7, parent: root)
        restored.didScanWindows(complete: firstScanComplete)
        #expect(restored.restoreAtStartup([early]))
        #expect(early.nodeWorkspace?.name == "1")

        early.bindAsFloatingWindow(to: Workspace.getOrCreate(byName: "3"))
        restored.didScanWindows(complete: true)
        let late = TestWindow.new(id: 8, parent: root)
        #expect(restored.handleDetectedWindow(late))
        restored.didScanWindows(complete: true)

        #expect(late.nodeWorkspace?.name == "2")
        #expect(late.isFloating)
        #expect(early.nodeWorkspace?.name == "3")
        #expect(!restored.handleDetectedWindow(late))
    }

    @Test func testQuitBeforeLateWindowArrivesKeepsCompleteSnapshot() async throws {
        defer { cleanUp() }
        TestWindow.new(id: 8, parent: Workspace.getOrCreate(byName: "2").floatingWindowsContainer)
        saveOnQuit()
        let complete = try #require(await SessionWriter.read(file))

        let next = await restart()
        let early = TestWindow.new(id: 7, parent: globalFocus.workspace.rootTilingContainer)
        next.didScanWindows(complete: true)
        try #require(next.restoreAtStartup([early]))

        next.didStart()
        next.quit()

        #expect(await SessionWriter.read(file) == complete)
    }

    @Test(arguments: [true, false])
    func testRestoreWaitsForUnlock(scanComplete: Bool) async throws {
        defer { cleanUp() }
        saveOnQuit()

        @MainActor final class Screen { var locked = true }
        let screen = Screen()
        let next = SessionPersistence(file: file, identify: identify, isLocked: { screen.locked })
        await next.prepare()
        #expect(!next.restoreAtStartup([]))
        next.didStart()

        screen.locked = false
        next.didScanWindows(complete: false)
        #expect(!next.restoreAtStartup([]))
        #expect(next.isRestoring)

        let window = TestApp.shared.windows[0]
        window.bindAsFloatingWindow(to: Workspace.getOrCreate(byName: "2"))
        next.didScanWindows(complete: scanComplete)

        try #require(next.canRetry)
        try #require(next.restoreAtStartup([window]))
        #expect(window.nodeWorkspace?.name == "1")

        window.bindAsFloatingWindow(to: Workspace.getOrCreate(byName: "3"))
        next.didScanWindows(complete: true)
        #expect(!next.canRetry)
        #expect(!next.restoreAtStartup([window]))
        #expect(window.nodeWorkspace?.name == "3")
        next.quit()
    }

    @Test func testTwoScreensCollapseOntoCurrentFocus() throws {
        defer { cleanUp() }
        let active = Workspace.getOrCreate(byName: "1")
        try #require(TestApp.shared.windows[0].focusWindow())
        let secondary = Workspace.getOrCreate(byName: "2")
        TestWindow.new(id: 9, parent: secondary.rootTilingContainer)
        let original = try #require(SessionLayout.capture(identify: identify))

        let external = FrozenMonitor(
            name: "External", visibleWorkspace: "1", topLeftCorner: .zero,
            workspaces: [FrozenWorkspace(active)],
        )
        let laptop = FrozenMonitor(
            name: mainMonitorInfo.name, visibleWorkspace: "2", topLeftCorner: Point(x: 3200, y: 0),
            workspaces: [FrozenWorkspace(secondary)],
        )
        let snapshot = SessionLayout(
            version: 1, focusedWorkspace: "1", monitors: [external, laptop], windows: original.windows,
        )

        try #require(snapshot.restore(TestApp.shared.windows, identify: identify))

        #expect(mainMonitorInfo.visibleWorkspace === active)
        #expect(globalFocus.workspace.isVisible)
        #expect(globalFocus.windowOrNil?.windowId == 7)
        #expect(secondary.allLeafWindowsRecursive.map(\.windowId) == [9])
    }

    @Test func testRejectsTruncationNewerVersionsAndDuplicateWorkspaces() async throws {
        defer { cleanUp() }
        let original = try #require(SessionLayout.capture(identify: identify))
        let writer = SessionWriter(file: file)
        writer.submit(original)
        writer.drain()

        try Data("{".utf8).write(to: file)
        #expect(await SessionWriter.read(file) == nil)

        let duplicated = original.monitors + original.monitors
        for bad in [
            SessionLayout(version: 2, focusedWorkspace: "1", monitors: original.monitors, windows: original.windows),
            SessionLayout(version: 1, focusedWorkspace: "1", monitors: duplicated, windows: original.windows),
        ] {
            try JSONEncoder().encode(bad).write(to: file)
            #expect(await SessionWriter.read(file) == nil)
            #expect(!bad.restore(TestApp.shared.windows, identify: identify))
            #expect(TestApp.shared.windows.first?.nodeWorkspace?.name == "1")
        }
    }
}
