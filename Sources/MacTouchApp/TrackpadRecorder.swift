import AppKit
import ApplicationServices

/// Listen-only diagnostic for comparing real and synthetic gesture event fields.
final class TrackpadRecorder: NSObject, NSApplicationDelegate {
    let path: String
    var file: FileHandle?
    var tap: CFMachPort?
    var source: CFRunLoopSource?
    init(path: String) { self.path = path }
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CGPreflightListenEventAccess() else { fputs("Input Monitoring required for mac-touch.\n", stderr); exit(1) }
        guard !FileManager.default.fileExists(atPath: path), FileManager.default.createFile(atPath: path, contents: nil), let file = FileHandle(forWritingAtPath: path) else { fputs("Cannot create output; choose a new path.\n", stderr); exit(1) }
        self.file = file
        let eventTypes: [UInt32] = [CGEventType.scrollWheel.rawValue, 29, 30, 31, 32, 33]
        let mask = eventTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let recorder = Unmanaged<TrackpadRecorder>.fromOpaque(context).takeUnretainedValue()
            guard type != .tapDisabledByTimeout, type != .tapDisabledByUserInput else {
                if let tap = recorder.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            var integers: [String: Int64] = [:], doubles: [String: Double] = [:]
            for raw in 0...255 {
                guard let field = CGEventField(rawValue: UInt32(raw)) else { continue }
                integers[String(raw)] = event.getIntegerValueField(field)
                let value = event.getDoubleValueField(field)
                if value.isFinite { doubles[String(raw)] = value }
            }
            let record: [String: Any] = ["type": type.rawValue, "timestampNanoseconds": event.timestamp, "uptime": ProcessInfo.processInfo.systemUptime, "integers": integers, "doubles": doubles]
            if var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) {
                data.append(10); try? recorder.file?.write(contentsOf: data)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { fputs("Could not start event tap.\n", stderr); exit(1) }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0); self.source = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { NSApp.terminate(nil) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        try? file?.close()
    }
}
