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
    func testSingleBadPositionBeforeLiftDoesNotStartDrag() {
        var engine = GestureEngine()
        _ = engine.advance(frame(0, a))
        XCTAssertEqual(engine.advance(frame(0.1, Point(x: 0.5, y: 0.3))), [])
        XCTAssertEqual(engine.advance(frame(0.15)), [.move(a), .buttonDown(a, button: 0, clickCount: 1), .buttonUp(a, button: 0, clickCount: 1)])
    }
    func testDragAndCancellationAlwaysReleaseButton() {
        var engine = GestureEngine()
        let b = Point(x: 0.5, y: 0.3)
        _ = engine.advance(frame(0, a))
        XCTAssertEqual(engine.advance(frame(0.1, b)), [])
        XCTAssertEqual(engine.advance(frame(0.11, b)), [.move(a), .buttonDown(a, button: 0, clickCount: 1), .move(b)])
        XCTAssertEqual(engine.cancel(), [.buttonUp(b, button: 0, clickCount: 1)])
        XCTAssertEqual(engine.cancel(), [])
    }
    func testLongPressAndTwoFingerTap() {
        var engine = GestureEngine()
        _ = engine.advance(frame(0, a))
        XCTAssertEqual(engine.advance(frame(0.7, a)), [.move(a), .buttonDown(a, button: 1, clickCount: 1), .buttonUp(a, button: 1, clickCount: 1)])
        XCTAssertEqual(engine.advance(frame(0.8)), [])
        let b = Point(x: 0.4, y: 0.3), center = Point(x: 0.30000000000000004, y: 0.3)
        _ = engine.advance(frame(1, a, b))
        XCTAssertEqual(engine.advance(frame(1.1, a)), [])
        XCTAssertEqual(engine.advance(frame(1.2)), [.move(center), .buttonDown(center, button: 1, clickCount: 1), .buttonUp(center, button: 1, clickCount: 1)])
    }
    func testPalmCancelsAndSuppressesUntilAllLift() {
        var engine = GestureEngine()
        let b = Point(x: 0.5, y: 0.3)
        _ = engine.advance(frame(0, a)); _ = engine.advance(frame(0.1, b)); _ = engine.advance(frame(0.11, b))
        XCTAssertEqual(engine.advance(TouchFrame(time: 0.2, contacts: [Contact(id: 0, position: b, isPalm: true)])), [.buttonUp(b, button: 0, clickCount: 1)])
        XCTAssertEqual(engine.advance(frame(0.3, b)), [])
        XCTAssertEqual(engine.advance(frame(0.4)), [])
    }
    func testPinchDoesNotAlsoScroll() {
        var pinch = GestureEngine()
        let left = Point(x: 0.3, y: 0.5), right = Point(x: 0.7, y: 0.5)
        _ = pinch.advance(frame(0, left, right))
        let zoom = pinch.advance(frame(0.1, Point(x: 0.2, y: 0.5), Point(x: 0.8, y: 0.5)))
        XCTAssertEqual(zoom.count, 1)
        guard case let .magnify(value) = zoom[0] else { return XCTFail("Expected magnify") }
        XCTAssertEqual(value, 0.375, accuracy: 1e-9)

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
        _ = engine.advance(frame(0.15, c))
        XCTAssertFalse(engine.hasMomentum)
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
        XCTAssertEqual(dx, 0, accuracy: 1e-10); XCTAssertEqual(dy, 0.075, accuracy: 1e-10)
    }
}
