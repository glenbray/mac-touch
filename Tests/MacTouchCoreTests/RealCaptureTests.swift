import XCTest
@testable import MacTouchCore

/// Excerpts of a real-finger session on the SiS panel. Times are rebased and
/// positions shifted; contact order, timing and movement are as recorded.
final class RealCaptureTests: XCTestCase {
    private struct Report: Decodable { let time: Double; let reportID: Int; let bytes: String }
    /// Replays a capture through one engine as the app does, and returns the events of each touch.
    private func replay(_ name: String) throws -> [[GestureEvent]] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "capture-\(name)", withExtension: "json"))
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
    func testRealTwoFingerTapsRightClick() throws {
        let touches = try replay("two-finger-taps")
        // The second finger of the last tap slid 6 mm while it was down.
        XCTAssertEqual(touches.map(pressed), [[1], [1], [1], [1], []])
        XCTAssertFalse(touches.contains(where: scrolled))
    }
    func testFrozenPairSoonAfterScrollIsNotARightClick() throws {
        let touches = try replay("frozen-pair-after-scroll")
        XCTAssertTrue(scrolled(touches[0]))
        XCTAssertEqual(touches.map(pressed), [[], [], [], []])
    }
    func testQuickOneContactFlicksDoNotPressTheButton() throws {
        XCTAssertEqual(try replay("one-contact-flicks").map(pressed), [[], [], [], []])
    }
}
