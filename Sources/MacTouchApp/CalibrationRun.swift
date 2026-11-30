import AppKit
import MacTouchCore

/// A diagnostic contains raw device coordinates and must stay local until shared.
final class CalibrationRun {
    struct Frame: Codable { let time: Double; let uptime: Double; let contacts: [Contact] }
    struct Target: Codable {
        let normalized: Point
        let screenX: Double, screenY: Double
        var frames: [Frame] = []
        var contactID: Int?
        var median: Point?
    }
    struct Log: Codable {
        let started: Date
        let displayID: UInt32
        let displayX: Double, displayY: Double, displayWidth: Double, displayHeight: Double
        var targets: [Target]
        var result: String = "in progress"
        var fit: Calibration?
        var droppedIndex: Int?
    }
    let url: URL
    var log: Log
    init(screen: NSScreen, displayID: UInt32, points: [Point], testRun: Bool) throws {
        let directory: URL
        if testRun { directory = FileManager.default.temporaryDirectory.appendingPathComponent("mac-touch-calibration-selftests", isDirectory: true) }
        else { directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/org.mactouch.app/calibration-runs", isDirectory: true) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let timestamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        url = directory.appendingPathComponent("\(timestamp)-\(UUID().uuidString).json")
        let frame = CGDisplayBounds(displayID)
        log = Log(started: Date(), displayID: displayID, displayX: frame.minX, displayY: frame.minY,
                  displayWidth: frame.width, displayHeight: frame.height,
                  targets: points.map { Target(normalized: $0, screenX: frame.minX + $0.x * frame.width, screenY: frame.minY + $0.y * frame.height) })
        try save()
    }
    func record(_ frame: TouchFrame, target: Int) {
        guard log.targets.indices.contains(target) else { return }
        log.targets[target].frames.append(Frame(time: frame.time, uptime: ProcessInfo.processInfo.systemUptime, contacts: frame.contacts))
    }
    func finishTarget(index: Int, id: Int?, median: Point) throws {
        log.targets[index].contactID = id; log.targets[index].median = median
        try save()
    }
    func finish(result: String, fit: Calibration? = nil, droppedIndex: Int? = nil) throws {
        log.result = result; log.fit = fit; log.droppedIndex = droppedIndex
        try save()
    }
    private func save() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(log).write(to: url, options: .atomic)
    }
}
