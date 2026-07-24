import AppKit
import Common

enum FrozenTreeNode: Sendable {
    case container(FrozenContainer)
    case window(FrozenWindow)
}

struct FrozenContainer: Sendable {
    let children: [FrozenTreeNode]
    let layout: Layout
    let orientation: Orientation
    let weight: CGFloat

    init(_ container: ContainerNode, isRoot: Bool = false) {
        children = container.children.map {
            switch $0 {
                case .window(let w): .window(FrozenWindow(w))
                case .container(let c): .container(FrozenContainer(c))
            }
        }
        layout = container.layout
        orientation = container.orientation
        // The root container doesn't have a tiling parent, its weight doesn't make sense
        weight = isRoot ? 1 : container.adaptiveWeight
    }
}

struct FrozenWindow: Sendable {
    let id: UInt32
    let weight: CGFloat

    init(_ window: WindowTreeNode) {
        id = window.windowId
        weight = window.adaptiveWeight
    }

    /// For windows outside of the tiling tree (floating, macOS native fullscreen, etc.) weight doesn't make sense
    init(untiled window: WindowTreeNode) {
        id = window.windowId
        weight = 1
    }
}
