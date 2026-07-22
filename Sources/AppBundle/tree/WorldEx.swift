extension WorldNode {
    func location(ofWindow windowId: UInt32) -> WindowLocation? {
        if minimizedWindows.contains(windowId) { return .minimized }
        if popupWindows.contains(windowId) { return .popup }
        for workspace in workspaces.values {
            switch workspace.kindOfWindow(windowId) {
                case .floating: return .floating(workspace: workspace.name)
                case .macosFullscreen: return .macosFullscreen(workspace: workspace.name)
                case .macosHiddenApp: return .macosHiddenApp(workspace: workspace.name)
                case .tiling:
                    let zipper = ContainerZipper(workspaceName: workspace.name, root: workspace.rootTilingContainer)
                    return zipper.findWindow(windowId).map(WindowLocation.tiling).orDie()
                case nil: break
            }
        }
        return nil
    }

    var allWindowsIdsRecursive: Set<UInt32> {
        var result = Set<UInt32>()
        collectWindowIdsRecursive(&result)
        return result
    }

    private func collectWindowIdsRecursive(_ out: inout Set<UInt32>) {
        minimizedWindows.collectWindowIdsRecursive(&out)
        popupWindows.collectWindowIdsRecursive(&out)
        for workspace in workspaces.values {
            workspace.collectWindowIdsRecursive(&out)
        }
    }

    func tilingZipper(ofWindow windowId: UInt32) -> WindowZipper? { location(ofWindow: windowId)?.tilingZipperOrNil }

    func monitorIndex(ofWorkspace name: String) -> Int? {
        monitors.firstIndex(where: { $0.containsWorkspace(name) })
    }

    func isWorkspaceVisible(_ name: String) -> Bool {
        monitorIndex(ofWorkspace: name).map { monitors[$0].visibleWorkspaceNameOrStale == name } ?? false
    }

    mutating func commit(_ zipper: ContainerZipper) {
        let root = zipper.zippedUp()
        modifyWorkspaceIfExists(zipper.workspaceName) { $0.rootTilingContainer = root }
    }

    mutating func commit(_ zipper: WindowZipper) {
        commit(zipper.parentZipper)
    }
}
