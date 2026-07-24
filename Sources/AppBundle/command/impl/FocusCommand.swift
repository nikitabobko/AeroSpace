import AppKit
import Common

struct FocusCommand: Command {
    let args: FocusCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if let window = target.windowOrNil, await shouldFailBecauseFullscreen_nonCancellable(
            window: window,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        let root: ContainerNode = args.floatingAsTiling
            ? await makeFloatingWindowsSeenAsTiling(workspace: target.workspace)
            : target.workspace.rootContainerNode

        switch args.target {
            case .direction(let direction):
                let zipper = target.windowOrNil.flatMap { windowHandle in
                    ContainerZipper(workspaceName: target.workspace.name, root: root).findWindow(windowHandle.windowId)
                }
                if let (parentZipper, childIndex) = zipper?.closestParent(hasChildrenInDirection: direction, withLayout: nil) {
                    guard let windowToFocus = parentZipper.focus.children[childIndex + direction.focusOffset]
                        .findLeafWindowIdRecursive(snappedTo: direction.opposite)
                        .flatMap({ WindowHandle.get(byId: $0) }) else { return .fail(io.err(bugPrompt())) }
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return hitWorkspaceBoundaries(target, io, args, direction, root)
                }
            case .windowId(let windowId):
                if let windowToFocus = WindowHandle.get(byId: windowId) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with ID \(windowId)"))
                }
            case .dfsIndex(let dfsIndex):
                if let windowToFocus = root.allWindowIdsRecursive.getOrNil(atIndex: Int(dfsIndex))
                    .flatMap({ WindowHandle.get(byId: $0) })
                {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with DFS index \(dfsIndex)"))
                }
            case .dfsRelative(let nextPrev):
                let windows = root.allWindowIdsRecursive.compactMap { WindowHandle.get(byId: $0) }
                guard let currentIndex = windows.firstIndex(where: { $0 == target.windowOrNil }) else {
                    return .fail
                }
                var targetIndex = switch nextPrev {
                    case .dfsNext: currentIndex + 1
                    case .dfsPrev: currentIndex - 1
                }
                if !(0 ..< windows.count).contains(targetIndex) {
                    switch args.boundariesAction {
                        case .stop: return .succ
                        case .fail: return .fail
                        case .wrapAroundTheWorkspace: targetIndex = (targetIndex + windows.count) % windows.count
                        case .wrapAroundAllMonitors: return .fail(io.err(bugPrompt("Must be discarded by args parser")))
                    }
                }
                return .from(bool: windows[targetIndex].focusWindow())
        }
    }
}

@MainActor private func hitWorkspaceBoundaries(
    _ target: LiveFocus,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
    _ root: ContainerNode,
) -> BinaryExitCode {
    switch args.boundaries {
        case .workspace:
            return switch args.boundariesAction {
                case .stop: .succ
                case .fail: .fail
                case .wrapAroundTheWorkspace: wrapAroundTheWorkspace(io, direction, root)
                case .wrapAroundAllMonitors: .fail(io.err("Must be discarded by args parser"))
            }
        case .allMonitorsOuterFrame:
            let currentMonitor = target.workspace.workspaceMonitorInfo
            guard let (monitors, index) = currentMonitor.findRelativeMonitor(inDirection: direction) else {
                return .fail(io.err(bugPrompt("Should never happen. Can't find the current monitor")))
            }

            if let targetMonitor = monitors.getOrNil(atIndex: index) {
                return .from(bool: targetMonitor.visibleWorkspace.focusWorkspace())
            } else {
                guard let wrapped = monitors.get(wrappingIndex: index) else { return .fail(io.err(bugPrompt("\(index) \(monitors)"))) }
                return hitAllMonitorsOuterFrameBoundaries(io, args, direction, wrapped, root)
            }
    }
}

@MainActor private func hitAllMonitorsOuterFrameBoundaries(
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
    _ wrappedMonitor: MonitorInfo,
    _ root: ContainerNode,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop:
            return .succ
        case .fail:
            return .fail
        case .wrapAroundTheWorkspace:
            return wrapAroundTheWorkspace(io, direction, root)
        case .wrapAroundAllMonitors:
            wrappedMonitor.visibleWorkspace.findLeafWindowRecursive(snappedTo: direction.opposite)?.markAsMostRecentChild()
            return .from(bool: wrappedMonitor.visibleWorkspace.focusWorkspace())
    }
}

@MainActor private func wrapAroundTheWorkspace(_ io: CmdIo, _ direction: CardinalDirection, _ root: ContainerNode) -> BinaryExitCode {
    guard let windowToFocus = TreeNode.container(root)
        .findLeafWindowIdRecursive(snappedTo: direction.opposite)
        .flatMap({ WindowHandle.get(byId: $0) })
    else {
        return .fail(io.err(noWindowIsFocused))
    }
    return .from(bool: windowToFocus.focusWindow())
}

@MainActor private func makeFloatingWindowsSeenAsTiling(workspace: WorkspaceHandle) async -> ContainerNode {
    var root = workspace.rootContainerNode
    var _floatingWindows: [FloatingWindowData] = []
    for window in workspace.floatingWindows {
        // todo bug: we shouldn't access ax api here. What if the window was moved but it wasn't committed to ax yet?
        guard let center = try? await window.getCenter(.nonCancellable) else { continue }

        let containerId: ContainerId
        let orientation: Orientation
        let index: Int
        if let target = center.coerce(in: workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps)?
            .findWindowRecursively(in: .container(root), virtual: true, fullscreenCoversAll: false)
        {
            guard let targetCenter = try? await target.getCenter(.nonCancellable) else { continue }
            guard let targetZipper = ContainerZipper(workspaceName: workspace.name, root: root).findWindow(target.windowId) else { continue }
            let tilingParent = targetZipper.parentContainer
            containerId = tilingParent.id
            orientation = tilingParent.orientation
            index = switch tilingParent.layout {
                case .tiles:
                    center.getProjection(orientation) >= targetCenter.getProjection(orientation)
                        ? targetZipper.ownIndex + 1
                        : targetZipper.ownIndex
                case .accordion:
                    center.getProjection(orientation) >= targetCenter.getProjection(orientation)
                        ? targetZipper.siblingsCount
                        : 0
            }
        } else {
            containerId = root.id
            orientation = root.orientation
            index = 0
        }

        let floatingWindowData = FloatingWindowData(
            windowId: window.windowId,
            center: center,
            containerId: containerId,
            orientation: orientation,
            index: index,
        )
        _floatingWindows.append(floatingWindowData)
    }
    let floatingWindows: [FloatingWindowData] = _floatingWindows.sortedBy { $0.center.getProjection($0.orientation) }.reversed()

    for floating in floatingWindows {
        let zipper = ContainerZipper(workspaceName: workspace.name, root: root)
            .findContainer(floating.containerId)
        guard var zipper else { continue }
        zipper.insertChild(.window(WindowTreeNode(windowId: floating.windowId, adaptiveWeight: 1)), at: floating.index)
        root = zipper.zippedUp()
    }
    return root
}

private struct FloatingWindowData {
    let windowId: UInt32
    let center: CGPoint

    let containerId: ContainerId
    let orientation: Orientation
    let index: Int
}

extension TreeNode {
    func findLeafWindowIdRecursive(snappedTo direction: CardinalDirection) -> UInt32? {
        switch self {
            case .window(let window):
                window.windowId
            case .container(let container):
                if direction.orientation == container.orientation {
                    (direction.isPositive ? container.children.last : container.children.first)?
                        .findLeafWindowIdRecursive(snappedTo: direction)
                } else {
                    container.mostRecentChild?.findLeafWindowIdRecursive(snappedTo: direction)
                }
        }
    }
}

extension WorkspaceHandle {
    @MainActor
    func findLeafWindowRecursive(snappedTo direction: CardinalDirection) -> WindowHandle? {
        TreeNode.container(rootContainerNode)
            .findLeafWindowIdRecursive(snappedTo: direction)
            .flatMap { WindowHandle.get(byId: $0) }
    }
}
