import Foundation
import MacTouchCore

func runCorpusCommand() throws {
if let index = arguments.firstIndex(of: "--panel-corpus"), index + 1 < arguments.count {
    var discarded = Metrics(), rows: [String] = []
    let flick = scenarios.first { $0.name == "flick" }!
    for i in 0..<35 {
        for input in simulated(flick, UInt64(1001 + i), &discarded) {
            let row: [String: Any] = ["kind": "hid-report", "reportID": 16, "time": input.time + Double(i), "bytes": input.bytes.map { String(format: "%02x", $0) }.joined()]
            rows.append(String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
        }
    }
    try (rows.joined(separator: "\n") + "\n").write(toFile: arguments[index + 1], atomically: true, encoding: .utf8)
    exit(0)
}
}

func runRealCaptureCommand() throws {
if let index = arguments.firstIndex(of: "--real"), index + 1 < arguments.count {
    struct Recorded: Decodable { let time: Double; let bytes: String; let reportID: Int }
    let rows = try JSONDecoder().decode([Recorded].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[index + 1])))
    var sessions: [[Recorded]] = []
    for row in rows {
        if let last = sessions.last?.last, row.time - last.time < 0.10 { sessions[sessions.count - 1].append(row) }
        else { sessions.append([row]) }
    }
    var summary: [[String: Any]] = []
    for (index, session) in sessions.enumerated() {
        guard let first = session.first else { continue }
        var engine = GestureEngine(), contacts: [Contact] = [], events: [(Double, GestureEvent)] = [], origins: [Int: Point] = [:], nets: [Int: Point] = [:]
        var tick = first.time + 1.0 / 60
        for row in session {
            while tick < row.time { events += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60 }
            var bytes: [UInt8] = []; var i = row.bytes.startIndex
            while i < row.bytes.endIndex { let j = row.bytes.index(i, offsetBy: 2); bytes.append(UInt8(row.bytes[i..<j], radix: 16)!); i = j }
            let decoded = try descriptor.decode(reportID: row.reportID, payload: Data(bytes.dropFirst()))
            for contact in decoded.contacts + decoded.lifts {
                if origins[contact.id] == nil { origins[contact.id] = contact.position }
                let origin = origins[contact.id]!
                nets[contact.id] = Point(x: contact.position.x - origin.x, y: contact.position.y - origin.y)
            }
            contacts = decoded.contacts
            events += engine.advance(TouchFrame(time: row.time, contacts: contacts, lifts: decoded.lifts, scanTime: decoded.scanTime)).map { (row.time, $0) }
        }
        for _ in 0..<120 { events += engine.advance(TouchFrame(time: tick, contacts: [], isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60 }
        let direct = events.compactMap { _, e -> Double? in if case let .scroll(_, y) = e { return y }; return nil }
        let coast = events.compactMap { _, e -> Double? in if case let .momentum(_, y) = e { return y }; return nil }
        let expected = nets.values.max(by: { abs($0.y) < abs($1.y) })?.y ?? 0
        let zoomTime = events.first { if case .magnify = $0.1 { return true }; return false }?.0
        let preZoom = events.filter { zoomTime == nil || $0.0 < zoomTime! }.reduce(0.0) { total, item in
            if case let .scroll(x, y) = item.1 { return total + hypot(x, y) }
            return total
        }
        summary.append(["session":index,"start":first.time,"bestFingerY":expected,"scrollY":direct.reduce(0,+),"maxStepY":direct.map(abs).max() ?? 0,"coastY":coast.reduce(0,+),"buttonCount":events.filter { if case .buttonDown = $0.1 { return true }; return false }.count,"pinchCount":events.filter { if case .magnify = $0.1 { return true }; return false }.count,"zoomLatency":zoomTime.map { $0 - first.time } ?? -1,"preZoomTravel":preZoom])
    }
    print(String(decoding: try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)); exit(0)
}
}

func addTrackpadReference(to output: inout [String: Any]) throws {
if let index = arguments.firstIndex(of: "--trackpad"), index + 1 < arguments.count {
    let text = try String(contentsOfFile: arguments[index + 1], encoding: .utf8)
    var times: [Double] = [], contact = 0, momentum = 0
    for line in text.split(separator: "\n") {
        guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              row["type"] as? Int == 22, let timestamp = row["timestampNanoseconds"] as? NSNumber,
              let fields = row["integers"] as? [String: Int] else { continue }
        times.append(timestamp.doubleValue / 1e9)
        if fields["123", default: 0] == 0 && fields["99", default: 0] == 2 { contact += 1 }
        if fields["123", default: 0] != 0 { momentum += 1 }
    }
    let intervals = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 0 && $0 < 0.05 }.sorted()
    let median = intervals.isEmpty ? 0 : intervals[intervals.count / 2]
    output["trackpadReference"] = ["scrollEvents": times.count, "contactChanges": contact, "momentumEvents": momentum,
                                    "medianIntervalMs": median * 1000, "simulatedIntervalMs": 1000.0 / 60.0,
                                    "note": "Capture does not contain physical finger paths, so matched-distance speed and glide ratios cannot be inferred."] as [String: Any]
}
}
