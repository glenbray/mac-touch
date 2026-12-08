import XCTest
@testable import MacTouchCore

/// Every scroll the engine starts must be closed, whatever touches follow it.
/// An unclosed scroll looks like a finger resting on a trackpad: an application
/// holds its overscroll stretch until the next complete scroll.
final class ScrollSequenceInvariantTests: XCTestCase {
    /// Drives the engine as the app does: panel reports as they arrive, and a
    /// 60 Hz tick only while contacts are down or the engine reports pending output.
    struct Harness {
        var engine = GestureEngine()
        var contacts: [Contact] = []
        var tick = 0.0
        var scrollOpen = false
        var opened = 0
        var buttons = 0
        mutating func feed(_ frame: TouchFrame) {
            runTicks(until: frame.time)
            contacts = frame.contacts
            record(engine.advance(frame))
        }
        mutating func runTicks(until time: Double) {
            while tick < time {
                if !contacts.isEmpty || engine.hasMomentum {
                    record(engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)))
                }
                tick += 1.0 / 60
            }
        }
        private mutating func record(_ events: [GestureEvent]) {
            for event in events {
                switch event {
                case .scroll, .momentum: if !scrollOpen { opened += 1 }; scrollOpen = true
                case .scrollEnd, .momentumEnd: scrollOpen = false
                case .buttonDown: buttons += 1
                default: break
                }
            }
        }
    }
    enum Motion: CaseIterable { case reported, liftOnly, secondFrozen }
    static func pair(_ y0: Double, _ y1: Double) -> [Contact] {
        [Contact(id: 0, position: Point(x: 0.42, y: y0)), Contact(id: 1, position: Point(x: 0.52, y: y1))]
    }
    static func swipe(at start: Double, duration: Double, displacement: Double, motion: Motion) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        let steps = max(2, Int((duration * 100).rounded()))
        for step in 0..<steps {
            let progress = Double(step) / Double(steps)
            let moved = 0.6 + displacement * progress
            let contacts: [Contact]
            switch motion {
            case .reported: contacts = pair(moved, moved)
            case .liftOnly: contacts = pair(0.6, 0.6)
            case .secondFrozen: contacts = pair(moved, 0.6)
            }
            frames.append(TouchFrame(time: start + duration * progress, contacts: contacts, lifts: []))
        }
        let end = 0.6 + displacement
        let lifts = motion == .secondFrozen ? pair(end, 0.6) : pair(end, end)
        frames.append(TouchFrame(time: start + duration, contacts: [], lifts: lifts))
        frames.append(TouchFrame(time: start + duration + 0.01, contacts: [], lifts: []))
        return frames
    }
    static func frozenPair(at start: Double, duration: Double) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        let steps = max(2, Int((duration * 100).rounded()))
        for step in 0..<steps { frames.append(TouchFrame(time: start + Double(step) * 0.01, contacts: pair(0.5, 0.5), lifts: [])) }
        frames.append(TouchFrame(time: start + duration, contacts: [], lifts: pair(0.5, 0.5)))
        frames.append(TouchFrame(time: start + duration + 0.01, contacts: [], lifts: []))
        return frames
    }
    static func single(at start: Double, duration: Double) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        let contact = [Contact(id: 0, position: Point(x: 0.45, y: 0.5))]
        let steps = max(2, Int((duration * 100).rounded()))
        for step in 0..<steps { frames.append(TouchFrame(time: start + Double(step) * 0.01, contacts: contact, lifts: [])) }
        frames.append(TouchFrame(time: start + duration, contacts: [], lifts: contact))
        frames.append(TouchFrame(time: start + duration + 0.01, contacts: [], lifts: []))
        return frames
    }
    static func pinch(at start: Double, duration: Double) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        let steps = max(2, Int((duration * 100).rounded()))
        func spread(_ progress: Double) -> [Contact] {
            [Contact(id: 0, position: Point(x: 0.45 - 0.08 * progress, y: 0.5)), Contact(id: 1, position: Point(x: 0.55 + 0.08 * progress, y: 0.5))]
        }
        for step in 0..<steps { frames.append(TouchFrame(time: start + Double(step) * 0.01, contacts: spread(Double(step) / Double(steps)), lifts: [])) }
        frames.append(TouchFrame(time: start + duration, contacts: [], lifts: spread(1)))
        frames.append(TouchFrame(time: start + duration + 0.01, contacts: [], lifts: []))
        return frames
    }
    static func three(at start: Double, duration: Double) -> [TouchFrame] {
        var frames: [TouchFrame] = []
        let contacts = (0..<3).map { Contact(id: $0, position: Point(x: 0.4 + 0.08 * Double($0), y: 0.5)) }
        let steps = max(2, Int((duration * 100).rounded()))
        for step in 0..<steps { frames.append(TouchFrame(time: start + Double(step) * 0.01, contacts: contacts, lifts: [])) }
        frames.append(TouchFrame(time: start + duration, contacts: [], lifts: contacts))
        frames.append(TouchFrame(time: start + duration + 0.01, contacts: [], lifts: []))
        return frames
    }
    /// The follow-up gaps are densest just after the lift, where a release is still unresolved.
    static let gaps: [Double] = (0...30).map { Double($0) * 0.005 } + [0.2, 0.3, 0.5, 0.75]
    func testEveryScrollIsClosedWhateverFollowsIt() {
        var failures: [String] = [], cases = 0
        for motion in Motion.allCases {
            for duration in [0.08, 0.2, 0.5, 1.0] {
                for displacement in [-0.2, -0.05, 0.02, 0.2] {
                    for follow in 0..<8 {
                        for gap in Self.gaps {
                            let first = Self.swipe(at: 0.1, duration: duration, displacement: displacement, motion: motion)
                            let next = first.last!.time + gap
                            let second: [TouchFrame]
                            switch follow {
                            case 0: second = Self.frozenPair(at: next, duration: 0.12)
                            case 1: second = Self.frozenPair(at: next, duration: 0.45)
                            case 2: second = Self.single(at: next, duration: 0.1)
                            case 3: second = Self.swipe(at: next, duration: 0.2, displacement: displacement, motion: .liftOnly)
                            case 4: second = Self.swipe(at: next, duration: 0.2, displacement: -displacement, motion: .reported)
                            case 5: second = Self.pinch(at: next, duration: 0.3)
                            case 6: second = Self.three(at: next, duration: 0.2)
                            default: second = Self.single(at: next, duration: 0.6)
                            }
                            var harness = Harness()
                            for frame in first + second { harness.feed(frame) }
                            harness.runTicks(until: second.last!.time + 6)
                            cases += 1
                            if harness.scrollOpen || harness.engine.hasMomentum || harness.engine.panel.engaged {
                                failures.append("\(motion) duration=\(duration) displacement=\(displacement) follow=\(follow) gap=\(String(format: "%.4f", gap)) open=\(harness.scrollOpen) \(harness.engine.diagnosticState)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) of \(cases) sequences left a scroll open, the ticker running or the panel path engaged, e.g. \(failures.prefix(12))")
    }
    /// A swipe that landed on a coast left the panel path engaged for good, so
    /// the next one-finger tap was swallowed.
    func testTapClicksAfterASwipeThatInterruptedACoast() {
        var harness = Harness()
        let first = Self.swipe(at: 0.1, duration: 0.08, displacement: -0.2, motion: .reported)
        let second = Self.swipe(at: first.last!.time + 0.1, duration: 0.2, displacement: 0.2, motion: .reported)
        for frame in first + second { harness.feed(frame) }
        harness.runTicks(until: second.last!.time + 6)
        let tap = Self.single(at: second.last!.time + 6, duration: 0.1)
        for frame in tap { harness.feed(frame) }
        harness.runTicks(until: tap.last!.time + 1)
        XCTAssertEqual(harness.buttons, 1)
    }
    /// The same stale state let the page coast on under the next finger.
    func testTouchStopsTheCoastOfASwipeThatInterruptedACoast() {
        var harness = Harness()
        let first = Self.swipe(at: 0.1, duration: 0.08, displacement: -0.2, motion: .reported)
        let second = Self.swipe(at: first.last!.time + 0.1, duration: 0.08, displacement: -0.2, motion: .reported)
        let hold = Self.single(at: second.last!.time + 0.3, duration: 0.6)
        for frame in first + second { harness.feed(frame) }
        harness.runTicks(until: hold[0].time)
        XCTAssertTrue(harness.scrollOpen, "the second swipe should still be coasting")
        for frame in hold.prefix(20) { harness.feed(frame) }
        XCTAssertFalse(harness.scrollOpen)
        XCTAssertFalse(harness.engine.hasMomentum)
    }
    /// The sequence behind a band that stayed above a page: two fingers come
    /// back down just after a swipe lifts, before the release has resolved,
    /// and lift again without moving.
    func testPairLandingBeforeReleaseResolvesStillEndsScroll() {
        for gap in [0.06, 0.07, 0.08] {
            var harness = Harness()
            let first = Self.swipe(at: 0.1, duration: 0.5, displacement: -0.2, motion: .reported)
            let second = Self.frozenPair(at: first.last!.time + gap, duration: 0.12)
            for frame in first + second { harness.feed(frame) }
            harness.runTicks(until: second.last!.time + 2)
            XCTAssertEqual(harness.opened, 1, "gap \(gap)")
            XCTAssertFalse(harness.scrollOpen, "gap \(gap)")
            XCTAssertEqual(harness.buttons, 0, "gap \(gap)")
            XCTAssertFalse(harness.engine.hasMomentum, "gap \(gap)")
        }
    }
}
