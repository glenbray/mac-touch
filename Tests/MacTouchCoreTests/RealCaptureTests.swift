import XCTest
@testable import MacTouchCore

/// Excerpts of a real-finger session on the SiS panel. Times are rebased and
/// positions shifted; contact order, timing and movement are as recorded.
final class RealCaptureTests: XCTestCase {
    private struct Report: Decodable { let time: Double; let reportID: Int; let bytes: String }
    /// Replays a capture through one engine as the app does, and returns the events of each touch.
    private func replay(_ name: String) throws -> [[GestureEvent]] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        let reports = try JSONDecoder().decode([Report].self, from: Data(contentsOf: url))
        let descriptorURL = try XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: descriptorURL))
        var engine = GestureEngine(), contacts: [Contact] = [], touches: [[GestureEvent]] = []
        var tick = reports[0].time, previous = -Double.infinity
        func runTicks(until time: Double) {
            while tick < time {
                if !contacts.isEmpty || engine.hasMomentum { touches[touches.count - 1] += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)) }
                tick += 1.0 / 60
            }
        }
        for report in reports {
            if !touches.isEmpty { runTicks(until: report.time) }
            var bytes: [UInt8] = [], index = report.bytes.startIndex
            while let next = report.bytes.index(index, offsetBy: 2, limitedBy: report.bytes.endIndex), let byte = UInt8(report.bytes[index..<next], radix: 16) { bytes.append(byte); index = next }
            let decoded = try descriptor.decode(reportID: report.reportID, payload: Data(bytes.dropFirst()))
            if report.time - previous >= 0.1 { touches.append([]) }
            previous = report.time; tick = max(tick, report.time - 1.0 / 60)
            contacts = decoded.contacts
            touches[touches.count - 1] += engine.advance(TouchFrame(time: report.time, contacts: contacts, lifts: decoded.lifts, scanTime: decoded.scanTime))
        }
        contacts = []
        runTicks(until: tick + 6)
        return touches
    }
    private func pressed(_ events: [GestureEvent]) -> [Int] {
        events.compactMap { if case let .buttonDown(_, button, _) = $0 { return button }; return nil }
    }
    private func scrolled(_ events: [GestureEvent]) -> Bool {
        events.contains { if case .scroll = $0 { return true }; return false }
    }
    private func zoom(_ events: [GestureEvent]) -> Double {
        events.reduce(1) { if case let .magnify(amount) = $1 { return $0 * (1 + amount) }; return $0 }
    }
    private func netScroll(_ events: [GestureEvent]) -> Double {
        let sum = events.reduce((x: 0.0, y: 0.0)) { if case let .scroll(dx, dy) = $1 { return ($0.x + dx, $0.y + dy) }; return $0 }
        return hypot(sum.x, sum.y)
    }
    /// Points of coast, for a display 1080 points high.
    private func coast(_ events: [GestureEvent]) -> Double {
        events.reduce(0) { if case let .momentum(_, dy) = $1 { return $0 + abs(dy) * 1080 }; return $0 }
    }
    func testRealTwoFingerTapsRightClick() throws {
        let touches = try replay("capture-two-finger-taps")
        // The second finger of the last tap slid 6 mm while it was down.
        XCTAssertEqual(touches.map(pressed), [[1], [1], [1], [1], []])
        XCTAssertFalse(touches.contains(where: scrolled))
    }
    func testFrozenPairSoonAfterScrollIsNotARightClick() throws {
        let touches = try replay("capture-frozen-pair-after-scroll")
        XCTAssertTrue(scrolled(touches[0]))
        XCTAssertEqual(touches.map(pressed), [[], [], [], []])
    }
    func testQuickOneContactFlicksDoNotPressTheButton() throws {
        XCTAssertEqual(try replay("capture-one-contact-flicks").map(pressed), [[], [], [], []])
    }
    func testSwipesWithAFingerReportedLateOrNeverDoNotPressTheButton() throws {
        // Two-finger swipes. The second finger showed up 0.21 s late in the first
        // and never in the second, which ran 107 mm in 0.19 s.
        let touches = try replay("capture-late-second-finger")
        XCTAssertEqual(touches.map(pressed), [[], []])
        XCTAssertTrue(scrolled(touches[0]))
    }
    func testSqueezesWithOneFingerReportedLateZoomWithoutScrolling() throws {
        // The panel held one finger at its landing place for about 0.15 s while both moved.
        let touches = try replay("capture-squeezes")
        XCTAssertEqual(touches.count, 2)
        for events in touches {
            XCTAssertFalse(scrolled(events))
            XCTAssertLessThan(zoom(events), 0.2)
        }
    }
    func testRecordedSqueezesZoomOutWithoutScrolling() throws {
        // During the last one a third contact rested on the panel and never moved.
        let touches = try replay("guided-pinch-in")
        XCTAssertEqual(touches.count, 4)
        for events in touches {
            XCTAssertFalse(scrolled(events))
            XCTAssertLessThan(zoom(events), 0.85)
        }
    }
    func testSqueezeOntoAFingerThatNeverMovesZooms() throws {
        let touches = try replay("capture-still-thumb-squeeze")
        XCTAssertFalse(scrolled(touches[0]))
        XCTAssertLessThan(zoom(touches[0]), 0.5)
    }
    func testFingerLandingAgainMidScrollDoesNotZoom() throws {
        // A finger lifted and landed again under its old contact id, 74 mm from where the id was last seen.
        let touches = try replay("capture-relanded-contact")
        XCTAssertTrue(scrolled(touches[0]))
        XCTAssertEqual(touches.map(zoom), [1])
    }
    func testSpreadThatScrolledFirstPutsThePageBack() throws {
        let touches = try replay("guided-pinch-out")
        // In the second spread one finger never moved, and close fingers like that still read as a scroll.
        for index in [0, 2, 3, 4] {
            XCTAssertGreaterThan(zoom(touches[index]), 2)
            XCTAssertEqual(netScroll(touches[index]), 0, accuracy: 0.0001)
        }
    }
    func testSwipeThatRestsBeforeLiftingDoesNotCoast() throws {
        // The fingers moved 67 mm in 0.18 s, then stayed down for 0.23 s. A flick follows.
        let touches = try replay("capture-swipe-then-rest")
        XCTAssertTrue(scrolled(touches[0]))
        XCTAssertEqual(coast(touches[0]), 0)
        XCTAssertGreaterThan(coast(touches[1]), 3000)
    }
    func testSwipeThatSlowsBeforeLiftingCoastsLittle() throws {
        // 68 mm in 0.83 s, at about 170 points a second by the end.
        let touches = try replay("capture-slowing-swipe")
        XCTAssertTrue(scrolled(touches[0]))
        XCTAssertLessThan(coast(touches[0]), 100)
    }
}
