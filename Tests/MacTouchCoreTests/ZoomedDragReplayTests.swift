import XCTest
@testable import MacTouchCore

final class ZoomedDragReplayTests: XCTestCase {
    private struct Report: Decodable { let time: Double; let reportID: Int; let bytes: String }

    /// A hardware recording of a zoom-in pinch followed by two-finger drags around the zoomed view.
    func testRecordedDragsAfterAZoomInNeverCoast() throws {
        let reports = try JSONDecoder().decode([Report].self, from: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "capture-zoomed-drags", withExtension: "json"))))
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))))
        var engine = GestureEngine(), contacts: [Contact] = [], events: [GestureEvent] = [], tick = 0.0
        func runTicks(until time: Double) {
            while tick < time {
                if !contacts.isEmpty || engine.hasMomentum { events += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)) }
                tick += 1.0 / 60
            }
        }
        for report in reports where descriptor.accepts(reportID: report.reportID) {
            runTicks(until: report.time)
            let hex = Array(report.bytes)
            let bytes = stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(String(hex[$0..<$0 + 2]), radix: 16) }
            let frame = try descriptor.decode(reportID: report.reportID, payload: Data(bytes.dropFirst()))
            contacts = frame.contacts
            events += engine.advance(TouchFrame(time: report.time, contacts: contacts, lifts: frame.lifts, scanTime: frame.scanTime))
        }
        contacts = []
        runTicks(until: tick + 6)
        XCTAssertTrue(events.contains { if case .magnify = $0 { return true }; return false })
        XCTAssertTrue(events.contains { if case .scroll = $0 { return true }; return false })
        XCTAssertFalse(events.contains { if case .momentum = $0 { return true }; return false })
    }
}
