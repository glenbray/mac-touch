import XCTest
import ApplicationServices
import MacTouchCore
@testable import MacTouchOutput

final class EventPosterLifecycleTests: XCTestCase {
    func testScrollFollowsMouseAfterGestureStarts() throws {
        var events: [CGEvent] = []
        var cursor = CGPoint(x: 30, y: 40)
        var poster = EventPoster(displayBounds: CGRect(x: 0, y: 0, width: 1000, height: 1000),
                                 pointerLocation: { cursor }, send: { events.append($0) }, trusted: { true })
        try poster.post(.gestureLocation(Point(x: 0.2, y: 0.3)))
        try poster.post(.scroll(dx: 0, dy: 0.02))
        cursor = CGPoint(x: 600, y: 400)
        try poster.post(.momentum(dx: 0, dy: 0.01))
        try poster.post(.momentumEnd)
        XCTAssertEqual(events.map { $0.getIntegerValueField(.scrollWheelEventScrollPhase) }, [128, 1, 2, 2, 4])
        XCTAssertEqual(events[0].location, CGPoint(x: 200, y: 300))
        XCTAssertEqual(events[2].location, CGPoint(x: 200, y: 300))
        XCTAssertEqual(events[3].location, cursor)
        XCTAssertEqual(events[4].location, cursor)
    }

    func testMomentumBeginsAndEndsWhenDirectMovementRoundedToZero() throws {
        var events: [CGEvent] = []
        var poster = EventPoster(displayBounds: CGRect(x: 0, y: 0, width: 1000, height: 1000),
                                 pointerLocation: { .zero }, send: { events.append($0) }, trusted: { true })
        try poster.post(.gestureLocation(Point(x: 0.2, y: 0.3)))
        try poster.post(.scroll(dx: 0, dy: 0.0001))
        try poster.post(.momentum(dx: 0, dy: 0.002))
        try poster.post(.momentumEnd)
        XCTAssertEqual(events.map { $0.getIntegerValueField(.scrollWheelEventScrollPhase) }, [128, 1, 2, 4])
    }
}
