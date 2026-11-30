import XCTest
@testable import MacTouchCore

final class PanelReplayGateTests: XCTestCase {
    struct Report: Decodable { let time: Double; let reportID: Int; let bytes: String }
    func reports() throws -> [Report] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sis-raw-reports", withExtension: "json"))
        return try JSONDecoder().decode([Report].self, from: Data(contentsOf: url))
    }
    func decodeBytes(_ hex: String) -> Data {
        var result = Data(); var i = hex.startIndex
        while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); result.append(UInt8(hex[i..<j], radix: 16)!); i = j }
        return result
    }
    func testRawReportPreservesLiftPositionsAndScanTime() throws {
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))))
        let report = try reports()[18]
        let decoded = try descriptor.decode(reportID: report.reportID, payload: Data(decodeBytes(report.bytes).dropFirst()))
        XCTAssertEqual(decoded.contacts.count, 0)
        XCTAssertEqual(decoded.lifts.count, 2)
        XCTAssertEqual(decoded.lifts.first?.rawY, 1843)
        XCTAssertNotNil(decoded.scanTime)
    }
    func testRecordedFlickHasDistanceSmoothFramesAndGlide() throws {
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))))
        let recording = Array(try reports().prefix(19))
        var engine = GestureEngine(), current: [Contact] = [], results: [(Double, GestureEvent)] = []
        var nextTick = recording[0].time + 1.0 / 60.0
        for report in recording {
            while nextTick < report.time {
                for event in engine.advance(TouchFrame(time: nextTick, contacts: current, isTimer: true)) { results.append((nextTick, event)) }
                nextTick += 1.0 / 60.0
            }
            let decoded = try descriptor.decode(reportID: report.reportID, payload: Data(decodeBytes(report.bytes).dropFirst()))
            current = decoded.contacts
            for event in engine.advance(TouchFrame(time: report.time, contacts: current, lifts: decoded.lifts, scanTime: decoded.scanTime)) { results.append((report.time, event)) }
        }
        for _ in 0..<120 {
            for event in engine.advance(TouchFrame(time: nextTick, contacts: [], isTimer: true)) { results.append((nextTick, event)) }
            nextTick += 1.0 / 60.0
        }
        let direct = results.compactMap { item -> (Double, Double)? in if case let .scroll(_, dy) = item.1 { return (item.0, dy * 1080) }; return nil }
        let coast = results.compactMap { item -> Double? in if case let .momentum(_, dy) = item.1 { return dy * 1080 }; return nil }
        let travel = Double(3208 - 1843) / 4095 * 1080
        XCTAssertGreaterThanOrEqual(abs(direct.reduce(0) { $0 + $1.1 }), travel * 0.8, "must recover best-finger travel including lift")
        XCTAssertFalse(coast.isEmpty, "fast flick must coast")
        XCTAssertLessThanOrEqual(direct.map { abs($0.1) }.max() ?? .infinity, (travel / 0.191) / 60 * 1.5, "avoid single-frame jumps")
        XCTAssertFalse(results.contains { if case .magnify = $0.1 { return true }; if case .buttonDown = $0.1 { return true }; if case .move = $0.1 { return true }; return false })
    }
    func testEntireRawSwipeCaptureDoesNotMagnifyOrClick() throws {
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))))
        let recording = try reports()
        var engine = GestureEngine(), current: [Contact] = [], events: [GestureEvent] = []
        var tick = recording[0].time + 1.0 / 60.0
        for report in recording {
            while tick < report.time {
                events += engine.advance(TouchFrame(time: tick, contacts: current, isTimer: true))
                tick += 1.0 / 60.0
            }
            let decoded = try descriptor.decode(reportID: report.reportID, payload: Data(decodeBytes(report.bytes).dropFirst()))
            current = decoded.contacts
            events += engine.advance(TouchFrame(time: report.time, contacts: current, lifts: decoded.lifts, scanTime: decoded.scanTime))
        }
        XCTAssertFalse(events.contains { if case .magnify = $0 { return true }; return false }, "swipe capture must not pinch")
        XCTAssertFalse(events.contains { if case .buttonDown = $0 { return true }; return false }, "swipe capture must not click")
    }
    func testSession13FrozenPairThenSingleNeverClicks() throws {
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))))
        let recording = try reports().filter { $0.time <= 7.6 }
        var engine = GestureEngine(), current: [Contact] = [], clicks: [GestureEvent] = [], trace: [String] = []
        var tick = recording[0].time + 1.0 / 60.0
        func step(_ frame: TouchFrame) {
            let before = engine.diagnosticState
            let events = engine.advance(frame)
            if (7.3...7.6).contains(frame.time) {
                trace.append("\(frame.time) contacts=\(frame.contacts.map(\.id)) timer=\(frame.isTimer) before=\(before) after=\(engine.diagnosticState) events=\(events)")
                clicks += events.filter { if case .buttonDown = $0 { return true }; return false }
            }
        }
        for report in recording {
            while tick < report.time { step(TouchFrame(time: tick, contacts: current, isTimer: true)); tick += 1.0 / 60.0 }
            let decoded = try descriptor.decode(reportID: report.reportID, payload: Data(decodeBytes(report.bytes).dropFirst()))
            current = decoded.contacts
            step(TouchFrame(time: report.time, contacts: current, lifts: decoded.lifts, scanTime: decoded.scanTime))
        }
        XCTAssertTrue(clicks.isEmpty, "session 13 emitted clicks:\n\(trace.joined(separator: "\n"))")
    }
    func testFrozenReportsDoNotEraseFlickSpeed() {
        var engine = GestureEngine(), results: [GestureEvent] = []
        let start = [Contact(id: 0, position: Point(x: 0.4, y: 0.6)), Contact(id: 1, position: Point(x: 0.5, y: 0.6))]
        let jumped = [Contact(id: 0, position: Point(x: 0.4, y: 0.5)), start[1]]
        results += engine.advance(TouchFrame(time: 0, contacts: start, lifts: []))
        results += engine.advance(TouchFrame(time: 0.1, contacts: jumped, lifts: []))
        for i in 7...12 {
            let t = Double(i) / 60
            results += engine.advance(TouchFrame(time: t, contacts: jumped, lifts: []))
            results += engine.advance(TouchFrame(time: t, contacts: jumped, isTimer: true))
        }
        results += engine.advance(TouchFrame(time: 0.21, contacts: [], lifts: []))
        for i in 13...90 { results += engine.advance(TouchFrame(time: Double(i) / 60, contacts: [], isTimer: true)) }
        let firstGlide = results.compactMap { event -> Double? in if case let .momentum(_, y) = event { return abs(y) }; return nil }.first ?? 0
        XCTAssertGreaterThan(firstGlide * 60, 0.65, "unchanged reports must not dilute the last observed speed")
    }
    func testThreeFingerSwipeStillWorksWithPanelFrames() {
        var engine = GestureEngine()
        let points = [0.2, 0.4, 0.6].enumerated().map { Contact(id: $0.offset, position: Point(x: $0.element, y: 0.4)) }
        _ = engine.advance(TouchFrame(time: 0, contacts: Array(points.prefix(2)), lifts: []))
        _ = engine.advance(TouchFrame(time: 0.05, contacts: points, lifts: []))
        let moved = points.map { Contact(id: $0.id, position: Point(x: $0.position.x + 0.1, y: $0.position.y)) }
        XCTAssertEqual(engine.advance(TouchFrame(time: 0.2, contacts: moved, lifts: [])), [.systemSwipe(.right)])
    }
    func testPalmCancelsPanelAndSuppressesUntilLift() {
        var engine = GestureEngine()
        let points = [0.2, 0.4].enumerated().map { Contact(id: $0.offset, position: Point(x: $0.element, y: 0.4)) }
        _ = engine.advance(TouchFrame(time: 0, contacts: points, lifts: []))
        let palm = Contact(id: 0, position: points[0].position, isPalm: true)
        _ = engine.advance(TouchFrame(time: 0.1, contacts: [palm], lifts: []))
        XCTAssertTrue(engine.advance(TouchFrame(time: 0.2, contacts: points, lifts: [])).isEmpty)
        XCTAssertTrue(engine.advance(TouchFrame(time: 0.3, contacts: [], lifts: [])).isEmpty)
    }
}
