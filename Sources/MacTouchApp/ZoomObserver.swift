import AppKit
import ApplicationServices
import MacTouchCore
import MacTouchOutput

enum ZoomObserverError: Error { case cannotCreateTap }

/// Listens, without altering anything, for trackpad pinches and zoom shortcuts, and reports each
/// with the window it went to. Nothing is stored or logged.
final class ZoomObserver {
    private let handler: (ZoomInput, UInt32) -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    init(handler: @escaping (ZoomInput, UInt32) -> Void) { self.handler = handler }
    func start() throws {
        // 29 and 30 are the system's gesture and magnify events, which CGEventType does not name.
        let types: [UInt32] = [CGEventType.keyDown.rawValue, 29, 30]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let observer = Unmanaged<ZoomObserver>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = observer.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if let input = ZoomEventReader.read(event) {
                // A shortcut goes to the focused window, a pinch to the one under the pointer.
                observer.handler(input, type == .keyDown ? WindowLookup.focusedWindow() : WindowLookup.window(at: event.location))
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { throw ZoomObserverError.cannotCreateTap }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0); self.source = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        source = nil; tap = nil
    }
    deinit { stop() }
}

/// Window numbers of ordinary app windows; 0 when there is none. Reading numbers and bounds needs
/// no screen recording permission.
enum WindowLookup {
    private static func appWindows() -> [[String: Any]] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.filter { $0[kCGWindowLayer as String] as? Int == 0 && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0 }
    }
    private static func number(_ window: [String: Any]?) -> UInt32 {
        (window?[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0
    }
    /// The frontmost window containing a point in global display coordinates.
    static func window(at point: CGPoint) -> UInt32 {
        number(appWindows().first { window in
            guard let value = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: value) else { return false }
            return bounds.contains(point)
        })
    }
    static func focusedWindow() -> UInt32 {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return 0 }
        return number(appWindows().first { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid })
    }
}

/// macOS screen zoom. There is no public call for its current factor, so this looks up the window
/// server's own and reports unzoomed if a macOS release removes it.
enum ScreenZoom {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Parameters = @convention(c) (Int32, UnsafeMutablePointer<CGPoint>, UnsafeMutablePointer<CGFloat>, UnsafeMutablePointer<Bool>) -> Int32
    static var isZoomedIn: Bool {
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(everywhere, "CGSMainConnectionID"),
              let parameters = dlsym(everywhere, "CGSGetZoomParameters") else { return false }
        var origin = CGPoint.zero, factor: CGFloat = 1, smooth = false
        let status = unsafeBitCast(parameters, to: Parameters.self)(unsafeBitCast(connection, to: Connection.self)(), &origin, &factor, &smooth)
        return status == 0 && factor > 1.01
    }
}
