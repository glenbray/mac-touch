import AppKit
import MacTouchCore

/// Reads trackpad pinches and the standard zoom shortcuts out of system events.
public enum ZoomEventReader {
    /// Nil for anything else, including the pinches this app posts: the gesture engine already
    /// counted those.
    public static func read(_ event: CGEvent) -> ZoomInput? {
        guard event.getIntegerValueField(.eventSourceUserData) != EventPoster.syntheticMarker,
              let event = NSEvent(cgEvent: event) else { return nil }
        switch event.type {
        case .magnify:
            return event.magnification == 0 ? nil : .magnify(Double(event.magnification))
        case .keyDown:
            let modifiers = event.modifierFlags.intersection([.command, .control, .option])
            guard modifiers == .command else { return nil }
            switch event.charactersIgnoringModifiers {
            case "=", "+": return .zoomIn
            case "-", "_": return .zoomOut
            case "0": return .actualSize
            default: return nil
            }
        default:
            return nil
        }
    }
}
