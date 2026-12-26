import AppKit
import Common

// OpaqueWindowId can be reassigned on restart, particularly with native tabs.
// It is only a local reference within a snapshot. Match the live window separately.
struct SessionIdentity: Codable, Hashable, Sendable {
    let nativeId: UInt32
    let pid: Int32
    let launched: Date
    let bundle: String?

    @MainActor
    static func identify(_ window: Window) -> Self? {
        guard let app = window.app as? MacApp, let launched = app.nsApp.launchDate else { return nil }
        guard let id = app.nativeWindowId(of: window.windowId), id != 0 else { return nil }

        return Self(nativeId: id, pid: app.pid, launched: launched, bundle: app.rawAppBundleId)
    }
}

struct SessionLayout: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let identity: SessionIdentity
        let frame: SessionFrame?
        let floating: Bool
        let fullscreen: Bool
        let noOuterGaps: Bool
    }

    let version: Int
    let focusedWorkspace: String
    let monitors: [FrozenMonitor]
    let windows: [OpaqueWindowId: Entry]

    @MainActor
    static func capture(
        identify: @MainActor (Window) -> SessionIdentity? = SessionIdentity.identify,
    ) -> Self? {
        var entries = [OpaqueWindowId: Entry]()

        for window in Workspace.all.lazy.flatMap(\.allLeafWindowsRecursive) {
            guard let identity = identify(window) else { continue }

            let floating = window.isFloatingInSession
            entries[window.windowId] = Entry(
                identity: identity,
                frame: floating ? window.sessionFrame : nil,
                floating: floating,
                fullscreen: window.isFullscreen,
                noOuterGaps: window.noOuterGapsInFullscreen,
            )
        }

        guard !entries.isEmpty else { return nil }

        let monitors = Monitor.all.sortedBy(\.info.monitorAppKitNsScreenScreensId)
        return Self(
            version: 1,
            focusedWorkspace: globalFocus.workspace.name,
            monitors: monitors.map(FrozenMonitor.init),
            windows: entries,
        )
    }

    // Reject malformed graphs before detaching anything from the live tree.
    var isValid: Bool {
        guard version == 1, !windows.isEmpty else { return false }
        guard Set(windows.values.map(\.identity)).count == windows.count else { return false }

        var names = Set<String>()
        var ids = Set<OpaqueWindowId>()

        for monitor in monitors {
            guard monitor.workspaces.contains(where: { $0.name == monitor.visibleWorkspace }) else { return false }

            for workspace in monitor.workspaces {
                guard case .success = WorkspaceName.parse(workspace.name) else { return false }
                guard names.insert(workspace.name).inserted else { return false }
                guard workspace.rootTilingNode.validate(ids: &ids) else { return false }
                guard workspace.floatingWindows.allSatisfy({ windows[$0.id]?.floating != false }) else { return false }

                for window in workspace.floatingWindows + workspace.macosUnconventionalWindows {
                    guard ids.insert(window.id).inserted else { return false }
                }
            }
        }

        return names.contains(focusedWorkspace) && Set(windows.keys).isSubset(of: ids)
    }

    @MainActor
    func restore(
        _ liveWindows: [Window],
        identify: @MainActor (Window) -> SessionIdentity? = SessionIdentity.identify,
    ) -> Bool {
        guard isValid else { return false }

        let screens = globalUnsortedMonitorInfos
        guard !screens.isEmpty else { return false }

        var liveByIdentity = [SessionIdentity: Window]()
        for window in liveWindows where window.nodeWorkspace != nil {
            if let identity = identify(window) { liveByIdentity[identity] = window }
        }

        let matches = windows.compactMapValues { liveByIdentity[$0.identity] }
        guard !matches.isEmpty else { return false }

        // Remove matched tiles before rebuilding any workspace. Native containers
        // stay attached until rebinding so we can preserve their macOS state.
        for window in matches.values where window.parent is TilingContainer {
            window.unbindFromParent()
        }

        for monitor in monitors {
            let screen = monitor.resolve(in: screens)
            for workspace in monitor.workspaces {
                restore(workspace, on: screen, matches: matches)
            }

            _ = screen?.setVisibleWorkspace(Workspace.getOrCreate(byName: monitor.visibleWorkspace))
        }

        // Multiple old monitors can now resolve to the same display. setFocus
        // short-circuits for an unchanged focus, even if a different desk is visible.
        let focused = Workspace.getOrCreate(byName: focusedWorkspace)
        _ = focused.workspaceMonitorInfo.setVisibleWorkspace(focused)
        _ = focused.focusWorkspace()
        return true
    }

    @MainActor
    private func restore(_ saved: FrozenWorkspace, on screen: MonitorInfo?, matches: [OpaqueWindowId: Window]) {
        let workspace = Workspace.getOrCreate(byName: saved.name)
        _ = screen?.bindWorkspace(workspace) // respects workspace-to-monitor-force-assignment

        var tiled = [OpaqueWindowId: Window]()
        for id in saved.windowIds {
            guard let window = matches[id], let entry = windows[id] else { continue }

            let nativeParent: NonLeafTreeNodeObject? = switch window.windowParentCases {
                case .macosFullscreenWindowsContainer: workspace.macOsNativeFullscreenWindowsContainer
                case .macosHiddenAppsWindowsContainer: workspace.macOsNativeHiddenAppsWindowsContainer
                default: nil
            }

            if let nativeParent {
                let previous: WindowParentCases.Kind = entry.floating ? .floatingWindowsContainer : .tilingContainer
                window.layoutReason = .macos(prevParentKind: previous)
                window.bind(to: nativeParent, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
            } else if entry.floating {
                window.bindAsFloatingWindow(to: workspace)
            } else {
                window.isFullscreen = entry.fullscreen
                window.noOuterGapsInFullscreen = entry.noOuterGaps
                tiled[id] = window
            }

            if let frame = entry.frame { window.restoreSessionFrame(frame, on: workspace) }
        }

        saved.restoreTiling(in: workspace, windows: tiled)

        if let id = saved.mostRecentWindowId, let recent = matches[id], recent.nodeWorkspace === workspace {
            recent.markAsMostRecentChild()
        }
    }
}

extension FrozenMonitor {
    func resolve(in screens: [MonitorInfo]) -> MonitorInfo? {
        let named = screens.filter { $0.name == name }
        if named.count == 1 { return named.first }
        return (named.isEmpty ? screens : named).first { $0.rect.topLeftCorner == topLeftCorner }
    }
}

extension FrozenWorkspace {
    var windowIds: [OpaqueWindowId] {
        rootTilingNode.windowIds + (floatingWindows + macosUnconventionalWindows).map(\.id)
    }

    @MainActor
    fileprivate func restoreTiling(in workspace: Workspace, windows: [OpaqueWindowId: Window]) {
        let root = workspace.rootTilingContainer
        guard !windows.isEmpty || root.isEffectivelyEmpty else { return }

        // Keep new windows in their existing groups, including nested splits.
        let newChildren = root.children.filter { !$0.isEffectivelyEmpty }
        for child in root.children { child.unbindFromParent() }
        rootTilingNode.populate(root, using: windows)

        let nowTiled = macosUnconventionalWindows.compactMap { windows[$0.id] }
        for child in newChildren + nowTiled {
            child.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }

        // Derive visibility for nested groups before sharing the available width or height.
        workspace.normalizeContainers()
        root.fitSessionWeights()
    }
}

extension FrozenContainer {
    fileprivate var windowIds: [OpaqueWindowId] {
        children.flatMap { child -> [OpaqueWindowId] in
            switch child {
                case .window(let window): [window.id]
                case .container(let container): container.windowIds
            }
        }
    }

    fileprivate func validate(ids: inout Set<OpaqueWindowId>) -> Bool {
        for child in children {
            switch child {
                case .window(let window):
                    guard ids.insert(window.id).inserted, abs(window.weight) < 1_000_000 else { return false }
                case .container(let container):
                    guard abs(container.weight) < 1_000_000, container.validate(ids: &ids) else { return false }
            }
        }
        return true
    }

    @MainActor
    fileprivate func populate(_ parent: TilingContainer, using windows: [OpaqueWindowId: Window]) {
        parent.changeOrientation(orientation)
        parent.layout = layout

        var restored = [Int: TreeNode]()
        for (index, child) in children.enumerated() {
            switch child {
                case .window(let saved):
                    guard let window = windows[saved.id] else { continue }

                    window.bind(to: parent, adaptiveWeight: max(1, saved.weight), index: INDEX_BIND_LAST)
                    restored[index] = window
                case .container(let saved):
                    let nested = TilingContainer(
                        parent: parent, adaptiveWeight: max(1, saved.weight),
                        saved.orientation, saved.layout, index: INDEX_BIND_LAST,
                    )
                    saved.populate(nested, using: windows)

                    if nested.children.isEmpty {
                        nested.unbindFromParent()
                    } else {
                        restored[index] = nested
                    }
            }
        }

        // Indices in the saved MRU order still refer to the unpruned children.
        for index in childIndicesInMruOrder.reversed() { restored[index]?.markAsMostRecentChild() }
    }
}

extension TilingContainer {
    // layoutTiles distributes leftover points equally. First rescale weights
    // proportionally for a smaller display or a missing sibling.
    @MainActor
    fileprivate func fitSessionWeights() {
        if layout == .tiles {
            let visible = inhabitedChildren
            let total = visible.reduce(CGFloat.zero) { $0 + $1.getWeight(orientation) }
            let available = getWeight(orientation)

            if total > 0 && available > 0 {
                for child in visible {
                    child.setWeight(orientation, child.getWeight(orientation) / total * available)
                }
            }
        }

        for child in children { (child as? TilingContainer)?.fitSessionWeights() }
    }
}
