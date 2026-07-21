import AppKit
import Common

private struct LayoutContext {
    let workspace: WorkspaceHandle
    let resolvedGaps: ResolvedGaps
    let mruWindowId: UInt32?
}

extension WorkspaceHandle {
    @MainActor func layoutWorkspace() async throws { // todo revisit API
        guard var workspaceNode = globalWorld.workspaceNode(name), !workspaceNode.isEffectivelyEmpty else { return }
        let rect = workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        let context = LayoutContext(
            workspace: self,
            resolvedGaps: ResolvedGaps(gaps: config.gaps, monitor: workspaceMonitorInfo),
            mruWindowId: workspaceNode.rootTilingContainer.asTreeNode.mostRecentWindowIdRecursive,
        )

        layoutContainerNodeRecursive(
            &workspaceNode.rootTilingContainer,
            point: rect.topLeftCorner,
            width: rect.width,
            // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
            // window on the upper monitor to take full width. rect.height - 1 resolves this problem
            // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
            height: rect.height - 1,
            virtual: rect,
            context,
        )
        let floatingWindowIds = workspaceNode.floatingWindows.windowIds
        globalWorld.modifyWorkspaceIfExists(name) { $0 = workspaceNode }

        for windowId in floatingWindowIds {
            guard let window = WindowHandle.get(byId: windowId) else { continue }
            window.lastAppliedLayoutPhysicalRect = nil
            window.lastAppliedLayoutVirtualRect = nil
            try await window.layoutFloatingWindow(context) // todo make it parallel. Get rid of 'try await'
        }
    }
}

@MainActor private func layoutTreeNodeRecursive(
    _ node: inout TreeNode,
    point: CGPoint,
    width: CGFloat,
    height: CGFloat,
    virtual: Rect,
    _ context: LayoutContext,
) {
    switch node {
        case .window(let windowNode):
            guard let window = WindowHandle.get(byId: windowNode.windowId) else { return }
            if windowNode.windowId != currentlyManipulatedWithMouseWindowId {
                window.lastAppliedLayoutVirtualRect = virtual
                if window.isFullscreen && windowNode.windowId == context.mruWindowId {
                    window.lastAppliedLayoutPhysicalRect = nil
                    window.layoutFullscreen(context)
                } else {
                    window.lastAppliedLayoutPhysicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
                    window.isFullscreen = false
                    window.setAxFrame(point, CGSize(width: width, height: height))
                }
            }
        case .container(var container):
            node.detach()
            layoutContainerNodeRecursive(&container, point: point, width: width, height: height, virtual: virtual, context)
            node = .container(container)
    }
}

@MainActor private func layoutContainerNodeRecursive(
    _ container: inout ContainerNode,
    point: CGPoint,
    width: CGFloat,
    height: CGFloat,
    virtual: Rect,
    _ context: LayoutContext,
) {
    container.lastAppliedLayoutPhysicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
    container.lastAppliedLayoutVirtualRect = virtual
    switch container.layout {
        case .tiles:
            layoutTiles(&container, point: point, width: width, height: height, virtual: virtual, context)
        case .accordion:
            layoutAccordion(&container, point: point, width: width, height: height, virtual: virtual, context)
    }
}

extension WindowHandle {
    @MainActor fileprivate func layoutFloatingWindow(_ context: LayoutContext) async throws {
        let workspace = context.workspace
        let windowRect = try await getAxRect(.cancellable) // Probably not idempotent
        let currentMonitor = windowRect?.center.monitorApproximation
        if let currentMonitor, let windowRect, workspace != currentMonitor.visibleWorkspace {
            let windowTopLeftCorner = windowRect.topLeftCorner
            let xProportion = (windowTopLeftCorner.x - currentMonitor.visibleRect.topLeftX) / currentMonitor.visibleRect.width
            let yProportion = (windowTopLeftCorner.y - currentMonitor.visibleRect.topLeftY) / currentMonitor.visibleRect.height

            let workspaceRect = workspace.workspaceMonitorInfo.visibleRect
            var newX = workspaceRect.topLeftX + xProportion * workspaceRect.width
            var newY = workspaceRect.topLeftY + yProportion * workspaceRect.height

            let windowWidth = windowRect.width
            let windowHeight = windowRect.height
            newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
            newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))

            setAxFrame(CGPoint(x: newX, y: newY), nil)
        }
        if isFullscreen {
            layoutFullscreen(context)
            isFullscreen = false
        }
    }

    @MainActor fileprivate func layoutFullscreen(_ context: LayoutContext) {
        let monitorRect = noOuterGapsInFullscreen
            ? context.workspace.workspaceMonitorInfo.visibleRect
            : context.workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
        setAxFrame(monitorRect.topLeftCorner, CGSize(width: monitorRect.width, height: monitorRect.height))
    }
}

@MainActor private func layoutTiles(
    _ container: inout ContainerNode,
    point: CGPoint,
    width: CGFloat,
    height: CGFloat,
    virtual: Rect,
    _ context: LayoutContext,
) {
    var point = point
    var virtualPoint = virtual.topLeftCorner
    let orientation = container.orientation

    guard let delta = ((orientation == .h ? width : height) - CGFloat(container.children.sumOfDouble { $0.adaptiveWeight }))
        .div(container.children.count) else { return }

    let lastIndex = container.children.indices.last
    for i in container.children.indices {
        container.children[i].adaptiveWeight += delta
        let weight = container.children[i].adaptiveWeight
        let rawGap = context.resolvedGaps.inner.get(orientation).toDouble()
        // Gaps. Consider 4 cases:
        // 1. Multiple children. Layout first child
        // 2. Multiple children. Layout last child
        // 3. Multiple children. Layout child in the middle
        // 4. Single child   let rawGap = gaps.inner.get(orientation).toDouble()
        let gap = rawGap - (i == 0 ? rawGap / 2 : 0) - (i == lastIndex ? rawGap / 2 : 0)
        layoutTreeNodeRecursive(
            &container.children[i],
            point: i == 0 ? point : point.addingOffset(orientation, rawGap / 2),
            width: orientation == .h ? weight - gap : width,
            height: orientation == .v ? weight - gap : height,
            virtual: Rect(
                topLeftX: virtualPoint.x,
                topLeftY: virtualPoint.y,
                width: orientation == .h ? weight : width,
                height: orientation == .v ? weight : height,
            ),
            context,
        )
        virtualPoint = virtualPoint.addingOffset(orientation, weight)
        point = point.addingOffset(orientation, weight)
    }
}

@MainActor private func layoutAccordion(
    _ container: inout ContainerNode,
    point: CGPoint,
    width: CGFloat,
    height: CGFloat,
    virtual: Rect,
    _ context: LayoutContext,
) {
    guard let mruIndex: Int = container.mostRecentChildIndex else { return }
    let lastIndex = container.children.indices.last
    for index in container.children.indices {
        let padding = CGFloat(config.accordionPadding)
        let (lPadding, rPadding): (CGFloat, CGFloat) = switch index {
            case 0 where container.children.count == 1: (0, 0)
            case 0:             (0, padding)
            case lastIndex:     (padding, 0)
            case mruIndex - 1:  (0, 2 * padding)
            case mruIndex + 1:  (2 * padding, 0)
            default:            (padding, padding)
        }
        switch container.orientation {
            case .h:
                layoutTreeNodeRecursive(
                    &container.children[index],
                    point: point + CGPoint(x: lPadding, y: 0),
                    width: width - rPadding - lPadding,
                    height: height,
                    virtual: virtual,
                    context,
                )
            case .v:
                layoutTreeNodeRecursive(
                    &container.children[index],
                    point: point + CGPoint(x: 0, y: lPadding),
                    width: width,
                    height: height - lPadding - rPadding,
                    virtual: virtual,
                    context,
                )
        }
    }
}
