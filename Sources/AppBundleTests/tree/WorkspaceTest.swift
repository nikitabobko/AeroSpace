@testable import AppBundle
import CoreGraphics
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

    @Test func testMonitorInfoRefreshesAfterSameOriginDisplaySwap() async throws {
        func fixture(_ name: String, _ width: CGFloat, _ height: CGFloat, _ visibleTopInset: CGFloat) -> MonitorInfoImpl {
            let rect = Rect(topLeftX: 0, topLeftY: 0, width: width, height: height)
            return MonitorInfoImpl(
                monitorAppKitNsScreenScreensId: 1,
                name: name,
                rect: rect,
                visibleRect: Rect(topLeftX: 0, topLeftY: visibleTopInset, width: width, height: height - visibleTopInset),
                isMain: true,
            )
        }
        let dell = fixture("DELL", 3440, 1440, 24)
        let builtIn = fixture("Built-in", 1512, 982, 24)
        let sameNameResolutionOnly = fixture("DELL", 1512, 982, 24)
        let renamedDell = fixture("DELL renamed", 3440, 1440, 24)
        let changedUsableArea = fixture("DELL renamed", 3440, 1440, 48)
        defer { gcMonitors() }
        gcMonitors([dell])

        let monitor = dell.toMonitorOrRearrangeMonitors()
        let workspace = globalFocus.workspace
        let tilingContainer = workspace.rootTilingContainer
        let window = TestWindow.new(id: 99, parent: tilingContainer)

        for info in [dell, builtIn, dell, sameNameResolutionOnly, dell, renamedDell, changedUsableArea] as [MonitorInfo] {
            gcMonitors([info])
            try await workspace.layoutWorkspace()

            let workspaceInfo = workspace.workspaceMonitorInfo
            #expect(workspace.isVisible)
            #expect(workspaceInfo.name == info.name)
            #expect(workspaceInfo.rect.size == info.rect.size)

            let frame = try await window.getAxRect(.cancellable)
            #expect(frame?.topLeftCorner == info.visibleRect.topLeftCorner)
            #expect(frame?.size == CGSize(width: info.visibleRect.width, height: info.visibleRect.height - 1))
            #expect(info.toMonitorOrRearrangeMonitors() === monitor)
            #expect(workspace.parent === monitor.getWorkspacesContainerOrCreate())
            #expect(window.parent === tilingContainer)
        }
    }

    @Test func testSecondaryMonitorMoveAndRemoval() throws {
        let main = mainMonitorInfo
        func secondary(_ x: CGFloat) -> MonitorInfoImpl {
            let rect = Rect(topLeftX: x, topLeftY: 0, width: 1440, height: 900)
            return MonitorInfoImpl(
                monitorAppKitNsScreenScreensId: 2,
                name: "Secondary",
                rect: rect,
                visibleRect: rect,
                isMain: false,
            )
        }
        let originalSecondary = secondary(2000)
        let movedSecondary = secondary(2400)
        defer { gcMonitors() }

        gcMonitors([main, originalSecondary])
        let monitorsAfterAdd = Monitor.all
        #expect(monitorsAfterAdd.count == 2)
        #expect(monitorsAfterAdd.contains { $0.info.rect.topLeftCorner == main.rect.topLeftCorner })
        let secondaryMonitor = try #require(monitorsAfterAdd.first {
            $0.info.rect.topLeftCorner == originalSecondary.rect.topLeftCorner
        })

        gcMonitors([main, movedSecondary])
        #expect(Monitor.all.count == 2)
        #expect(Monitor.all.contains { $0.info.rect.topLeftCorner == main.rect.topLeftCorner })
        #expect(Monitor.all.contains {
            $0 === secondaryMonitor && $0.info.rect.topLeftCorner == movedSecondary.rect.topLeftCorner
        })

        gcMonitors([])
        #expect(Monitor.all.count == 2)
        #expect(Monitor.all.contains { $0 === secondaryMonitor })

        gcMonitors()
        #expect(Monitor.all.count == 1)
        #expect(Monitor.all.first?.info.rect.topLeftCorner == main.rect.topLeftCorner)
    }
}
