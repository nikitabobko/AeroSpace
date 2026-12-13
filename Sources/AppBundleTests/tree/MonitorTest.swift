@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MonitorTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGcMonitorsRefreshesInfoWhenDisplayWithSameOriginChangesResolution() {
        defer { gcMonitors() } // Restore the default test monitor for other tests
        let monitor = mainMonitorInfo.toMonitorOrRearrangeMonitors()
        let workspace = monitor.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: monitor)
        #expect(monitor.info.width == 1920)

        gcMonitors([TestMonitorInfo(width: 3440, height: 1410)])

        #expect(monitor.info.width == 3440)
        #expect(monitor.info.visibleRect.width == 3440)
        #expect(monitor.info.visibleRect.height == 1410)
        // The monitor node and its workspaces must survive, only the info is refreshed
        #expect(mainMonitorInfo.toMonitorOrRearrangeMonitors() === monitor)
        #expect(workspace.workspaceMonitorInfo.width == 3440)
    }

    @Test func testGcMonitorsRefreshesInfoWhenOnlyVisibleRectChanges() {
        defer { gcMonitors() }
        let monitor = mainMonitorInfo.toMonitorOrRearrangeMonitors()

        gcMonitors([TestMonitorInfo(width: 1920, height: 1080, visibleHeight: 1044)])

        #expect(monitor.info.visibleRect.height == 1044)
        #expect(mainMonitorInfo.toMonitorOrRearrangeMonitors() === monitor)
    }
}

private struct TestMonitorInfo: MonitorInfo {
    let monitorAppKitNsScreenScreensId = 1
    let name = "Test Monitor"
    let rect: Rect
    let visibleRect: Rect
    let isMain = true
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }

    init(width: CGFloat, height: CGFloat, visibleHeight: CGFloat? = nil) {
        self.rect = Rect(topLeftX: 0, topLeftY: 0, width: width, height: height)
        self.visibleRect = Rect(topLeftX: 0, topLeftY: 0, width: width, height: visibleHeight ?? height)
    }
}
