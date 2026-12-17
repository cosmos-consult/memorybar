import XCTest
@testable import MemoryBar

final class MonitorModelTests: XCTestCase {
    func testSwapDistinguishesStoredMemoryFromRecentReadsAndWrites() {
        let start = ContinuousClock.now
        var tracker = SwapActivityTracker()
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: 40, pageIns: 1, pageOuts: 1), at: start), .stored)
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: 40, pageIns: 2, pageOuts: 1), at: start + .seconds(1)), .reading)
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: 40, pageIns: 3, pageOuts: 2), at: start + .seconds(2)), .writing)
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: 40, pageIns: 3, pageOuts: 2), at: start + .seconds(8)), .stored)
    }

    func testSwapCounterResetClearsActivityAndUnavailableSampleIsDistinctFromZero() {
        let start = ContinuousClock.now
        var tracker = SwapActivityTracker()
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: nil, pageIns: 1, pageOuts: 1), at: start), .unavailable)
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: 12, pageIns: 1, pageOuts: 2), at: start + .seconds(1)), .writing)
        XCTAssertEqual(tracker.update(SwapSample(usedBytes: 0, pageIns: 0, pageOuts: 0), at: start + .seconds(2)), .idle)
    }

    func testModelKeepsLastSnapshotWhenRefreshFails() async {
        await MainActor.run {
            let model = MonitorModel()
            let snapshot = MemorySnapshot(
                physical: PhysicalMemory(capacity: 100, occupied: 80, wired: 10, compressed: 10, files: 20, free: 20),
                groups: [], pressure: .normal, swap: SwapSample(usedBytes: 0, pageIns: 0, pageOuts: 0)
            )
            model.update(snapshot)
            model.update(nil)
            XCTAssertTrue(model.isStale)
            XCTAssertEqual(model.snapshot?.capturedAt, snapshot.capturedAt)
            model.update(snapshot)
            XCTAssertFalse(model.isStale)
        }
    }
}
