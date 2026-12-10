/// A zoom the person made outside the touchscreen's own gestures.
public enum ZoomInput: Equatable {
    case magnify(Double)
    case zoomIn, zoomOut, actualSize
}

/// macOS cannot be asked how far a window is zoomed, so each window's zoom is estimated from the
/// input seen going to it. Zoom set through an app's own menu or buttons goes unseen. A window's
/// scale is floored at 1 because zooming out cannot pass the unzoomed view and must not hide a
/// later zoom-in. It has no time limit: a view stays zoomed for as long as it is left that way.
public struct ZoomState {
    /// The window the current two-finger gesture acts on.
    public var window: UInt32 = 0
    /// macOS screen zoom magnifies every window and, unlike a window's zoom, can be read.
    public var screenZoomed = false
    private var scales: [UInt32: Double] = [:]
    private static let zoomedMinimumScale = 1.1
    /// About one Cmd-plus step in a browser.
    private static let keyStep = 1.2
    public init() {}
    public var isZoomedIn: Bool { screenZoomed || (scales[window] ?? 1) >= Self.zoomedMinimumScale }
    public mutating func note(_ input: ZoomInput, window: UInt32) {
        let scale = scales[window] ?? 1
        let next: Double
        switch input {
        case .magnify(let step): next = scale * (1 + step)
        case .zoomIn: next = scale * Self.keyStep
        case .zoomOut: next = scale / Self.keyStep
        case .actualSize: next = 1
        }
        scales[window] = next > 1 ? next : nil
    }
}
