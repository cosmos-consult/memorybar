import XCTest
@testable import MemoryBar

final class MemoryAccountingTests: XCTestCase {
    func testDockerMemoryIsIncludedInProjectAndExcludedFromMacTotal() throws {
        let root = URL(fileURLWithPath: "/sample/project", isDirectory: true)
        var usage = UsageGroups()
        usage.addProcess(to: .project(root), bytes: 60, role: .frontend)
        usage.addProcess(to: .project(root), bytes: 40, role: .backend)
        usage.addContainer(at: root, bytes: 80, role: .database)
        usage.addProcess(to: UsageIdentity(id: "docker", name: "Docker"), bytes: 300, role: nil)

        let snapshot = MemorySnapshot(
            physical: PhysicalMemory(capacity: 1_000, occupied: 800, wired: 100, compressed: 100, files: 100, free: 200),
            groups: usage.sorted,
            pressure: .normal,
            swap: SwapSample(usedBytes: 0, pageIns: 0, pageOuts: 0)
        )
        let project = try XCTUnwrap(snapshot.projects.first)
        XCTAssertEqual(project.bytes, 180)
        XCTAssertEqual(project.containerBytes, 80)
        XCTAssertEqual(project.processCount, 2)
        XCTAssertEqual(project.roleBytes, [.frontend: 60, .backend: 40, .database: 80])
        XCTAssertEqual(snapshot.userBytes, 400)
        XCTAssertEqual(snapshot.applications.map(\.id), ["docker"])
    }

    func testProjectsWithTheSameNameRemainDistinctAndSortByIDOnATie() {
        let first = URL(fileURLWithPath: "/sample/alpha/site", isDirectory: true)
        let second = URL(fileURLWithPath: "/sample/beta/site", isDirectory: true)
        var usage = UsageGroups()
        usage.addContainer(at: second, bytes: 20, role: .database)
        usage.addContainer(at: first, bytes: 20, role: .database)
        XCTAssertEqual(usage.sorted.map(\.identity.projectRoot), [first, second])
    }

    func testGroupRejectsAContributionThatWouldOverflowItsTotal() {
        var group = AppUsage(identity: .project(URL(fileURLWithPath: "/sample/project", isDirectory: true)))
        group.addProcess(bytes: 32, role: .frontend)
        group.addContainer(bytes: .max, role: .database)
        XCTAssertEqual(group.bytes, 32)
        XCTAssertEqual(group.roleBytes, [.frontend: 32])
    }

    func testPhysicalBreakdownIncludesUnattributedMemoryInSystemSegment() {
        let memory = PhysicalMemory(capacity: 100, occupied: 75, wired: 10, compressed: 10, files: 20, free: 15)
        XCTAssertEqual(memory.breakdown(userBytes: 40), .init(user: 40, files: 20, system: 25, free: 15))
    }

    func testPhysicalBreakdownClampsOverlappingEstimatesAndFreeSpace() {
        let memory = PhysicalMemory(capacity: 100, occupied: 120, wired: 10, compressed: 10, files: 20, free: 20)
        XCTAssertEqual(memory.breakdown(userBytes: 90), .init(user: 80, files: 0, system: 0, free: 20))

        let invalidFree = PhysicalMemory(capacity: 100, occupied: 50, wired: 10, compressed: 10, files: 20, free: 120)
        XCTAssertEqual(invalidFree.breakdown(userBytes: 10), .init(user: 0, files: 0, system: 0, free: 100))
    }
}
