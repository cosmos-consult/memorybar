import Darwin
import Foundation

struct AppUsage: Identifiable {
    let id: String
    let name: String
    let detail: String?
    let iconPath: String?
    let projectPath: String?
    var bytes: UInt64
    var processes: Int
    var roles: [ProjectRole: UInt64] = [:]
    var containerBytes: UInt64 = 0
}

struct PhysicalMemory {
    let capacity: UInt64
    let applications: UInt64
    let wired: UInt64
    let compressed: UInt64
    let files: UInt64
    let free: UInt64
    let reserved: UInt64

    var occupied: UInt64 { applications + wired + compressed + files }
}

struct MemorySnapshot {
    let physical: PhysicalMemory
    let apps: [AppUsage]
    let pressure: Int32?
    let swapUsed: UInt64?
    let swapIns: UInt64
    let swapOuts: UInt64
    let capturedAt = Date()

    var appBytes: UInt64 { apps.reduce(0) { $0 + ($1.bytes - $1.containerBytes) } }
    var projects: [AppUsage] { apps.filter { $0.projectPath != nil } }
    var applications: [AppUsage] { apps.filter { $0.projectPath == nil } }
}

enum MemorySampler {
    private static let docker = DockerProjects()

    private struct AppIdentity {
        let id: String
        let name: String
        let detail: String?
        let iconPath: String?
        var projectPath: String? = nil
    }

    private static let runtimes: [String: String] = [
        "node": "Node.js", "bun": "Bun", "deno": "Deno",
        "python": "Python", "python3": "Python", "ruby": "Ruby", "php": "PHP"
    ]

    private static let projectCommands: Set<String> = [
        "npm", "npx", "pnpm", "yarn", "nuxt", "nuxi", "vite",
        "esbuild", "rollup", "swc", "tsc", "tsx", "make", "cmake",
        "cargo", "rustc", "go", "swift"
    ]

    static func sample() -> MemorySnapshot? {
        var statistics = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &statistics) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let physical = physicalMemory(statistics)
        let swap: xsw_usage? = sysctl("vm.swapusage", value: xsw_usage())
        let apps = userApplications()
        return MemorySnapshot(
            physical: physical,
            apps: foldContainers(docker.sample(), into: apps),
            pressure: sysctl("kern.memorystatus_vm_pressure_level", value: Int32(0)),
            swapUsed: swap?.xsu_used,
            swapIns: statistics.swapins,
            swapOuts: statistics.swapouts
        )
    }

    private static func sysctl<T>(_ name: String, value: T) -> T? {
        var value = value
        var size = MemoryLayout<T>.size
        let result = withUnsafeMutableBytes(of: &value) {
            sysctlbyname(name, $0.baseAddress, &size, nil, 0)
        }
        guard result == 0 else { return nil }
        return value
    }

    private static func physicalMemory(_ stats: vm_statistics64_data_t) -> PhysicalMemory {
        let page = UInt64(vm_kernel_page_size)
        let capacity = ProcessInfo.processInfo.physicalMemory
        let wired = UInt64(stats.wire_count) * page
        let compressed = UInt64(stats.compressor_page_count) * page
        let pageable = (UInt64(stats.active_count) + UInt64(stats.inactive_count) +
            UInt64(stats.throttled_count)) * page
        // The external count can also include speculative pages, which are already
        // represented by the free count. Constrain external pages to the pageable pool.
        let external = UInt64(stats.external_page_count) * page
        let speculative = UInt64(stats.speculative_count) * page
        let files = min(pageable, external > speculative ? external - speculative : 0)
        let accounted = wired + compressed + pageable
        let capacityLeft = capacity > accounted ? capacity - accounted : 0
        let free = min(capacityLeft, UInt64(stats.free_count) * page)
        return PhysicalMemory(
            capacity: capacity, applications: pageable - files, wired: wired,
            compressed: compressed, files: files, free: free, reserved: capacityLeft - free
        )
    }

    private static func userApplications() -> [AppUsage] {
        let uid = getuid()
        let needed = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(needed) / stride + 64)
        let used = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), uid, $0.baseAddress, Int32($0.count))
        }
        guard used > 0 else { return [] }

        var currentPIDs: [pid_t] = []
        var knownApps: [pid_t: AppIdentity] = [:]
        var knownProjects: [pid_t: AppIdentity] = [:]
        var parents: [pid_t: pid_t] = [:]
        var executablePaths: [pid_t: String] = [:]
        var workingDirectories: [pid_t: String] = [:]
        var arguments: [pid_t: [String]] = [:]
        var withoutPath = Set<pid_t>()
        var projectFolders: [String: AppIdentity?] = [:]
        for pid in pids.prefix(Int(used) / stride) where pid > 0 && pid != getpid() {
            guard let process = activeProcessInfo(pid, uid: uid) else { continue }
            currentPIDs.append(pid)
            if let parent = pid_t(exactly: process.pbi_ppid), parent > 1, parent != pid {
                parents[pid] = parent
            }
            guard let path = executablePath(pid) else {
                withoutPath.insert(pid)
                continue
            }
            executablePaths[pid] = path
            let command = URL(fileURLWithPath: path).lastPathComponent
            let database = ProjectRole.isDatabase(command)
            let directory = isProjectCommand(path) || database ? workingDirectory(pid) : nil
            workingDirectories[pid] = directory
            if let directory {
                let project: AppIdentity?
                if let cached = projectFolders[directory] {
                    project = cached
                } else {
                    project = projectIdentity(at: directory)
                    projectFolders.updateValue(project, forKey: directory)
                }
                knownProjects[pid] = project
            }
            if database && knownProjects[pid] == nil {
                let args = processArguments(pid)
                arguments[pid] = args
                if let data = ProjectRole.databaseDirectory(args) {
                    knownProjects[pid] = projectIdentity(at: data)
                }
            }
            knownApps[pid] = identity(for: path, directory: directory)
        }

        var assignedProjects: [pid_t: AppIdentity] = [:]
        var seededRoles: [pid_t: ProjectRole] = [:]
        for pid in currentPIDs {
            guard let project = knownProjects[pid] ??
                    inheritedIdentity(of: pid, parents: parents, known: knownProjects) else { continue }
            assignedProjects[pid] = project
            if let path = executablePaths[pid] {
                let directory = workingDirectories[pid] ?? workingDirectory(pid)
                let root = project.projectPath ?? ""
                let relative = directory.flatMap {
                    $0.hasPrefix(root + "/") ? String($0.dropFirst(root.count + 1)) : nil
                }
                seededRoles[pid] = ProjectRole.detect(
                    executable: path, arguments: arguments[pid] ?? processArguments(pid), relativeDirectory: relative
                )
            }
        }

        var groups: [String: AppUsage] = [:]
        for pid in currentPIDs {
            let project = assignedProjects[pid]
            let application = knownApps[pid] ??
                (withoutPath.contains(pid) ? inheritedIdentity(of: pid, parents: parents, known: knownApps) : nil)
            guard let identity = project ?? application,
                  let bytes = residentContribution(pid), bytes > 0 else { continue }
            let role = project.map {
                projectRole(pid, projectID: $0.id, projects: assignedProjects, roles: seededRoles, parents: parents)
            }
            var group = groups[identity.id] ?? AppUsage(
                    id: identity.id, name: identity.name, detail: identity.detail,
                    iconPath: identity.iconPath, projectPath: identity.projectPath,
                    bytes: 0, processes: 0
            )
            group.bytes += bytes
            group.processes += 1
            if let role { group.roles[role, default: 0] += bytes }
            groups[identity.id] = group
        }
        return groups.values.sorted {
            if $0.bytes == $1.bytes { return $0.id < $1.id }
            return $0.bytes > $1.bytes
        }
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(PATH_MAX))
        let size = buffer.withUnsafeMutableBytes {
            proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
        }
        return size > 0 ? String(cString: buffer) : nil
    }

    private static func residentContribution(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutableBytes(of: &info) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, $0.baseAddress?.assumingMemoryBound(to: rusage_info_t?.self))
        }
        guard result == 0 else { return nil }
        var task: mach_port_name_t = 0
        guard task_name_for_pid(mach_task_self_, pid, &task) == KERN_SUCCESS else {
            return min(info.ri_resident_size, info.ri_phys_footprint)
        }
        defer { mach_port_deallocate(mach_task_self_, task) }
        var memory = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let status = withUnsafeMutablePointer(to: &memory) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return min(info.ri_resident_size, info.ri_phys_footprint) }
        let attributed = info.ri_phys_footprint > memory.compressed
            ? info.ri_phys_footprint - memory.compressed : 0
        return min(attributed, memory.resident_size)
    }

    private static func processArguments(_ pid: pid_t) -> [String] {
        var key: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard Darwin.sysctl(&key, 3, nil, &size, nil, 0) == 0, size > 4, size <= 1_048_576 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        let status = buffer.withUnsafeMutableBytes { Darwin.sysctl(&key, 3, $0.baseAddress, &size, nil, 0) }
        guard status == 0, size > 4 else { return [] }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return [] }
        var cursor = 4
        while cursor < size && buffer[cursor] != 0 { cursor += 1 }
        while cursor < size && buffer[cursor] == 0 { cursor += 1 }
        var args: [String] = []
        for _ in 0..<min(Int(argc), 80) {
            guard cursor < size else { break }
            let start = cursor
            while cursor < size && buffer[cursor] != 0 { cursor += 1 }
            args.append(String(decoding: buffer[start..<cursor], as: UTF8.self))
            cursor += 1
        }
        return args
    }

    private static func projectRole(
        _ pid: pid_t, projectID: String, projects: [pid_t: AppIdentity],
        roles: [pid_t: ProjectRole], parents: [pid_t: pid_t]
    ) -> ProjectRole {
        var current = pid
        for _ in 0..<32 {
            guard projects[current]?.id == projectID else { break }
            if let role = roles[current] { return role }
            guard let parent = parents[current] else { break }
            current = parent
        }
        return .other
    }

    private static func activeProcessInfo(_ pid: pid_t, uid: uid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let length = MemoryLayout<proc_bsdinfo>.size
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(length)) == Int32(length),
              info.pbi_uid == uid, info.pbi_flags & UInt32(PROC_FLAG_INEXIT) == 0,
              info.pbi_status != UInt32(SZOMB) else { return nil }
        return info
    }

    private static func inheritedIdentity(
        of pid: pid_t, parents: [pid_t: pid_t], known: [pid_t: AppIdentity]
    ) -> AppIdentity? {
        var current = pid
        for _ in 0..<32 {
            guard let parent = parents[current] else { return nil }
            if let identity = known[parent] { return identity }
            current = parent
        }
        return nil
    }

    private static func isProjectCommand(_ path: String) -> Bool {
        // The app's bundled runtimes belong to the app. A terminal-launched
        // command has its own executable outside the .app bundle.
        guard !path.contains(".app/"),
              !path.contains("/Library/Application Support/Codex/artifact-sessions/"),
              !path.contains("/.codex/computer-use/") else { return false }
        if path.contains("/node_modules/") { return true }
        let name = URL(fileURLWithPath: path).lastPathComponent
        return runtimes[name] != nil || name.hasPrefix("python3.") || projectCommands.contains(name)
    }

    private static func projectIdentity(at directory: String) -> AppIdentity? {
        guard directory.hasPrefix("/") else { return nil }
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser.standardizedFileURL.path
        var folder = URL(fileURLWithPath: directory, isDirectory: true).resolvingSymlinksInPath()
        var package: URL?
        for _ in 0..<24 {
            let path = folder.path
            guard path != "/", path != "/Users", path != home else { break }
            let exists: (String) -> Bool = { files.fileExists(atPath: folder.appendingPathComponent($0).path) }
            if exists(".git") || exists("pnpm-workspace.yaml") {
                package = folder
                break
            }
            if package == nil && (exists("package.json") || exists("pyproject.toml") ||
                exists("Cargo.toml") || exists("go.mod") || exists("nuxt.config.ts") || exists("nuxt.config.js")) {
                package = folder
            }
            folder.deleteLastPathComponent()
        }
        guard let package else { return nil }
        return AppIdentity(
            id: "project|" + package.path, name: package.lastPathComponent,
            detail: nil, iconPath: nil, projectPath: package.path
        )
    }

    private static func foldContainers(_ containers: [DockerProjectUsage], into apps: [AppUsage]) -> [AppUsage] {
        var groups = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        for item in containers {
            let target = projectIdentity(at: item.directory)
            let path = target?.projectPath ?? URL(fileURLWithPath: item.directory).resolvingSymlinksInPath().path
            let id = "project|" + path
            var group = groups[id] ?? AppUsage(
                id: id, name: URL(fileURLWithPath: path).lastPathComponent,
                detail: nil, iconPath: nil, projectPath: path, bytes: 0, processes: 0
            )
            group.bytes += item.bytes
            group.containerBytes += item.bytes
            group.roles[item.role, default: 0] += item.bytes
            groups[id] = group
        }
        return groups.values.sorted {
            $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes
        }
    }

    private static func identity(for path: String, directory: String?) -> AppIdentity? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let chatGPT = "/Applications/ChatGPT.app"
        if path.hasPrefix(chatGPT + "/") ||
            (path.contains("/Library/Caches/com.openai.codex/org.sparkle-project.Sparkle/Installation/") &&
                path.contains("/ChatGPT.app/")) ||
            path.hasPrefix(home + "/Library/Application Support/Codex/") ||
            path.hasPrefix(home + "/.cache/codex-runtimes/") ||
            path.hasPrefix(home + "/.codex/computer-use/") {
            return AppIdentity(id: chatGPT, name: L10n.text("app.chatgpt_codex"), detail: nil, iconPath: chatGPT)
        }
        if let end = path.range(of: ".app/") {
            let bundle = String(path[..<end.upperBound].dropLast())
            guard !bundle.hasPrefix("/System/Library/"),
                  !bundle.hasPrefix("/Library/Apple/System/") else { return nil }
            let name = URL(fileURLWithPath: bundle).deletingPathExtension().lastPathComponent
            return AppIdentity(id: bundle, name: name, detail: nil, iconPath: bundle)
        }

        let command = URL(fileURLWithPath: path).lastPathComponent
        let runtime = runtimes[command] ?? (command.hasPrefix("python3.") ? "Python" : nil)
        if let runtime {
            let project = directory.map { URL(fileURLWithPath: $0).lastPathComponent }
            let isProject = directory.map { $0 != home && $0 != "/" } ?? false
            return AppIdentity(
                id: runtime + "|" + (isProject ? (directory ?? "") : ""),
                name: runtime, detail: isProject ? project : nil, iconPath: nil
            )
        }
        guard path.hasPrefix("/opt/homebrew/") || path.hasPrefix("/usr/local/") ||
            path.hasPrefix(home + "/") else { return nil }
        return AppIdentity(id: path, name: command, detail: nil, iconPath: nil)
    }

    private static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let length = MemoryLayout<proc_vnodepathinfo>.size
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(length)) == Int32(length) else {
            return nil
        }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            guard let start = bytes.baseAddress else { return nil }
            return String(validatingUTF8: start.assumingMemoryBound(to: CChar.self))
        }
    }
}
