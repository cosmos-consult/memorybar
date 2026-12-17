import XCTest
@testable import MemoryBar

final class DockerProjectsTests: XCTestCase {
    func testDockerMemoryParsesBinaryAndDecimalUnits() {
        XCTAssertEqual(DockerProjects.memoryBytes("1.5GiB / 4GiB"), 1_610_612_736)
        XCTAssertEqual(DockerProjects.memoryBytes(" 23.25 MB / 1GB"), 23_250_000)
        XCTAssertEqual(DockerProjects.memoryBytes("1B"), 1)
    }

    func testDockerMemoryRejectsMissingUnitsMalformedValuesAndOverflow() {
        for value in ["1", "1.2.3GiB", "-1MiB", "1XB", "/ 4GiB", "18446744073709551616B"] {
            XCTAssertNil(DockerProjects.memoryBytes(value), value)
        }
    }

    func testStatisticsAcceptOnlyListedContainersAndCountEachOnce() {
        let listed = String(repeating: "a", count: 64)
        let unknown = String(repeating: "b", count: 64)
        let listing = """
        \(listed)\t/sample/site\t\tpostgres:17
        \(unknown)\trelative/site\tapi\tnode:22
        invalid-line
        """
        let metadata = DockerProjects.decodeContainerList(listing)
        XCTAssertEqual(Set(metadata.keys), [listed])

        let statistics = """
        {"Container":"\(listed)","MemUsage":"32MiB / 4GiB"}
        {"ID":"\(listed)","MemUsage":"64MiB / 4GiB"}
        {"ID":"\(unknown)","MemUsage":"64MiB / 4GiB"}
        garbage
        """
        XCTAssertEqual(DockerProjects.decodeStatistics(statistics, containers: metadata), [
            DockerProjectUsage(directory: "/sample/site", role: .database, bytes: 33_554_432)
        ])
    }

    func testCommandCapturesMoreThanAPipeBufferAndRejectsFailedCommands() {
        let head = URL(fileURLWithPath: "/usr/bin/head")
        let output = CommandOutput.read(head, arguments: ["-c", "131072", "/dev/zero"])
        XCTAssertEqual(output?.utf8.count, 131_072)
        XCTAssertNil(CommandOutput.read(head, arguments: ["-c", "1048577", "/dev/zero"]))
        XCTAssertNil(CommandOutput.read(URL(fileURLWithPath: "/usr/bin/false"), arguments: []))
    }

    func testCommandTimesOutBeforeNaturalExit() {
        let started = ContinuousClock.now
        let shell = URL(fileURLWithPath: "/bin/sh")
        // SIG_IGN survives exec, so this also exercises the escalation after SIGTERM.
        XCTAssertNil(CommandOutput.read(shell, arguments: ["-c", "trap '' TERM; exec /bin/sleep 10"], timeout: .milliseconds(150)))
        XCTAssertLessThan(started.duration(to: .now), .seconds(3))
    }
}
