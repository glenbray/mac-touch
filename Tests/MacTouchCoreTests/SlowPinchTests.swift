import XCTest
@testable import MacTouchCore

final class SlowPinchTests: XCTestCase {
    func testUnevenSqueezeAndSpread() {
        for duration in [0.4, 2.0] {
            for direction in [-1.0, 1.0] {
                var engine = GestureEngine(), zoom = 3.0, firstZoom: Double?, largest = 0.0, scroll = 0.0
                let steps = Int(duration * 100)
                for step in 0...steps {
                    let t = Double(step) / 100, progress = t / duration
                    let left = 0.4 - direction * 0.08 * progress, right = 0.6 + direction * 0.02 * progress
                    let contacts = [Contact(id: 0, position: Point(x: left, y: 0.5)), Contact(id: 1, position: Point(x: right, y: 0.5))]
                    for event in engine.advance(TouchFrame(time: t, contacts: contacts, lifts: [])) {
                        if case let .magnify(amount) = event { zoom *= 1 + amount; if firstZoom == nil { firstZoom = t }; largest = max(largest, abs(amount)) }
                        if case let .scroll(dx, dy) = event { scroll += hypot(dx, dy) }
                    }
                    _ = engine.advance(TouchFrame(time: t + 0.001, contacts: contacts, isTimer: true))
                }
                print("UNEVEN_PINCH duration=\(duration) direction=\(direction) first_ms=\((firstZoom ?? -1)*1000) max_step=\(largest) final=\(zoom) scroll=\(scroll)")
                XCTAssertLessThanOrEqual(firstZoom ?? .infinity, duration == 0.4 ? 0.03 : 0.05)
                XCTAssertLessThan(largest, duration == 0.4 ? 0.03 : 0.015)
                XCTAssertEqual(zoom, 3 * (1 + direction * 0.5), accuracy: 0.001)
                XCTAssertEqual(scroll, 0)
            }
        }
    }
    func testUnevenSwipeDoesNotMagnify() {
        var engine = GestureEngine(), zoomEvents = 0, scroll = 0.0
        for step in 0...100 {
            let t = Double(step) / 100
            let contacts = [Contact(id: 0, position: Point(x: 0.4, y: 0.4 + 0.10 * t)),
                            Contact(id: 1, position: Point(x: 0.6, y: 0.4 + 0.04 * t + (step % 2 == 0 ? 0.0002 : -0.0002)))]
            for event in engine.advance(TouchFrame(time: t, contacts: contacts, lifts: [])) {
                if case .magnify = event { zoomEvents += 1 }
            }
            for event in engine.advance(TouchFrame(time: t + 0.001, contacts: contacts, isTimer: true)) {
                if case let .scroll(_, dy) = event { scroll += dy }
                if case .magnify = event { zoomEvents += 1 }
            }
        }
        XCTAssertEqual(zoomEvents, 0)
        XCTAssertGreaterThan(scroll, 0.08)
    }
    func testSlowSpread() {
        var engine = GestureEngine(), zoom = 1.0
        for step in 0...200 {
            let t = Double(step) / 100
            let delta = 0.05 * t / 2
            let contacts = [Contact(id: 0, position: Point(x: 0.4 - delta, y: 0.5)), Contact(id: 1, position: Point(x: 0.6 + delta, y: 0.5))]
            for event in engine.advance(TouchFrame(time: t, contacts: contacts, lifts: [])) {
                if case let .magnify(amount) = event { zoom *= 1 + amount }
            }
            _ = engine.advance(TouchFrame(time: t + 0.001, contacts: contacts, isTimer: true))
            if step <= 20 && step % 2 == 0 || step % 20 == 0 { print("SLOW_PINCH t=\(t) separation=\(0.2 + 2 * delta) zoom=\(zoom)") }
            if step >= 5 { XCTAssertEqual(zoom, (0.2 + 2 * delta) / 0.2, accuracy: 0.00001) }
        }
    }
}
