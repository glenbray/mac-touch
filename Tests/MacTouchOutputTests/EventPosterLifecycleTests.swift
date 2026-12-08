import XCTest
import ApplicationServices
import MacTouchCore
@testable import MacTouchOutput

final class EventPosterLifecycleTests: XCTestCase {
    private var events: [CGEvent] = []
    private var clock = 0.0
    private var cursor = CGPoint.zero
    private var phases: [Int64] { events.map { $0.getIntegerValueField(.scrollWheelEventScrollPhase) } }
    private var momentumPhases: [Int64] { events.map { $0.getIntegerValueField(.scrollWheelEventMomentumPhase) } }
    private func makePoster() -> EventPoster {
        EventPoster(displayBounds: CGRect(x: 0, y: 0, width: 1000, height: 1000), pointerLocation: { self.cursor },
                    send: { self.events.append($0) }, trusted: { true }, now: { self.clock })
    }

    func testCoastStartsInTheFingerPhaseThenHandsOverToMomentum() throws {
        var poster = makePoster()
        try poster.post(.gestureLocation(Point(x: 0.2, y: 0.3)))
        try poster.post(.scroll(dx: 0, dy: 0.02))
        cursor = CGPoint(x: 600, y: 400)
        try poster.post(.momentum(dx: 0, dy: 0.01))
        clock = 0.29
        try poster.post(.momentum(dx: 0, dy: 0.01))
        clock = 0.3
        try poster.post(.momentum(dx: 0, dy: 0.01))
        try poster.post(.momentum(dx: 0, dy: 0.01))
        try poster.post(.momentumEnd)
        // May-begin, began, three changes, ended. Then the momentum phase, and
        // the may-begin and cancel that stop a coast an app runs by itself.
        XCTAssertEqual(phases, [128, 1, 2, 2, 2, 4, 0, 0, 0, 128, 8])
        XCTAssertEqual(momentumPhases, [0, 0, 0, 0, 0, 0, 1, 2, 3, 0, 0])
        XCTAssertEqual(events.prefix(3).map(\.location), Array(repeating: CGPoint(x: 200, y: 300), count: 3))
        XCTAssertEqual(events.dropFirst(3).map(\.location), Array(repeating: cursor, count: 8))
    }

    func testMouseThatMovesJustAfterTheLiftHandsTheCoastOverAtOnce() throws {
        var poster = makePoster()
        let fingers = CGPoint(x: 200, y: 300)
        try poster.post(.gestureLocation(Point(x: 0.2, y: 0.3)))
        cursor = fingers
        try poster.post(.scroll(dx: 0, dy: 0.02))
        try poster.post(.momentum(dx: 0, dy: 0.01))
        clock = 0.05
        cursor = CGPoint(x: 900, y: 50)
        try poster.post(.momentum(dx: 0, dy: 0.01))
        try poster.post(.momentum(dx: 0, dy: 0.01))
        // The finger phase ends where it ran, so the window under the fingers
        // sees its end. Momentum events stay with that window wherever they land.
        XCTAssertEqual(phases, [128, 1, 2, 2, 4, 0, 0])
        XCTAssertEqual(momentumPhases, [0, 0, 0, 0, 0, 1, 2])
        XCTAssertEqual(events.dropFirst(3).map(\.location), [fingers, fingers, fingers, cursor])
    }

    func testFingerScrollEndsWhereItRanAfterTheMouseMoved() throws {
        var poster = makePoster()
        try poster.post(.gestureLocation(Point(x: 0.2, y: 0.3)))
        try poster.post(.scroll(dx: 0, dy: 0.02))
        cursor = CGPoint(x: 900, y: 50)
        try poster.post(.scrollEnd)
        XCTAssertEqual(phases, [128, 1, 2, 4, 128, 8])
        XCTAssertEqual(events[3].location, CGPoint(x: 200, y: 300))
    }

    func testSwipeOnACoastEndsItFirst() throws {
        var poster = makePoster()
        try poster.post(.scroll(dx: 0, dy: 0.02))
        try poster.post(.momentum(dx: 0, dy: 0.01))
        try poster.post(.scroll(dx: 0, dy: 0.02))
        try poster.post(.scrollEnd)
        XCTAssertEqual(phases, [128, 1, 2, 2, 4, 128, 8, 128, 1, 2, 4, 128, 8])
        XCTAssertEqual(momentumPhases, Array(repeating: 0, count: 13))
    }

    func testMomentumBeginsAndEndsWhenDirectMovementRoundedToZero() throws {
        var poster = makePoster()
        try poster.post(.gestureLocation(Point(x: 0.2, y: 0.3)))
        try poster.post(.scroll(dx: 0, dy: 0.0001))
        try poster.post(.momentum(dx: 0, dy: 0.002))
        try poster.post(.momentumEnd)
        XCTAssertEqual(phases, [128, 1, 2, 4, 128, 8])
    }
}
