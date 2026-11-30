import Foundation

public struct RecordedReport: Codable, Equatable {
    public let elapsedNanoseconds: UInt64
    public let reportID: UInt32
    public let data: Data
    public init(elapsedNanoseconds: UInt64, reportID: UInt32, data: Data) {
        self.elapsedNanoseconds = elapsedNanoseconds; self.reportID = reportID; self.data = data
    }
}
public struct RecordingDevice: Codable {
    public let type: String
    public let vendorID: Int
    public let productID: Int
    public let reportDescriptor: Data
}
public struct Recording {
    public let device: RecordingDevice
    public let reports: [RecordedReport]
    public init(contents: Data) throws {
        let lines = contents.split(separator: 10, omittingEmptySubsequences: true)
        guard let first = lines.first else { throw HIDDescriptorError.invalid }
        let decoder = JSONDecoder()
        device = try decoder.decode(RecordingDevice.self, from: Data(first))
        guard device.type == "device" else { throw HIDDescriptorError.invalid }
        reports = try lines.dropFirst().map { try decoder.decode(RecordedReport.self, from: Data($0)) }
        guard zip(reports, reports.dropFirst()).allSatisfy({ $0.elapsedNanoseconds <= $1.elapsedNanoseconds }) else { throw HIDDescriptorError.invalid }
    }
}

public struct TimedGestureEvent: Equatable {
    public let time: Double
    public let event: GestureEvent
}

/// Replays reports without posting OS events. The caller specifies whether the OS
/// included the report-ID byte in the captured buffer; this varies by source API.
public func replay(_ recording: Recording, reportIncludesID: Bool, settings: GestureSettings = .init()) throws -> [TimedGestureEvent] {
    let descriptor = try HIDTouchDescriptor(data: recording.device.reportDescriptor)
    var engine = GestureEngine(settings: settings), previous: TouchFrame?, output: [TimedGestureEvent] = []
    var singleStart: Double?, timerFired = false
    for report in recording.reports where descriptor.accepts(reportID: Int(report.reportID)) {
        let time = Double(report.elapsedNanoseconds) / 1_000_000_000
        if let frame = previous, frame.contacts.count == 1, let start = singleStart, !timerFired {
            // Timer-driven long press must fire even when the device sends no stationary reports.
            let deadline = start + settings.longPressDuration
            if deadline < time {
                output += engine.advance(TouchFrame(time: deadline, contacts: frame.contacts, isTimer: true)).map { TimedGestureEvent(time: deadline, event: $0) }
                timerFired = true
            }
        }
        var payload = report.data
        if reportIncludesID && report.reportID != 0 {
            guard let id = payload.first, id == report.reportID else { throw HIDDescriptorError.invalid }
            payload.removeFirst()
        }
        let frame = TouchFrame(time: time, contacts: try descriptor.contacts(reportID: Int(report.reportID), payload: payload))
        output += engine.advance(frame).map { TimedGestureEvent(time: time, event: $0) }
        if frame.contacts.count == 1 {
            if previous?.contacts.count != 1 || previous?.contacts.first?.id != frame.contacts.first?.id {
                singleStart = time; timerFired = false
            }
        } else { singleStart = nil; timerFired = false }
        previous = frame
    }
    return output
}
