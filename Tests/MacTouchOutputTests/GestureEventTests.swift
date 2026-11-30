import AppKit
import XCTest
@testable import MacTouchOutput

final class GestureEventTests: XCTestCase {
    func testScrollPhasesTranslateToAppKit() throws {
        for (phase, expected) in [(1, NSEvent.Phase.began), (2, .changed), (4, .ended)] {
            let cg = try XCTUnwrap(EventPoster.scrollEvent(x: 2, y: 3, phase: Int64(phase), momentum: 0))
            let event = try XCTUnwrap(NSEvent(cgEvent: cg))
            XCTAssertEqual(event.type, .scrollWheel)
            XCTAssertEqual(event.phase, expected)
        }
    }
    func testPreciseScrollDeltasReachAppKit() throws {
        let cg = try XCTUnwrap(EventPoster.scrollEvent(x: -12, y: 25, phase: 2, momentum: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cg))
        XCTAssertTrue(event.hasPreciseScrollingDeltas)
        XCTAssertEqual(event.scrollingDeltaX, -12)
        XCTAssertEqual(event.scrollingDeltaY, 25)
        XCTAssertEqual(event.phase, .changed)
        XCTAssertEqual(cg.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), 2.5, accuracy: 0.0001)
        XCTAssertEqual(cg.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2), -1.2, accuracy: 0.0001)
    }
    func testMagnificationEventsTranslateToAppKit() throws {
        for (phase, expected) in [(1, NSEvent.Phase.began), (2, .changed), (4, .ended)] {
            let cg = try XCTUnwrap(EventPoster.gestureEvent(kind: 8, value: 0.1, phase: Int64(phase), location: CGPoint(x: 40, y: 60)))
            let event = try XCTUnwrap(NSEvent(cgEvent: cg))
            XCTAssertEqual(event.type, .magnify)
            XCTAssertEqual(event.phase, expected)
            XCTAssertEqual(event.magnification, 0.1, accuracy: 1e-6)
        }
    }
}
