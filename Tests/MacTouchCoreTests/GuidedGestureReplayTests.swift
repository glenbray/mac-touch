import XCTest
@testable import MacTouchCore

final class GuidedGestureReplayTests: XCTestCase {
    private struct Report: Decodable { let time: Double; let reportID: Int; let bytes: String }
    private func replay(_ name: String) throws -> [[GestureEvent]] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "guided-\(name)", withExtension: "json"))
        let reports = try JSONDecoder().decode([Report].self, from: Data(contentsOf: url))
        let descriptorURL = try XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: descriptorURL))
        var sessions: [[Report]] = []
        for report in reports {
            if let previous = sessions.last?.last, report.time - previous.time < 0.1 { sessions[sessions.count - 1].append(report) }
            else { sessions.append([report]) }
        }
        return try sessions.map { session in
            var engine = GestureEngine(), contacts: [Contact] = [], events: [GestureEvent] = []
            var tick = session[0].time + 1.0 / 60
            for report in session {
                while tick < report.time {
                    events += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)); tick += 1.0 / 60
                }
                var bytes: [UInt8] = []; var index = report.bytes.startIndex
                while index < report.bytes.endIndex {
                    let next = report.bytes.index(index, offsetBy: 2)
                    bytes.append(try XCTUnwrap(UInt8(report.bytes[index..<next], radix: 16))); index = next
                }
                let decoded = try descriptor.decode(reportID: report.reportID, payload: Data(bytes.dropFirst()))
                contacts = decoded.contacts
                events += engine.advance(TouchFrame(time: report.time, contacts: contacts, lifts: decoded.lifts, scanTime: decoded.scanTime))
            }
            for _ in 0..<180 {
                events += engine.advance(TouchFrame(time: tick, contacts: [], isTimer: true)); tick += 1.0 / 60
            }
            return events
        }
    }
    func testGuidedSwipesNeverZoomOrClick() throws {
        for name in ["slow-up", "slow-down", "fast-up", "fast-down"] {
            let events = try replay(name).flatMap { $0 }
            XCTAssertFalse(events.contains { if case .magnify = $0 { return true }; if case .buttonDown = $0 { return true }; return false }, name)
        }
    }
    func testGuidedOpposingPinchesZoomInBothDirections() throws {
        for (name, expected) in [("pinch-out", [0, 2, 3, 4]), ("pinch-in", [1, 2, 3])] {
            let sessions = try replay(name)
            for index in expected {
                let amounts = sessions[index].compactMap { event -> Double? in if case let .magnify(value) = event { return value }; return nil }
                XCTAssertFalse(amounts.isEmpty, "\(name) session \(index)")
                XCTAssertTrue(name == "pinch-out" ? amounts.reduce(0, +) > 0 : amounts.reduce(0, +) < 0, "\(name) session \(index)")
            }
        }
    }
    func testGuidedLongPressProducesContextMenu() throws {
        for name in ["long-press"] {
            let sessions = try replay(name)
            for (index, events) in sessions.enumerated() {
                let buttons = events.compactMap { event -> Int? in if case let .buttonDown(_, button, _) = event { return button }; return nil }
                XCTAssertEqual(buttons, [1], "\(name) session \(index)")
            }
        }
    }
    func testThirdContactProbeKeepsThreeFingerSwipeAndCancellationSafe() {
        func contact(_ id: Int, _ x: Double, _ y: Double) -> Contact {
            Contact(id: id, position: Point(x: x, y: y))
        }
        let pair = [contact(0, 0.2, 0.4), contact(1, 0.4, 0.4)]
        let third = pair + [contact(2, 0.6, 0.4)]
        var engine = GestureEngine(), events: [GestureEvent] = []
        events += engine.advance(TouchFrame(time: 0, contacts: pair, lifts: []))
        events += engine.advance(TouchFrame(time: 0.05, contacts: third, lifts: []))
        events += engine.advance(TouchFrame(time: 0.07, contacts: third, isTimer: true))
        let moved = third.map { contact($0.id, $0.position.x + 0.1, $0.position.y) }
        events += engine.advance(TouchFrame(time: 0.2, contacts: moved, lifts: []))
        XCTAssertTrue(events.contains(.systemSwipe(.right)))
        XCTAssertFalse(events.contains { if case .magnify = $0 { return true }; if case .buttonDown = $0 { return true }; return false })

        var canceled = GestureEngine()
        _ = canceled.advance(TouchFrame(time: 0, contacts: pair, lifts: []))
        _ = canceled.advance(TouchFrame(time: 0.05, contacts: third, lifts: []))
        _ = canceled.cancel()
        let afterCancel = canceled.advance(TouchFrame(time: 0.1, contacts: [], lifts: []))
        XCTAssertFalse(afterCancel.contains { if case .magnify = $0 { return true }; if case .buttonDown = $0 { return true }; return false })
    }
    func testSwipeWithSmallOppositeContactJitterDoesNotZoom() {
        var engine = GestureEngine(), events: [GestureEvent] = []
        for step in 0...20 {
            let time = Double(step) / 100
            // One reported contact advances while the other jitters backward
            // by less than a millimetre and then remains frozen.
            let moving = Contact(id: 0, position: Point(x: 0.4, y: 0.7 - 0.01 * Double(step)))
            let frozen = Contact(id: 1, position: Point(x: 0.4, y: 0.5 + min(0.004, 0.001 * Double(step))))
            events += engine.advance(TouchFrame(time: time, contacts: [moving, frozen], lifts: []))
            events += engine.advance(TouchFrame(time: time + 0.001, contacts: [moving, frozen], isTimer: true))
        }
        events += engine.advance(TouchFrame(time: 0.21, contacts: [], lifts: []))
        for step in 13...120 { events += engine.advance(TouchFrame(time: Double(step) / 60, contacts: [], isTimer: true)) }
        XCTAssertFalse(events.contains { if case .magnify = $0 { return true }; if case .buttonDown = $0 { return true }; return false })
    }
    func testRecordedTwoFingerTapSessionsEachRightClickOnce() throws {
        for events in try replay("two-finger-tap") {
            XCTAssertEqual(events.compactMap { if case let .buttonDown(_, button, _) = $0 { return button }; return nil }, [1])
        }
    }
    func testFlickFromRestCoastsFurtherThanSameDistanceSlowDrag() {
        func run(duration: Double) -> (direct: Double, coast: Double) {
            var engine = GestureEngine(), events: [GestureEvent] = []
            var nextTick = 1.0 / 60
            let count = Int((duration * 100).rounded())
            for step in 0...count {
                let time = duration * Double(step) / Double(count)
                let y = 0.7 - 0.2 * Double(step) / Double(count)
                let contacts = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
                while nextTick < time {
                    events += engine.advance(TouchFrame(time: nextTick, contacts: contacts, isTimer: true)); nextTick += 1.0 / 60
                }
                events += engine.advance(TouchFrame(time: time, contacts: contacts, lifts: []))
            }
            events += engine.advance(TouchFrame(time: duration + 0.001, contacts: [], lifts: []))
            for _ in 0..<360 {
                events += engine.advance(TouchFrame(time: nextTick, contacts: [], isTimer: true)); nextTick += 1.0 / 60
            }
            let direct = events.reduce(0.0) { sum, event in if case let .scroll(_, y) = event { return sum + abs(y) }; return sum }
            let coast = events.reduce(0.0) { sum, event in if case let .momentum(_, y) = event { return sum + abs(y) }; return sum }
            return (direct, coast)
        }
        let slow = run(duration: 1), fast = run(duration: 0.2)
        XCTAssertGreaterThan((fast.direct + fast.coast) / (slow.direct + slow.coast), 2.5)
        // Guided trackpad hard flicks had coast/contact ratios 4.9–10.5;
        // allow 25% below the smallest observed ratio for panel differences.
        XCTAssertGreaterThan(fast.coast / fast.direct, 4.87 * 0.75)
    }

}
