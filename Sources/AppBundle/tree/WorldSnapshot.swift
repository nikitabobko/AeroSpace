/// Data flow:
/// 1. Normal windows become unconventional (minimized, native fullscreen, background native tab)
/// 2. Native background tab detection
/// 3. All remaining unconventional windows are poured into this archive
struct UnconventionalWindowsArchieve {
    private var snapshots: [WorldSnapshot] = []

    mutating func append(_ snapshot: WorldSnapshot) {
        snapshots = snapshots.filter { it in !it.windowsOfInterest.isSubset(of: snapshot.windowsOfInterest) }
        snapshots.append(snapshot)
    }

    // func poll(windowId: UInt32) ->  {
    // }
}

struct WorldSnapshot {
    let allWindowIds: Set<UInt32>
    let world: WorldNode
    let windowsOfInterest: Set<UInt32>

    init(
        _ world: WorldNode,
        windowsOfInterest: Set<UInt32>,
    ) {
        self.world = world
        self.allWindowIds = world.allWindowsIdsRecursive
        self.windowsOfInterest = windowsOfInterest
    }

    init(
        totallyDominatingSnapshot world: WorldNode,
    ) {
        self.world = world
        self.allWindowIds = world.allWindowsIdsRecursive
        self.windowsOfInterest = allWindowIds
    }
}
