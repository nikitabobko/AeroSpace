import Common

struct WindowListNode: Sendable {
    private var _windows: [UInt32: WindowTreeNode] = [:]
    private var _mruWindowIds: [UInt32] = []

    var windows: [WindowTreeNode] { Array(_windows.values) }
    var mruWindowIds: [UInt32] { _mruWindowIds }
    var windowIds: [UInt32] { windows.map(\.windowId) }
    func contains(_ windowId: UInt32) -> Bool { _windows.keys.contains(windowId) }
    var mostRecentWindowId: UInt32? { _mruWindowIds.first }

    mutating func appendWindow(_ windowId: UInt32) {
        _windows[windowId] = WindowTreeNode(windowId: windowId, adaptiveWeight: WEIGHT_DOESNT_MATTER)
        _mruWindowIds.removeFirst { $0 == windowId }
        _mruWindowIds.insert(windowId, at: 0)
    }

    mutating func removeWindow(_ windowId: UInt32) {
        _windows.removeValue(forKey: windowId)
        _mruWindowIds.removeFirst { $0 == windowId }
    }

    func collectWindowIdsRecursive(_ out: inout Set<UInt32>) {
        for window in windows {
            out.insert(window.windowId)
        }
    }
}
