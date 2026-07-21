import AppKit
import Common

struct WorkspaceNode: Sendable {
    let name: String
    var rootTilingContainer: ContainerNode
    var floatingWindows = WindowListNode()
    var macosFullscreenWindows = WindowListNode()
    var macosHiddenAppsWindows = WindowListNode()
    /// Most recently used direct children. Most recent first
    fileprivate var mruKinds: [WorkspaceChildKind] = []

    public init(name: String, rootTilingContainer: ContainerNode) {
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
    var allWindowIds: [UInt32] {
        WorkspaceChildKind.allCases.flatMap { childKind in
            switch childKind {
                case .floating: floatingWindows.windowIds
                case .macosFullscreen: macosFullscreenWindows.windowIds
                case .macosHiddenApp: macosHiddenAppsWindows.windowIds
                case .tiling: rootTilingContainer.allWindowIdsRecursive
            }
        }
    }

    func collectWindowIdsRecursive(_ out: inout Set<UInt32>) {
        for childKind in WorkspaceChildKind.allCases {
            switch childKind {
                case .floating: floatingWindows.collectWindowIdsRecursive(&out)
                case .macosFullscreen: macosFullscreenWindows.collectWindowIdsRecursive(&out)
                case .macosHiddenApp: macosHiddenAppsWindows.collectWindowIdsRecursive(&out)
                case .tiling:
                    rootTilingContainer.forEachWindowRecurisve { window in
                        out.insert(window.windowId)
                    }
            }
        }
    }

    var isEffectivelyEmpty: Bool {
        WorkspaceChildKind.allCases.allSatisfy { childKind in
            switch childKind {
                case .floating: floatingWindows.windows.isEmpty
                case .macosFullscreen: macosFullscreenWindows.windows.isEmpty
                case .macosHiddenApp: macosHiddenAppsWindows.windows.isEmpty
                case .tiling: rootTilingContainer.isEffectivelyEmpty
            }
        }
    }

    func mostRecentWindowId(in kind: WorkspaceChildKind) -> UInt32? {
        switch kind {
            case .tiling: rootTilingContainer.mostRecentChild?.mostRecentWindowIdRecursive
            case .floating: floatingWindows.mostRecentWindowId
            case .macosFullscreen: macosFullscreenWindows.mostRecentWindowId
            case .macosHiddenApp: macosHiddenAppsWindows.mostRecentWindowId
        }
    }

    var mostRecentWindowIdRecursive: UInt32? {
        return mruKinds.firstNotNilOf { childKind in mostRecentWindowId(in: childKind) }
            ?? WorkspaceChildKind.allCases.firstNotNilOf { childKind in mostRecentWindowId(in: childKind) }
    }

    var anyLeafWindowIdRecursive: UInt32? {
        WorkspaceChildKind.allCases.lazy.compactMap { childKind in
            switch childKind {
                case .tiling: rootTilingContainer.anyLeafWindowIdRecursive
                case .floating: floatingWindows.windows.first?.windowId
                case .macosFullscreen: macosFullscreenWindows.windows.first?.windowId
                case .macosHiddenApp: macosHiddenAppsWindows.windows.first?.windowId
            }
        }.first
    }

    mutating func raiseMru(_ kind: WorkspaceChildKind) {
        mruKinds.removeAll { $0 == kind }
        mruKinds.insert(kind, at: 0)
    }

    func kindOfWindow(_ windowId: UInt32) -> WorkspaceChildKind? {
        return WorkspaceChildKind.allCases.first { childKind in
            switch childKind {
                case .tiling: rootTilingContainer.allWindowIdsRecursive.contains(windowId)
                case .floating: floatingWindows.contains(windowId)
                case .macosFullscreen: macosFullscreenWindows.contains(windowId)
                case .macosHiddenApp: macosHiddenAppsWindows.contains(windowId)
            }
        }
    }
}
