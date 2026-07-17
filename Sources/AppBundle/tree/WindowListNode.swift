import Common

struct WindowListNode: Sendable {
    private var _windows: [WindowId: WindowNode] = [:]
    private var _mruWindowIds: [WindowId] = []

    var windows: [WindowNode] { Array(_windows.values) }
    var mruWindowIds: [WindowId] { _mruWindowIds }
    var windowIds: [WindowId] { windows.map(\.windowId) }
    func contains(_ windowId: WindowId) -> Bool { _windows.keys.contains(windowId) }
    var mostRecentWindowId: WindowId? { _mruWindowIds.first }

    mutating func appendWindow(_ windowId: WindowId) {
        _windows[windowId] = WindowNode(windowId: windowId, adaptiveWeight: WEIGHT_DOESNT_MATTER)
        _mruWindowIds.removeFirst { $0 == windowId }
        _mruWindowIds.insert(windowId, at: 0)
    }

    mutating func removeWindow(_ windowId: WindowId) {
        _windows.removeValue(forKey: windowId)
        _mruWindowIds.removeFirst { $0 == windowId }
    }
}
