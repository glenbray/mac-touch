import ApplicationServices
import Foundation

public enum NativeMouseFilterError: Error { case cannotCreateTap }

/// Optional fallback for systems which continue translating touch into mouse events.
/// It deliberately only filters hardware mouse events on the bound display while
/// contact is active; our own tagged events and events from other processes pass.
public final class NativeMouseFilter {
    public var contactActive = false
    public let displayBounds: CGRect
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    public init(displayBounds: CGRect) { self.displayBounds = displayBounds }
    public static func shouldSuppress(active: Bool, processID: Int64, marker: Int64, location: CGPoint, bounds: CGRect) -> Bool {
        active && processID == 0 && marker != EventPoster.syntheticMarker && bounds.contains(location)
    }
    public func start() throws {
        guard tap == nil else { return }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let filter = Unmanaged<NativeMouseFilter>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = filter.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if NativeMouseFilter.shouldSuppress(active: filter.contactActive, processID: event.getIntegerValueField(.eventSourceUnixProcessID), marker: event.getIntegerValueField(.eventSourceUserData), location: event.location, bounds: filter.displayBounds) { return nil }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { throw NativeMouseFilterError.cannotCreateTap }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0); self.source = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    public func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        source = nil; tap = nil; contactActive = false
    }
    deinit { stop() }
}
