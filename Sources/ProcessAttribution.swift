import Darwin
import Foundation

struct ProjectRootFinder {
    private static let workspaceMarkers = [".git", "pnpm-workspace.yaml"]
    private static let packageMarkers = [
        "package.json", "pyproject.toml", "Cargo.toml", "go.mod", "nuxt.config.ts", "nuxt.config.js"
    ]

    private let homeDirectory: URL
    private var cachedRoots: [String: URL?] = [:]

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory.resolvingSymlinksInPath()
    }

    mutating func root(for directory: String) -> URL? {
        guard directory.hasPrefix("/") else { return nil }
        if let cached = cachedRoots[directory] { return cached }
        let root = findRoot(startingAt: URL(fileURLWithPath: directory, isDirectory: true).resolvingSymlinksInPath())
        cachedRoots.updateValue(root, forKey: directory)
        return root
    }

    static func relativeDirectory(_ directory: String, under root: URL) -> String? {
        let directory = URL(fileURLWithPath: directory, isDirectory: true).resolvingSymlinksInPath().path
        let prefix = root.path + "/"
        return directory.hasPrefix(prefix) ? String(directory.dropFirst(prefix.count)) : nil
    }

    private func findRoot(startingAt directory: URL) -> URL? {
        let files = FileManager.default
        var folder = directory
        var nearestPackage: URL?
        for _ in 0..<24 {
            guard folder.path != "/", folder.path != "/Users", folder.path != homeDirectory.path else { break }
            let hasMarker: (String) -> Bool = { files.fileExists(atPath: folder.appendingPathComponent($0).path) }
            if Self.workspaceMarkers.contains(where: hasMarker) { return folder }
            if nearestPackage == nil && Self.packageMarkers.contains(where: hasMarker) { nearestPackage = folder }
            folder.deleteLastPathComponent()
        }
        return nearestPackage
    }
}

struct ProcessHierarchy {
    let parents: [pid_t: pid_t]

    func ancestors(of processID: pid_t) -> some Sequence<pid_t> {
        // Bound lookup because processes can exit or be reparented during a sample.
        sequence(first: processID) { parents[$0] }.dropFirst().prefix(32)
    }

    func projectRole(
        of processID: pid_t, in root: URL, projects: [pid_t: URL], knownRoles: [pid_t: ProjectRole]
    ) -> ProjectRole {
        if let role = knownRoles[processID] { return role }
        for ancestor in ancestors(of: processID) {
            guard projects[ancestor] == root else { break }
            if let role = knownRoles[ancestor] { return role }
        }
        return .other
    }
}

struct ApplicationAttribution {
    private static let runtimes: [String: String] = [
        "node": "Node.js", "bun": "Bun", "deno": "Deno",
        "python": "Python", "python3": "Python", "ruby": "Ruby", "php": "PHP"
    ]
    private static let projectCommands: Set<String> = [
        "npm", "npx", "pnpm", "yarn", "nuxt", "nuxi", "vite",
        "esbuild", "rollup", "swc", "tsc", "make", "cmake",
        "cargo", "rustc", "go", "swift"
    ]

    let homeDirectory: String

    func canIdentifyProject(executable: String, command: String) -> Bool {
        // Bundled and managed runtimes belong to their owning app.
        guard !executable.contains(".app/"),
              !executable.contains("/Library/Application Support/Codex/artifact-sessions/"),
              !executable.contains("/.codex/computer-use/") else { return false }
        return executable.contains("/node_modules/") || Self.runtimeName(command) != nil || Self.projectCommands.contains(command)
    }

    func identity(for executable: String, command: String, directory: String?) -> UsageIdentity? {
        let chatGPT = "/Applications/ChatGPT.app"
        if executable.hasPrefix(chatGPT + "/") ||
            (executable.contains("/Library/Caches/com.openai.codex/org.sparkle-project.Sparkle/Installation/") &&
                executable.contains("/ChatGPT.app/")) ||
            executable.hasPrefix(homeDirectory + "/Library/Application Support/Codex/") ||
            executable.hasPrefix(homeDirectory + "/.cache/codex-runtimes/") ||
            executable.hasPrefix(homeDirectory + "/.codex/computer-use/") {
            return UsageIdentity(id: chatGPT, name: L10n.text("app.chatgpt_codex"), iconPath: chatGPT)
        }
        if let end = executable.range(of: ".app/") {
            let bundle = String(executable[..<end.upperBound].dropLast())
            guard !bundle.hasPrefix("/System/Library/"), !bundle.hasPrefix("/Library/Apple/System/") else { return nil }
            let name = URL(fileURLWithPath: bundle).deletingPathExtension().lastPathComponent
            return UsageIdentity(id: bundle, name: name, iconPath: bundle)
        }
        if let runtime = Self.runtimeName(command) {
            let directory = directory.flatMap { $0 == homeDirectory || $0 == "/" ? nil : $0 }
            let detail = directory.map { URL(fileURLWithPath: $0).lastPathComponent }
            return UsageIdentity(id: runtime + "|" + (directory ?? ""), name: runtime, detail: detail)
        }
        guard executable.hasPrefix("/opt/homebrew/") || executable.hasPrefix("/usr/local/") ||
              executable.hasPrefix(homeDirectory + "/") else { return nil }
        return UsageIdentity(id: executable, name: command)
    }

    private static func runtimeName(_ command: String) -> String? {
        runtimes[command] ?? (command.hasPrefix("python3.") ? "Python" : nil)
    }
}
