import AppKit
import Common

enum TreeNodeId: Hashable, Sendable {
    case window(UInt32)
    case container(ContainerId)
}

struct WindowTreeNode: Sendable {
    let windowId: UInt32
    /// Weight relative to the siblings along the parent's orientation. See ``TreeNodeZipper/getWeight(_:)``
    var adaptiveWeight: CGFloat
}

enum TreeNode: Sendable {
    case window(WindowTreeNode)
    case container(ContainerNode)

    mutating func detach() {
        self = .window(.init(windowId: kCGNullWindowID, adaptiveWeight: adaptiveWeight))
    }

    mutating func modifyIfContainer(_ body: (inout ContainerNode) -> ()) {
        if var container = containerOrNil {
            detach()
            body(&container)
            self = .container(container)
        }
    }

    var id: TreeNodeId {
        switch self {
            case .window(let w): .window(w.windowId)
            case .container(let c): .container(c.id)
        }
    }

    var windowOrNil: WindowTreeNode? {
        switch self {
            case .window(let w): w
            case .container: nil
        }
    }

    var containerOrNil: ContainerNode? {
        switch self {
            case .window: nil
            case .container(let c): c
        }
    }

    var adaptiveWeight: CGFloat {
        get {
            switch self {
                case .window(let w): w.adaptiveWeight
                case .container(let c): c.adaptiveWeight
            }
        }
        set {
            switch self {
                case .window(var w):
                    w.adaptiveWeight = newValue
                    self = .window(w)
                case .container(var c):
                    c.adaptiveWeight = newValue
                    self = .container(c)
            }
        }
    }
}

extension TreeNode {
    var allWindowIdsRecursive: [UInt32] {
        switch self {
            case .window(let w): [w.windowId]
            case .container(let c): c.allWindowIdsRecursive
        }
    }

    var anyLeafWindowIdRecursive: UInt32? {
        switch self {
            case .window(let w): w.windowId
            case .container(let c): c.anyLeafWindowIdRecursive
        }
    }

    var mostRecentWindowIdRecursive: UInt32? {
        switch self {
            case .window(let w): w.windowId
            case .container(let c): c.mostRecentChild?.mostRecentWindowIdRecursive
        }
    }
}

extension TreeNode {
    @MainActor var lastAppliedLayoutPhysicalRect: Rect? {
        switch self {
            case .window(let w): WindowHandle.get(byId: w.windowId)?.lastAppliedLayoutPhysicalRect
            case .container(let c): c.lastAppliedLayoutPhysicalRect
        }
    }

    @MainActor var lastAppliedLayoutVirtualRect: Rect? {
        switch self {
            case .window(let w): WindowHandle.get(byId: w.windowId)?.lastAppliedLayoutVirtualRect
            case .container(let c): c.lastAppliedLayoutVirtualRect
        }
    }
}

let INDEX_BIND_LAST = -1

/// Splits containers evenly if tiling
let WEIGHT_AUTO = CGFloat(-1)
let WEIGHT_DOESNT_MATTER = CGFloat(-2)

enum Layout: String, Sendable {
    case tiles
    case accordion
}

extension String {
    func parseLayout() -> Layout? {
        switch Layout(rawValue: self) {
            case let parsed?: parsed
            case nil where self == "list": .tiles // backwards compatibility
            case nil: nil
        }
    }
}
