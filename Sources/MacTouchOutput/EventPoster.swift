import ApplicationServices
import Foundation
import MacTouchCore

public enum PostingError: Error { case accessibilityRequired, unsupportedGesture, cannotCreateEvent }

/// Posts mouse and scroll events in the coordinate system of the chosen display.
/// Gesture events without a supported public posting API are explicitly rejected.
public struct EventPoster {
    public static let syntheticMarker: Int64 = 0x4d544f554348
    private static let hidSource = CGEventSource(stateID: .hidSystemState)
    public let displayBounds: CGRect
    private var heldButton: Int?
    private var gestureKind: Int64?
    private var gestureLocation = CGPoint.zero
    /// A scroll has fingers down, is in the first moments after the lift, coasts
    /// in the momentum phase, or is not running.
    private enum Wheel: Equatable { case idle, fingers, lifted(at: Double), coasting }
    private var wheel = Wheel.idle
    /// How long a coast stays in the finger phase. An AppKit scroll view ignores
    /// momentum deltas and coasts by itself from the speed the finger phase ended
    /// at, so the fast start of a coast goes out in the finger phase. Chromium
    /// holds its overscroll stretch until the finger phase ends, so it ends soon.
    static let coastHandover = 0.3
    private let now: () -> Double
    private var lastWheel = CGPoint.zero
    private var residualX = 0.0, residualY = 0.0
    private let pointerLocation: () -> CGPoint?
    private let send: (CGEvent) -> Void
    private var captureCursor = false
    private var cursorAnchor: CGPoint?
    public var isCursorCaptured: Bool { cursorAnchor != nil }
    private let trusted: () -> Bool
    public init(displayBounds: CGRect, observer: ((CGEvent) -> Void)? = nil) {
        self.init(displayBounds: displayBounds, pointerLocation: { CGEvent(source: nil)?.location },
                  send: { observer?($0); $0.post(tap: .cghidEventTap) }, trusted: { Self.accessibilityGranted })
        self.captureCursor = true
    }
    init(displayBounds: CGRect, pointerLocation: @escaping () -> CGPoint?, send: @escaping (CGEvent) -> Void,
         trusted: @escaping () -> Bool, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.displayBounds = displayBounds; self.pointerLocation = pointerLocation; self.send = send; self.trusted = trusted; self.now = now
    }
    public static var accessibilityGranted: Bool { AXIsProcessTrusted() }
    public static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    public mutating func post(_ event: GestureEvent) throws {
        guard trusted() else { throw PostingError.accessibilityRequired }
        let cgEvent: CGEvent?
        switch event {
        case .gestureLocation(let p):
            gestureLocation = location(p)
            return
        case .move(let p):
            gestureLocation = location(p)
            let type: CGEventType = heldButton == 1 ? .rightMouseDragged : (heldButton == 0 ? .leftMouseDragged : .mouseMoved)
            cgEvent = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location(p), mouseButton: heldButton == 1 ? .right : .left)
        case let .buttonDown(p, button, count), let .buttonUp(p, button, count):
            let down: Bool
            if case .buttonDown = event { down = true } else { down = false }
            let mouseButton: CGMouseButton = button == 1 ? .right : .left
            let type: CGEventType = button == 1 ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .leftMouseDown : .leftMouseUp)
            cgEvent = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location(p), mouseButton: mouseButton)
            cgEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        case let .scroll(dx, dy):
            if wheel != .idle && wheel != .fingers { try endWheel() }
            let delta = scrollDelta(dx: dx, dy: dy)
            guard delta != (0, 0) else { return }
            try postFingers(delta)
            return
        case let .momentum(dx, dy):
            let delta = scrollDelta(dx: dx, dy: dy)
            guard delta != (0, 0) else { return }
            switch wheel {
            case .idle, .fingers: try postFingers(delta); wheel = .lifted(at: now())
            case .lifted(let at) where now() - at < Self.coastHandover && !pointerMoved: try postFingers(delta); wheel = .lifted(at: at)
            case .lifted: try postWheel(phase: 4, at: lastWheel); try postWheel(delta, momentum: 1, at: lastWheel); wheel = .coasting
            case .coasting: try postWheel(delta, momentum: 2)
            }
            return
        case .scrollEnd, .momentumEnd:
            try endWheel()
            return
        case .magnify(let amount):
            try postGesture(kind: 8, value: amount)
            return
        case .systemSwipe(let direction):
            let key: CGKeyCode
            switch direction { case .left: key = 123; case .right: key = 124; case .up: key = 126; case .down: key = 125 }
            guard let modifierDown = CGEvent(keyboardEventSource: nil, virtualKey: 59, keyDown: true),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false),
                  let modifierUp = CGEvent(keyboardEventSource: nil, virtualKey: 59, keyDown: false) else { throw PostingError.cannotCreateEvent }
            modifierDown.flags = .maskControl; down.flags = .maskControl; up.flags = .maskControl; modifierUp.flags = []
            for event in [modifierDown, down, up, modifierUp] { Self.mark(event); send(event) }
            return
        case .gestureEnd:
            if let kind = gestureKind {
                guard let end = Self.gestureEvent(kind: kind, value: 0, phase: 4, location: gestureLocation) else { throw PostingError.cannotCreateEvent }
                Self.mark(end); send(end); gestureKind = nil
            }
            return
        }
        guard let cgEvent else { throw PostingError.cannotCreateEvent }
        Self.mark(cgEvent); send(cgEvent)
        switch event {
        case .buttonDown(_, let button, _): heldButton = button
        case .buttonUp: heldButton = nil
        default: break
        }
    }
    private mutating func postFingers(_ delta: (Int32, Int32)) throws {
        let start = wheel == .idle ? gestureLocation : nil
        if wheel == .idle {
            if captureCursor {
                guard let anchor = pointerLocation() else { throw PostingError.cannotCreateEvent }
                guard CGDisplayHideCursor(CGMainDisplayID()) == .success else { throw PostingError.cannotCreateEvent }
                cursorAnchor = anchor
                guard CGWarpMouseCursorPosition(gestureLocation) == .success else { restoreCursor(); throw PostingError.cannotCreateEvent }
            }
            do { try postWheel(phase: 128, at: start); try postWheel(phase: 1, at: start) }
            catch { restoreCursor(); throw error }
        }
        do { try postWheel(delta, phase: 2, at: start) }
        catch { restoreCursor(); throw error }
        wheel = .fingers
    }
    /// Ends the scroll, then posts may-begin and cancelled, as a trackpad does for
    /// a touch that scrolls nothing. Without them an AppKit scroll view keeps
    /// coasting by itself after a touch stops the page.
    private mutating func endWheel() throws {
        let was = wheel
        defer { restoreCursor() }
        wheel = .idle; residualX = 0; residualY = 0
        switch was {
        case .idle: return
        case .fingers, .lifted: try postWheel(phase: 4, at: lastWheel)
        case .coasting: try postWheel(momentum: 3)
        }
        try postWheel(phase: 128); try postWheel(phase: 8)
    }
    private mutating func restoreCursor() {
        guard let anchor = cursorAnchor else { return }
        cursorAnchor = nil
        CGWarpMouseCursorPosition(anchor)
        CGDisplayShowCursor(CGMainDisplayID())
    }
    /// A mouse moved the pointer since the last wheel event. The finger phase goes
    /// to the window under each event, so it ends where it ran and the coast
    /// carries on in the momentum phase, which stays with that window.
    private var pointerMoved: Bool {
        guard let pointer = pointerLocation() else { return false }
        return hypot(pointer.x - lastWheel.x, pointer.y - lastWheel.y) > 1
    }
    private mutating func postWheel(_ delta: (Int32, Int32) = (0, 0), phase: Int64 = 0, momentum: Int64 = 0, at place: CGPoint? = nil) throws {
        guard let event = Self.scrollEvent(x: delta.0, y: delta.1, phase: phase, momentum: momentum) else { throw PostingError.cannotCreateEvent }
        // A wheel event takes the pointer to its location, so one posted at a
        // stale location fights a mouse that moves during a long glide.
        lastWheel = place ?? pointerLocation() ?? gestureLocation
        event.location = lastWheel
        Self.mark(event); send(event)
    }
    private static func mark(_ event: CGEvent) { event.setIntegerValueField(.eventSourceUserData, value: syntheticMarker) }
    private mutating func scrollDelta(dx: Double, dy: Double) -> (Int32, Int32) {
        let x = dx * displayBounds.width + residualX, y = dy * displayBounds.height + residualY
        let ix = x.rounded(.towardZero), iy = y.rounded(.towardZero)
        residualX = x - ix; residualY = y - iy
        return (Int32(clamping: Int(ix)), Int32(clamping: Int(iy)))
    }
    public static func scrollEvent(x: Int32, y: Int32, phase: Int64, momentum: Int64) -> CGEvent? {
        guard let event = CGEvent(scrollWheelEvent2Source: hidSource, units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0) else { return nil }
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(y))
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(x))
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: Double(y) / 10)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: Double(x) / 10)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        return event
    }
    private mutating func postGesture(kind: Int64, value: Double) throws {
        if gestureKind != kind {
            guard let begin = Self.gestureEvent(kind: kind, value: 0, phase: 1, location: gestureLocation) else { throw PostingError.cannotCreateEvent }
            Self.mark(begin); send(begin); gestureKind = kind
        }
        guard let changed = Self.gestureEvent(kind: kind, value: value, phase: 2, location: gestureLocation) else { throw PostingError.cannotCreateEvent }
        Self.mark(changed); send(changed)
    }
    /// Quartz has no public gesture constructor. This macOS-specific event format
    /// is undocumented and must be checked against each supported OS release.
    public static func gestureEvent(kind: Int64, value: Double, phase: Int64, location: CGPoint) -> CGEvent? {
        guard kind == 8 || kind == 5, let event = CGEvent(source: nil),
              let type = CGEventType(rawValue: 29), let subtype = CGEventField(rawValue: 110),
              let phaseField = CGEventField(rawValue: 132),
              let valueField = CGEventField(rawValue: kind == 8 ? 113 : 114) else { return nil }
        event.type = type; event.location = location
        event.setIntegerValueField(subtype, value: kind)
        event.setIntegerValueField(phaseField, value: phase)
        event.setDoubleValueField(valueField, value: value)
        return event
    }
    private func location(_ p: Point) -> CGPoint {
        CGPoint(x: displayBounds.minX + p.x * displayBounds.width,
                y: displayBounds.minY + p.y * displayBounds.height)
    }
}
