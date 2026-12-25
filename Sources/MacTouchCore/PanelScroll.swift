import Foundation

/// Reconstructs a two-contact gesture when a HID device supplies lift positions.
/// Output is clocked separately from reports, so a late position fix does not
/// become a single large scroll event.
struct PanelScroll {
    private struct Finger {
        var origin: Point
        var current: Point
        var firstTime: Double
        var lastSeen: Double
        var liftedAt: Double?
        var moved = false
    }
    private enum Decision { case undecided, scroll, pinch }
    private var fingers: [Int: Finger] = [:]
    private var decision: Decision = .undecided
    private(set) var tracking = false
    private var pairStart = 0.0
    private var firstTouch = 0.0
    private var lastBoth = 0.0
    private var lastActivity = 0.0
    private var emptySince: Double?
    private var lastScroll = -Double.infinity
    private var pinchConfirmations = 0
    private var firstOrigin: (Int, Point)?
    private var firstMove: Double?
    private var movedTogether = false
    private var sentInPair = Point(x: 0, y: 0)
    private var liftPinchConfirmations = 0
    private var previousDistance = 0.0
    private var unsent = Point(x: 0, y: 0)
    private var uncommitted = Point(x: 0, y: 0)
    private var represented = Point(x: 0, y: 0)
    private var coherentMotion = false
    private var velocity = Point(x: 0, y: 0)
    private var travel = TravelHistory()
    private var coast: MomentumScroll?
    var zoom = ZoomState()
    private var lastTick: Double?
    private var outputStarted = false
    private var finalizing = false
    /// This touch stopped a coast, so it is not a tap.
    private var caught = false
    private var anchor = Point(x: 0, y: 0)
    private var settings: GestureSettings
    init(settings: GestureSettings) { self.settings = settings }
    /// A scroll the system still considers open, or finger travel not yet sent.
    private var pendingOutput: Bool { outputStarted || unsent.x != 0 || unsent.y != 0 }
    var engaged: Bool { tracking || coast != nil || finalizing || caught || pendingOutput }
    var trackedFingerIDs: Set<Int> { Set(fingers.keys) }
    var diagnosticState: String { "tracking=\(tracking) decision=\(decision) coast=\(coast != nil) catch=\(caught) finalizing=\(finalizing)" }
    func inQuietPeriod(at time: Double) -> Bool { time - lastScroll < 0.5 }
    var hasMomentum: Bool { tracking || coast != nil || finalizing || pendingOutput }
    private func distance(_ p: Point) -> Double { hypot(p.x * settings.displayWidthMM, p.y * settings.displayHeightMM) }
    private func dot(_ a: Point, _ b: Point) -> Double { a.x * b.x * settings.displayWidthMM * settings.displayWidthMM + a.y * b.y * settings.displayHeightMM * settings.displayHeightMM }
    private func minus(_ a: Point, _ b: Point) -> Point { Point(x: a.x - b.x, y: a.y - b.y) }
    private func add(_ a: Point, _ b: Point) -> Point { Point(x: a.x + b.x, y: a.y + b.y) }
    private func scale(_ a: Point, _ n: Double) -> Point { Point(x: a.x * n, y: a.y * n) }

    /// `landed` is when the first finger of this touch came down, which can be before the pair was reported.
    mutating func advance(_ frame: TouchFrame, landed: Double? = nil, firstOrigin: (Int, Point)? = nil) -> [GestureEvent] {
        if frame.isTimer { return tick(frame.time, contacts: frame.contacts) }
        var events: [GestureEvent] = []
        if coast != nil && !frame.contacts.isEmpty {
            coast = nil; caught = true
            if outputStarted { outputStarted = false; events.append(.momentumEnd) }
        }
        // Zoomed releases launch no coast, so a finger landing during the final drain has nothing
        // to stop; end the scroll here instead of letting it move the view under the finger.
        if !tracking && !frame.contacts.isEmpty && zoom.isZoomedIn && (finalizing || pendingOutput) {
            unsent = Point(x: 0, y: 0); finalizing = false; caught = true
            if outputStarted { outputStarted = false; events.append(.scrollEnd) }
        }
        if !tracking && frame.contacts.count == 2 {
            tracking = true; finalizing = false; pairStart = frame.time; lastActivity = frame.time; firstTouch = landed ?? frame.time
            lastBoth = frame.time; self.firstOrigin = firstOrigin
            decision = .undecided; fingers = [:]; pinchConfirmations = 0; liftPinchConfirmations = 0
            firstMove = nil; movedTogether = false; sentInPair = Point(x: 0, y: 0); travel.start(at: frame.time - 1.0 / 60)
            uncommitted = Point(x: 0, y: 0); represented = Point(x: 0, y: 0); coherentMotion = false
            let a = frame.contacts[0].position, b = frame.contacts[1].position
            anchor = scale(add(a, b), 0.5); previousDistance = distance(minus(a, b))
            for contact in frame.contacts { fingers[contact.id] = Finger(origin: contact.position, current: contact.position, firstTime: frame.time, lastSeen: frame.time) }
            events.append(.gestureLocation(anchor))
        }
        if tracking {
            if !frame.contacts.isEmpty { emptySince = nil }
            if frame.contacts.count == 2 { lastBoth = frame.time }
            var deltas: [Point] = []
            for contact in frame.contacts {
                if var finger = fingers[contact.id] {
                    let delta = minus(contact.position, finger.current)
                    if distance(delta) > 0.00001 { finger.moved = true; deltas.append(delta) }
                    finger.current = contact.position; finger.lastSeen = frame.time; finger.liftedAt = nil
                    fingers[contact.id] = finger
                } else if fingers.count < 2 {
                    fingers[contact.id] = Finger(origin: contact.position, current: contact.position, firstTime: frame.time, lastSeen: frame.time)
                }
            }
            for contact in frame.lifts ?? [] {
                guard var finger = fingers[contact.id] else { continue }
                let delta = minus(contact.position, finger.current)
                let net = minus(finger.current, finger.origin)
                if finger.moved && distance(delta) > 0 && dot(delta, net) > 0 { deltas.append(delta); finger.current = contact.position }
                finger.liftedAt = frame.time; fingers[contact.id] = finger
            }
            // Matched motion can be delivered without a drain cap. Frozen or
            // mismatched contacts keep smoothing, and coast velocity is separate.
            if deltas.count == 2 {
                let a = distance(deltas[0]), b = distance(deltas[1])
                coherentMotion = min(a, b) >= max(a, b) * 0.5 && dot(deltas[0], deltas[1]) > 0.9 * a * b
            } else if !deltas.isEmpty { coherentMotion = false }
            if !deltas.isEmpty {
                // Use the contact with the greatest observed displacement;
                // summing whichever contacts move counts delayed catch-up twice.
                let nets = fingers.values.map { minus($0.current, $0.origin) }
                if let furthest = nets.max(by: { distance($0) < distance($1) }) {
                    let step = minus(furthest, represented)
                    uncommitted = add(uncommitted, step); represented = furthest
                    if distance(step) > 0 { travel.record(represented, at: frame.time) }
                }
                lastActivity = frame.time
                if firstMove == nil { firstMove = frame.time }
            }
            let values = Array(fingers.values)
            if values.count == 2 {
                let a = minus(values[0].current, values[0].origin), b = minus(values[1].current, values[1].origin)
                let da = distance(a), db = distance(b), big = max(da, db), small = min(da, db)
                let sameDirection = dot(a, b) > 0
                // Movement across the line joining the fingers is translation,
                // whereas an ordinary pinch moves along that line. This also
                // permits prompt scrolling when one contact remains frozen.
                let axis = minus(values[1].origin, values[0].origin)
                let axisLength = distance(axis)
                let moving = da >= db ? a : b
                let along = axisLength > 0 ? abs(dot(moving, axis)) / axisLength : distance(moving)
                let transverse = sqrt(max(0, distance(moving) * distance(moving) - along * along))
                let transverseScroll = transverse >= 0.05 && transverse > along * 2
                let distanceNow = distance(minus(values[0].current, values[1].current))
                // Small, balanced opposing movements give early evidence of a pinch.
                // An uneven pair needs more evidence: a frozen contact can jitter
                // against a moving swipe and must not turn it into a pinch.
                let separation = abs(distanceNow - previousDistance)
                let balanced = da >= 0.1 && db >= 0.1 && small >= big * 0.2 && separation >= 0.2
                let uneven = da >= 1 && db >= 1 && small >= big * 0.08 && separation >= 3
                // Keep pre-pair movement as pinch evidence only. Scroll travel still
                // starts at the first report containing both contacts.
                let early = self.firstOrigin.flatMap { id, origin -> Point? in
                    guard let finger = fingers[id] else { return nil }
                    return minus(finger.current, origin)
                }
                let partner = self.firstOrigin.flatMap { id, _ in fingers.first { $0.key != id }.map { minus($0.value.current, $0.value.origin) } }
                let earlyPinch: Bool
                if let early, let partner {
                    let e = distance(early), p = distance(partner)
                    earlyPinch = e >= 1 && p >= 1 && min(e, p) >= max(e, p) * 0.08 && separation >= 3 && dot(early, partner) < -0.85 * e * p
                } else { earlyPinch = false }
                let pinch = ((balanced || uneven) && dot(a, b) < -0.5 * da * db) || earlyPinch
                pinchConfirmations = pinch ? pinchConfirmations + 1 : 0
                // The panel can reveal the weaker finger in just two reports,
                // immediately before its partner lifts. Require nearly opposite
                // opposition and repeated evidence before accepting that case.
                let liftEvidence = da >= 1 && db >= 1 && small >= big * 0.05 && dot(a, b) < -0.85 * da * db && abs(distanceNow - previousDistance) >= 6
                liftPinchConfirmations = liftEvidence ? liftPinchConfirmations + 1 : 0
                let liftedPairPinch = frame.contacts.count == 1 && liftPinchConfirmations >= 2
                // Fingers that have travelled together are scrolling. The panel
                // re-uses a contact id for a finger that lands again, and that
                // jump back to a new place can pass for an opposing finger.
                if small >= 3 && dot(a, b) > 0.5 * da * db { movedTogether = true }
                if decision != .pinch && !movedTogether && (pinchConfirmations >= 2 || liftedPairPinch) {
                    // A delayed contact may look like translation until the
                    // opposing contact catches up. Require the same strong,
                    // repeated evidence even after scrolling has begun.
                    // The scroll sent so far was a wrong guess, so take it back.
                    if outputStarted { events += [.scroll(dx: -sentInPair.x, dy: -sentInPair.y), .scrollEnd]; outputStarted = false }
                    decision = .pinch; uncommitted = Point(x: 0, y: 0)
                    unsent = Point(x: 0, y: 0); coast = nil; finalizing = false
                }
                if decision == .undecided {
                    // Fingers that start this far apart are squeezing far more often
                    // than scrolling, and the panel can report one of them frozen for
                    // up to 0.3 s. Until then, or until a finger leaves, a partner that
                    // has not moved is no evidence of a scroll. After that it is a
                    // thumb held still while the other finger closes on it.
                    let closing = previousDistance >= 45 && distanceNow < previousDistance
                    let waited = frame.contacts.count < 2 || frame.time - (firstMove ?? frame.time) >= 0.3
                    if closing && waited && small < 1 && previousDistance - distanceNow >= 6 { decision = .pinch; uncommitted = Point(x: 0, y: 0) }
                    else if (!(closing && !waited) && (transverseScroll || (big >= 10 && small < big * 0.35))) || (big >= 10 && sameDirection) || (small >= 1.5 && sameDirection) { decision = .scroll }
                }
                if decision == .pinch {
                    let last = previousDistance
                    if last > 0 && distanceNow != last {
                        let step = (distanceNow - last) / last
                        events.append(.magnify(step)); zoom.note(.magnify(step), window: zoom.window)
                    }
                    previousDistance = distanceNow
                }
                if decision == .scroll {
                    unsent = add(unsent, uncommitted); uncommitted = Point(x: 0, y: 0)
                    let nextVelocity = travel.velocity(at: frame.time, width: settings.displayWidthMM, height: settings.displayHeightMM)
                    // Repeated frozen reports carry no new velocity evidence.
                    if !deltas.isEmpty && distance(nextVelocity) > 0 { velocity = nextVelocity }
                    lastScroll = frame.time
                }
            }
            if frame.contacts.isEmpty {
                if emptySince == nil {
                    // Fingers that rested before they left carry no momentum. A finger
                    // that only looked still shows its real travel in the lift report.
                    if frame.time - lastActivity >= 0.15 { velocity = Point(x: 0, y: 0) }
                    emptySince = frame.time; lastActivity = frame.time
                }
                // Lift-only movement can be the first evidence of a flick.
                if decision == .scroll { finalizing = true }
            }
        }
        if !tracking && frame.contacts.isEmpty { caught = false }
        return events
    }
    private mutating func tick(_ time: Double, contacts: [Contact]) -> [GestureEvent] {
        let dt = min(0.1, max(0.001, lastTick.map { time - $0 } ?? 1.0 / 60)); lastTick = time
        var events: [GestureEvent] = []
        if tracking && contacts.isEmpty && time - lastActivity >= 0.06 {
            tracking = false
            switch decision {
            case .pinch: events.append(.gestureEnd)
            case .undecided:
                // The panel often reports the second finger of a tap a few
                // frames late and drops it early, so fingers that landed
                // together need only a brief overlap. Fingers that landed
                // apart must stay down together for longer.
                let together = lastBoth - pairStart, apart = pairStart - firstTouch
                let still = fingers.values.allSatisfy { distance(minus($0.current, $0.origin)) <= settings.movementTolerance }
                if !caught && time - pairStart <= 0.31 && (together >= 0.08 || (together >= 0.02 && apart <= 0.06)) && firstTouch - lastScroll >= 0.5 && fingers.count == 2 && still {
                    events += [.move(anchor), .buttonDown(anchor, button: 1, clickCount: 1), .buttonUp(anchor, button: 1, clickCount: 1)]
                }
            case .scroll: finalizing = true
            }
            caught = false
            fingers = [:]
        }
        let distanceLeft = hypot(unsent.x * settings.displayWidthPoints, unsent.y * settings.displayHeightPoints)
        // A rounding residue is not travel; left in place it reads as pending output for ever.
        if distanceLeft <= 0.000001 { unsent = Point(x: 0, y: 0) }
        if distanceLeft > 0.000001 {
            let speed = hypot(velocity.x * settings.displayWidthPoints, velocity.y * settings.displayHeightPoints)
            let amount = coherentMotion && tracking && decision == .scroll ? distanceLeft : min(distanceLeft, max(6, speed > 0 ? speed * dt : distanceLeft / 5))
            let part = amount >= distanceLeft ? unsent : scale(unsent, amount / distanceLeft)
            unsent = amount >= distanceLeft ? Point(x: 0, y: 0) : minus(unsent, part)
            events.append(.scroll(dx: part.x, dy: part.y)); outputStarted = true; lastScroll = time
            if tracking && decision == .scroll { sentInPair = add(sentInPair, part) }
        } else if finalizing && !tracking {
            finalizing = false
            let speed = hypot(velocity.x * settings.displayWidthPoints, velocity.y * settings.displayHeightPoints)
            if speed >= settings.momentumStartSpeed && !zoom.isZoomedIn {
                // The native trackpad's first momentum samples commonly exceed
                // the final contact samples. Increase glide with swipe speed.
                let gain = 1 + min(3, max(0, (speed - settings.momentumStartSpeed) / 350))
                var launch = scale(velocity, gain)
                // A very short, quick movement can have a high instantaneous
                // velocity without intending a screen-length fling. Limit the
                // integrated coast by the observed finger travel, allowing a
                // larger multiple for a long flick than for a short nudge.
                let travel = hypot(represented.x * settings.displayWidthPoints, represented.y * settings.displayHeightPoints)
                let maximumRatio = min(8, 2 + distance(represented) / 10)
                let maximumSpeed = travel * maximumRatio * max(settings.momentumDecay, 0.001)
                let launchSpeed = hypot(launch.x * settings.displayWidthPoints, launch.y * settings.displayHeightPoints)
                if launchSpeed > maximumSpeed { launch = scale(launch, maximumSpeed / launchSpeed) }
                coast = MomentumScroll(velocityX: launch.x, velocityY: launch.y, time: time,
                                       decayPerSecond: settings.momentumDecay, minimumSpeed: settings.momentumMinimumSpeed,
                                       width: settings.displayWidthPoints, height: settings.displayHeightPoints)
            } else if outputStarted { events.append(.scrollEnd); outputStarted = false }
        } else if outputStarted && coast == nil && !(tracking && decision == .scroll) {
            // A pair that lands before a release resolves takes the gesture
            // over. Unless it scrolls too, nothing else would end the scroll,
            // and an application holds its edge stretch until the end arrives.
            events.append(.scrollEnd); outputStarted = false
        }
        if var motion = coast {
            if case let .scroll(dx, dy)? = motion.advance(to: time) { events.append(.momentum(dx: dx, dy: dy)); outputStarted = true; lastScroll = time }
            coast = motion.isFinished ? nil : motion
            if motion.isFinished && outputStarted { events.append(.momentumEnd); outputStarted = false }
        }
        return events
    }
    mutating func cancel() -> [GestureEvent] {
        let events: [GestureEvent] = outputStarted ? [.scrollEnd] : (decision == .pinch && tracking ? [.gestureEnd] : [])
        // A palm or third finger cancels the gesture, not the view's zoom.
        let kept = zoom
        self = PanelScroll(settings: settings)
        zoom = kept
        return events
    }
}
