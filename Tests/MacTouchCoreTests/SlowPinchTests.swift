import XCTest
@testable import MacTouchCore

final class SlowPinchTests: XCTestCase {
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
