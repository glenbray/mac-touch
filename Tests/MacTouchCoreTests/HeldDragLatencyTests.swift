import XCTest
@testable import MacTouchCore

final class HeldDragLatencyTests: XCTestCase {
    func testContinuousHeldDragTracksReportedPosition() {
        replay(period: 0.8)
    }

    func testFastHeldDragTracksReportedPosition() {
        replay(period: 0.25)
    }

    private func replay(period: Double) {
        var engine = GestureEngine(), delivered = 0.0, maxError = 0.0
        let amplitude = 0.14, duration = period * 4
        let fps = 60.0, reportHz = 100.0
        var nextReport = 0, nextTick = 0
        var reported = 0.0, ticks = 0
        var samples: [(Double, Double)] = []
        while Double(nextTick) / fps <= duration {
            let reportTime = Double(nextReport) / reportHz, tickTime = Double(nextTick) / fps
            if reportTime <= tickTime {
                reported = amplitude * sin(2 * .pi * reportTime / period)
                let contacts = [Contact(id: 0, position: Point(x: 0.4, y: 0.5 + reported)), Contact(id: 1, position: Point(x: 0.5, y: 0.5 + reported))]
                for event in engine.advance(TouchFrame(time: reportTime, contacts: contacts, lifts: [])) {
                    if case let .scroll(_, dy) = event { delivered += dy }
                }
                nextReport += 1
            } else {
                let contacts = [Contact(id: 0, position: Point(x: 0.4, y: 0.5 + reported)), Contact(id: 1, position: Point(x: 0.5, y: 0.5 + reported))]
                for event in engine.advance(TouchFrame(time: tickTime, contacts: contacts, isTimer: true)) {
                    if case let .scroll(_, dy) = event { delivered += dy }
                }
                maxError = max(maxError, abs(delivered - reported) * 1080)
                if tickTime >= period { samples.append((tickTime, delivered)) }
                ticks += 1; nextTick += 1
            }
        }
        let peakSpeed = amplitude * 1080 * 2 * Double.pi / period
        let delay = (0...Int(period * 500)).map { Double($0) / 1000 }.min { a, b in
            func error(_ lag: Double) -> Double {
                samples.reduce(0) { total, sample in
                    let expected = amplitude * sin(2 * .pi * (sample.0 - lag) / period)
                    return total + pow(sample.1 - expected, 2)
                }
            }
            return error(a) < error(b)
        }!
        print("HELD_DRAG period=\(period) ticks=\(ticks) max_error_px=\(maxError) equivalent_ms=\(maxError / peakSpeed * 1000) fitted_delay_ms=\(delay * 1000)")
        XCTAssertLessThan(maxError, 8, "held scroll should follow reported finger position")
    }
}
