import Foundation

enum ProjectRole: String, CaseIterable {
    case frontend, backend, database, nuxt, other

    var title: String { L10n.text("role.\(rawValue)") }

    private static let nuxtNames: Set<String> = ["nuxt", "nuxi"]
    private static let backendNames: Set<String> = ["backend", "api", "server", "nitro"]
    private static let frontendNames: Set<String> = ["frontend", "front", "client", "vite"]
    private static let processBackendNames = backendNames.union([
        "nitropack", "uvicorn", "gunicorn", "fastapi", "nestjs", "express", "fastify", "django"
    ])
    private static let processFrontendNames = frontendNames.union([
        "webpack", "next", "svelte", "storybook", "react", "vue"
    ])
    private static let containerBackendNames = backendNames.union(["back"])
    private static let containerFrontendNames = frontendNames.union(["web"])
    private static let databaseDirectoryOptions: Set<String> = ["--datadir", "--dbpath"]

    private static let databases: Set<String> = [
        "db", "database", "postgres", "postgresql", "postmaster", "pg", "pgvector",
        "mysql", "mysqld", "mariadb", "mariadbd", "mongo", "mongod", "mongodb",
        "redis", "valkey", "sqlite3", "clickhouse", "cockroach", "couchdb"
    ]

    static func isDatabase(_ name: String) -> Bool {
        !databases.isDisjoint(with: tokens(name))
    }

    static func databaseDirectory(_ arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument == "-D" || databaseDirectoryOptions.contains(argument), arguments.indices.contains(index + 1),
               arguments[index + 1].hasPrefix("/") {
                return arguments[index + 1]
            }
            let option = argument.split(separator: "=", maxSplits: 1)
            if option.count == 2, databaseDirectoryOptions.contains(String(option[0])), option[1].hasPrefix("/") {
                return String(option[1])
            }
        }
        return nil
    }

    static func detect(executable: String, arguments: [String], relativeDirectory: String?) -> ProjectRole? {
        let binary = URL(fileURLWithPath: executable).lastPathComponent
        if isDatabase(binary) { return .database }
        if arguments.contains(where: { $0.contains(".output/server/index.") }) { return .nuxt }
        let commandFiles = arguments.prefix(20).map { URL(fileURLWithPath: $0).lastPathComponent }
        let names = tokens(([binary] + commandFiles + [relativeDirectory ?? ""]).joined(separator: " "))
        return webRole(for: names, backend: processBackendNames, frontend: processFrontendNames)
    }

    static func container(service: String, image: String) -> ProjectRole {
        let names = tokens(service + " " + image)
        if !databases.isDisjoint(with: names) { return .database }
        return webRole(for: names, backend: containerBackendNames, frontend: containerFrontendNames) ?? .other
    }

    private static func webRole(for names: Set<String>, backend: Set<String>, frontend: Set<String>) -> ProjectRole? {
        if !nuxtNames.isDisjoint(with: names) { return .nuxt }
        if !backend.isDisjoint(with: names) { return .backend }
        if !frontend.isDisjoint(with: names) { return .frontend }
        return nil
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
}
