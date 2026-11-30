import XCTest
@testable import MacTouchCore

final class RealScrollReplayTests: XCTestCase {
    func testRealPanelSwipeStaysOneScrollAcrossContactDropouts() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sis-real-scroll", withExtension: "json"))
        let frames = try JSONDecoder().decode([TouchFrame].self, from: Data(contentsOf: url))
        var engine = GestureEngine(), output: [GestureEvent] = []
        for frame in frames { output += engine.advance(frame) }
        for tick in 1...300 { output += engine.advance(TouchFrame(time: frames.last!.time + Double(tick) / 100, contacts: [])) }
        let scroll = output.filter { if case .scroll = $0 { return true }; return false }
        XCTAssertGreaterThan(scroll.count, 3)
        XCTAssertFalse(output.contains { if case .buttonDown = $0 { return true }; if case .buttonUp = $0 { return true }; return false })
        XCTAssertEqual(output.filter { $0 == .scrollEnd || $0 == .momentumEnd }.count, 1)
    }
}
