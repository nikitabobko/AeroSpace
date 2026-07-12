struct FrozenWorld {
    let monitors: [FrozenMonitor]
    let windowIds: Set<UInt32>
}

func collectAllWindowIdsRecursive(_ node: TreeNode) -> [UInt32] {
    if let window = node as? WindowHandle { return [window.windowId] }
    var result = [UInt32]()
    for child in node.children {
        result += collectAllWindowIdsRecursive(child)
    }
    return result
}
