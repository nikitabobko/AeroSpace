/// When a tiling window enters macOS native fullscreen, it's detached from the tree, and the placeholder takes its place.
/// When the window exits fullscreen, it takes the place (and the weight) of the placeholder
///
/// The placeholder is an empty .deadOrInvisible TilingContainer. Layout and commands skip tombstones anyway, that's why
/// only normalizeContainers and WEIGHT_AUTO need to know about placeholders
extension Window {
    @MainActor func bindAsMacosFullscreenWindow(to workspace: Workspace) {
        if parent is TilingContainer {
            let placeholder = TilingContainer(parent: NilTreeNode.instance, adaptiveWeight: WEIGHT_AUTO, .h, .tiles, index: INDEX_BIND_LAST)
            placeholder.lifeStatus = .deadOrInvisible
            placeholder.macosFullscreenPlaceholderOwner = self
            let mru = workspace.rootTilingContainer.mostRecentWindowRecursive
            placeholder.bindInPlace(unbindFromParent())
            if mru != self { mru?.markAsMostRecentChild() } // The window might have entered fullscreen in background
        }
        bind(to: workspace.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
    }

    /// Returns false if there is no placeholder
    @MainActor func bindInPlaceOfMacosFullscreenPlaceholder(_ workspace: Workspace) -> Bool {
        guard let placeholder = workspace.rootTilingContainer.findMacosFullscreenPlaceholderRecursive(owner: self) else { return false }
        unbindFromParent()
        bindInPlace(placeholder.unbindFromParent())
        return true
    }
}

extension TreeNode {
    var containsActiveMacosFullscreenPlaceholderRecursive: Bool {
        (self as? TilingContainer)?.isActiveMacosFullscreenPlaceholder == true ||
            children.contains { $0.containsActiveMacosFullscreenPlaceholderRecursive }
    }
}

extension TilingContainer {
    /// The placeholder becomes useless if the window is closed or moved to another workspace
    var isActiveMacosFullscreenPlaceholder: Bool {
        guard let owner = macosFullscreenPlaceholderOwner else { return false }
        return owner.parent is MacosFullscreenWindowsContainer && owner.nodeWorkspace == nodeWorkspace
    }

    fileprivate func findMacosFullscreenPlaceholderRecursive(owner: Window) -> TilingContainer? {
        macosFullscreenPlaceholderOwner == owner
            ? self
            : children.lazy.compactMap { ($0 as? TilingContainer)?.findMacosFullscreenPlaceholderRecursive(owner: owner) }.first
    }
}
