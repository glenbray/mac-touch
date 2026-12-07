import AppKit
import ApplicationServices
import MacTouchCore
import MacTouchOutput

/// Opt-in short recording of input contacts and delivered mouse events, on one clock.
final class TouchDiagnostic {
    private var file: FileHandle?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init(path: String) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .leftMouseDragged, .rightMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let recorder = Unmanaged<TouchDiagnostic>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = recorder.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if type == .scrollWheel {
                recorder.write(["kind": "scroll", "uptime": ProcessInfo.processInfo.systemUptime,
                                "eventTimestampNanoseconds": event.timestamp,
                                "phase": event.getIntegerValueField(.scrollWheelEventScrollPhase),
                                "momentumPhase": event.getIntegerValueField(.scrollWheelEventMomentumPhase),
                                "x": event.location.x, "y": event.location.y,
                                "dx": event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
                                "dy": event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
                                "sourcePID": event.getIntegerValueField(.eventSourceUnixProcessID),
                                "userData": event.getIntegerValueField(.eventSourceUserData)])
            } else {
                recorder.write(["kind": "mouse", "uptime": ProcessInfo.processInfo.systemUptime,
                                "eventTimestampNanoseconds": event.timestamp, "type": type.rawValue,
                                "x": event.location.x, "y": event.location.y,
                                "clickCount": event.getIntegerValueField(.mouseEventClickState),
                                "sourcePID": event.getIntegerValueField(.eventSourceUnixProcessID),
                                "userData": event.getIntegerValueField(.eventSourceUserData)])
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            try? file?.close(); file = nil
            throw PostingError.cannotCreateEvent
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0); self.source = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        // One wall-clock reading lets a trace be lined up with what other programs logged.
        write(["kind": "clock", "uptime": ProcessInfo.processInfo.systemUptime, "wall": Date().timeIntervalSince1970])
    }
    func record(_ frame: TouchFrame) {
        write(["kind": "touch", "uptime": ProcessInfo.processInfo.systemUptime,
               "contacts": frame.contacts.map { ["id": $0.id, "x": $0.position.x, "y": $0.position.y] }])
    }
    func posted(_ event: CGEvent) {
        let current = CGEvent(source: nil)?.location ?? .zero
        write(["kind": "posted", "uptime": ProcessInfo.processInfo.systemUptime,
               "type": event.type.rawValue, "x": event.location.x, "y": event.location.y,
               "cursorX": current.x, "cursorY": current.y,
               "phase": event.getIntegerValueField(.scrollWheelEventScrollPhase),
               "momentumPhase": event.getIntegerValueField(.scrollWheelEventMomentumPhase),
               "deltaX": event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
               "deltaY": event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)])
    }
    func report(id: Int, data: Data, time: Double) {
        write(["kind": "hid-report", "uptime": ProcessInfo.processInfo.systemUptime,
               "time": time, "reportID": id, "bytes": data.map { String(format: "%02x", $0) }.joined()])
    }
    func label(_ name: String, phase: String, expected: Int) {
        write(["kind": "label", "uptime": ProcessInfo.processInfo.systemUptime,
               "name": name, "phase": phase, "expected": expected])
    }
    func transition(time: Double, before: String, after: String) {
        guard before != after else { return }
        write(["kind": "gesture-state", "uptime": ProcessInfo.processInfo.systemUptime,
               "time": time, "before": before, "after": after])
    }
    private func write(_ record: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
        data.append(10); try? file?.write(contentsOf: data)
    }
    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        try? file?.close()
    }
}
