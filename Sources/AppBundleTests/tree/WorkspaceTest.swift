@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WorkspaceTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGarbageCollectedWorkspaceIsUnbound() {
        let garbage = Workspace.get(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(garbage.parent == nil)
        #expect(Workspace.get(byName: "a") !== garbage)
    }

    @Test func testGarbageCollectAndForceAssignDontDuplicateWorkspaces() {
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        for _ in 1 ... 3 {
            Workspace.garbageCollectUnusedWorkspaces()
            Workspace.forceAssignWorkspaces()
        }
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        #expect(container.children.filterIsInstance(of: Workspace.self).count { $0.name == "a" } == 1)
    }

    @Test func testUpdateTrayTextAfterGarbageCollection() {
        _ = Workspace.get(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(Workspace.get(byName: "a").focusWorkspace())
        updateTrayText()
        #expect(mainMonitorInfo.visibleWorkspace === globalFocus.workspace)
    }

    // Asking a stale MonitorInfo (from an outdated display configuration snapshot) for its
    // visibleWorkspace must degrade to the closest currently attached monitor instead of
    // crashing with unbounded recursion
    // https://github.com/nikitabobko/AeroSpace/issues/506
    @Test func testVisibleWorkspace_staleMonitor_degradesToClosestSeatedMonitor() {
        let staleMonitor = newTestMonitorInfo(
            rect: Rect(topLeftX: 2000, topLeftY: 0, width: 1920, height: 1080),
            isMain: false,
        )
        assertEquals(staleMonitor.visibleWorkspace, globalFocus.workspace)
        // The real monitor must be unaffected
        assertEquals(mainMonitorInfo.visibleWorkspace, globalFocus.workspace)
    }
}
