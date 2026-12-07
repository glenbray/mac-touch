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
    private var scrollActive = false
    private var residualX = 0.0, residualY = 0.0
    private let pointerLocation: () -> CGPoint?
    private let send: (CGEvent) -> Void
    private let trusted: () -> Bool
    public init(displayBounds: CGRect, observer: ((CGEvent) -> Void)? = nil) {
        self.init(displayBounds: displayBounds, pointerLocation: { CGEvent(source: nil)?.location },
                  send: { observer?($0); $0.post(tap: .cghidEventTap) }, trusted: { Self.accessibilityGranted })
    }
    init(displayBounds: CGRect, pointerLocation: @escaping () -> CGPoint?,
         send: @escaping (CGEvent) -> Void, trusted: @escaping () -> Bool) {
        self.displayBounds = displayBounds; self.pointerLocation = pointerLocation; self.send = send; self.trusted = trusted
    }
    public static var accessibilityGranted: Bool { AXIsProcessTrusted() }
    public static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    public mutating func post(_ event: GestureEvent) throws {
        guard trusted() else { throw PostingError.accessibilityRequired }
        let cgEvent: CGEvent?
        let scrollAlreadyActive = scrollActive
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
        case let .scroll(dx, dy), let .momentum(dx, dy):
            let delta = scrollDelta(dx: dx, dy: dy)
            guard delta != (0, 0) else { return }
            if !scrollActive {
                for phase: Int64 in [128, 1] {
                    guard let start = Self.scrollEvent(x: 0, y: 0, phase: phase, momentum: 0) else { throw PostingError.cannotCreateEvent }
                    start.location = gestureLocation; Self.mark(start); send(start)
                }
            }
            cgEvent = Self.scrollEvent(x: delta.0, y: delta.1, phase: 2, momentum: 0)
            scrollActive = true
        case .scrollEnd, .momentumEnd:
            guard scrollActive else { residualX = 0; residualY = 0; return }
            cgEvent = Self.scrollEvent(x: 0, y: 0, phase: 4, momentum: 0)
            scrollActive = false; residualX = 0; residualY = 0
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
        switch event {
        case .scroll, .scrollEnd, .momentum, .momentumEnd:
            // Posting a wheel event at a stale location moves the system cursor
            // back there, preventing a mouse from moving during a long glide.
            cgEvent.location = scrollAlreadyActive ? (pointerLocation() ?? gestureLocation) : gestureLocation
        default: break
        }
        Self.mark(cgEvent); send(cgEvent)
        switch event {
        case .buttonDown(_, let button, _): heldButton = button
        case .buttonUp: heldButton = nil
        default: break
        }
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
