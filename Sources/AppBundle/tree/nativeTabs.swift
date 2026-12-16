import Common

struct TabGroup: Sendable {
    var host: UInt32
    var tabCount: Int
}

enum TabBarStatus: Sendable {
    case hosted(host: UInt32, tabCount: Int)
    case dissolved(isHostClosed: Bool)
}

struct NativeTabSnapshot: Sendable {
    var aliveWindowIds: Set<UInt32>
    var listedWindowIds: Set<UInt32>
    var tabBarStatuses: [Int: TabBarStatus] = [:]
    var discoveredTabBars: [UInt32: (tabBarId: Int, tabCount: Int)] = [:]
}

// AXWindows lists only the frontmost native tab. A group's AXTabGroup tab bar moves to whichever tab is frontmost
// and keeps reporting its host even when that host is unlisted (for example, on another Space).
struct NativeTabTracker: Sendable {
    private var trackedWindowIds: Set<UInt32> = []
    private var listedWindowIds: Set<UInt32> = []
    private(set) var tabGroups: [Int: TabGroup] = [:]

    mutating func forgetWindow(_ windowId: UInt32) {
        trackedWindowIds.remove(windowId)
        listedWindowIds.remove(windowId)
        tabGroups = tabGroups.filter { $0.value.host != windowId }
    }

    func windowsToSearchForTabBars(
        aliveWindowIds: Set<UInt32>,
        listedWindowIds rawListed: Set<UInt32>,
        tabBarStatuses: [Int: TabBarStatus],
    ) -> (windowIds: Set<UInt32>, activeTabBarIds: Set<Int>) {
        let listed = rawListed.intersection(aliveWindowIds)
        let tracked = aliveWindowIds.filter { trackedWindowIds.contains($0) || listed.contains($0) }
        let state = reconcileKnownTabBars(tabBarStatuses, tracked: tracked, listed: listed)
        let hasDeparted = self.listedWindowIds.contains { !listed.contains($0) }
        let windowIds = listed.filter { state.tabBarByHost[$0] == nil && (!self.listedWindowIds.contains($0) || hasDeparted) }
        return (windowIds, state.tabGroups.keys.toSet())
    }

    mutating func update(
        _ snapshot: NativeTabSnapshot,
        orderedInWindowIds: () -> Set<UInt32>?,
    ) -> (lifeStatuses: [UInt32: WindowLifeStatus], takeovers: [(from: UInt32, to: UInt32)]) {
        let listed = snapshot.listedWindowIds.intersection(snapshot.aliveWindowIds)
        // AXFocusedWindow can report a newly selected tab before AXWindows lists it
        var tracked = snapshot.aliveWindowIds.filter { trackedWindowIds.contains($0) || listed.contains($0) }
        var state = reconcileKnownTabBars(snapshot.tabBarStatuses, tracked: tracked, listed: listed)
        attachDiscoveredTabBars(snapshot.discoveredTabBars, tracked: tracked, into: &state)

        let candidates = backgroundTabCandidates(state, tracked: tracked, listed: listed)
        var otherTabs: [UInt32] = []
        if !candidates.isEmpty, let orderedIn = orderedInWindowIds() {
            otherTabs = candidates.filter { !orderedIn.contains($0) }
            state.backgroundTabs.formUnion(otherTabs)
        }

        let dissolved = dissolvedTwoTabTakeover(state, tracked: tracked, listed: listed)
        if let (host, isHostClosed, survivingTab) = dissolved {
            state.takeovers.append((from: host, to: survivingTab))
            if isHostClosed { tracked.remove(host) }
        }
        if let frontmost = state.hostsOfNewTabBars.singleOrNil(), !trackedWindowIds.contains(frontmost),
           let otherTab = otherTabs.singleOrNil(), otherTab != dissolved?.host
        {
            state.takeovers.append((from: otherTab, to: frontmost))
        }

        tracked.subtract(state.backgroundTabs)
        trackedWindowIds = tracked
        listedWindowIds = listed.intersection(tracked)
        tabGroups = state.tabGroups.filter { tracked.contains($0.value.host) }
        return (tracked.associate { listed.contains($0) ? .alive : .invisible }, state.takeovers)
    }

    private func reconcileKnownTabBars(
        _ tabBarStatuses: [Int: TabBarStatus],
        tracked: Set<UInt32>,
        listed: Set<UInt32>,
    ) -> ReconciledTabGroups {
        var state = ReconciledTabGroups()
        for (id, group) in tabGroups {
            guard case .hosted(let host, let tabCount) = tabBarStatuses[id] else { continue }
            if tabCount > group.tabCount { state.hasGainedTabs = true }
            if host != group.host {
                state.takeovers.append((from: group.host, to: host))
                if tracked.contains(group.host), !listed.contains(group.host) { state.backgroundTabs.insert(group.host) }
            }
            if tracked.contains(host) {
                state.tabGroups[id] = TabGroup(host: host, tabCount: tabCount)
                state.tabBarByHost[host] = id
            }
        }
        for (id, group) in tabGroups {
            switch tabBarStatuses[id] {
                case .hosted:
                    break
                case .dissolved(let isHostClosed):
                    state.dissolved.append((id, group.host, isHostClosed))
                    if tracked.contains(group.host), !listed.contains(group.host) || isHostClosed, state.tabBarByHost[group.host] == nil {
                        state.tabGroups[id] = group
                        state.tabBarByHost[group.host] = id
                    }
                case nil:
                    if tracked.contains(group.host), state.tabBarByHost[group.host] == nil {
                        state.tabGroups[id] = group
                        state.tabBarByHost[group.host] = id
                    }
            }
        }
        return state
    }

    private func attachDiscoveredTabBars(
        _ discoveredTabBars: [UInt32: (tabBarId: Int, tabCount: Int)],
        tracked: Set<UInt32>,
        into state: inout ReconciledTabGroups,
    ) {
        for (host, info) in discoveredTabBars
            where tracked.contains(host) && state.tabGroups[info.tabBarId] == nil && state.tabBarByHost[host] == nil
        {
            state.tabGroups[info.tabBarId] = TabGroup(host: host, tabCount: info.tabCount)
            state.tabBarByHost[host] = info.tabBarId
            if tabGroups[info.tabBarId] == nil {
                state.hostsOfNewTabBars.append(host)
                state.hasGainedTabs = true
            }
        }
    }

    private func backgroundTabCandidates(
        _ state: ReconciledTabGroups,
        tracked: Set<UInt32>,
        listed: Set<UInt32>,
    ) -> [UInt32] {
        let dissolvedAliveHosts = state.dissolved.filter { !$0.isHostClosed }.map(\.host).toSet()
        let isTabGroupListed = state.tabGroups.values.contains { listed.contains($0.host) }
        return tracked.filter { id in
            guard !listed.contains(id), !state.backgroundTabs.contains(id) else { return false }
            guard state.tabBarByHost[id] == nil || dissolvedAliveHosts.contains(id) else { return false }
            // Minimized restore and late merges depart while a group is listed; Xcode can unlist one refresh early
            return listedWindowIds.contains(id) ? (state.hasGainedTabs || isTabGroupListed) : state.hasGainedTabs
        }
    }

    private func dissolvedTwoTabTakeover(
        _ state: ReconciledTabGroups,
        tracked: Set<UInt32>,
        listed: Set<UInt32>,
    ) -> (host: UInt32, isHostClosed: Bool, survivingTab: UInt32)? {
        let formerHost = state.dissolved.filter { id, host, isHostClosed in
            !tracked.contains(host) || isHostClosed || state.backgroundTabs.contains(host) ||
                (state.tabBarByHost[host] != nil && state.tabBarByHost[host] != id)
        }.singleOrNil()
        let survivingTab = listed.filter { !trackedWindowIds.contains($0) && state.tabBarByHost[$0] == nil }.singleOrNil()
        guard let formerHost, let survivingTab else { return nil }
        return (formerHost.host, formerHost.isHostClosed, survivingTab)
    }
}

private struct ReconciledTabGroups {
    var tabGroups: [Int: TabGroup] = [:]
    var tabBarByHost: [UInt32: Int] = [:]
    var dissolved: [(tabBarId: Int, host: UInt32, isHostClosed: Bool)] = []
    var hostsOfNewTabBars: [UInt32] = []
    var backgroundTabs: Set<UInt32> = []
    var takeovers: [(from: UInt32, to: UInt32)] = []
    var hasGainedTabs = false
}

@MainActor
func applyTabTakeovers(
    _ takeovers: [(from: UInt32, to: UInt32)],
    to windowIdMapping: inout BiDictionary<OpaqueWindowId, UInt32>,
    focusedWindowId: OpaqueWindowId?,
) -> OpaqueWindowId? {
    let focusedNativeId = focusedWindowId.flatMap { windowIdMapping.forward[$0] }
    let resolved = takeovers.map { (node: windowIdMapping.backward[$0.from] ?? OpaqueWindowId.nextUniqId(), to: $0.to) }
    for (node, to) in resolved {
        windowIdMapping.put(node, to)
    }
    guard let focusedNativeId, let newNode = windowIdMapping.backward[focusedNativeId], newNode != focusedWindowId else { return nil }
    return newNode
}
