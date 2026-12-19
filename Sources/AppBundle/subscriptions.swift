import Common
import Foundation
import Network

private struct Subscriber {
    let connection: NWConnection
    let events: Set<ServerEventType>
}

@MainActor private var subscribers: [UniqueToken: Subscriber] = [:]

@MainActor
func handleSubscribeAndWaitTillError(_ connection: NWConnection, _ args: SubscribeCmdArgs) async {
    let id = UniqueToken()
    subscribers[id] = Subscriber(connection: connection, events: args.events)
    defer { subscribers.removeValue(forKey: id) }
    if args.sendInitial {
        let f = globalFocus
        for eventType in args.events {
            let event: ServerEvent
            switch eventType {
                case .focusChanged:
                    event = .focusChanged(windowId: f.windowOrNil?.windowId, workspace: f.workspace.name)
                case .workspaceChanged:
                    event = .workspaceChanged(workspace: f.workspace.name, prevWorkspace: f.workspace.name)
                case .modeChanged:
                    event = .modeChanged(mode: activeMode)
                case .focusedMonitorChanged:
                    event = .focusedMonitorChanged(
                        workspace: f.workspace.name,
                        monitorId_oneBased: f.workspace.workspaceMonitorInfo.monitorId_oneBased ?? 0,
                    )
                case .monitorChanged:
                    event = .monitorChanged(monitors: currentMonitorEntries())
                case .windowDetected, .bindingTriggered, .configReloaded: continue
            }
            if await connection.writeAtomic(event, jsonEncoder).error != nil {
                return
            }
        }
    }

    // Keep connection alive - wait for client to disconnect
    await connection.readTillError()
}

private let jsonEncoder: JSONEncoder = {
    let e = JSONEncoder()
    e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
    return e
}()

@MainActor private var lastKnownMonitors: [ServerEvent.MonitorEntry]? = nil

@MainActor private func currentMonitorEntries() -> [ServerEvent.MonitorEntry] {
    globalSortedMonitorInfos.enumerated().map { .init(monitorId: $0.offset + 1, monitorName: $0.element.name) }
}

/// Must be called after Workspace.forceAssignWorkspaces so that subscribers observe the monitors only after
/// the workspace-to-monitor assignment was applied
@MainActor func checkOnMonitorsChanged() {
    let monitors = currentMonitorEntries()
    let prev = lastKnownMonitors
    lastKnownMonitors = monitors
    if let prev, prev != monitors { // The initial state is sent to subscribers on connect
        broadcastEvent(.monitorChanged(monitors: monitors))
    }
}

func broadcastEvent(_ event: ServerEvent) {
    Task.startUnstructured { @MainActor in
        for (id, subscriber) in subscribers {
            guard subscriber.events.contains(event.eventType) else { continue }
            if await subscriber.connection.writeAtomic(event, jsonEncoder).error != nil {
                _ = subscribers.removeValue(forKey: id)
            }
        }
    }
}
