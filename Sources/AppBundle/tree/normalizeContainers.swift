import Common

extension WorkspaceHandle {
    @MainActor func normalizeContainers() {
        globalWorld.modifyWorkspaceIfExists(name) { workspace in
            switch normalizeRecursive(.container(workspace.rootTilingContainer), isRoot: true) {
                case .container(let root): workspace.rootTilingContainer = root
                case .window, nil: die("The root tiling container is never dropped or flattened into a window")
            }
            if config.enableNormalizationOppositeOrientationForNestedContainers {
                normalizeOppositeOrientationRecursive(&workspace.rootTilingContainer, parentOrientation: nil)
            }
        }
    }
}

@MainActor private func normalizeRecursive(_ node: TreeNode, isRoot: Bool) -> TreeNode? {
    guard var container = node.containerOrNil else { return node }

    var idRemapping: [TreeNodeId: TreeNodeId] = [:]
    var newChildren: [TreeNode] = []
    for child in container.children {
        if let normalized = normalizeRecursive(child, isRoot: false) {
            if normalized.id != child.id {
                idRemapping[child.id] = normalized.id
            }
            newChildren.append(normalized)
        }
    }
    container.children = newChildren
    container.mru = container.mru.compactMap { id in
        let newId = idRemapping[id] ?? id
        return newChildren.contains(where: { $0.id == newId }) ? newId : nil
    }

    if config.enableNormalizationFlattenContainers,
       let single = container.children.singleOrNil(),
       single.containerOrNil != nil || !isRoot
    {
        var promoted = single
        promoted.adaptiveWeight = container.adaptiveWeight
        return promoted
    }
    if container.children.isEmpty && !isRoot {
        return nil
    }
    return .container(container)
}
