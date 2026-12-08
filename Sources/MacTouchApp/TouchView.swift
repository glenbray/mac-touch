import AppKit
import MacTouchCore

final class TouchView: NSView {
    var contacts: [Contact] = [] { didSet { needsDisplay = true } }
    var label = "Waiting for touches" { didSet { needsDisplay = true } }
    var target: Point? { didSet { needsDisplay = true } }
    var calibrationTargets: [Point] = [] { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        label.draw(at: NSPoint(x: 20, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.labelColor])
        for other in calibrationTargets where other != target {
            let point = NSPoint(x: other.x * bounds.width, y: other.y * bounds.height)
            NSColor.secondaryLabelColor.withAlphaComponent(0.45).setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)); circle.lineWidth = 2; circle.stroke()
        }
        if let target {
            let point = NSPoint(x: target.x * bounds.width, y: target.y * bounds.height)
            NSColor.systemRed.setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: point.x - 15, y: point.y - 15, width: 30, height: 30)); circle.lineWidth = 3; circle.stroke()
        }
        for contact in contacts {
            let point = NSPoint(x: contact.position.x * bounds.width, y: contact.position.y * bounds.height)
            NSColor.systemBlue.setFill(); NSBezierPath(ovalIn: NSRect(x: point.x - 20, y: point.y - 20, width: 40, height: 40)).fill()
            "\(contact.id)".draw(at: NSPoint(x: point.x + 24, y: point.y), withAttributes: [.foregroundColor: NSColor.labelColor])
        }
    }
}
