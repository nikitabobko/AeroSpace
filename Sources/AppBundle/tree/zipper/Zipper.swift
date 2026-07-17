import AppKit
import Common

/// Zipper from functional programming
/// Never keep a zipper across an `await` point: the world may change under you
struct Zipper<Focus: ZipperFocus>: Sendable {
    let workspaceName: String
    var focus: Focus
    var crumbs: [ZipperCrumb]
}

typealias TreeNodeZipper = Zipper<TreeNode>
typealias ContainerZipper = Zipper<ContainerNode>

/// Everything the parent container knows except the focused child
struct ZipperCrumb: Sendable {
    var node: ContainerNode
    var focusIndex: Int
}

protocol ZipperFocus: Sendable {
    var asTreeNode: TreeNode { get }
    var adaptiveWeight: CGFloat { get set }
    static func fromContainer(_ container: ContainerNode) -> Self
}

extension TreeNode: ZipperFocus {
    var asTreeNode: TreeNode { self }
    static func fromContainer(_ container: ContainerNode) -> Self { .container(container) }
}

extension ContainerNode: ZipperFocus {
    var asTreeNode: TreeNode { .container(self) }
    static func fromContainer(_ container: ContainerNode) -> Self { container }
}

extension ContainerZipper {
    init(workspaceName: String, root: ContainerNode) {
        self.init(workspaceName: workspaceName, focus: root, crumbs: [])
    }
}

extension Zipper {
    var parentContainerOrNil: ContainerNode? { crumbs.last?.node }
    var ownIndex: Int { crumbs.last?.focusIndex ?? 0 }
    var siblingsCount: Int { crumbs.last?.node.children.count ?? 1 }
    var workspace: WorkspaceHandle { WorkspaceHandle.getUnregistered(workspaceName) }

    var parentZipperOrNil: ContainerZipper? {
        consuming get {
            guard let crumb = crumbs.popLast() else { return nil }
            var parent = crumb.node
            parent.children[crumb.focusIndex] = focus.asTreeNode
            return ContainerZipper(workspaceName: workspaceName, focus: parent, crumbs: crumbs)
        }
    }

    var asTreeNodeZipper: TreeNodeZipper {
        TreeNodeZipper(workspaceName: workspaceName, focus: focus.asTreeNode, crumbs: crumbs)
    }

    var asContainerZipper: ContainerZipper? {
        focus.asTreeNode.containerOrNil
            .map { ContainerZipper(workspaceName: workspaceName, focus: $0, crumbs: crumbs) }
    }

    @discardableResult mutating func tryGoUp() -> Bool {
        guard let parent = self.parentZipperOrNil else { return false }
        crumbs = parent.crumbs
        focus = .fromContainer(parent.focus)
        return true
    }
}

extension ContainerZipper {
    consuming func zippedUp() -> ContainerNode {
        var zipper = self
        while let parent = zipper.parentZipperOrNil { zipper = parent }
        return zipper.focus
    }

    consuming func down(to index: Int) -> TreeNodeZipper {
        var zipper = asTreeNodeZipper
        zipper.goDown(to: index)
        return zipper
    }
}

extension TreeNodeZipper {
    mutating func goDown(to index: Int) {
        var container = focus.asTreeNode.containerOrNil.orDie()
        let child = container.children.getOrNil(atIndex: index).orDie()
        container.children[index].detach()
        crumbs.append(ZipperCrumb(node: container, focusIndex: index))
        focus = child
    }
}

extension TreeNodeZipper {
    func findDescendant(_ id: TreeNodeId) -> TreeNodeZipper? {
        if focus.id == id { return self }
        guard let container = focus.containerOrNil else { return nil }
        for index in container.children.indices {
            var child = self
            child.goDown(to: index)
            if let found = child.findDescendant(id) {
                return found
            }
        }
        return nil
    }
}

extension Zipper {
    func findWindow(_ windowId: WindowId) -> WindowZipper? {
        asTreeNodeZipper.findDescendant(.window(windowId))?.asWindowZipper
    }

    func findContainer(_ containerId: ContainerId) -> ContainerZipper? {
        asTreeNodeZipper.findDescendant(.container(containerId))?.asContainerZipper
    }
}

extension Zipper {
    consuming func closestParent(
        hasChildrenInDirection direction: CardinalDirection,
        withLayout layout: Layout?,
    ) -> (parent: ContainerZipper, childIndex: Int)? {
        var childIndex = ownIndex
        var parentOrNil = parentZipperOrNil
        while let parent = parentOrNil {
            if (layout == nil || parent.focus.layout == layout) &&
                parent.focus.orientation == direction.orientation &&
                parent.focus.children.indices.contains(childIndex + direction.focusOffset)
            {
                return (parent, childIndex)
            }
            childIndex = parent.ownIndex
            parentOrNil = parent.parentZipperOrNil
        }
        return nil
    }
}

extension Zipper {
    /// Weight itself doesn't make sense. The parent container controls semantics of weight.
    @MainActor func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        guard let parent = parentZipperOrNil else {
            return workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
        }
        return parent.focus.orientation == targetOrientation
            ? focus.adaptiveWeight
            : parent.getWeight(targetOrientation)
    }

    /// See: ``getWeight(_:)``
    mutating func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        guard let parentData = crumbs.last?.node else {
            die("Can't change weight of the root tiling container")
        }
        if parentData.orientation != targetOrientation {
            die("You can't change \(targetOrientation) weight of nodes located in \(parentData.orientation) container")
        }
        if parentData.layout != .tiles {
            die("Weight can be changed only for nodes whose parent has 'tiles' layout")
        }
        focus.adaptiveWeight = newValue
    }
}

extension ContainerZipper {
    mutating func insertChild(_ node: TreeNode, at index: Int) {
        focus.insertChild(node, at: index)
    }

    /// Resolve WEIGHT_AUTO against the focused container
    func resolveWeight(_ adaptiveWeight: CGFloat) -> CGFloat {
        adaptiveWeight == WEIGHT_AUTO ? focus.autoWeight : adaptiveWeight
    }
}

extension TreeNodeZipper {
    consuming func wrappedInFreshContainer(orientation: Orientation, layout: Layout) -> ContainerZipper {
        var wrapper = ContainerNode(orientation: orientation, layout: layout, adaptiveWeight: focus.adaptiveWeight)
        var child = focus
        child.adaptiveWeight = 1
        wrapper.insertChild(child, at: 0)
        if var crumb = crumbs.popLast() {
            crumb.node.mru = crumb.node.mru.map { $0 == focus.id ? .container(wrapper.id) : $0 }
            crumbs.append(crumb)
        }
        return ContainerZipper(workspaceName: workspaceName, focus: wrapper, crumbs: crumbs)
    }
}
