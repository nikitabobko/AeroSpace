import AppKit
import Common

enum FrozenTreeNode: Sendable, Codable, Equatable {
    case container(FrozenContainer)
    case window(FrozenWindow)
}

struct FrozenContainer: Sendable, Codable, Equatable {
    // Version 1 of layout.json stores {"h":{}} or {"v":{}}. Orientation now encodes as a string.
    private enum SavedOrientation: Codable, Sendable { case h, v }

    private enum CodingKeys: String, CodingKey {
        case children, childIndicesInMruOrder, layout, weight
        case savedOrientation = "orientation"
    }

    let children: [FrozenTreeNode]
    let childIndicesInMruOrder: [Int]
    let layout: Layout
    private let savedOrientation: SavedOrientation
    let weight: CGFloat

    var orientation: Orientation { savedOrientation == .h ? .h : .v }

    @MainActor init(_ container: TilingContainer) {
        children = container.children.map {
            switch $0.nodeCases {
                case .window(let w): .window(FrozenWindow(w))
                case .tilingContainer(let c): .container(FrozenContainer(c))
                case .workspace,
                     .monitor,
                     .workspacesContainer,
                     .floatingWindowsContainer,
                     .macosMinimizedWindowsContainer,
                     .macosHiddenAppsWindowsContainer,
                     .macosFullscreenWindowsContainer,
                     .macosPopupWindowsContainer:
                    illegalChildParentRelation(child: $0, parent: container)
            }
        }
        childIndicesInMruOrder = container._mruChildren.compactMap { container.children.firstIndex(of: $0) }
        layout = container.layout
        savedOrientation = container.orientation == .h ? .h : .v
        weight = getWeightOrNil(container) ?? 1
    }
}

struct FrozenWindow: Sendable, Codable, Equatable {
    let id: OpaqueWindowId
    let weight: CGFloat

    @MainActor init(_ window: Window) {
        id = window.windowId
        weight = getWeightOrNil(window) ?? 1
    }
}

@MainActor private func getWeightOrNil(_ node: TreeNode) -> CGFloat? {
    ((node.parent as? TilingContainer)?.orientation).map { node.getWeight($0) }
}
