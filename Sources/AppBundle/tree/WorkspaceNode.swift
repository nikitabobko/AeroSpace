import AppKit
import Common

struct WorkspaceNode: Sendable {
    let name: String
    var rootTilingContainer: ContainerNode
    var floatingWindows = WindowListNode()
    var macosFullscreenWindows = WindowListNode()
    var macosHiddenAppsWindows = WindowListNode()
    /// Most recently used direct children. Most recent first
    private(set) var mruKinds: [WorkspaceChildKind] = []

    init(name: String, rootTilingContainer: ContainerNode) {
        self.name = name
        self.rootTilingContainer = rootTilingContainer
    }
}

enum WorkspaceChildKind: Sendable, CaseIterable {
    case tiling
    case floating
    case macosFullscreen
    case macosHiddenApp
}

extension WorkspaceNode {
    mutating func raiseMru(_ kind: WorkspaceChildKind) {
        mruKinds.removeAll { $0 == kind }
        mruKinds.insert(kind, at: 0)
    }
}
