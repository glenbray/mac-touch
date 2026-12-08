import XCTest
@testable import MacTouchCore

final class TravelHistoryTests: XCTestCase {
    private typealias Path = [(time: Double, y: Double)]
    /// `count` reports 10 ms apart, each `step` further on, after `time` and `y`.
    private func ramp(after time: Double = 0, _ y: Double = 0, step: Double, count: Int) -> Path {
        var path: Path = []
        for index in 1...count {
            let n = Double(index)
            path.append((time: time + n * 0.01, y: y + n * step))
        }
        return path
    }
    /// Records the path and returns the vertical speed at `time`, or at its last report.
    private func speed(_ path: Path, at time: Double? = nil) -> Double {
        var history = TravelHistory()
        history.start(at: 0)
        for point in path { history.record(Point(x: 0, y: point.y), at: point.time) }
        return history.velocity(at: time ?? path[path.count - 1].time, width: 1, height: 1).y
    }
    func testSteadyTravelGivesItsRate() {
        XCTAssertEqual(speed(ramp(step: 0.02, count: 30)), 2, accuracy: 0.001)
    }
    func testSwipeThatSlowsUsesItsLastTenthOfASecond() {
        let path = ramp(step: 0.02, count: 20) + ramp(after: 0.2, 0.4, step: 0.002, count: 20)
        XCTAssertEqual(speed(path), 0.2, accuracy: 0.001)
    }
    func testSwipeThatSpeedsUpIsHeldToItsOverallSpeed() {
        let path = ramp(step: 0.002, count: 20) + ramp(after: 0.2, 0.04, step: 0.02, count: 20)
        XCTAssertEqual(speed(path), 0.44 / 0.4, accuracy: 0.001)
    }
    func testJumpAfterAFrozenReportIsSpreadOverTheFreeze() {
        // 0.2 of travel shows up in one report, 0.2 s after the last change.
        XCTAssertEqual(speed([(time: 0.05, y: 0.05), (time: 0.25, y: 0.25)]), 1, accuracy: 0.001)
    }
    func testSpeedFallsWhileNothingChanges() {
        XCTAssertEqual(speed(ramp(step: 0.02, count: 10), at: 0.2), 1, accuracy: 0.001)
    }
    func testTravelAfterALongRestIsMeasuredFromTheRest() {
        // One second at rest, then 0.1 of travel in 0.1 s.
        let path = ramp(step: 0.001, count: 5) + ramp(after: 1.05, 0.005, step: 0.01, count: 10)
        XCTAssertEqual(speed(path), 0.1 / 1.1, accuracy: 0.001)
    }
}
