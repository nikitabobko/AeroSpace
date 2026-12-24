@testable import AppBundle
import Combine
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

    @Test func testUpdateTrayTextPublishesOnlyChanges() {
        updateTrayText()
        var notifications = 0
        let subscription = TrayMenuModel.shared.objectWillChange.sink { notifications += 1 }
        defer { subscription.cancel() }

        updateTrayText()
        #expect(notifications == 0)

        #expect(Workspace.getOrCreate(byName: "other").focusWorkspace())
        updateTrayText()
        #expect(notifications > 0)
    }
}
