import AppKit
import Common

struct MonitorNode: Sendable {
    var info: MonitorInfo
    var workspaces: [WorkspaceNode] = []
    var visibleWorkspaceNameOrStale: String? = nil
    var prevVisibleWorkspaceName: String? = nil
    fileprivate var mruWorkspaceNames: [String] = []
}

extension MonitorNode {
    func indexOfWorkspace(_ name: String) -> Int? {
        workspaces.firstIndex(where: { $0.name == name })
    }

    func collectWindowIdsRecursive(_ out: inout Set<UInt32>) {
        for workspace in workspaces {
            workspace.collectWindowIdsRecursive(&out)
        }
    }

    var mostRecentWorkspaceName: String? {
        mruWorkspaceNames.first(where: { name in indexOfWorkspace(name) != nil }) ?? workspaces.last?.name
    }

    mutating func raiseMru(workspaceName: String) {
        mruWorkspaceNames.removeAll { $0 == workspaceName }
        mruWorkspaceNames.insert(workspaceName, at: 0)
    }

    mutating func appendWorkspace(_ workspace: WorkspaceNode, markAsMostRecent: Bool = true) { // todo I don't like it
        check(indexOfWorkspace(workspace.name) == nil, "Workspace \(workspace.name) is already bound to the monitor")
        workspaces.append(workspace)
        if markAsMostRecent {
            raiseMru(workspaceName: workspace.name)
        }
    }

    @discardableResult mutating func removeWorkspace(_ name: String) -> WorkspaceNode? {
        guard let index = indexOfWorkspace(name) else { return nil }
        let removed = workspaces.remove(at: index)
        mruWorkspaceNames.removeAll { $0 == name }
        return removed
    }
}

extension WorldNode {
    @MainActor mutating func monitorIndexOrRearrange(for info: MonitorInfo) -> Int? {
        if let index = monitorIndex(byPoint: info.rect.topLeftCorner) {
            return index
        }
        rearrangeMonitors(accordingTo: globalUnsortedMonitorInfos) // If monitor configuration changed
        return monitorIndex(byPoint: info.rect.topLeftCorner)
    }

    func monitorIndex(byPoint point: CGPoint) -> Int? {
        monitors.firstIndex(where: { $0.info.rect.topLeftCorner == point })
    }

    @MainActor mutating func gcMonitorsIfNeeded() {
        if monitors.count != globalUnsortedMonitorInfos.count {
            rearrangeMonitors(accordingTo: globalUnsortedMonitorInfos)
        }
    }

    mutating func rearrangeMonitors(accordingTo monitorInfos: [MonitorInfo]) {
        var newMonitorPoints = monitorInfos.grouped(by: { $0.rect.topLeftCorner }).mapValues { $0.singleOrNil().orDie() }

        var oldMonitors: [CGPoint: MonitorNode] = monitors.grouped(by: { $0.info.rect.topLeftCorner }).mapValues { $0.singleOrNil().orDie() }
        var newMonitors: [MonitorNode] = []

        var newPointToClosestOldPoint = [CGPoint: CGPoint]()
        var oldPointToClosestNewPoint = [CGPoint: CGPoint]()

        for point in newMonitorPoints.keys {
            newPointToClosestOldPoint[point] = oldMonitors.keys.minBy { ($0 - point).vectorLength }
        }

        for point in oldMonitors.keys {
            oldPointToClosestNewPoint[point] = newMonitorPoints.keys.minBy { ($0 - point).vectorLength }
        }

        for (newPoint, closestOldPoint) in newPointToClosestOldPoint {
            if oldPointToClosestNewPoint[closestOldPoint] == newPoint { // Closest points of each other
                var monitor = oldMonitors.removeValue(forKey: closestOldPoint).orDie()
                monitor.info = newMonitorPoints.removeValue(forKey: newPoint).orDie()
                newMonitors.append(monitor)
            }
        }

        var unmatchedOld = oldMonitors.values.sortedBy { $0.info.rect.topLeftCorner.vectorLength } // [MonitorNode]
        let unmatchedInfos = newMonitorPoints.values.sortedBy { $0.rect.topLeftCorner.vectorLength } // [MonitorInfo]

        for j in unmatchedOld.indices where j < unmatchedInfos.count {
            unmatchedOld[j].info = unmatchedInfos[j]
            newMonitors.append(unmatchedOld[j])
        }

        let deadMonitors = unmatchedOld.dropFirst(unmatchedInfos.count)
        for info in unmatchedInfos.dropFirst(unmatchedOld.count) {
            newMonitors.append(MonitorNode(info: info))
        }

        newMonitors = newMonitors.sortedBy { $0.info.rect.topLeftCorner.vectorLength }
        monitors = newMonitors
        let mainIndex = monitorIndex(byPoint: CGPoint(x: 0, y: 0)) ?? 0
        for dead in deadMonitors {
            for workspace in dead.workspaces {
                check(monitors.indices.contains(mainIndex), "Can't rearrange monitors: no monitors are left")
                monitors[mainIndex].appendWorkspace(workspace, markAsMostRecent: false)
            }
        }
    }
}
