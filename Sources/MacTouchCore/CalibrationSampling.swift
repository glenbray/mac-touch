import Foundation

/// Samples one contact through lift. Other contacts never replace the chosen finger.
public struct CalibrationSampler {
    public private(set) var contactID: Int?
    private var samples: [(Double, Point)] = []
    public init() {}
    public mutating func append(_ frame: TouchFrame) -> Bool {
        if contactID == nil, let first = frame.contacts.first { contactID = first.id }
        guard let contactID else { return false }
        guard let contact = frame.contacts.first(where: { $0.id == contactID }) else { return !samples.isEmpty }
        samples.append((frame.time, contact.position))
        return false
    }
    public var median: Point? {
        guard let first = samples.first, let last = samples.last else { return nil }
        var settled = samples.filter { $0.0 >= first.0 + 0.02 && $0.0 <= last.0 - 0.02 }
        if settled.isEmpty { settled = samples.count >= 3 ? Array(samples.dropFirst().dropLast()) : [samples[samples.count / 2]] }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted(), mid = sorted.count / 2
            return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
        }
        return Point(x: median(settled.map { $0.1.x }), y: median(settled.map { $0.1.y }))
    }
}

public enum TouchStartupPolicy {
    public static func blockedByUPDD(hidPresent: Bool, usbPresent: Bool, upddRunning: Bool) -> Bool {
        !hidPresent && usbPresent && upddRunning
    }
    public static func shouldStart(manuallyDisabled: Bool, permissionsGranted: Bool, active: Bool) -> Bool {
        !manuallyDisabled && permissionsGranted && !active
    }
    public enum DeviceAction: Equatable { case start, stop, wait }
    public static func deviceAction(present: Bool, manuallyDisabled: Bool, permissionsGranted: Bool, active: Bool) -> DeviceAction {
        if active && !present { return .stop }
        if present && shouldStart(manuallyDisabled: manuallyDisabled, permissionsGranted: permissionsGranted, active: active) { return .start }
        return .wait
    }
}
