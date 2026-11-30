import XCTest
@testable import MacTouchCore

final class RecordingTests: XCTestCase {
    func testCapturedSiSTapReplaysExactEvents() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sis-captured-tap", withExtension: "jsonl"))
        let recording = try Recording(contents: Data(contentsOf: url))
        let events = try replay(recording, reportIncludesID: true).map(\.event)
        let point = Point(x: 1766.0 / 4095.0, y: 2174.0 / 4095.0)
        XCTAssertEqual(events, [.move(point), .buttonDown(point, button: 0, clickCount: 1), .buttonUp(point, button: 0, clickCount: 1)])
    }
    func testRecordedDoubleTapTimingReplaysAsLeftDoubleClick() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sis-captured-tap", withExtension: "jsonl"))
        let captured = try Recording(contents: Data(contentsOf: url))
        let down = captured.reports[0].data, up = captured.reports[1].data
        // Durations and gap from a hardware double tap; positions use the existing
        // anonymized tap fixture. The second lift must not become a right click.
        let header = try JSONEncoder().encode(captured.device)
        let reports = [(0, down), (109_000_000, up), (178_000_000, down), (254_000_000, up)]
        let lines = try reports.map { time, data in
            try JSONEncoder().encode(RecordedReport(elapsedNanoseconds: UInt64(time), reportID: 16, data: data))
        }
        let bytes = ([header] + lines).reduce(into: Data()) { $0.append($1); $0.append(10) }
        let events = try replay(Recording(contents: bytes), reportIncludesID: true).map(\.event)
        let point = Point(x: 1766.0 / 4095.0, y: 2174.0 / 4095.0)
        XCTAssertEqual(events, [.move(point), .buttonDown(point, button: 0, clickCount: 1), .buttonUp(point, button: 0, clickCount: 1), .move(point), .buttonDown(point, button: 0, clickCount: 2), .buttonUp(point, button: 0, clickCount: 2)])
    }
    func testSyntheticSiSRecordingReplaysTap() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))
        let descriptor = try Data(contentsOf: url).base64EncodedString()
        var down = [UInt8](repeating: 0, count: 63)
        down.replaceSubrange(0..<6, with: [1, 3, 0xff, 0x0f, 0, 0]); down[60] = 1
        var up = down; up[0] = 0; up[60] = 0
        let header = "{\"type\":\"device\",\"vendorID\":1111,\"productID\":2073,\"reportDescriptor\":\"\(descriptor)\"}"
        let line1 = "{\"elapsedNanoseconds\":0,\"reportID\":16,\"data\":\"\(Data(down).base64EncodedString())\"}"
        let line2 = "{\"elapsedNanoseconds\":100000000,\"reportID\":16,\"data\":\"\(Data(up).base64EncodedString())\"}"
        let recording = try Recording(contents: Data("\(header)\n\(line1)\n\(line2)\n".utf8))
        let p = Point(x: 1, y: 0)
        XCTAssertEqual(try replay(recording, reportIncludesID: false).map(\.event), [
            .move(p), .buttonDown(p, button: 0, clickCount: 1), .buttonUp(p, button: 0, clickCount: 1)
        ])
    }
    func testReadingAndRejectingOutOfOrderReports() throws {
        let header = #"{"type":"device","vendorID":1111,"productID":2073,"reportDescriptor":"AQI="}"#
        let one = #"{"elapsedNanoseconds":1,"reportID":16,"data":"AwQ="}"#
        let two = #"{"elapsedNanoseconds":2,"reportID":16,"data":"BQQ="}"#
        let recording = try Recording(contents: Data("\(header)\n\(one)\n\(two)\n".utf8))
        XCTAssertEqual(recording.device.reportDescriptor, Data([1, 2]))
        XCTAssertEqual(recording.reports[0].data, Data([3, 4]))
        XCTAssertThrowsError(try Recording(contents: Data("\(header)\n\(two)\n\(one)\n".utf8)))
    }
}
