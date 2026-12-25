import Foundation

/// Deterministic state machine. Call advance with the current contacts at timer deadlines
/// to trigger a stationary long press.
public struct GestureEngine {
    private enum Mode { case idle, single, drag, pair, three, four, multi }
    private var mode: Mode = .idle
    private var startTime = 0.0
    private var start = Point(x: 0, y: 0)
    private var last = Point(x: 0, y: 0)
    private var lastTap: (Double, Point)?
    private var trackedPair: [Contact] = []
    private var pairLastBothTime = 0.0
    private var pairBeganTime = 0.0
    private var pairDistance = 0.0
    private var pairMoved = false
    private enum PairKind { case scroll, pinch }
    private var pairKind: PairKind?
    private var pairStartDistance = 0.0
    private var filteredCenter = Point(x: 0, y: 0)
    private var filteredDistance = 0.0
    private var pairTime = 0.0
    private var swipeStart = Point(x: 0, y: 0)
    private var swipeFired = false
    private var dragID: Int?
    private var pendingMove: Point?
    private var pairInitial: [Int: Point] = [:]
    private var pairTapValid = false
    private var pendingPairTap = false
    private var scrollVelocity = Point(x: 0, y: 0)
    private var scrollSamples: [(Double, Point)] = []
    private var pendingMomentum = false
    private var momentum: MomentumScroll?
    var threeProbe: ThreeContactProbe?
    var bypassThreeProbe = false
    var panel: PanelScroll
    /// Per-window zoom. Set its `window` when a `.gestureLocation` event names where a two-finger
    /// gesture starts; a zoomed window's drag does not coast.
    public var zoom: ZoomState {
        get { panel.zoom }
        set { panel.zoom = newValue }
    }
    private var suppressSingleUntilLift = false
    private var sessionPeak = 0
    private var sessionEmptySince: Double?
    private var sessionStart = 0.0
    private var interruptedVelocity: Point?
    public var diagnosticState: String {
        "mode=\(mode) pair=\(String(describing: pairKind)) momentum=\(momentum != nil) interrupted=\(interruptedVelocity != nil) pending=\(pendingMomentum) sessionPeak=\(sessionPeak) panel={\(panel.diagnosticState)}"
    }
    public var hasMomentum: Bool { momentum != nil || panel.hasMomentum }
    private var clickCount = 1
    private var lastTime = -Double.infinity
    private var lastInputTime = -Double.infinity
    private var activeIDs: Set<Int> = []
    public var settings: GestureSettings
    public init(settings: GestureSettings = .init()) { self.settings = settings; self.panel = PanelScroll(settings: settings) }

    public mutating func advance(_ incoming: TouchFrame) -> [GestureEvent] {
        var frame = incoming
        if !bypassThreeProbe, let events = probeThirdContact(frame) { return events }
        if !frame.isTimer {
            guard frame.time >= lastInputTime else { return [] }
            lastInputTime = frame.time
            // A display tick may be slightly newer than a device scan timestamp.
            // Preserve the report rather than dropping it due to clock jitter.
            frame.time = max(frame.time, lastTime)
        }
        guard frame.time >= lastTime else { return [] }
        lastTime = frame.time
        let panelFrame = frame.lifts != nil
        if panelFrame || (frame.isTimer && sessionPeak > 0) {
            if frame.contacts.isEmpty {
                if sessionPeak > 0 && sessionEmptySince == nil { sessionEmptySince = frame.time }
                if let empty = sessionEmptySince, frame.time - empty >= 0.06 { sessionPeak = 0; sessionEmptySince = nil }
            } else {
                if let empty = sessionEmptySince, frame.time - empty >= 0.06 { sessionPeak = 0 }
                sessionEmptySince = nil
                if sessionPeak == 0 { sessionStart = frame.time }
                sessionPeak = max(sessionPeak, frame.contacts.count)
            }
        }
        // Palms and larger gestures must bypass the two-contact panel path.
        if frame.contacts.contains(where: \.isPalm) {
            let events = cancel(); mode = .multi; sessionPeak = max(sessionPeak, 3)
            return events
        }
        if panel.engaged && frame.contacts.count >= 3 {
            let events = panel.cancel(); mode = .idle
            return events + advance(frame)
        }
        if sessionPeak <= 2 && ((frame.isTimer && (panel.engaged || sessionPeak == 2)) || (panelFrame && (panel.engaged || sessionPeak == 2))) {
            if frame.contacts.count == 2 { suppressSingleUntilLift = false }
            let firstOrigin: (Int, Point)? = !panel.engaged && mode == .single ? dragID.map { ($0, start) } : nil
            let reset = !panel.engaged && frame.contacts.count == 2 ? cancel() : []
            // PanelScroll suppresses ambiguous frozen pairs during and shortly
            // after scrolling, but permits a deliberate two-finger tap at rest.
            return reset + panel.advance(frame, landed: sessionStart, firstOrigin: firstOrigin)
        }
        if frame.lifts != nil && frame.contacts.count == 1 && mode == .idle && panel.inQuietPeriod(at: frame.time) { suppressSingleUntilLift = true }
        if suppressSingleUntilLift {
            if frame.contacts.isEmpty && !frame.isTimer { suppressSingleUntilLift = false }
            return []
        }
        var touches = frame.contacts.sorted { $0.id < $1.id }
        if mode == .pair && trackedPair.count == 2 {
            if touches.count == 2 {
                let direct = distanceMM(trackedPair[0].position, touches[0].position) + distanceMM(trackedPair[1].position, touches[1].position)
                let crossed = distanceMM(trackedPair[0].position, touches[1].position) + distanceMM(trackedPair[1].position, touches[0].position)
                if crossed < direct { touches.swapAt(0, 1) }
                for index in 0..<2 { touches[index].id = trackedPair[index].id }
                trackedPair = touches; pairLastBothTime = frame.time
            } else if touches.count == 1 {
                let index = distanceMM(trackedPair[0].position, touches[0].position) <= distanceMM(trackedPair[1].position, touches[0].position) ? 0 : 1
                touches[0].id = trackedPair[index].id
                if frame.time - pairLastBothTime <= 0.08 {
                    let other = 1 - index
                    let delta = Point(x: touches[0].position.x - trackedPair[index].position.x, y: touches[0].position.y - trackedPair[index].position.y)
                    let predicted = Contact(id: trackedPair[other].id, position: Point(x: trackedPair[other].position.x + delta.x, y: trackedPair[other].position.y + delta.y))
                    var pair = trackedPair; pair[index] = touches[0]; pair[other] = predicted
                    trackedPair = pair; touches = pair
                }
            }
        }
        if mode == .drag, frame.contacts.count <= 5, let dragID, let original = touches.first(where: { $0.id == dragID }) {
            touches = [original]
        }
        if touches.isEmpty, mode == .idle, var motion = momentum {
            let event = motion.advance(to: frame.time)
            momentum = motion.isFinished ? nil : motion
            var output: [GestureEvent] = []
            if case let .scroll(dx, dy)? = event { output.append(.momentum(dx: dx, dy: dy)) }
            if motion.isFinished { output.append(.momentumEnd) }
            return output
        }
        if !touches.isEmpty, var motion = momentum {
            _ = motion.advance(to: frame.time)
            interruptedVelocity = motion.velocity
            momentum = nil; mode = .idle; activeIDs = []; pendingPairTap = false
        }
        let ids = Set(touches.map(\.id))
        // A replaced contact cannot continue a held button or become a tap.
        if !activeIDs.isEmpty && !ids.isEmpty && activeIDs.isDisjoint(with: ids) {
            let events = cancel(); mode = .multi; activeIDs = ids
            return events
        }
        activeIDs = ids
        if mode == .multi {
            if touches.isEmpty {
                mode = .idle
                if pendingPairTap && pairTapValid && frame.time - startTime <= min(settings.twoFingerTapMaximumDuration, 0.25) && pairLastBothTime - pairBeganTime >= 0.08 {
                    pendingPairTap = false
                    return [.move(last), .buttonDown(last, button: 1, clickCount: 1), .buttonUp(last, button: 1, clickCount: 1)]
                }
                pendingPairTap = false
                let wasScrolling = pendingMomentum
                beginMomentum(at: frame.time)
                if wasScrolling && momentum == nil { return [.scrollEnd] }
            } else if let one = touches.first, let origin = pairInitial[one.id], distanceMM(origin, one.position) > 3 { pairTapValid = false }
            return []
        }
        if touches.count > 5 {
            let events = cancel(); mode = .multi
            lastTap = nil
            return events
        }
        if touches.count == 3 || touches.count == 4 {
            let count = Double(touches.count)
            let center = Point(x: touches.map(\.position.x).reduce(0, +) / count, y: touches.map(\.position.y).reduce(0, +) / count)
            let swipeMode: Mode = touches.count == 3 ? .three : .four
            if mode != swipeMode {
                let events = cancel(); mode = swipeMode; activeIDs = ids
                startTime = frame.time; swipeStart = center; swipeFired = false
                return events
            }
            let dx = (center.x - swipeStart.x) * settings.displayWidthMM
            let dy = (center.y - swipeStart.y) * settings.displayHeightMM
            guard !swipeFired, frame.time - startTime <= settings.threeFingerSwipeDuration else { return [] }
            if abs(dx) >= settings.threeFingerSwipeMM && abs(dx) >= 1.5 * abs(dy) {
                swipeFired = true; return [.systemSwipe(dx < 0 ? .left : .right)]
            }
            if abs(dy) >= settings.threeFingerSwipeMM && abs(dy) >= 1.5 * abs(dx) {
                swipeFired = true; return [.systemSwipe(dy < 0 ? .up : .down)]
            }
            return []
        }
        if touches.count > 4 || ((mode == .three || mode == .four) && !touches.isEmpty) {
            let events = cancel(); mode = .multi
            return events
        }
        if touches.isEmpty {
            var events: [GestureEvent] = []
            if interruptedVelocity != nil && mode != .pair {
                interruptedVelocity = nil; mode = .idle; activeIDs = []
                return [.momentumEnd]
            }
            switch mode {
            case .single where pendingMove != nil:
                // Too quick to be a drag. It is usually a two-finger flick
                // with one finger unreported, and a press and release here
                // would click or select whatever lies under it.
                lastTap = nil; pendingMove = nil
            case .single where frame.time - startTime >= settings.longPressDuration:
                events = [.move(last), .buttonDown(last, button: 1, clickCount: 1), .buttonUp(last, button: 1, clickCount: 1)]
                lastTap = nil
            case .single where frame.time - startTime <= settings.tapMaximumDuration && distanceMM(start, last) <= settings.movementTolerance:
                let count = lastTap.map { frame.time - $0.0 <= settings.doubleTapInterval && distanceMM($0.1, last) <= settings.doubleTapDistance ? 2 : 1 } ?? 1
                let clickPoint = count == 2 ? (lastTap?.1 ?? last) : last
                events = [.move(clickPoint), .buttonDown(clickPoint, button: 0, clickCount: count), .buttonUp(clickPoint, button: 0, clickCount: count)]
                lastTap = count == 2 ? nil : (frame.time, last)
            case .drag: events = [.buttonUp(last, button: 0, clickCount: clickCount)]; lastTap = nil
            case .pair where pairKind == .pinch: events = [.gestureEnd]
            case .pair where pairKind == .scroll: break
            case .pair where !pairMoved && pairTapValid && frame.time - startTime <= min(settings.twoFingerTapMaximumDuration, 0.25) && pairLastBothTime - pairBeganTime >= 0.08:
                events = [.move(last), .buttonDown(last, button: 1, clickCount: 1), .buttonUp(last, button: 1, clickCount: 1)]; lastTap = nil
            default: break
            }
            if mode == .pair && pairKind == .scroll { pendingMomentum = true }
            mode = .idle
            let wasScrolling = pendingMomentum
            beginMomentum(at: frame.time)
            if wasScrolling && momentum == nil { events.append(.scrollEnd) }
            return events
        }
        if touches.count == 2 {
            let a = touches[0].position, b = touches[1].position
            let rawCenter = Point(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let rawDistance = distanceMM(a, b)
            if mode != .pair {
                let center = rawCenter, distance = rawDistance
                filteredCenter = center; filteredDistance = distance
                let firstTime = mode == .single ? startTime : frame.time
                let continuing = interruptedVelocity != nil
                let events = continuing ? [] : cancel()
                mode = .pair; activeIDs = ids; startTime = firstTime; start = center; last = center
                trackedPair = touches; pairLastBothTime = frame.time; pairBeganTime = frame.time
                pairInitial = Dictionary(uniqueKeysWithValues: touches.map { ($0.id, $0.position) }); pairTapValid = true; pendingPairTap = false
                pairDistance = distance; pairStartDistance = distance; pairTime = frame.time; scrollVelocity = Point(x: 0, y: 0); scrollSamples = [(frame.time, center)]; pendingMomentum = false; pairMoved = continuing; pairKind = continuing ? .scroll : nil; lastTap = nil
                return events + [.gestureLocation(center)]
            }
            let alpha = min(1, max(0.01, settings.multiTouchSmoothing))
            filteredCenter = Point(x: filteredCenter.x + alpha * (rawCenter.x - filteredCenter.x), y: filteredCenter.y + alpha * (rawCenter.y - filteredCenter.y))
            filteredDistance += alpha * (rawDistance - filteredDistance)
            // Smooth only the gesture decision; delivered deltas follow the raw
            // contacts so the final fraction of a swipe is never lost on lift.
            let center = rawCenter, distance = rawDistance
            if touches.contains(where: { contact in pairInitial[contact.id].map { distanceMM($0, contact.position) > 3 } ?? true }) { pairTapValid = false }
            var events: [GestureEvent] = []
            let dx = center.x - last.x, dy = center.y - last.y
            let scale = distance - pairDistance
            if pairKind == nil {
                let centerTravel = distanceMM(start, filteredCenter)
                let separationTravel = abs(filteredDistance - pairStartDistance)
                // An uneven pinch can move the centroid well before the pinch
                // threshold. Wait for separation to resolve that ambiguity.
                let separating = separationTravel > centerTravel * 1.4
                if separating && separationTravel >= settings.pinchThreshold {
                    pairKind = .pinch
                } else if !separating && centerTravel >= settings.scrollThreshold {
                    pairKind = .scroll
                }
            }
            if let kind = pairKind {
                pairMoved = true
                switch kind {
                case .scroll:
                    if dx != 0 || dy != 0 {
                        events.append(.scroll(dx: dx, dy: dy))
                        scrollSamples.append((frame.time, center))
                        while scrollSamples.count > 2 && scrollSamples[1].0 < frame.time - 0.08 { scrollSamples.removeFirst() }
                        if let first = scrollSamples.first, frame.time > first.0 {
                            let dt = frame.time - first.0
                            scrollVelocity = Point(x: (center.x - first.1.x) / dt, y: (center.y - first.1.y) / dt)
                            pairTime = frame.time
                        }
                    }
                case .pinch:
                    if pairDistance > 0 && scale != 0 { events.append(.magnify(scale / pairDistance)); zoom.note(.magnify(scale / pairDistance), window: zoom.window) }
                }
                last = center; pairDistance = distance
            }
            return events
        }
        let point = touches[0].position
        switch mode {
        case .idle:
            mode = .single; dragID = touches[0].id; pendingMove = nil; startTime = frame.time; start = point; last = point
            return []
        case .single:
            if interruptedVelocity != nil { last = point; return [] }
            if !frame.isTimer && distanceMM(start, point) > settings.movementTolerance {
                pendingMove = point
            } else if !frame.isTimer && pendingMove != nil {
                pendingMove = point
            } else if !frame.isTimer && pendingMove == nil {
                last = point
            }
            if let pendingMove, frame.time - startTime >= settings.secondFingerGracePeriod {
                last = pendingMove; mode = .drag; clickCount = 1; lastTap = nil; self.pendingMove = nil
                return [.move(start), .buttonDown(start, button: 0, clickCount: 1), .move(pendingMove)]
            }
        case .drag: last = point; return [.move(point)]
        case .pair:
            // Finish on the first lift; suppress the remaining finger until all lift.
            mode = .multi
            pendingMomentum = pairKind == .scroll
            if pairKind == .pinch { return [.gestureEnd] }
            if pairKind == .scroll { return [] }
            pendingPairTap = !pairMoved && pairTapValid && frame.time - startTime <= settings.twoFingerTapMaximumDuration
        default: break
        }
        return []
    }
    func distanceMM(_ a: Point, _ b: Point) -> Double {
        hypot((a.x - b.x) * settings.displayWidthMM, (a.y - b.y) * settings.displayHeightMM)
    }
    private mutating func beginMomentum(at time: Double) {
        defer { pendingMomentum = false; interruptedVelocity = nil }
        guard pendingMomentum, !zoom.isZoomedIn, time - pairTime <= settings.momentumReleaseWindow,
              hypot(scrollVelocity.x * settings.displayWidthPoints, scrollVelocity.y * settings.displayHeightPoints) >= settings.momentumStartSpeed else { return }
        var velocity = scrollVelocity
        if let previous = interruptedVelocity, previous.x * velocity.x + previous.y * velocity.y > 0 {
            velocity = Point(x: velocity.x + previous.x, y: velocity.y + previous.y)
        }
        momentum = MomentumScroll(velocityX: velocity.x, velocityY: velocity.y, time: time,
                                  decayPerSecond: settings.momentumDecay, minimumSpeed: settings.momentumMinimumSpeed,
                                  width: settings.displayWidthPoints, height: settings.displayHeightPoints)
    }
    public mutating func cancel() -> [GestureEvent] {
        threeProbe = nil
        let events: [GestureEvent]
        if mode == .drag { events = [.buttonUp(last, button: 0, clickCount: clickCount)] }
        else if mode == .pair && pairKind == .pinch { events = [.gestureEnd] }
        else if (mode == .pair && pairKind == .scroll) || (mode == .multi && pendingMomentum) { events = [.scrollEnd] }
        else if momentum != nil || interruptedVelocity != nil { events = [.momentumEnd] }
        else { events = [] }
        mode = .idle; lastTap = nil; activeIDs = []; momentum = nil; interruptedVelocity = nil; pendingMomentum = false; pendingPairTap = false
        return events + (panel.engaged ? panel.cancel() : [])
    }
}
