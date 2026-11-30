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
