import AppKit
import Common

struct WindowZipper: Sendable {
    let workspaceName: String
    var focus: WindowTreeNode
    var outerCrumbs: [ZipperCrumb]
    var parentCrumb: ZipperCrumb
}

extension WindowZipper {
    var parentContainer: ContainerNode { parentCrumb.node }
    var ownIndex: Int { parentCrumb.focusIndex }
    var siblingsCount: Int { parentCrumb.node.children.count }
    var siblingsIndicies: Range<Int> { parentCrumb.node.children.indices }

    var parentZipper: ContainerZipper {
        consuming get {
            var parent = parentCrumb.node
            parent.children[parentCrumb.focusIndex] = .window(focus)
            return ContainerZipper(workspaceName: workspaceName, focus: parent, crumbs: outerCrumbs)
        }
    }

    var asTreeNodeZipper: TreeNodeZipper {
        TreeNodeZipper(workspaceName: workspaceName, focus: .window(focus), crumbs: outerCrumbs + [parentCrumb])
    }

    var asBindTarget: BindTarget {
        .tiling(workspace: workspaceName, containerId: parentContainer.id, index: ownIndex, adaptiveWeight: focus.adaptiveWeight)
    }

    consuming func closestParent(
        hasChildrenInDirection direction: CardinalDirection,
        withLayout layout: Layout?,
    ) -> (parent: ContainerZipper, childIndex: Int)? {
        asTreeNodeZipper.closestParent(hasChildrenInDirection: direction, withLayout: layout)
    }

    consuming func removeFocused() -> (parent: ContainerZipper, removed: TreeNode, index: Int) {
        let removed = TreeNode.window(focus)
        var parent = parentCrumb.node
        parent.children.remove(at: parentCrumb.focusIndex)
        parent.mru.removeAll { $0 == removed.id }
        return (ContainerZipper(workspaceName: workspaceName, focus: parent, crumbs: outerCrumbs), removed, parentCrumb.focusIndex)
    }

    /// See: ``Zipper/getWeight(_:)``
    @MainActor func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        asTreeNodeZipper.getWeight(targetOrientation)
    }

    /// See: ``Zipper/setWeight(_:_:)``
    mutating func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        if parentContainer.orientation != targetOrientation {
            die("You can't change \(targetOrientation) weight of nodes located in \(parentContainer.orientation) container")
        }
        if parentContainer.layout != .tiles {
            die("Weight can be changed only for nodes whose parent has 'tiles' layout")
        }
        focus.adaptiveWeight = newValue
    }

    mutating func markFocusedAsMostRecent() {
        parentCrumb.node.raiseMru(.window(focus.windowId))
        var childId: TreeNodeId = .container(parentCrumb.node.id)
        for index in outerCrumbs.indices.reversed() {
            outerCrumbs[index].node.raiseMru(childId)
            childId = .container(outerCrumbs[index].node.id)
        }
    }
}

extension TreeNodeZipper {
    var asWindowZipper: WindowZipper? {
        guard let window = focus.windowOrNil, let crumb = crumbs.last else { return nil }
        return WindowZipper(workspaceName: workspaceName, focus: window, outerCrumbs: Array(crumbs.dropLast()), parentCrumb: crumb)
    }
}
