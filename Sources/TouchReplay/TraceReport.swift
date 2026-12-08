import Foundation
import MacTouchCore

/// One touch of a recorded trace as the recogniser saw it, in the units an application receives.
struct GestureSummary: Encodable {
    var index: Int
    var start: Double
    var duration = 0.0
    var fingers = 0
    /// Origin to last known position of each contact.
    var travelMM: [Double] = []
    /// Displacement of the contact that travelled furthest, in points.
    var fingerPx: [Double] = [0, 0]
    var scrollPx: [Double] = [0, 0]
    var coastPx: [Double] = [0, 0]
    var scrollBeforeZoomPx = 0.0
    /// Product of the magnify steps: 1 is no zoom.
    var zoom = 1.0
    var zoomEvents = 0
    var zoomDelay: Double?
    var scrollDelay: Double?
    var buttons: [String] = []
    var swipes = 0
    /// The scroll was never ended and nothing was left to end it.
    var orphaned = false
    var kind = "none"
}

private struct TraceLine: Decodable { let kind: String?; let time: Double?; let reportID: Int?; let bytes: String? }
private struct TraceReport { let time: Double; let reportID: Int; let payload: Data }

/// Reads the raw reports of a `--diagnose-touch` trace, or a fixture holding only reports.
private func loadReports(_ url: URL) throws -> [TraceReport] {
    let data = try Data(contentsOf: url)
    let lines: [TraceLine]
    if data.first == UInt8(ascii: "[") { lines = try JSONDecoder().decode([TraceLine].self, from: data) }
    else { lines = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { try? JSONDecoder().decode(TraceLine.self, from: Data($0.utf8)) } }
    return lines.compactMap { line in
        guard line.kind == nil || line.kind == "hid-report", let time = line.time, let id = line.reportID, let hex = line.bytes else { return nil }
        var bytes: [UInt8] = [], index = hex.startIndex
        while let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex), let byte = UInt8(hex[index..<next], radix: 16) { bytes.append(byte); index = next }
        return TraceReport(time: time, reportID: id, payload: Data(bytes.dropFirst()))
    }.sorted { $0.time < $1.time }
}

/// Drives the recogniser as the app does: reports as they arrived, and a 60 Hz
/// tick only while contacts are down or output is pending.
func summarise(traceAt url: URL, descriptor: HIDTouchDescriptor, settings: GestureSettings, gap: Double, listing: Int? = nil) throws -> [GestureSummary] {
    let reports = try loadReports(url).filter { descriptor.accepts(reportID: $0.reportID) }
    var engine = GestureEngine(settings: settings)
    var contacts: [Contact] = [], summaries: [GestureSummary] = []
    var tracks: [Int: (origin: Point, last: Point)] = [:]
    var open = false, lastContact = 0.0
    var tick = reports.first?.time ?? 0, previous = -Double.infinity
    let width = settings.displayWidthPoints, height = settings.displayHeightPoints
    func record(_ events: [GestureEvent], at time: Double) {
        guard !summaries.isEmpty else { return }
        var summary = summaries[summaries.count - 1]
        for event in events {
            if listing == summary.index { fputs(String(format: "%.4f %@\n", time, "\(event)"), stderr) }
            switch event {
            case let .scroll(dx, dy):
                summary.scrollPx[0] += dx * width; summary.scrollPx[1] += dy * height; open = true
                if summary.scrollDelay == nil { summary.scrollDelay = time - summary.start }
                if summary.zoomEvents == 0 { summary.scrollBeforeZoomPx += hypot(dx * width, dy * height) }
            case let .momentum(dx, dy): summary.coastPx[0] += dx * width; summary.coastPx[1] += dy * height; open = true
            case .scrollEnd, .momentumEnd: open = false
            case let .magnify(amount):
                if summary.zoomEvents == 0 { summary.zoomDelay = time - summary.start }
                summary.zoom *= 1 + amount; summary.zoomEvents += 1
            case let .buttonDown(_, button, count): summary.buttons.append((button == 1 ? "right" : "left") + (count > 1 ? "x\(count)" : ""))
            case .systemSwipe: summary.swipes += 1
            default: break
            }
        }
        if open && contacts.isEmpty && !engine.hasMomentum { summary.orphaned = true }
        summaries[summaries.count - 1] = summary
    }
    func runTicks(until time: Double) {
        while tick < time {
            if !contacts.isEmpty || engine.hasMomentum { record(engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)), at: tick) }
            tick += 1.0 / 60
        }
    }
    func closeTracks() {
        guard !summaries.isEmpty else { return }
        let moved = tracks.values.map { (dx: ($0.last.x - $0.origin.x), dy: ($0.last.y - $0.origin.y)) }
        summaries[summaries.count - 1].travelMM = moved.map { hypot($0.dx * settings.displayWidthMM, $0.dy * settings.displayHeightMM) }.sorted(by: >)
        if let furthest = moved.max(by: { hypot($0.dx * width, $0.dy * height) < hypot($1.dx * width, $1.dy * height) }) {
            summaries[summaries.count - 1].fingerPx = [furthest.dx * width, furthest.dy * height]
        }
        summaries[summaries.count - 1].duration = lastContact - summaries[summaries.count - 1].start
    }
    for report in reports {
        runTicks(until: report.time)
        let decoded = try descriptor.decode(reportID: report.reportID, payload: report.payload)
        if report.time - previous >= gap, !decoded.contacts.isEmpty {
            closeTracks(); tracks = [:]
            summaries.append(GestureSummary(index: summaries.count, start: report.time))
        }
        previous = report.time
        contacts = decoded.contacts
        for contact in decoded.contacts + decoded.lifts { tracks[contact.id] = (tracks[contact.id]?.origin ?? contact.position, contact.position) }
        if !contacts.isEmpty, !summaries.isEmpty {
            lastContact = report.time
            summaries[summaries.count - 1].fingers = max(summaries[summaries.count - 1].fingers, contacts.count)
        }
        record(engine.advance(TouchFrame(time: report.time, contacts: contacts, lifts: decoded.lifts, scanTime: decoded.scanTime)), at: report.time)
    }
    contacts = []
    runTicks(until: tick + 6)
    closeTracks()
    return summaries.map { item in
        var summary = item
        if summary.zoomEvents > 0 { summary.kind = "pinch" }
        else if summary.scrollPx != [0, 0] || summary.coastPx != [0, 0] { summary.kind = "scroll" }
        else if let button = summary.buttons.first { summary.kind = button.hasPrefix("right") ? "right-click" : "click" }
        else if summary.swipes > 0 { summary.kind = "swipe" }
        return summary
    }
}

/// `touch-replay --trace FILE [--descriptor FILE] [--mm WIDTHxHEIGHT] [--gap SECONDS] [--events INDEX]`
func traceReport(_ arguments: [String]) -> Int32 {
    var options: [String: String] = [:], index = 1
    while index + 1 < arguments.count { options[arguments[index]] = arguments[index + 1]; index += 2 }
    do {
        let descriptorPath = options["--descriptor"] ?? "Sources/PanelSimulator/Fixtures/sis-descriptor.bin"
        let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: URL(fileURLWithPath: descriptorPath)))
        var settings = GestureSettings()
        if let size = options["--mm"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 { settings.displayWidthMM = size[0]; settings.displayHeightMM = size[1] }
        let summaries = try summarise(traceAt: URL(fileURLWithPath: arguments[0]), descriptor: descriptor, settings: settings, gap: options["--gap"].flatMap(Double.init) ?? 0.1, listing: options["--events"].flatMap(Int.init))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        for summary in summaries {
            var rounded = summary
            func round(_ value: Double, _ places: Double) -> Double { (value * places).rounded() / places }
            rounded.start = round(summary.start, 1000); rounded.duration = round(summary.duration, 1000)
            rounded.travelMM = summary.travelMM.map { round($0, 10) }; rounded.fingerPx = summary.fingerPx.map { round($0, 1) }
            rounded.scrollPx = summary.scrollPx.map { round($0, 1) }; rounded.coastPx = summary.coastPx.map { round($0, 1) }
            rounded.scrollBeforeZoomPx = round(summary.scrollBeforeZoomPx, 1); rounded.zoom = round(summary.zoom, 1000)
            rounded.zoomDelay = summary.zoomDelay.map { round($0, 1000) }; rounded.scrollDelay = summary.scrollDelay.map { round($0, 1000) }
            print(String(decoding: try encoder.encode(rounded), as: UTF8.self))
        }
        return 0
    } catch { fputs("Trace report failed: \(error)\n", stderr); return 1 }
}
