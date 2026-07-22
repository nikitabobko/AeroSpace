import Foundation

enum BindTarget {
    case tiling(workspace: String, containerId: ContainerId, index: Int, adaptiveWeight: CGFloat)
    case rootTilingContainer(workspace: String, index: Int, adaptiveWeight: CGFloat)
    case floating(workspace: String)
    case macosFullscreen(workspace: String)
    case macosHiddenApp(workspace: String)
    case minimized
    case popup
}
