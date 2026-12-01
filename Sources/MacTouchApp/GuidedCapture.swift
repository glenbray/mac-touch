import AppKit
import MacTouchCore

/// Timed labels align the raw recording with the actions shown on the panel.
final class GuidedCapture {
    struct Segment { let label: String; let instruction: String; let count: Int; let seconds: Int }
    private let segments = [
        Segment(label: "slow-up", instruction: "Two fingers: slow scroll up between the lines", count: 3, seconds: 8),
        Segment(label: "slow-down", instruction: "Two fingers: slow scroll down between the lines", count: 3, seconds: 8),
        Segment(label: "fast-up", instruction: "Two fingers: eight quick flicks up", count: 8, seconds: 10),
        Segment(label: "fast-down", instruction: "Two fingers: eight quick flicks down", count: 8, seconds: 10),
        Segment(label: "repeat-flick", instruction: "Flick, then flick again while it is still gliding", count: 5, seconds: 12),
        Segment(label: "pinch-out", instruction: "Pinch out four times", count: 4, seconds: 8),
        Segment(label: "pinch-in", instruction: "Pinch in four times", count: 4, seconds: 8),
        Segment(label: "two-finger-tap", instruction: "Tap with two fingers five times", count: 5, seconds: 8),
        Segment(label: "long-press", instruction: "Long press three times", count: 3, seconds: 8),
        Segment(label: "trackpad-gentle", instruction: "MacBook trackpad: five gentle flicks", count: 5, seconds: 8),
        Segment(label: "trackpad-hard", instruction: "MacBook trackpad: five hard flicks", count: 5, seconds: 8)
    ]
    private let diagnostic: TouchDiagnostic
    private let window: NSWindow
    private let view: GuidedView
    private var timer: Timer?
    private var keyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var startSignal: DispatchSourceSignal?
    private var touchStart: Double?
    private var index = 0
    private var remaining = 0
    init(screen: NSScreen, diagnostic: TouchDiagnostic) {
        self.diagnostic = diagnostic
        window = GuidedWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        window.level = .floating; window.isOpaque = true; window.ignoresMouseEvents = true
        view = GuidedView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.autoresizingMask = [.width, .height]; window.contentView = view
    }
    func start() {
        view.instruction = "Hold one finger on the display for one second to start."
        view.position = "11 steps · about 2 minutes"
        view.remaining = 0
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49, let self, self.timer == nil else { return event }
            self.beginRecording()
            return nil
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 49 else { return }
            DispatchQueue.main.async { self?.beginRecording() }
        }
        signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [weak self] in self?.beginRecording() }
        source.resume(); startSignal = source
    }
    func accept(_ frame: TouchFrame) {
        guard timer == nil else { return }
        if frame.contacts.count == 1 {
            if touchStart == nil { touchStart = frame.time }
            if let touchStart, frame.time - touchStart >= 1 { beginRecording() }
        } else { touchStart = nil }
    }
    private func beginRecording() {
        guard timer == nil else { return }
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor); self.globalKeyMonitor = nil }
        startSignal?.cancel(); startSignal = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        beginSegment()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.advance() }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private func beginSegment() {
        let segment = segments[index]; remaining = segment.seconds
        diagnostic.label(segment.label, phase: "start", expected: segment.count)
        view.instruction = segment.instruction; view.position = "\(index + 1) of \(segments.count)"; view.remaining = remaining
    }
    private func advance() {
        remaining -= 1; view.remaining = remaining
        guard remaining <= 0 else { return }
        let segment = segments[index]
        diagnostic.label(segment.label, phase: "end", expected: segment.count)
        index += 1
        guard index < segments.count else {
            timer?.invalidate(); timer = nil; window.orderOut(nil); NSApp.terminate(nil); return
        }
        beginSegment()
    }
    func stop() { timer?.invalidate(); timer = nil; if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }; if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor); self.globalKeyMonitor = nil }; startSignal?.cancel(); startSignal = nil; window.orderOut(nil) }
}

private final class GuidedWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class GuidedView: NSView {
    var instruction = "" { didSet { needsDisplay = true } }
    var position = "" { didSet { needsDisplay = true } }
    var remaining = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 28, weight: .semibold), .foregroundColor: NSColor.labelColor]
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.secondaryLabelColor]
        instruction.draw(in: NSRect(x: 30, y: bounds.midY + 50, width: bounds.width - 60, height: 100), withAttributes: title)
        "\(position)  •  \(remaining) seconds".draw(at: NSPoint(x: 30, y: bounds.midY + 10), withAttributes: body)
        NSColor.controlAccentColor.setStroke()
        for y in [bounds.height * 0.2, bounds.height * 0.8] {
            let line = NSBezierPath(); line.lineWidth = 3; line.move(to: NSPoint(x: 30, y: y)); line.line(to: NSPoint(x: bounds.width - 30, y: y)); line.stroke()
        }
    }
}
