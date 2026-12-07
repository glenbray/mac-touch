import AppKit
import ApplicationServices
import MacTouchCore
import MacTouchInput
import MacTouchOutput

final class LabView: NSView {
    var seen: [String] = []
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { seen.append("down-\(event.clickCount)") }
    override func mouseUp(with event: NSEvent) { seen.append("up-\(event.clickCount)") }
    override func scrollWheel(with event: NSEvent) { seen.append("scroll-\(event.phase.rawValue)-\(event.momentumPhase.rawValue)") }
    override func magnify(with event: NSEvent) { seen.append("magnify-\(event.phase.rawValue)") }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        "Running mac-touch self-test…".draw(at: NSPoint(x: 20, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 20)])
    }
}

final class SelfTestDelegate: NSObject, NSApplicationDelegate {
    let path: String
    let source = LiveTouchSource()
    var window: NSWindow?
    var view: LabView?
    var filter: NativeMouseFilter?
    init(path: String) { self.path = path }
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard EventPoster.accessibilityGranted, CGPreflightListenEventAccess() else {
            finish(["error": "Input Monitoring and Accessibility permissions are required."]); return
        }
        do {
            guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Profiles"),
                  let profile = try ProfileCatalog(directory: dir).match(vendorID: 1111, productID: 2073),
                  let executable = Bundle.main.executableURL else { throw LiveTouchError.notFound }
            try source.start(profile: profile, watchdogExecutable: executable)
            source.stop()
        } catch { finish(["error": "HID seize/restore failed: \(error)"]); return }
        guard let screen = NSScreen.main, let display = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            finish(["error": "No display"]); return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "mac-touch self-test"; w.center(); w.isReleasedWhenClosed = false
        let lab = LabView(frame: w.contentView!.bounds); w.contentView = lab; w.makeFirstResponder(lab)
        view = lab; window = w; w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        let center = NSPoint(x: w.frame.midX, y: w.frame.midY)
        let bounds = CGDisplayBounds(display)
        do {
            let filter = NativeMouseFilter(displayBounds: bounds)
            try filter.start(); filter.contactActive = true; self.filter = filter
        } catch { finish(["error": "Native mouse filter failed: \(error)"]); return }
        let global = CGPoint(x: bounds.minX + center.x - screen.frame.minX, y: bounds.minY + screen.frame.maxY - center.y)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            var poster = EventPoster(displayBounds: CGRect(x: global.x - 100, y: global.y - 100, width: 200, height: 200))
            func frame(_ time: Double, _ positions: Point...) -> TouchFrame {
                TouchFrame(time: time, contacts: positions.enumerated().map { Contact(id: $0.offset, position: $0.element) })
            }
            let p = Point(x: 0.5, y: 0.5), a = Point(x: 0.3, y: 0.5), b = Point(x: 0.7, y: 0.5)
            let sequences: [[TouchFrame]] = [
                [frame(0, p), frame(0.1)],
                [frame(0, a, b), frame(0.1, Point(x: 0.3, y: 0.55), Point(x: 0.7, y: 0.55)), frame(0.2)],
                [frame(0, a, b), frame(0.1, Point(x: 0.2, y: 0.5), Point(x: 0.8, y: 0.5)), frame(0.2)]
            ]
            do {
                for sequence in sequences {
                    var engine = GestureEngine()
                    for frame in sequence { for action in engine.advance(frame) { try poster.post(action) } }
                }
            }
            catch { self.finish(["error": "Posting failed: \(error)"]); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let seen = lab.seen
                let ok = seen.contains("down-1") && seen.contains("up-1") && seen.contains(where: { $0.hasPrefix("scroll-") }) && seen.contains(where: { $0.hasPrefix("magnify-") })
                self.finish(["passed": ok, "hidSeizeOpened": true, "originalMode": self.source.originalMode.map(Int.init) ?? -1, "received": seen])
            }
        }
    }
    func finish(_ result: [String: Any]) {
        filter?.stop(); filter = nil
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: path)) }
        NSApp.terminate(nil)
    }
}

final class SeizeHoldDelegate: NSObject, NSApplicationDelegate {
    let path: String
    let source = LiveTouchSource()
    init(path: String) { self.path = path }
    func applicationDidFinishLaunching(_ notification: Notification) {
        var result: [String: Any] = ["pid": ProcessInfo.processInfo.processIdentifier]
        do {
            guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Profiles"),
                  let profile = try ProfileCatalog(directory: dir).match(vendorID: 1111, productID: 2073),
                  let executable = Bundle.main.executableURL else { throw LiveTouchError.notFound }
            try source.start(profile: profile, watchdogExecutable: executable)
            result["originalMode"] = source.originalMode.map(Int.init) ?? -1
        } catch { result["error"] = String(describing: error) }
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]) { try? data.write(to: URL(fileURLWithPath: path)) }
        if result["error"] != nil { NSApp.terminate(nil) }
    }
    func applicationWillTerminate(_ notification: Notification) { source.stop() }
}

/// Exercises the real engine and poster against an AppKit scrolling view.
final class NativeScrollTestDelegate: NSObject, NSApplicationDelegate {
    let path: String
    /// Set to only record the view while a replay aimed at the window scrolls it.
    let hostSeconds: Double?
    var window: NSWindow?
    init?(arguments: [String]) {
        guard arguments.count >= 3, arguments[1] == "--native-scroll-self-test" else { return nil }
        path = arguments[2]; hostSeconds = arguments.count > 3 ? Double(arguments[3]) : nil
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        // Top left, clear of the alerts macOS puts in the middle of the screen.
        if let frame = NSScreen.main?.visibleFrame { window.setFrameTopLeftPoint(NSPoint(x: frame.minX + 40, y: frame.maxY - 40)) }
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.hasVerticalScroller = true; scroll.autoresizingMask = [.width, .height]
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 880, height: 40000))
        window.contentView = scroll; self.window = window
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 20000)); scroll.reflectScrolledClipView(scroll.contentView)
        guard let screen = window.screen, let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { exit(1) }
        let display = CGDisplayBounds(n.uint32Value)
        let center = CGPoint(x: display.minX + window.frame.midX - screen.frame.minX, y: display.minY + screen.frame.maxY - window.frame.midY)
        let before = scroll.contentView.bounds.origin.y
        if let hostSeconds {
            let start = ProcessInfo.processInfo.systemUptime
            var rows: [[Double]] = []
            write(["pid": ProcessInfo.processInfo.processIdentifier, "x": center.x, "y": center.y], to: path + ".ready.json")
            Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
                let now = ProcessInfo.processInfo.systemUptime
                rows.append([now, Double(scroll.contentView.bounds.origin.y - before)])
                guard now - start >= hostSeconds else { return }
                timer.invalidate()
                self.write(["rows": rows, "moved": rows.last?[1] ?? 0], to: self.path)
                NSApp.terminate(nil)
            }
            return
        }
        let x = (center.x - display.minX) / display.width, y = (center.y - display.minY) / display.height
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            var fingerPosted = 0.0, coastPosted = 0.0, time = 0.0
            var engine = GestureEngine(), poster = EventPoster(displayBounds: display, observer: { event in
                let dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 { coastPosted += dy } else { fingerPosted += dy }
            })
            func advance(_ contacts: [Contact], lifts: [Contact]? = nil) {
                do { for event in engine.advance(TouchFrame(time: time, contacts: contacts, isTimer: lifts == nil, lifts: lifts)) { try poster.post(event) } }
                catch { exit(1) }
            }
            func pair(_ offset: Double) -> [Contact] {
                [Contact(id: 1, position: Point(x: x - 0.03, y: y + offset)), Contact(id: 2, position: Point(x: x + 0.03, y: y + offset))]
            }
            // A panel-style flick of 0.08 of the display in 0.1 s, then real-time ticks while it coasts.
            for step in 0...10 { time = Double(step) * 0.01; advance(pair(0.04 - 0.008 * Double(step)), lifts: []) }
            time = 0.11; advance([], lifts: pair(-0.04))
            Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { timer in
                time += 1.0 / 60
                if time > 0.3 && !engine.hasMomentum {
                    timer.invalidate()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        // The view follows what is posted in the finger phase, which
                        // includes the start of the coast. It ignores momentum deltas.
                        let moved = scroll.contentView.bounds.origin.y - before
                        self.write(["moved": moved, "fingerPosted": fingerPosted, "coastPosted": coastPosted, "seconds": time,
                                    "passed": abs(moved) >= 0.95 * abs(fingerPosted) && coastPosted != 0], to: self.path)
                        NSApp.terminate(nil)
                    }
                    return
                }
                advance([])
            }
        }
    }
    private func write(_ result: [String: Any], to path: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) else { exit(1) }
        do { try data.write(to: URL(fileURLWithPath: path)) } catch { exit(1) }
    }
}
