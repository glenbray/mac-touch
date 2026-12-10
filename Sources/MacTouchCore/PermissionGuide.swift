import CoreGraphics
import Foundation

public enum PermissionKind: String, CaseIterable, Sendable {
    case inputMonitoring, accessibility

    public var title: String {
        switch self {
        case .inputMonitoring: return "Input Monitoring"
        case .accessibility: return "Accessibility"
        }
    }

    public var settingsURL: URL {
        let pane = self == .inputMonitoring ? "Privacy_ListenEvent" : "Privacy_Accessibility"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

public struct PermissionSnapshot: Equatable, Sendable {
    public var inputMonitoring: Bool
    public var accessibility: Bool
    public init(inputMonitoring: Bool, accessibility: Bool) {
        self.inputMonitoring = inputMonitoring; self.accessibility = accessibility
    }
    public var allGranted: Bool { inputMonitoring && accessibility }
    public func isGranted(_ kind: PermissionKind) -> Bool {
        kind == .inputMonitoring ? inputMonitoring : accessibility
    }
}

public enum PermissionStep: Equatable, Sendable {
    case grant(PermissionKind)
    case relaunch
    case finished
}

/// Decides what the permission panel should ask for next. Input Monitoring comes first,
/// then Accessibility. If Input Monitoring was missing when the guide first looked, macOS
/// may not apply the grant to the running process, so a relaunch is offered once at the end.
public struct PermissionGuide: Equatable, Sendable {
    public private(set) var sawInputMonitoringMissing = false
    public private(set) var relaunchDismissed = false
    public init() {}

    public mutating func next(_ snapshot: PermissionSnapshot) -> PermissionStep {
        if !snapshot.inputMonitoring { sawInputMonitoringMissing = true; return .grant(.inputMonitoring) }
        if !snapshot.accessibility { return .grant(.accessibility) }
        if sawInputMonitoringMissing && !relaunchDismissed { return .relaunch }
        return .finished
    }

    public mutating func dismissRelaunch() { relaunchDismissed = true }
}

public enum PermissionPanelPlacement {
    /// Frames are in AppKit screen coordinates. Prefers the right of the Settings window,
    /// then the left, then inside the screen's right edge. Always clamped to the screen.
    public static func frame(panelSize: CGSize, settings: CGRect?, screen: CGRect, gap: CGFloat = 12) -> CGRect {
        var origin: CGPoint
        if let settings {
            let y = settings.midY - panelSize.height / 2
            if settings.maxX + gap + panelSize.width <= screen.maxX { origin = CGPoint(x: settings.maxX + gap, y: y) }
            else if settings.minX - gap - panelSize.width >= screen.minX { origin = CGPoint(x: settings.minX - gap - panelSize.width, y: y) }
            else { origin = CGPoint(x: screen.maxX - panelSize.width - gap, y: y) }
        } else {
            origin = CGPoint(x: screen.maxX - panelSize.width - 40, y: screen.midY - panelSize.height / 2)
        }
        origin.x = min(max(origin.x, screen.minX), screen.maxX - panelSize.width)
        origin.y = min(max(origin.y, screen.minY), screen.maxY - panelSize.height)
        return CGRect(origin: origin, size: panelSize)
    }
}
