@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WorkspaceTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGarbageCollectedWorkspaceIsUnbound() {
        let garbage = Workspace.getOrCreate(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(garbage.parent == nil)
        #expect(Workspace.getOrCreate(byName: "a") !== garbage)
    }

    @Test func testGarbageCollectAndForceAssignDontDuplicateWorkspaces() {
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        #expect(Workspace.getOrCreate(byName: "a").focusWorkspace())
        for _ in 1 ... 3 {
            Workspace.garbageCollectUnusedWorkspaces()
            Workspace.forceAssignWorkspaces()
        }
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        #expect(container.children.filterIsInstance(of: Workspace.self).count { $0.name == "a" } == 1)
    }

    @Test func testForceAssignedWorkspaceIsGarbageCollected() {
        config.workspaceToMonitorForceAssignment = ["a": [.main]]
        _ = Workspace.getOrCreate(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.forceAssignWorkspaces()
        #expect(!Workspace.all.contains { $0.name == "a" })
    }

    @Test func testUpdateTrayTextAfterGarbageCollection() {
        _ = Workspace.getOrCreate(byName: "a")
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(Workspace.getOrCreate(byName: "a").focusWorkspace())
        updateTrayText()
        #expect(mainMonitorInfo.visibleWorkspace === globalFocus.workspace)
    }

    // Asking a stale MonitorInfo (from an outdated display configuration snapshot) for its
    // visibleWorkspace must degrade to the closest currently attached monitor instead of
    // crashing with unbounded recursion
    @Test func testVisibleWorkspace_staleMonitor_degradesToClosestSeatedMonitor() {
        let staleMonitors = [
            newTestMonitorInfo(rect: Rect(topLeftX: 2000, topLeftY: 0, width: 1920, height: 1080), isMain: false),
            newTestMonitorInfo(rect: Rect(topLeftX: -1920, topLeftY: 0, width: 1920, height: 1080), isMain: false),
            newTestMonitorInfo(rect: Rect(topLeftX: 0, topLeftY: -1080, width: 1920, height: 1080), isMain: false),
            newTestMonitorInfo(rect: Rect(topLeftX: 1, topLeftY: 1, width: 1920, height: 1080), isMain: true),
        ]
        let seatedWorkspace = mainMonitorInfo.visibleWorkspace
        for staleMonitor in staleMonitors {
            assertEquals(staleMonitor.visibleWorkspace, seatedWorkspace)
            // Repeated lookups are stable, and the stale monitor is never seated as a new monitor
            assertEquals(staleMonitor.visibleWorkspace, seatedWorkspace)
            assertEquals(Monitor.all.count, 1)
        }
        // The real monitor must be unaffected
        assertEquals(mainMonitorInfo.visibleWorkspace, globalFocus.workspace)
    }
}
