extension MonitorNode {
    func containsWorkspace(_ name: String) -> Bool {
        workspaces.contains(name)
    }

    var mostRecentWorkspaceName: String? {
        workspaces.first
    }
}
