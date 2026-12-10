import XCTest
@testable import MacTouchCore

final class PanelLifecycleTests: XCTestCase {
    func testFourFingerSwipesRetainThreeFingerBehavior() {
        for count in [3, 4] {
            for (dx, dy, direction) in [(-0.1, 0.0, SwipeDirection.left), (0.1, 0.0, .right), (0.0, -0.2, .up)] {
                var engine = GestureEngine()
                func contacts(_ x: Double, _ y: Double) -> [Contact] {
                    (0..<count).map { Contact(id: $0, position: Point(x: 0.4 + Double($0) * 0.02 + x, y: 0.5 + y)) }
                }
                _ = engine.advance(TouchFrame(time: 0, contacts: contacts(0, 0), lifts: []))
                let events = engine.advance(TouchFrame(time: 0.1, contacts: contacts(dx, dy), lifts: []))
                XCTAssertTrue(events.contains(.systemSwipe(direction)))
            }
        }
    }
    func testSlowDragDeliversFingerDistanceWhileHeld() {
        var panel = PanelScroll(settings: GestureSettings()), events: [GestureEvent] = []
        for step in 0...40 {
            let time = Double(step) * 0.05
            let y = 0.5 + Double(step) * 0.001
            let pair = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
            events += panel.advance(TouchFrame(time: time, contacts: pair, lifts: []))
            events += panel.advance(TouchFrame(time: time + 0.001, contacts: pair, isTimer: true))
        }
        let distance = events.reduce(0.0) { sum, event in if case let .scroll(_, dy) = event { return sum + dy }; return sum }
        XCTAssertEqual(distance, 0.04, accuracy: 0.00001)
    }

    func testFrozenPairRightClicksAtRestButNotImmediatelyAfterScroll() {
        func tap(_ engine: inout GestureEngine, at start: Double) -> [GestureEvent] {
            let pair = [Contact(id: 0, position: Point(x: 0.4, y: 0.5)), Contact(id: 1, position: Point(x: 0.5, y: 0.5))]
            var events: [GestureEvent] = []
            for step in 0...18 {
                events += engine.advance(TouchFrame(time: start + Double(step) * 0.01, contacts: pair, lifts: []))
            }
            events += engine.advance(TouchFrame(time: start + 0.19, contacts: [], lifts: []))
            for step in 20...30 { events += engine.advance(TouchFrame(time: start + Double(step) * 0.01, contacts: [], isTimer: true)) }
            return events
        }
        var engine = GestureEngine()
        let atRest = tap(&engine, at: 0)
        XCTAssertEqual(atRest.filter { if case .buttonDown(_, 1, _) = $0 { return true }; return false }.count, 1)
        for step in 0...20 {
            let y = 0.6 - Double(step) * 0.001
            let pair = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
            _ = engine.advance(TouchFrame(time: 1 + Double(step) * 0.03, contacts: pair, lifts: []))
            _ = engine.advance(TouchFrame(time: 1.001 + Double(step) * 0.03, contacts: pair, isTimer: true))
        }
        _ = engine.advance(TouchFrame(time: 1.61, contacts: [], lifts: []))
        for step in 162...175 { _ = engine.advance(TouchFrame(time: Double(step) / 100, contacts: [], isTimer: true)) }
        let nearScroll = tap(&engine, at: 1.76)
        XCTAssertFalse(nearScroll.contains { if case .buttonDown = $0 { return true }; return false })
    }
    func testRepeatedEmptyReportsClosePinchOnce() {
        var panel = PanelScroll(settings: GestureSettings()), events: [GestureEvent] = []
        for step in 0...12 {
            let delta = Double(step) * 0.005
            let contacts = [Contact(id: 0, position: Point(x: 0.4 - delta, y: 0.5)), Contact(id: 1, position: Point(x: 0.5 + delta, y: 0.5))]
            events += panel.advance(TouchFrame(time: Double(step) * 0.01, contacts: contacts, lifts: []))
        }
        for step in 0...50 {
            let time = 0.13 + Double(step) * 0.01
            events += panel.advance(TouchFrame(time: time, contacts: [], lifts: []))
            events += panel.advance(TouchFrame(time: time + 0.001, contacts: [], isTimer: true))
        }
        XCTAssertTrue(events.contains { if case .magnify = $0 { return true }; return false })
        XCTAssertEqual(events.filter { $0 == .gestureEnd }.count, 1)
        XCTAssertFalse(panel.tracking)
    }
    func testTouchStopsAnActiveCoastImmediately() {
        var panel = PanelScroll(settings: GestureSettings()), events: [GestureEvent] = []
        for step in 0...20 {
            let time = Double(step) / 100
            let y = 0.7 - Double(step) * 0.01
            let contacts = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
            events += panel.advance(TouchFrame(time: time, contacts: contacts, lifts: []))
            events += panel.advance(TouchFrame(time: time + 0.0001, contacts: contacts, isTimer: true))
        }
        events += panel.advance(TouchFrame(time: 0.21, contacts: [], lifts: []))
        for step in 22...50 { events += panel.advance(TouchFrame(time: Double(step) / 100, contacts: [], isTimer: true)) }
        XCTAssertTrue(events.contains { if case .momentum = $0 { return true }; return false })
        let touch = [Contact(id: 0, position: Point(x: 0.4, y: 0.5))]
        let stopped = panel.advance(TouchFrame(time: 0.51, contacts: touch, lifts: []))
        XCTAssertEqual(stopped, [.momentumEnd])
        let later = panel.advance(TouchFrame(time: 0.53, contacts: touch, isTimer: true))
        XCTAssertFalse(later.contains { if case .momentum = $0 { return true }; return false })
    }
    func testShortQuickNudgeHasLimitedCoastInBothDirections() {
        func run(distance: Double, duration: Double) -> (Double, Double) {
            var panel = PanelScroll(settings: GestureSettings()), events: [GestureEvent] = []
            let steps = 20
            for step in 0...steps {
                let time = duration * Double(step) / Double(steps)
                let y = 0.6 + distance * Double(step) / Double(steps)
                let contacts = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
                events += panel.advance(TouchFrame(time: time, contacts: contacts, lifts: []))
                events += panel.advance(TouchFrame(time: time + 0.0001, contacts: contacts, isTimer: true))
            }
            events += panel.advance(TouchFrame(time: duration + 0.001, contacts: [], lifts: []))
            for step in 1...600 {
                events += panel.advance(TouchFrame(time: duration + 0.001 + Double(step) / 60, contacts: [], isTimer: true))
            }
            let direct = events.reduce(0.0) { sum, e in if case let .scroll(_, y) = e { return sum + abs(y) }; return sum }
            let coast = events.reduce(0.0) { sum, e in if case let .momentum(_, y) = e { return sum + abs(y) }; return sum }
            return (direct, coast)
        }
        for direction in [-1.0, 1.0] {
            let nudge = run(distance: direction * 0.02, duration: 0.08)
            let flick = run(distance: direction * 0.2, duration: 0.2)
            XCTAssertGreaterThan(nudge.0, 0)
            XCTAssertLessThan(nudge.1, nudge.0 * 3)
            XCTAssertGreaterThan(flick.1 / flick.0, 3.6)
        }
    }
    func testRepeatedEmptyReportsDoNotKeepReleasedScrollOpen() {
        var panel = PanelScroll(settings: GestureSettings())
        var events: [GestureEvent] = []
        for step in 0...20 {
            let time = Double(step) * 0.05
            let y = 0.7 - Double(step) * 0.002
            let contacts = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
            events += panel.advance(TouchFrame(time: time, contacts: contacts, lifts: []))
            events += panel.advance(TouchFrame(time: time + 0.001, contacts: contacts, isTimer: true))
        }
        for step in 0...100 {
            let time = 1.01 + Double(step) * 0.01
            events += panel.advance(TouchFrame(time: time, contacts: [], lifts: []))
            events += panel.advance(TouchFrame(time: time + 0.001, contacts: [], isTimer: true))
        }
        XCTAssertTrue(events.contains { if case .scroll = $0 { return true }; return false })
        XCTAssertTrue(events.contains { if case .scrollEnd = $0 { return true }; if case .momentumEnd = $0 { return true }; return false })
        XCTAssertFalse(panel.tracking)
    }
    private func fastDragThenLift(_ panel: inout PanelScroll, start: Double) -> [GestureEvent] {
        var events: [GestureEvent] = []
        for step in 0...20 {
            let time = start + Double(step) / 100
            let y = 0.7 - Double(step) * 0.01
            let contacts = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
            events += panel.advance(TouchFrame(time: time, contacts: contacts, lifts: []))
            events += panel.advance(TouchFrame(time: time + 0.0001, contacts: contacts, isTimer: true))
        }
        events += panel.advance(TouchFrame(time: start + 0.21, contacts: [], lifts: []))
        for step in 22...150 { events += panel.advance(TouchFrame(time: start + Double(step) / 100, contacts: [], isTimer: true)) }
        return events
    }
    private func zoomIn(_ panel: inout PanelScroll) {
        for step in 0...12 {
            let delta = Double(step) * 0.005
            let contacts = [Contact(id: 0, position: Point(x: 0.4 - delta, y: 0.5)), Contact(id: 1, position: Point(x: 0.5 + delta, y: 0.5))]
            _ = panel.advance(TouchFrame(time: Double(step) * 0.01, contacts: contacts, lifts: []))
        }
        for step in 0...20 {
            let time = 0.13 + Double(step) * 0.01
            _ = panel.advance(TouchFrame(time: time, contacts: [], lifts: []))
            _ = panel.advance(TouchFrame(time: time + 0.001, contacts: [], isTimer: true))
        }
    }
    func testTwoFingerDragReleasedWhileZoomedInDoesNotCoast() {
        var panel = PanelScroll(settings: GestureSettings())
        zoomIn(&panel)
        let events = fastDragThenLift(&panel, start: 1)
        XCTAssertTrue(events.contains { if case .scroll = $0 { return true }; return false }, "the drag itself still scrolls")
        XCTAssertFalse(events.contains { if case .momentum = $0 { return true }; return false })
        XCTAssertFalse(panel.engaged)
    }
    func testTwoFingerDragReleasedWhenNotZoomedStillCoasts() {
        var panel = PanelScroll(settings: GestureSettings())
        let events = fastDragThenLift(&panel, start: 1)
        XCTAssertTrue(events.contains { if case .momentum = $0 { return true }; return false })
    }
    // Intent of the next four: zoom is tracked per window from touch, trackpad and keyboard input,
    // with no time limit, so other windows and a reset view coast as usual.
    private func coasts(_ events: [GestureEvent]) -> Bool {
        events.contains { if case .momentum = $0 { return true }; return false }
    }
    func testZoomedWindowStillDoesNotCoastMinutesLater() {
        var panel = PanelScroll(settings: GestureSettings())
        zoomIn(&panel)
        XCTAssertFalse(coasts(fastDragThenLift(&panel, start: 200)))
    }
    func testAnotherWindowCoastsAndTheZoomedOneStaysStill() {
        var panel = PanelScroll(settings: GestureSettings())
        panel.zoom.window = 41
        zoomIn(&panel)
        panel.zoom.window = 42
        XCTAssertTrue(coasts(fastDragThenLift(&panel, start: 1)))
        panel.zoom.window = 41
        XCTAssertFalse(coasts(fastDragThenLift(&panel, start: 10)))
    }
    func testZoomFromKeyboardOrTrackpadStopsTheCoast() {
        for input in [ZoomInput.zoomIn, .magnify(0.3)] {
            var panel = PanelScroll(settings: GestureSettings())
            panel.zoom.note(input, window: 0)
            XCTAssertFalse(coasts(fastDragThenLift(&panel, start: 1)), "\(input)")
        }
    }
    func testResettingOrZoomingBackOutRestoresTheCoast() {
        for input in [ZoomInput.actualSize, .zoomOut, .magnify(-0.5)] {
            var panel = PanelScroll(settings: GestureSettings())
            panel.zoom.note(.zoomIn, window: 0)
            panel.zoom.note(input, window: 0)
            XCTAssertTrue(coasts(fastDragThenLift(&panel, start: 1)), "\(input)")
        }
    }
    func testMacOSScreenZoomStopsTheCoast() {
        var panel = PanelScroll(settings: GestureSettings())
        panel.zoom.screenZoomed = true
        XCTAssertFalse(coasts(fastDragThenLift(&panel, start: 1)))
    }
    func testZoomSurvivesACancelledGesture() {
        var panel = PanelScroll(settings: GestureSettings())
        zoomIn(&panel)
        _ = panel.cancel()
        let events = fastDragThenLift(&panel, start: 1)
        XCTAssertFalse(events.contains { if case .momentum = $0 { return true }; return false })
    }
    func testSqueezingAnUnzoomedViewDoesNotHideALaterZoomIn() {
        var panel = PanelScroll(settings: GestureSettings())
        for _ in 0..<5 { panel.zoom.note(.magnify(-0.5), window: 0) }
        zoomIn(&panel)
        let events = fastDragThenLift(&panel, start: 1)
        XCTAssertFalse(events.contains { if case .momentum = $0 { return true }; return false })
    }
    func testFingerLandingAfterAZoomedReleaseStopsTheRemainingScroll() {
        var panel = PanelScroll(settings: GestureSettings())
        zoomIn(&panel)
        for step in 0...20 {
            let time = 1 + Double(step) / 100
            let y = 0.7 - Double(step) * 0.01
            let contacts = [Contact(id: 0, position: Point(x: 0.4, y: y)), Contact(id: 1, position: Point(x: 0.5, y: y))]
            _ = panel.advance(TouchFrame(time: time, contacts: contacts, lifts: []))
            _ = panel.advance(TouchFrame(time: time + 0.0001, contacts: contacts, isTimer: true))
        }
        // The lift report reveals travel the panel had not shown while the fingers were down.
        var time = 1.21
        let lifted = [Contact(id: 0, position: Point(x: 0.4, y: 0.1)), Contact(id: 1, position: Point(x: 0.5, y: 0.45))]
        _ = panel.advance(TouchFrame(time: time, contacts: [], lifts: lifted))
        while panel.tracking {
            time += 0.005
            _ = panel.advance(TouchFrame(time: time, contacts: [], isTimer: true))
        }
        XCTAssertTrue(panel.engaged, "travel is still waiting to be sent when the finger lands")
        let touch = [Contact(id: 0, position: Point(x: 0.4, y: 0.5))]
        var events = panel.advance(TouchFrame(time: time + 0.001, contacts: touch, lifts: []))
        for step in 1...50 { events += panel.advance(TouchFrame(time: time + 0.001 + Double(step) / 100, contacts: touch, isTimer: true)) }
        XCTAssertFalse(events.contains { if case .scroll = $0 { return true }; return false })
    }
}
