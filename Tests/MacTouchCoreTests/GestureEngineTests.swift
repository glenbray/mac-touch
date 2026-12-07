import XCTest
@testable import MacTouchCore

final class GestureEngineTests: XCTestCase {
    let a = Point(x: 0.2, y: 0.3)
    func frame(_ time: Double, _ points: Point...) -> TouchFrame {
        TouchFrame(time: time, contacts: points.enumerated().map { Contact(id: $0.offset, position: $0.element) })
    }
    func testTapAndDoubleTap() {
        var engine = GestureEngine()
        XCTAssertEqual(engine.advance(frame(0, a)), [])
        XCTAssertEqual(engine.advance(frame(0.1)), [.move(a), .buttonDown(a, button: 0, clickCount: 1), .buttonUp(a, button: 0, clickCount: 1)])
        XCTAssertEqual(engine.advance(frame(0.2, a)), [])
        XCTAssertEqual(engine.advance(frame(0.3)), [.move(a), .buttonDown(a, button: 0, clickCount: 2), .buttonUp(a, button: 0, clickCount: 2)])
    }
    func testNearbySecondTapSnapsToFirstLocation() {
        var engine = GestureEngine()
        let nearby = Point(x: a.x + 0.005, y: a.y)
        _ = engine.advance(frame(0, a)); _ = engine.advance(frame(0.1))
        _ = engine.advance(frame(0.2, nearby))
        XCTAssertEqual(engine.advance(frame(0.3)), [.move(a), .buttonDown(a, button: 0, clickCount: 2), .buttonUp(a, button: 0, clickCount: 2)])
    }
    func testFlickLiftedBeforeGraceDoesNotPressTheButton() {
        var engine = GestureEngine()
        let b = Point(x: 0.5, y: 0.3)
        _ = engine.advance(frame(0, a))
        XCTAssertEqual(engine.advance(frame(0.1, b)), [])
        XCTAssertEqual(engine.advance(frame(0.15)), [])
    }
    func testDragAndCancellationAlwaysReleaseButton() {
        var engine = GestureEngine()
        let b = Point(x: 0.5, y: 0.3)
        _ = engine.advance(frame(0, a))
        XCTAssertEqual(engine.advance(frame(0.1, b)), [])
        XCTAssertEqual(engine.advance(frame(0.11, b)), [])
        XCTAssertEqual(engine.advance(TouchFrame(time: 0.44, contacts: [Contact(id: 0, position: b)], isTimer: true)), [])
        XCTAssertEqual(engine.advance(TouchFrame(time: 0.45, contacts: [Contact(id: 0, position: b)], isTimer: true)), [.move(a), .buttonDown(a, button: 0, clickCount: 1), .move(b)])
        XCTAssertEqual(engine.cancel(), [.buttonUp(b, button: 0, clickCount: 1)])
        XCTAssertEqual(engine.cancel(), [])
    }
    func testLongPressAndTwoFingerTap() {
        var engine = GestureEngine()
        _ = engine.advance(frame(0, a))
        XCTAssertEqual(engine.advance(frame(0.7, a)), [])
        XCTAssertEqual(engine.advance(frame(0.8)), [.move(a), .buttonDown(a, button: 1, clickCount: 1), .buttonUp(a, button: 1, clickCount: 1)])
        let b = Point(x: 0.4, y: 0.3), center = Point(x: 0.30000000000000004, y: 0.3)
        _ = engine.advance(frame(1, a, b))
        _ = engine.advance(frame(1.09, a, b))
        XCTAssertEqual(engine.advance(frame(1.1, a)), [])
        XCTAssertEqual(engine.advance(frame(1.2)), [.move(center), .buttonDown(center, button: 1, clickCount: 1), .buttonUp(center, button: 1, clickCount: 1)])
    }
    func testHoldThenDragNeverRightClicks() {
        var engine = GestureEngine()
        let b = Point(x: 0.24, y: 0.3), c = Point(x: 0.28, y: 0.3)
        XCTAssertEqual(engine.advance(frame(0, a)), [])
        XCTAssertEqual(engine.advance(frame(0.7, a)), [])
        XCTAssertEqual(engine.advance(frame(0.71, b)), [.move(a), .buttonDown(a, button: 0, clickCount: 1), .move(b)])
        XCTAssertEqual(engine.advance(frame(0.72, c)), [.move(c)])
        XCTAssertEqual(engine.advance(frame(0.73)), [.buttonUp(c, button: 0, clickCount: 1)])
    }
    func testPalmCancelsAndSuppressesUntilAllLift() {
        var engine = GestureEngine()
        let b = Point(x: 0.5, y: 0.3)
        _ = engine.advance(frame(0, a)); _ = engine.advance(frame(0.1, b)); _ = engine.advance(frame(0.46, b))
        XCTAssertEqual(engine.advance(TouchFrame(time: 0.47, contacts: [Contact(id: 0, position: b, isPalm: true)])), [.buttonUp(b, button: 0, clickCount: 1)])
        XCTAssertEqual(engine.advance(frame(0.5, b)), [])
        XCTAssertEqual(engine.advance(frame(0.6)), [])
    }
    func testPinchDoesNotAlsoScroll() {
        var pinch = GestureEngine()
        let left = Point(x: 0.3, y: 0.5), right = Point(x: 0.7, y: 0.5)
        _ = pinch.advance(frame(0, left, right))
        let zoom = pinch.advance(frame(0.1, Point(x: 0.2, y: 0.5), Point(x: 0.8, y: 0.5)))
        XCTAssertEqual(zoom.count, 1)
        guard case let .magnify(value) = zoom[0] else { return XCTFail("Expected magnify") }
        XCTAssertEqual(value, 0.5, accuracy: 1e-9)

    }
    func testUnevenPinchDoesNotPrematurelyBecomeScroll() {
        var engine = GestureEngine()
        let fixed = Point(x: 0.3, y: 0.5)
        _ = engine.advance(frame(0, fixed, Point(x: 0.5, y: 0.5)))
        let early = engine.advance(frame(0.1, fixed, Point(x: 0.52, y: 0.5)))
        XCTAssertFalse(early.contains { if case .scroll = $0 { return true }; return false })
        let later = engine.advance(frame(0.2, fixed, Point(x: 0.56, y: 0.5)))
        XCTAssertTrue(later.contains { if case .magnify = $0 { return true }; return false })
        XCTAssertFalse(later.contains { if case .scroll = $0 { return true }; return false })
    }
    func testScrollMomentumStartsAfterBothFingersLiftAndStopsOnTouch() {
        var engine = GestureEngine()
        let b = Point(x: 0.4, y: 0.3)
        _ = engine.advance(frame(0, a, b))
        let c = Point(x: 0.2, y: 0.4), d = Point(x: 0.4, y: 0.4)
        _ = engine.advance(frame(0.1, c, d))
        _ = engine.advance(frame(0.11, c))
        _ = engine.advance(frame(0.12))
        XCTAssertTrue(engine.hasMomentum)
        guard case let .momentum(_, dy)? = engine.advance(frame(0.14)).first else { return XCTFail("Expected momentum") }
        XCTAssertGreaterThan(dy, 0)
        XCTAssertEqual(engine.advance(frame(0.15, c)), [])
        XCTAssertFalse(engine.hasMomentum)
        XCTAssertFalse(engine.advance(frame(0.16, c, d)).contains(.momentumEnd))
        let next = engine.advance(frame(0.17, Point(x: 0.2, y: 0.41), Point(x: 0.4, y: 0.41)))
        XCTAssertTrue(next.contains { if case .scroll = $0 { return true }; return false })
        XCTAssertFalse(next.contains(.scrollEnd))
    }
    func testRepeatedFlickAddsVelocityAndReverseChangesDirection() {
        func speed(secondDirection: Double) -> Double {
            var engine = GestureEngine()
            func pair(_ t: Double, _ y: Double) -> TouchFrame { frame(t, Point(x: 0.2, y: y), Point(x: 0.4, y: y)) }
            _ = engine.advance(pair(0, 0.3)); _ = engine.advance(pair(0.1, 0.4)); _ = engine.advance(frame(0.11))
            _ = engine.advance(frame(0.12)); _ = engine.advance(pair(0.13, 0.4))
            _ = engine.advance(pair(0.23, 0.4 + secondDirection * 0.1)); _ = engine.advance(frame(0.24))
            guard case let .momentum(_, dy)? = engine.advance(frame(0.25)).first else { return 0 }
            return dy
        }
        XCTAssertGreaterThan(speed(secondDirection: 1), 0.015)
        XCTAssertLessThan(speed(secondDirection: -1), 0)
    }
    func testThreeFingerSwipeAndPalmSuppression() {
        var engine = GestureEngine()
        let p1 = Point(x: 0.2, y: 0.4), p2 = Point(x: 0.4, y: 0.4), p3 = Point(x: 0.6, y: 0.4)
        _ = engine.advance(frame(0, p1, p2, p3))
        XCTAssertEqual(engine.advance(frame(0.2, Point(x: 0.3, y: 0.4), Point(x: 0.5, y: 0.4), Point(x: 0.7, y: 0.4))), [.systemSwipe(.right)])
        XCTAssertEqual(engine.advance(frame(0.3, p1, p2, p3)), [])
        _ = engine.advance(frame(0.4))
        _ = engine.advance(frame(0.5, p1, p2, p3, p1, p2, p3))
        XCTAssertEqual(engine.advance(frame(0.6, p1, p2, p3)), [])
        XCTAssertEqual(engine.advance(frame(0.7)), [])
    }
    func testScroll() {
        var engine = GestureEngine()
        let b = Point(x: 0.4, y: 0.3)
        _ = engine.advance(frame(0, a, b))
        let result = engine.advance(frame(0.1, Point(x: 0.2, y: 0.4), Point(x: 0.4, y: 0.4)))
        XCTAssertEqual(result.count, 1)
        guard case let .scroll(dx, dy) = result[0] else { return XCTFail("Expected scroll") }
        XCTAssertEqual(dx, 0, accuracy: 1e-10); XCTAssertEqual(dy, 0.1, accuracy: 1e-10)
    }
    func testStaggeredTwoFingerScrollNeverPressesLink() {
        for delay in [0.02, 0.06, 0.12] {
            var engine = GestureEngine()
            let first = Point(x: 0.4, y: 0.5), moved = Point(x: 0.4, y: 0.48), second = Point(x: 0.6, y: 0.48)
            var events: [GestureEvent] = []
            events += engine.advance(frame(0, first))
            events += engine.advance(frame(delay / 3, moved))
            events += engine.advance(frame(delay * 2 / 3, moved))
            events += engine.advance(frame(delay, moved, second))
            events += engine.advance(frame(delay + 0.03, Point(x: 0.4, y: 0.43), Point(x: 0.6, y: 0.43)))
            events += engine.advance(frame(delay + 0.06, Point(x: 0.4, y: 0.38), Point(x: 0.6, y: 0.38)))
            events += engine.advance(frame(delay + 0.07))
            events += engine.advance(frame(delay + 0.08))
            XCTAssertTrue(events.contains { if case .scroll = $0 { return true }; return false })
            XCTAssertFalse(events.contains { if case .buttonDown = $0 { return true }; if case .buttonUp = $0 { return true }; return false })
            guard let firstScroll = events.firstIndex(where: { if case .scroll = $0 { return true }; return false }) else { return XCTFail("Missing scroll") }
            XCTAssertFalse(events[firstScroll...].contains { if case .move = $0 { return true }; return false })
        }
    }
    func testFlickAndSlowDragHaveEqualTouchDistanceButDifferentMomentum() {
        func run(duration: Double) -> (Double, Double) {
            var engine = GestureEngine(), direct = 0.0, momentum = 0.0
            let left = Point(x: 0.3, y: 0.6), right = Point(x: 0.7, y: 0.6)
            _ = engine.advance(frame(0, left, right))
            for step in 1...10 {
                let t = duration * Double(step) / 10, y = 0.6 - 0.1 * Double(step) / 10
                for event in engine.advance(frame(t, Point(x: 0.3, y: y), Point(x: 0.7, y: y))) {
                    if case let .scroll(_, dy) = event { direct += dy }
                }
            }
            _ = engine.advance(frame(duration + 0.001))
            for step in 1...300 {
                for event in engine.advance(frame(duration + 0.001 + Double(step) * 0.01)) {
                    if case let .momentum(_, dy) = event { momentum += dy }
                }
            }
            return (direct, momentum)
        }
        let fast = run(duration: 0.1), slow = run(duration: 2.0)
        XCTAssertEqual(fast.0, -0.1, accuracy: 1e-9)
        XCTAssertEqual(slow.0, -0.1, accuracy: 1e-9)
        XCTAssertEqual(slow.1, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(abs(fast.1), abs(slow.1) + 0.1)
    }
}
