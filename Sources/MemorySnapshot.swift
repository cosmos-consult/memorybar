import Foundation

struct UsageIdentity {
    let id: String
    let name: String
    var detail: String? = nil
    var iconPath: String? = nil
    var projectRoot: URL? = nil

    static func project(_ root: URL) -> Self {
        Self(id: "project|" + root.path, name: root.lastPathComponent, projectRoot: root)
    }
}

struct AppUsage: Identifiable {
    let identity: UsageIdentity
    private(set) var residentBytes: UInt64 = 0
    private(set) var containerBytes: UInt64 = 0
    private(set) var processCount = 0
    private(set) var roleBytes: [ProjectRole: UInt64] = [:]

    var id: String { identity.id }
    var bytes: UInt64 { residentBytes + containerBytes }

    mutating func addProcess(bytes: UInt64, role: ProjectRole?) {
        guard bytes > 0, bytes <= UInt64.max - self.bytes else { return }
        residentBytes += bytes
        processCount += 1
        if let role { roleBytes[role, default: 0] += bytes }
    }

    mutating func addContainer(bytes: UInt64, role: ProjectRole) {
        guard bytes > 0, bytes <= UInt64.max - self.bytes else { return }
        containerBytes += bytes
        roleBytes[role, default: 0] += bytes
    }
}

struct UsageGroups {
    private var groups: [String: AppUsage] = [:]

    mutating func addProcess(to identity: UsageIdentity, bytes: UInt64, role: ProjectRole?) {
        groups[identity.id, default: AppUsage(identity: identity)].addProcess(bytes: bytes, role: role)
    }

    mutating func addContainer(at root: URL, bytes: UInt64, role: ProjectRole) {
        let identity = UsageIdentity.project(root)
        groups[identity.id, default: AppUsage(identity: identity)].addContainer(bytes: bytes, role: role)
    }

    var sorted: [AppUsage] {
        groups.values.sorted {
            $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
        }
    }
}

struct PhysicalMemory {
    let capacity: UInt64
    let occupied: UInt64
    let wired: UInt64
    let compressed: UInt64
    let files: UInt64
    let free: UInt64

    struct Breakdown: Equatable {
        let user: UInt64
        let files: UInt64
        let system: UInt64
        let free: UInt64
    }

    func breakdown(userBytes: UInt64) -> Breakdown {
        let free = min(free, capacity)
        let nonFree = capacity - free
        let used = min(occupied, nonFree)
        let user = min(userBytes, used)
        let files = min(files, used - user)
        return Breakdown(user: user, files: files, system: nonFree - user - files, free: free)
    }
}

enum MemoryPressure: Int32 {
    case normal = 1
    case elevated = 2
    case critical = 4

    var requiresWarning: Bool { self != .normal }
}

struct SwapSample {
    let usedBytes: UInt64?
    let pageIns: UInt64
    let pageOuts: UInt64
}

struct MemorySnapshot {
    let physical: PhysicalMemory
    let groups: [AppUsage]
    let pressure: MemoryPressure?
    let swap: SwapSample
    let capturedAt = Date()

    // Container memory is covered by the Docker process in the Mac totals.
    var userBytes: UInt64 { groups.reduce(0) { $0 + $1.residentBytes } }
    var projects: [AppUsage] { groups.filter { $0.identity.projectRoot != nil } }
    var applications: [AppUsage] { groups.filter { $0.identity.projectRoot == nil } }
}
