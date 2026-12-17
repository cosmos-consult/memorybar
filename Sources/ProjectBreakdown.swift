import Foundation

enum ProjectRole: String, CaseIterable {
    case frontend, backend, database, nuxt, other

    var title: String { L10n.text("role.\(rawValue)") }

    private static let databases: Set<String> = [
        "db", "database", "postgres", "postgresql", "postmaster", "pg", "pgvector",
        "mysql", "mysqld", "mariadb", "mariadbd", "mongo", "mongod", "mongodb",
        "redis", "valkey", "sqlite3", "clickhouse", "cockroach", "couchdb"
    ]

    static func isDatabase(_ name: String) -> Bool {
        !databases.isDisjoint(with: tokens(name))
    }

    static func databaseDirectory(_ args: [String]) -> String? {
        for (index, arg) in args.enumerated() {
            if ["-D", "--datadir", "--dbpath"].contains(arg), args.indices.contains(index + 1),
               args[index + 1].hasPrefix("/") {
                return args[index + 1]
            }
            if let equal = arg.firstIndex(of: "="),
               ["--datadir", "--dbpath"].contains(String(arg[..<equal])) {
                let path = String(arg[arg.index(after: equal)...])
                if path.hasPrefix("/") { return path }
            }
        }
        return nil
    }

    static func detect(executable: String, arguments: [String], relativeDirectory: String?) -> ProjectRole? {
        let binary = URL(fileURLWithPath: executable).lastPathComponent
        if isDatabase(binary) { return .database }
        let commandFiles = arguments.prefix(20).map {
            URL(fileURLWithPath: $0).lastPathComponent
        }
        let command = tokens(([binary] + commandFiles + [relativeDirectory ?? ""]).joined(separator: " "))
        if !command.isDisjoint(with: ["nuxt", "nuxi"]) ||
            arguments.contains(where: { $0.contains(".output/server/index.") }) { return .nuxt }
        if !command.isDisjoint(with: ["nitro", "nitropack", "backend", "api", "server", "uvicorn",
                                     "gunicorn", "fastapi", "nestjs", "express", "fastify", "django"]) {
            return .backend
        }
        if !command.isDisjoint(with: ["frontend", "front", "client", "vite", "webpack",
                                     "next", "svelte", "storybook", "react", "vue"]) { return .frontend }
        return nil
    }

    static func container(service: String, image: String) -> ProjectRole {
        if isDatabase(service) || isDatabase(image) { return .database }
        let name = tokens(service + " " + image)
        if !name.isDisjoint(with: ["nuxt", "nuxi"]) { return .nuxt }
        if !name.isDisjoint(with: ["backend", "back", "api", "server", "nitro"]) { return .backend }
        if !name.isDisjoint(with: ["frontend", "front", "client", "web", "vite"]) { return .frontend }
        return .other
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
}

struct DockerProjectUsage {
    let directory: String
    let role: ProjectRole
    let bytes: UInt64
}

// Reads only the user's local Docker socket. Docker Desktop is never launched here.
final class DockerProjects {
    private var lastSample = Date.distantPast
    private var cached: [DockerProjectUsage] = []

    func sample() -> [DockerProjectUsage] {
        let now = Date()
        guard now.timeIntervalSince(lastSample) >= 8 else { return cached }
        lastSample = now
        cached = readLocalContainers()
        return cached
    }

    private func readLocalContainers() -> [DockerProjectUsage] {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser.path
        guard let socket = [
            home + "/.docker/run/docker.sock",
            home + "/.colima/default/docker.sock",
            "/var/run/docker.sock"
        ].first(where: { files.isReadableFile(atPath: $0) }),
        let tool = ["/Applications/Docker.app/Contents/Resources/bin/docker", "/usr/local/bin/docker",
                    "/opt/homebrew/bin/docker"].first(where: { files.isExecutableFile(atPath: $0) }) else {
            return []
        }

        let format = #"{{.ID}}\t{{.Label "com.docker.compose.project.working_dir"}}\t{{.Label "com.docker.compose.service"}}\t{{.Image}}"#
            .replacingOccurrences(of: #"\t"#, with: "\t")
        guard let list = run(tool, socket, [
            "ps", "--no-trunc", "--filter", "label=com.docker.compose.project.working_dir", "--format", format
        ]) else { return [] }

        var metadata: [String: (String, ProjectRole)] = [:]
        for line in list.split(separator: "\n").prefix(64) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit),
                  fields[1].hasPrefix("/") else { continue }
            metadata[fields[0]] = (fields[1], ProjectRole.container(service: fields[2], image: fields[3]))
        }
        guard !metadata.isEmpty,
              let output = run(tool, socket, ["stats", "--no-stream", "--no-trunc", "--format", "{{json .}}"] +
                metadata.keys.sorted()) else { return [] }
        return output.split(separator: "\n").compactMap { line in
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = (row["ID"] ?? row["Container"]) as? String,
                  let (directory, role) = metadata[id],
                  let usage = row["MemUsage"] as? String,
                  let bytes = Self.memoryBytes(usage), bytes > 0 else { return nil }
            return DockerProjectUsage(directory: directory, role: role, bytes: bytes)
        }
    }

    static func memoryBytes(_ usage: String) -> UInt64? {
        let first = usage.split(separator: "/", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let number = first.prefix { $0.isNumber || $0 == "." }
        let unit = first.dropFirst(number.count).trimmingCharacters(in: .whitespaces)
        let units: [String: Double] = [
            "B": 1, "KiB": 1024, "MiB": 1_048_576, "GiB": 1_073_741_824,
            "TiB": 1_099_511_627_776, "kB": 1_000, "MB": 1_000_000, "GB": 1_000_000_000
        ]
        guard let value = Double(number), let multiplier = units[unit],
              value.isFinite, value >= 0, value * multiplier < Double(UInt64.max) else { return nil }
        return UInt64(value * multiplier)
    }

    private func run(_ tool: String, _ socket: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["--host", "unix://" + socket] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let timeout = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.5, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
