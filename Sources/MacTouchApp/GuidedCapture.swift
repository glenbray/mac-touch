import AppKit

/// Timed labels align the raw recording with the actions shown on the panel.
final class GuidedCapture {
    struct Segment { let label: String; let instruction: String; let count: Int; let seconds: Int }
    private let segments = [
        Segment(label: "single-tap", instruction: "One finger: tap the marked line at five places", count: 5, seconds: 10),
        Segment(label: "single-drag", instruction: "One finger: drag slowly along the line; hold, then lift", count: 3, seconds: 12),
        Segment(label: "slow-up", instruction: "Two fingers: slow scroll up between the lines", count: 3, seconds: 6),
        Segment(label: "slow-down", instruction: "Two fingers: slow scroll down between the lines", count: 3, seconds: 6),
        Segment(label: "medium-up", instruction: "Two fingers: five medium swipes up", count: 5, seconds: 6),
        Segment(label: "medium-down", instruction: "Two fingers: five medium swipes down", count: 5, seconds: 6),
        Segment(label: "fast-up", instruction: "Two fingers: eight quick flicks up", count: 8, seconds: 7),
        Segment(label: "fast-down", instruction: "Two fingers: eight quick flicks down", count: 8, seconds: 7),
        Segment(label: "repeat-flick", instruction: "Flick, then flick again while it is still gliding", count: 5, seconds: 12),
        Segment(label: "catch", instruction: "Flick, then tap once to stop", count: 3, seconds: 8),
        Segment(label: "pinch-out", instruction: "Pinch out four times", count: 4, seconds: 5),
        Segment(label: "pinch-in", instruction: "Pinch in four times", count: 4, seconds: 5),
        Segment(label: "two-finger-tap", instruction: "Tap with two fingers five times", count: 5, seconds: 5),
        Segment(label: "long-press", instruction: "Long press three times", count: 3, seconds: 5),
        Segment(label: "hold-drag", instruction: "Press, hold, then drag twice", count: 2, seconds: 6),
        Segment(label: "horizontal", instruction: "Two fingers: swipe sideways four times", count: 4, seconds: 8),
        Segment(label: "trackpad-gentle", instruction: "MacBook trackpad: five gentle flicks", count: 5, seconds: 6),
        Segment(label: "trackpad-hard", instruction: "MacBook trackpad: five hard flicks", count: 5, seconds: 6)
    ]
    private let diagnostic: TouchDiagnostic
    private let window: NSWindow
    private let view: GuidedView
    private var timer: Timer?
    private var index = 0
    private var remaining = 0
    init(screen: NSScreen, diagnostic: TouchDiagnostic) {
        self.diagnostic = diagnostic
        window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        window.level = .floating; window.isOpaque = true; window.ignoresMouseEvents = true
        view = GuidedView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.autoresizingMask = [.width, .height]; window.contentView = view
    }
    func start() {
        window.orderFrontRegardless(); beginSegment()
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
    func stop() { timer?.invalidate(); timer = nil; window.orderOut(nil) }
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
