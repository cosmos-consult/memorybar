import XCTest
@testable import MemoryBar

final class ProcessAttributionTests: XCTestCase {
    func testRepositoryMarkerWinsOverNestedPackageAndCanonicalizesSymlinks() throws {
        try withTemporaryDirectory { temporaryDirectory in
            let project = temporaryDirectory.appendingPathComponent("workspace", isDirectory: true)
            let package = project.appendingPathComponent("packages/site", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data().write(to: project.appendingPathComponent(".git"))
            try Data().write(to: package.appendingPathComponent("package.json"))
            let alias = temporaryDirectory.appendingPathComponent("alias", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: project)
            let nestedAlias = alias.appendingPathComponent("packages/site", isDirectory: true)

            var finder = ProjectRootFinder(homeDirectory: temporaryDirectory)
            let root = try XCTUnwrap(finder.root(for: nestedAlias.path))
            XCTAssertEqual(root, project.resolvingSymlinksInPath())
            XCTAssertEqual(ProjectRootFinder.relativeDirectory(nestedAlias.path, under: root), "packages/site")
            XCTAssertNil(ProjectRootFinder.relativeDirectory(project.path + "-other/site", under: root))
        }
    }

    func testNearestPackageIsFallbackAndHomeIsNeverAProject() throws {
        try withTemporaryDirectory { home in
            let project = home.appendingPathComponent("tools", isDirectory: true)
            let child = project.appendingPathComponent("worker", isDirectory: true)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
            try Data().write(to: home.appendingPathComponent(".git"))
            try Data().write(to: project.appendingPathComponent("pyproject.toml"))
            var finder = ProjectRootFinder(homeDirectory: home)
            XCTAssertEqual(finder.root(for: child.path), project.resolvingSymlinksInPath())
            XCTAssertNil(finder.root(for: home.path))
            XCTAssertNil(finder.root(for: "relative/worker"))
        }
    }

    func testProjectRoleInheritanceStopsAtProjectBoundary() {
        let site = URL(fileURLWithPath: "/sample/site", isDirectory: true)
        let tools = URL(fileURLWithPath: "/sample/tools", isDirectory: true)
        let hierarchy = ProcessHierarchy(parents: [10: 11, 11: 12, 12: 13])
        let projects: [Int32: URL] = [10: site, 11: site, 12: tools, 13: site]
        XCTAssertEqual(hierarchy.projectRole(of: 10, in: site, projects: projects, knownRoles: [11: .backend]), .backend)
        XCTAssertEqual(hierarchy.projectRole(of: 10, in: site, projects: projects, knownRoles: [13: .frontend]), .other)
    }

    func testAncestryLookupIsBoundedEvenIfSnapshotContainsACycle() {
        let hierarchy = ProcessHierarchy(parents: [10: 11, 11: 10])
        XCTAssertEqual(Array(hierarchy.ancestors(of: 10)).count, 32)
    }

    func testBundledRuntimeIsNotAProjectCandidate() {
        let attribution = ApplicationAttribution(homeDirectory: "/sample/user")
        let bundledNode = "/Applications/Editor.app/Contents/Resources/node"
        XCTAssertFalse(attribution.canIdentifyProject(executable: bundledNode, command: "node"))
        XCTAssertEqual(attribution.identity(for: bundledNode, command: "node", directory: nil)?.name, "Editor")
        XCTAssertTrue(attribution.canIdentifyProject(executable: "/opt/homebrew/bin/node", command: "node"))
    }

    func testRoleRecognitionKeepsNuxtSSRAndDatabasesTogether() {
        XCTAssertEqual(ProjectRole.detect(executable: "/usr/local/bin/node", arguments: [".output/server/index.mjs"], relativeDirectory: nil), .nuxt)
        XCTAssertEqual(ProjectRole.detect(executable: "/usr/local/bin/postgres", arguments: ["nuxt"], relativeDirectory: "frontend"), .database)
        XCTAssertEqual(ProjectRole.detect(executable: "/usr/local/bin/node", arguments: [], relativeDirectory: "frontend"), .frontend)
        XCTAssertEqual(ProjectRole.detect(executable: "/usr/local/bin/node", arguments: [], relativeDirectory: "backend"), .backend)
        XCTAssertNil(ProjectRole.detect(executable: "/usr/local/bin/node", arguments: [], relativeDirectory: nil))
    }

    func testDatabaseDirectoryOptionsRequireAnAbsolutePath() {
        XCTAssertEqual(ProjectRole.databaseDirectory(["postgres", "-D", "/sample/db"]), "/sample/db")
        XCTAssertEqual(ProjectRole.databaseDirectory(["mongod", "--dbpath=/sample/data"]), "/sample/data")
        XCTAssertNil(ProjectRole.databaseDirectory(["mysqld", "--datadir", "data", "--dbpath="]))
    }

    func testProcArgsDecoderStopsBeforeEnvironmentAndHandlesTruncatedInput() {
        let header = withUnsafeBytes(of: Int32(3)) { Array($0) }
        let data = header + Array("/usr/local/bin/node\0\0node\0\0server.js\0SECRET=value\0".utf8)
        XCTAssertEqual(SystemProcesses.decodeArguments(data[...]), ["node", "", "server.js"])

        let truncated = header + Array("/usr/local/bin/node\0\0node\0server".utf8)
        XCTAssertEqual(SystemProcesses.decodeArguments(truncated[...]), ["node"])
        XCTAssertEqual(SystemProcesses.decodeArguments([UInt8(0)][...]), [])
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
