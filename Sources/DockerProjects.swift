import Darwin
import Foundation

struct DockerProjectUsage: Equatable {
    let directory: String
    let role: ProjectRole
    let bytes: UInt64
}

// Docker is optional. Only a supported local Unix socket is queried.
struct DockerProjects {
    private var lastSample: ContinuousClock.Instant?
    private var cached: [DockerProjectUsage] = []

    mutating func sample() -> [DockerProjectUsage] {
        let now = ContinuousClock.now
        if let lastSample, lastSample.duration(to: now) < .seconds(8) { return cached }
        lastSample = now
        cached = readLocalContainers()
        return cached
    }

    private func readLocalContainers() -> [DockerProjectUsage] {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser.path
        let sockets = [home + "/.docker/run/docker.sock", home + "/.colima/default/docker.sock", "/var/run/docker.sock"]
        let dockerExecutables = [
            "/Applications/Docker.app/Contents/Resources/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker"
        ]
        guard let socket = sockets.first(where: { path in
            let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            let attributes = try? files.attributesOfItem(atPath: target)
            return attributes?[.type] as? FileAttributeType == .typeSocket && files.isReadableFile(atPath: target)
        }), let executable = dockerExecutables.first(where: { files.isExecutableFile(atPath: $0) }) else { return [] }

        let command = URL(fileURLWithPath: executable)
        let hostArguments = ["--host", "unix://" + socket]
        let format = #"{{.ID}}\t{{.Label "com.docker.compose.project.working_dir"}}\t{{.Label "com.docker.compose.service"}}\t{{.Image}}"#
            .replacingOccurrences(of: #"\t"#, with: "\t")
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "DOCKER_CONTEXT")
        environment.removeValue(forKey: "DOCKER_HOST")
        guard let listing = CommandOutput.read(command, arguments: hostArguments + [
            "ps", "--no-trunc", "--filter", "label=com.docker.compose.project.working_dir", "--format", format
        ], environment: environment) else { return [] }
        let containers = Self.decodeContainerList(listing)
        guard !containers.isEmpty, let statistics = CommandOutput.read(command, arguments: hostArguments + [
            "stats", "--no-stream", "--no-trunc", "--format", "{{json .}}"
        ] + containers.keys.sorted(), environment: environment) else { return [] }
        return Self.decodeStatistics(statistics, containers: containers)
    }

    struct Container {
        let directory: String
        let role: ProjectRole
    }

    static func decodeContainerList(_ output: String) -> [String: Container] {
        var containers: [String: Container] = [:]
        for line in output.split(whereSeparator: \.isNewline).prefix(64) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 4, fields[0].utf8.count == 64, fields[0].allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  fields[1].hasPrefix("/") else { continue }
            let role = ProjectRole.container(service: String(fields[2]), image: String(fields[3]))
            containers[String(fields[0])] = Container(directory: String(fields[1]), role: role)
        }
        return containers
    }

    static func decodeStatistics(_ output: String, containers: [String: Container]) -> [DockerProjectUsage] {
        let decoder = JSONDecoder()
        var countedIDs: Set<String> = []
        return output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let row = try? decoder.decode(StatisticsRow.self, from: Data(line.utf8)),
                  let containerID = row.id ?? row.container, let container = containers[containerID],
                  let bytes = memoryBytes(row.memoryUsage), bytes > 0, countedIDs.insert(containerID).inserted else { return nil }
            return DockerProjectUsage(directory: container.directory, role: container.role, bytes: bytes)
        }
    }

    private struct StatisticsRow: Decodable {
        let id: String?
        let container: String?
        let memoryUsage: String

        enum CodingKeys: String, CodingKey {
            case id = "ID"
            case container = "Container"
            case memoryUsage = "MemUsage"
        }
    }

    private static let unitMultipliers: [String: Double] = [
        "B": 1, "KiB": 1_024, "MiB": 1_048_576, "GiB": 1_073_741_824,
        "TiB": 1_099_511_627_776, "kB": 1_000, "MB": 1_000_000, "GB": 1_000_000_000
    ]

    static func memoryBytes(_ usage: String) -> UInt64? {
        guard let used = usage.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first else { return nil }
        let field = used.trimmingCharacters(in: .whitespaces)
        let number = field.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        let unit = field.dropFirst(number.count).trimmingCharacters(in: .whitespaces)
        guard let value = Double(number), let multiplier = unitMultipliers[unit] else { return nil }
        return UInt64(exactly: (value * multiplier).rounded(.towardZero))
    }
}

enum CommandOutput {
    private static let maxOutputBytes = 1_048_576

    static func read(
        _ executable: URL, arguments: [String], environment: [String: String]? = nil,
        timeout: DispatchTimeInterval = .milliseconds(2_500)
    ) -> String? {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("memorybar-" + UUID().uuidString, isDirectory: true)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        defer { try? files.removeItem(at: directory) }
        let output = directory.appendingPathComponent("stdout")
        guard files.createFile(atPath: output.path, contents: nil), let handle = try? FileHandle(forUpdating: output) else { return nil }
        defer { try? handle.close() }

        // A regular file keeps the sampler from waiting for a pipe held open by a child process.
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completion.signal() }
        do { try process.run() } catch { return nil }
        guard completion.wait(timeout: .now() + timeout) == .success else {
            if process.isRunning { process.terminate() }
            if completion.wait(timeout: .now() + .milliseconds(200)) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            return nil
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        do {
            try handle.seek(toOffset: 0)
            let data = try handle.read(upToCount: maxOutputBytes + 1) ?? Data()
            guard data.count <= maxOutputBytes else { return nil }
            return String(data: data, encoding: .utf8)
        } catch { return nil }
    }
}
