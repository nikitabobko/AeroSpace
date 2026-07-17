enum WindowLocation {
    case tiling(WindowZipper)
    case floating(workspace: String)
    case macosFullscreen(workspace: String)
    case macosHiddenApp(workspace: String)
    case minimized
    case popup

    enum Kind: Sendable, Equatable {
        case tiling
        case floating
        case macosFullscreen
        case macosHiddenApp
        case minimized
        case popup
    }

    var kind: Kind {
        switch self {
            case .tiling: .tiling
            case .floating: .floating
            case .macosFullscreen: .macosFullscreen
            case .macosHiddenApp: .macosHiddenApp
            case .minimized: .minimized
            case .popup: .popup
        }
    }

    var tilingZipperOrNil: WindowZipper? {
        switch self {
            case .tiling(let zipper): return zipper
            default: return nil
        }
    }

    var workspaceName: String? {
        switch self {
            case .tiling(let zipper): zipper.workspaceName
            case .floating(let workspace), .macosFullscreen(let workspace), .macosHiddenApp(let workspace): workspace
            case .minimized, .popup: nil
        }
    }

    var asBindTarget: BindTarget {
        switch self {
            case .tiling(let zipper): zipper.asBindTarget
            case .floating(let workspace): .floating(workspace: workspace)
            case .macosFullscreen(let workspace): .macosFullscreen(workspace: workspace)
            case .macosHiddenApp(let workspace): .macosHiddenApp(workspace: workspace)
            case .minimized: .minimized
            case .popup: .popup
        }
    }
}
