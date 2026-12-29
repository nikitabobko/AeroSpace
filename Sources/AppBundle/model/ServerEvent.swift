import Common

public struct ServerEvent: Codable, Sendable {
    private let _event: ServerEventType

    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var windowId: OpaqueWindowId?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var workspace: String?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var prevWorkspace: String?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var monitorId: Int? // 1-based
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var appBundleId: String?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var appName: String?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var mode: String?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var binding: String?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var monitors: [MonitorEntry]?
    // periphery:ignore - false positive unused warning. The var properties are serialized to JSON
    private var ok: Bool?

    public struct MonitorEntry: Codable, Sendable, Equatable {
        // periphery:ignore - false positive unused warning. Serialized to JSON
        let monitorId: Int // 1-based
        // periphery:ignore - false positive unused warning. Serialized to JSON
        let monitorName: String
    }

    public var eventType: ServerEventType { _event }

    public static func focusChanged(windowId: OpaqueWindowId?, workspace: String) -> ServerEvent {
        ServerEvent(_event: .focusChanged, windowId: windowId, workspace: workspace)
    }

    public static func focusedMonitorChanged(workspace: String, monitorId_oneBased: Int) -> ServerEvent {
        ServerEvent(_event: .focusedMonitorChanged, workspace: workspace, monitorId: monitorId_oneBased)
    }

    public static func workspaceChanged(workspace: String, prevWorkspace: String) -> ServerEvent {
        ServerEvent(_event: .workspaceChanged, workspace: workspace, prevWorkspace: prevWorkspace)
    }

    public static func modeChanged(mode: String?) -> ServerEvent {
        ServerEvent(_event: .modeChanged, mode: mode)
    }

    public static func windowDetected(windowId: OpaqueWindowId, workspace: String?, appBundleId: String?, appName: String?) -> ServerEvent {
        ServerEvent(_event: .windowDetected, windowId: windowId, workspace: workspace, appBundleId: appBundleId, appName: appName)
    }

    public static func bindingTriggered(mode: String, binding: String) -> ServerEvent {
        ServerEvent(_event: .bindingTriggered, mode: mode, binding: binding)
    }

    public static func monitorChanged(monitors: [MonitorEntry]) -> ServerEvent {
        ServerEvent(_event: .monitorChanged, monitors: monitors)
    }

    public static func configReloaded(ok: Bool) -> ServerEvent {
        ServerEvent(_event: .configReloaded, ok: ok)
    }
}
