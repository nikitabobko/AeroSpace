@testable import AppBundle
import AppKit
import Common

struct TestWindowBindTarget: AeroAny, Equatable { // todo: reconsider existance of this struct
    enum Kind: Equatable {
        case tiling(ContainerId)
        case floating
        case macosFullscreen
        case macosHiddenApp
        case minimized
        case popup
    }

    let workspaceName: String? // nil for minimized/popup
    let kind: Kind

    func bindTarget(index: Int = INDEX_BIND_LAST, adaptiveWeight: CGFloat = WEIGHT_AUTO) -> BindTarget {
        switch kind {
            case .tiling(let containerId): .tiling(workspace: workspaceName.orDie(), containerId: containerId, index: index, adaptiveWeight: adaptiveWeight)
            case .floating: .floating(workspace: workspaceName.orDie())
            case .macosFullscreen: .macosFullscreen(workspace: workspaceName.orDie())
            case .macosHiddenApp: .macosHiddenApp(workspace: workspaceName.orDie())
            case .minimized: .minimized
            case .popup: .popup
        }
    }

    @MainActor var zipper: ContainerZipper {
        guard case .tiling(let containerId) = kind else { die("Not a tiling container ref: \(self)") }
        let workspace = WorkspaceHandle.getUnregistered(workspaceName.orDie())
        return workspace.rootTreeNodeZipper.findContainer(containerId).orDie("Container \(containerId) is not in the tree anymore")
    }

    @MainActor var containerNode: ContainerNode { zipper.focus }

    @MainActor var childrenCount: Int {
        switch kind {
            case .tiling: containerNode.children.count
            case .floating, .macosFullscreen, .macosHiddenApp, .minimized, .popup: windowList.windows.count
        }
    }

    @MainActor private var windowList: WindowListNode {
        let workspaceNode = workspaceName.flatMap { globalWorld.workspaceNode($0) }
        return switch kind {
            case .tiling: die("Not a window list: \(self)")
            case .floating: workspaceNode.orDie().floatingWindows
            case .macosFullscreen: workspaceNode.orDie().macosFullscreenWindows
            case .macosHiddenApp: workspaceNode.orDie().macosHiddenAppsWindows
            case .minimized: globalWorld.minimizedWindows
            case .popup: globalWorld.popupWindows
        }
    }

    @MainActor var childWindows: [WindowHandle] {
        switch kind {
            case .tiling: containerNode.children.compactMap { $0.windowOrNil.flatMap { WindowHandle.get(byId: $0.windowId) } }
            case .floating, .macosFullscreen, .macosHiddenApp, .minimized, .popup: windowList.windowIds.compactMap { WindowHandle.get(byId: $0) }
        }
    }

    @MainActor var singleWindowOrNil: WindowHandle? {
        switch kind {
            case .tiling:
                containerNode.children.singleOrNil()
                    .flatMap(\.windowOrNil)
                    .flatMap { WindowHandle.get(byId: $0.windowId) }
            case .floating, .macosFullscreen, .macosHiddenApp, .minimized, .popup:
                windowList.windowIds.singleOrNil().flatMap { WindowHandle.get(byId: $0) }
        }
    }

    @MainActor var orientation: Orientation { containerNode.orientation }

    @MainActor var mostRecentWindowRecursive: WindowHandle? {
        TreeNode.container(containerNode).mostRecentWindowIdRecursive.flatMap { WindowHandle.get(byId: $0) }
    }

    @MainActor var layout: Layout {
        get { containerNode.layout }
        nonmutating set {
            var zipper = zipper
            zipper.focus.layout = newValue
            globalWorld.commit(zipper)
        }
    }

    @MainActor func changeOrientation(_ orientation: Orientation) {
        var zipper = zipper
        zipper.changeOrientation(orientation)
        globalWorld.commit(zipper)
    }

    @MainActor var layoutDescription: LayoutDescription {
        let workspaceNode = workspaceName.flatMap { globalWorld.workspaceNode($0) }
        switch kind {
            case .tiling: return TreeNode.container(containerNode).layoutDescription
            case .floating: return .floatingWindowsContainer(workspaceNode.orDie().floatingWindows.windowIds.map { .window($0) })
            case .macosFullscreen: return .macosFullscreen
            case .macosHiddenApp: return .macosHiddeAppWindow
            case .minimized: return .macosMinimized
            case .popup: return .macosPopupWindowsContainer
        }
    }

    @MainActor var hWeight: CGFloat { get { getWeight(.h) } nonmutating set { setWeight(.h, newValue) } }

    @MainActor func getWeight(_ orientation: Orientation) -> CGFloat { zipper.getWeight(orientation) }
    @MainActor func setWeight(_ orientation: Orientation, _ newValue: CGFloat) {
        var zipper = zipper
        zipper.setWeight(orientation, newValue)
        globalWorld.commit(zipper)
    }
}

@MainActor let macosMinimizedWindowsContainer = TestWindowBindTarget(workspaceName: nil, kind: .minimized)
@MainActor let macosPopupWindowsContainer = TestWindowBindTarget(workspaceName: nil, kind: .popup)

extension WorkspaceHandle {
    @MainActor var rootTilingContainer: TestWindowBindTarget {
        TestWindowBindTarget(workspaceName: name, kind: .tiling(rootContainerNode.id))
    }

    @MainActor var floatingWindowsContainer: TestWindowBindTarget {
        TestWindowBindTarget(workspaceName: name, kind: .floating)
    }

    @MainActor var macOsNativeFullscreenWindowsContainer: TestWindowBindTarget {
        TestWindowBindTarget(workspaceName: name, kind: .macosFullscreen)
    }

    @MainActor var macOsNativeHiddenAppsWindowsContainer: TestWindowBindTarget {
        TestWindowBindTarget(workspaceName: name, kind: .macosHiddenApp)
    }

    @MainActor var layoutDescription: LayoutDescription {
        let node = nodeOrCreate
        var children: [LayoutDescription] = [TreeNode.container(node.rootTilingContainer).layoutDescription]
        if !node.floatingWindows.windows.isEmpty {
            children.append(.floatingWindowsContainer(node.floatingWindows.windowIds.map { .window($0) }))
        }
        if !node.macosFullscreenWindows.windows.isEmpty {
            children.append(.macosFullscreen)
        }
        if !node.macosHiddenAppsWindows.windows.isEmpty {
            children.append(.macosHiddeAppWindow)
        }
        return .workspace(children)
    }
}

@MainActor enum TilingContainer {
    @discardableResult
    static func newHTiles(parent: TestWindowBindTarget, adaptiveWeight: CGFloat) -> TestWindowBindTarget {
        new(parent: parent, adaptiveWeight: adaptiveWeight, .h, .tiles)
    }

    @discardableResult
    static func newVTiles(parent: TestWindowBindTarget, adaptiveWeight: CGFloat) -> TestWindowBindTarget {
        new(parent: parent, adaptiveWeight: adaptiveWeight, .v, .tiles)
    }

    @discardableResult
    static func new(parent: TestWindowBindTarget, adaptiveWeight: CGFloat, _ orientation: Orientation, _ layout: Layout) -> TestWindowBindTarget {
        let node = ContainerNode(orientation: orientation, layout: layout, adaptiveWeight: adaptiveWeight)
        var zipper = parent.zipper
        zipper.insertChild(.container(node), at: INDEX_BIND_LAST)
        globalWorld.commit(zipper)
        return TestWindowBindTarget(workspaceName: parent.workspaceName, kind: .tiling(node.id))
    }
}

extension WindowHandle {
    @MainActor var hWeight: CGFloat { get { getWeight(.h) } set { setWeight(.h, newValue) } }
    @MainActor var vWeight: CGFloat { get { getWeight(.v) } set { setWeight(.v, newValue) } }

    @MainActor func getWeight(_ orientation: Orientation) -> CGFloat {
        tilingZipper.orDie("\(self) is not tiled").getWeight(orientation)
    }

    @MainActor func setWeight(_ orientation: Orientation, _ newValue: CGFloat) {
        var zipper = tilingZipper.orDie("\(self) is not tiled")
        zipper.setWeight(orientation, newValue)
        globalWorld.commit(zipper)
    }

    @discardableResult
    @MainActor func unbindFromParent() -> WindowLocation? {
        globalWorld.unbindWindow(windowId)
    }
}

extension TreeNode {
    var layoutDescription: LayoutDescription {
        switch self {
            case .window(let window): .window(window.windowId)
            case .container(let container):
                switch container.layout {
                    case .tiles:
                        container.orientation == .h
                            ? .h_tiles(container.children.map(\.layoutDescription))
                            : .v_tiles(container.children.map(\.layoutDescription))
                    case .accordion:
                        container.orientation == .h
                            ? .h_accordion(container.children.map(\.layoutDescription))
                            : .v_accordion(container.children.map(\.layoutDescription))
                }
        }
    }
}

enum LayoutDescription: Equatable {
    case workspace([LayoutDescription])
    case h_tiles([LayoutDescription])
    case v_tiles([LayoutDescription])
    case h_accordion([LayoutDescription])
    case v_accordion([LayoutDescription])
    case floatingWindowsContainer([LayoutDescription])
    case window(UInt32)
    case macosPopupWindowsContainer
    case macosMinimized
    case macosHiddeAppWindow
    case macosFullscreen
}
