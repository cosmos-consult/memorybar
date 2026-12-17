import Darwin
import Foundation
import os

struct MemorySampler: Sendable {
    private let docker = OSAllocatedUnfairLock(initialState: DockerProjects())

    enum Failure: LocalizedError {
        case virtualMemoryStatisticsUnavailable
        case processListUnavailable

        var errorDescription: String? {
            switch self {
            case .virtualMemoryStatisticsUnavailable: return "Unable to read macOS virtual memory statistics."
            case .processListUnavailable: return "Unable to read the current user's process list."
            }
        }
    }

    private struct ProcessFacts {
        let application: UsageIdentity?
        let projectRoot: URL?
        let workingDirectory: String?
        let arguments: [String]?
    }

    func sample() throws -> MemorySnapshot {
        guard let statistics = Self.virtualMemoryStatistics() else { throw Failure.virtualMemoryStatisticsUnavailable }
        guard let processes = SystemProcesses.currentUser() else { throw Failure.processListUnavailable }
        let home = FileManager.default.homeDirectoryForCurrentUser
        var projectRoots = ProjectRootFinder(homeDirectory: home)
        var groups = Self.collectUsage(processes, homeDirectory: home.path, projectRoots: &projectRoots)
        let containers = docker.withLock { $0.sample() }
        for container in containers {
            let root = projectRoots.root(for: container.directory) ??
                URL(fileURLWithPath: container.directory, isDirectory: true).resolvingSymlinksInPath()
            groups.addContainer(at: root, bytes: container.bytes, role: container.role)
        }
        let swap = Self.sysctl("vm.swapusage", initialValue: xsw_usage())
        let pressure = Self.sysctl("kern.memorystatus_vm_pressure_level", initialValue: Int32(0))
        return MemorySnapshot(
            physical: Self.physicalMemory(from: statistics),
            groups: groups.sorted,
            pressure: pressure.flatMap(MemoryPressure.init(rawValue:)),
            swap: SwapSample(usedBytes: swap?.xsu_used, pageIns: statistics.swapins, pageOuts: statistics.swapouts)
        )
    }

    private static func collectUsage(
        _ processes: [UserProcess], homeDirectory: String, projectRoots: inout ProjectRootFinder
    ) -> UsageGroups {
        let attribution = ApplicationAttribution(homeDirectory: homeDirectory)
        let hierarchy = ProcessHierarchy(parents: processes.reduce(into: [:]) { $0[$1.id] = $1.parentID })
        var facts: [pid_t: ProcessFacts] = [:]
        for process in processes {
            guard let executable = process.executablePath else { continue }
            facts[process.id] = describeProcess(process.id, executable: executable, attribution: attribution,
                                               projectRoots: &projectRoots)
        }

        let projects = resolveProjects(for: processes, basedOn: facts, hierarchy: hierarchy)
        var roles: [pid_t: ProjectRole] = [:]
        for process in processes {
            guard let root = projects[process.id], let executable = process.executablePath else { continue }
            let directory = facts[process.id]?.workingDirectory ?? SystemProcesses.workingDirectory(for: process.id)
            roles[process.id] = ProjectRole.detect(
                executable: executable,
                arguments: facts[process.id]?.arguments ?? SystemProcesses.arguments(for: process.id),
                relativeDirectory: directory.flatMap { ProjectRootFinder.relativeDirectory($0, under: root) }
            )
        }

        var usage = UsageGroups()
        for process in processes {
            let project = projects[process.id]
            let identity: UsageIdentity?
            if let project {
                identity = .project(project)
            } else if process.executablePath != nil {
                identity = facts[process.id]?.application
            } else {
                identity = hierarchy.ancestors(of: process.id).lazy.compactMap { facts[$0]?.application }.first
            }
            guard let identity, let bytes = SystemProcesses.residentBytes(for: process.id), bytes > 0 else { continue }
            let role = project.map { hierarchy.projectRole(of: process.id, in: $0, projects: projects, knownRoles: roles) }
            usage.addProcess(to: identity, bytes: bytes, role: role)
        }
        return usage
    }

    private static func describeProcess(
        _ processID: pid_t, executable: String, attribution: ApplicationAttribution, projectRoots: inout ProjectRootFinder
    ) -> ProcessFacts {
        let command = URL(fileURLWithPath: executable).lastPathComponent
        let isDatabase = ProjectRole.isDatabase(command)
        let canIdentifyProject = isDatabase || attribution.canIdentifyProject(executable: executable, command: command)
        let directory = canIdentifyProject ? SystemProcesses.workingDirectory(for: processID) : nil
        var root = directory.flatMap { projectRoots.root(for: $0) }
        var arguments: [String]?
        if isDatabase, root == nil {
            let databaseArguments = SystemProcesses.arguments(for: processID)
            arguments = databaseArguments
            if let dataDirectory = ProjectRole.databaseDirectory(databaseArguments) {
                root = projectRoots.root(for: dataDirectory)
            }
        }
        return ProcessFacts(
            application: attribution.identity(for: executable, command: command, directory: directory),
            projectRoot: root, workingDirectory: directory, arguments: arguments
        )
    }

    private static func resolveProjects(
        for processes: [UserProcess], basedOn facts: [pid_t: ProcessFacts], hierarchy: ProcessHierarchy
    ) -> [pid_t: URL] {
        processes.reduce(into: [:]) { projects, process in
            projects[process.id] = facts[process.id]?.projectRoot ??
                hierarchy.ancestors(of: process.id).lazy.compactMap { facts[$0]?.projectRoot }.first
        }
    }

    private static func virtualMemoryStatistics() -> vm_statistics64_data_t? {
        var statistics = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        return status == KERN_SUCCESS ? statistics : nil
    }

    private static func sysctl<Value>(_ name: String, initialValue: Value) -> Value? {
        var value = initialValue
        let expectedSize = MemoryLayout<Value>.size
        var size = expectedSize
        let status = withUnsafeMutableBytes(of: &value) {
            sysctlbyname(name, $0.baseAddress, &size, nil, 0)
        }
        return status == 0 && size == expectedSize ? value : nil
    }

    private static func physicalMemory(from statistics: vm_statistics64_data_t) -> PhysicalMemory {
        let pageSize = UInt64(vm_kernel_page_size)
        let capacity = ProcessInfo.processInfo.physicalMemory
        let wired = UInt64(statistics.wire_count) * pageSize
        let compressed = UInt64(statistics.compressor_page_count) * pageSize
        let pageable = (UInt64(statistics.active_count) + UInt64(statistics.inactive_count) +
            UInt64(statistics.throttled_count)) * pageSize
        // The external count can include speculative pages already represented in the free count.
        let external = UInt64(statistics.external_page_count) * pageSize
        let speculative = UInt64(statistics.speculative_count) * pageSize
        let files = min(pageable, external - min(external, speculative))
        let occupied = wired + compressed + pageable
        let remainingCapacity = capacity - min(occupied, capacity)
        let free = min(remainingCapacity, UInt64(statistics.free_count) * pageSize)
        return PhysicalMemory(capacity: capacity, occupied: occupied, wired: wired, compressed: compressed, files: files, free: free)
    }
}
