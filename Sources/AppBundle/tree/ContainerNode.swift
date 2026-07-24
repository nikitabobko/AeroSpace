import Common
import Foundation

struct ContainerNode: Sendable {
    let id: ContainerId = ContainerId()
    fileprivate var _orientation: Orientation
    var orientation: Orientation { _orientation }
    var layout: Layout
    /// Weight relative to the siblings along the parent's orientation. See ``TreeNodeZipper/getWeight(_:)``
    var adaptiveWeight: CGFloat
    var children: [TreeNode] = []
    var mru: [TreeNodeId] = []
    // Usages:
    // - resize with mouse
    // - makeFloatingWindowsSeenAsTiling in focus command
    var lastAppliedLayoutVirtualRect: Rect? = nil // as if inner gaps were always zero
    // Usages:
    // - resize with mouse
    // - drag window with mouse
    // - move-mouse command
    // - focus-follows-mouse
    var lastAppliedLayoutPhysicalRect: Rect? = nil // with real inner gaps

    public init(orientation: Orientation, layout: Layout, adaptiveWeight: CGFloat) {
        self._orientation = orientation
        self.layout = layout
        self.adaptiveWeight = adaptiveWeight
    }
}

struct ContainerId: Hashable, Sendable {
    // periphery:ignore - used by the synthesized Hashable conformance
    private let raw = UniqueToken()
}

extension ContainerNode {
    var allWindowIdsRecursive: [UInt32] {
        children.flatMap(\.allWindowIdsRecursive)
    }

    func forEachWindowRecurisve(_ body: (WindowTreeNode) -> ()) {
        for child in children {
            switch child {
                case .container(let it): it.forEachWindowRecurisve(body)
                case .window(let it): body(it)
            }
        }
    }

    var anyLeafWindowIdRecursive: UInt32? {
        for child in children {
            if let windowId = child.anyLeafWindowIdRecursive {
                return windowId
            }
        }
        return nil
    }

    var isEffectivelyEmpty: Bool { anyLeafWindowIdRecursive == nil }

    func indexOfChild(_ id: TreeNodeId) -> Int? {
        children.firstIndex(where: { $0.id == id })
    }

    var mostRecentChildIndex: Int? {
        for id in mru {
            if let index = indexOfChild(id) {
                return index
            }
        }
        return children.indices.last
    }

    var mostRecentChild: TreeNode? {
        mostRecentChildIndex.map { children[$0] }
    }

    mutating func raiseMru(_ id: TreeNodeId) {
        mru.removeAll { $0 == id }
        mru.insert(id, at: 0)
    }

    mutating func insertChild(_ node: TreeNode, at index: Int) {
        children.insert(node, at: index != INDEX_BIND_LAST ? index : children.count)
        raiseMru(node.id)
    }

    var autoWeight: CGFloat {
        CGFloat(children.sumOfDouble { $0.adaptiveWeight }).div(children.count) ?? 1
    }
}

func normalizeOppositeOrientationRecursive(_ container: inout ContainerNode, parentOrientation: Orientation?) {
    if container.orientation == parentOrientation {
        container._orientation = container.orientation.opposite
    }
    for index in container.children.indices {
        let orientation = container.orientation
        container.children[index].modifyIfContainer { child in
            normalizeOppositeOrientationRecursive(&child, parentOrientation: orientation)
        }
    }
}

extension ContainerZipper {
    @MainActor mutating func changeOrientation(_ targetOrientation: Orientation) {
        if focus.orientation == targetOrientation {
            return
        }
        focus._orientation = targetOrientation
        if config.enableNormalizationOppositeOrientationForNestedContainers {
            // Each ancestor gets the opposite orientation of its child
            var orientation = targetOrientation
            for index in crumbs.indices.reversed() {
                orientation = orientation.opposite
                crumbs[index].node._orientation = orientation
            }
        }
    }
}
