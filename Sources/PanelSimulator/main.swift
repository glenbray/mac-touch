import Foundation
import MacTouchCore

let arguments = CommandLine.arguments
let split = arguments.firstIndex(of: "--split").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } ?? "dev"
let baseline = arguments.contains("--baseline")
let seedBase: UInt64 = split == "train" ? 101 : (split == "test" ? 601 : 201)
let scenarios = [
    Segment(name: "slow", fingers: 2, duration: 0.7, displacement: -0.20, kind: "scroll"),
    Segment(name: "medium", fingers: 2, duration: 0.32, displacement: -0.20, kind: "scroll"),
    Segment(name: "flick", fingers: 2, duration: 0.19, displacement: -0.20, kind: "scroll"),
    Segment(name: "unobservable", fingers: 2, duration: 0.18, displacement: -0.20, kind: "scroll"),
    Segment(name: "horizontal", fingers: 2, duration: 0.32, displacement: -0.20, kind: "scroll"),
    Segment(name: "pinch-one", fingers: 2, duration: 0.6, displacement: 0.14, kind: "pinch"),
    Segment(name: "horizontal-one-frozen", fingers: 2, duration: 0.6, displacement: 0.14, kind: "scroll"),
    Segment(name: "reverse", fingers: 2, duration: 0.19, displacement: 0.20, kind: "scroll"),
    Segment(name: "pinch", fingers: 2, duration: 0.6, displacement: 0.14, kind: "pinch"),
    Segment(name: "pinch-in", fingers: 2, duration: 0.6, displacement: -0.08, kind: "pinch"),
    Segment(name: "two-tap", fingers: 2, duration: 0.18, displacement: 0, kind: "two-tap"),
    Segment(name: "tap", fingers: 1, duration: 0.11, displacement: 0, kind: "tap"),
    Segment(name: "long-press", fingers: 1, duration: 0.9, displacement: 0, kind: "long"),
    Segment(name: "hold-drag", fingers: 1, duration: 0.9, displacement: 0.15, kind: "drag")
]
if arguments.contains("--prove-ambiguity") {
    var discarded = Metrics()
    let swipe = Segment(name: "unobservable", fingers: 2, duration: 0.12, displacement: -0.2, kind: "scroll")
    let tap = Segment(name: "two-tap", fingers: 2, duration: 0.12, displacement: 0, kind: "two-tap")
    let swipeReports = simulated(swipe, 777, &discarded), tapReports = simulated(tap, 777, &discarded)
    let result: [String: Any] = ["reportsIdentical": swipeReports == tapReports, "reports": swipeReports.count,
                                  "swipeTrueMovement": swipe.displacement, "tapTrueMovement": tap.displacement]
    print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
    exit(swipeReports == tapReports ? 0 : 1)
}
let descriptorURL = Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin")!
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
if arguments.contains("--prove-motion-ambiguity") {
    var discarded = Metrics()
    let pinch = scenarios.first { $0.name == "pinch-one" }!
    let swipe = scenarios.first { $0.name == "horizontal-one-frozen" }!
    let p = simulated(pinch, 777, &discarded), s = simulated(swipe, 777, &discarded)
    print(String(decoding: try JSONSerialization.data(withJSONObject: ["reportsIdentical": p == s, "reports": p.count], options: [.prettyPrinted, .sortedKeys]), as: UTF8.self))
    exit(p == s ? 0 : 1)
}
// Scenarios for driving real apps with --emit. The scored splits leave them out.
let emitOnly = [
    Segment(name: "nudge", fingers: 2, duration: 0.10, displacement: -0.025, kind: "scroll"),
    Segment(name: "nudge-down", fingers: 2, duration: 0.10, displacement: 0.025, kind: "scroll"),
    Segment(name: "overscroll", fingers: 2, duration: 0.6, displacement: 0.20, kind: "scroll")
]
if let index = arguments.firstIndex(of: "--emit"), index + 1 < arguments.count {
    var ignored = Metrics()
    // A comma-separated list plays its scenarios in order, --gap seconds apart.
    let names = (arguments.firstIndex(of: "--scenario").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } ?? "flick").split(separator: ",").map(String.init)
    let gap = arguments.firstIndex(of: "--gap").flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil } ?? 0.6
    let x = arguments.firstIndex(of: "--target-x").flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil } ?? 600
    let y = arguments.firstIndex(of: "--target-y").flatMap { $0 + 1 < arguments.count ? Double(arguments[$0 + 1]) : nil } ?? 400
    var reports: [Input] = [], start = 0.0
    for (position, name) in names.enumerated() {
        guard let scenario = (scenarios + emitOnly).first(where: { $0.name == name }) else { fputs("Unknown scenario \(name)\n", stderr); exit(2) }
        let part = shifted(simulated(scenario, 201 + UInt64(position), &ignored), by: start)
        reports += part; start = part.last!.time + gap
    }
    let file = ReplayFile(descriptor: try Data(contentsOf: descriptorURL).base64EncodedString(), reports: reports, targetX: x, targetY: y)
    try JSONEncoder().encode(file).write(to: URL(fileURLWithPath: arguments[index + 1]), options: .atomic)
    print("wrote \(file.reports.count) reports")
    exit(0)
}
let descriptor = try HIDTouchDescriptor(data: Data(contentsOf: descriptorURL))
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
var metrics = Metrics()
for seed in seedBase..<(seedBase + 20) {
    for scenario in scenarios {
        let inputs = simulated(scenario, seed, &metrics)
        var engine = GestureEngine(), contacts: [Contact] = [], emitted: [(Double, GestureEvent)] = []
        var origins: [Int: Point] = [:], observed: [Int: Point] = [:], firstEvidence: Double?
        var tick = 1.0 / 60
        for input in inputs {
            while tick < input.time {
                emitted += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60
            }
            let decoded = try descriptor.decode(reportID: 16, payload: Data(input.bytes.dropFirst()))
            if scenario.kind == "scroll" {
                for contact in decoded.contacts + decoded.lifts {
                    if let origin = origins[contact.id] {
                        let net = Point(x: contact.position.x - origin.x, y: contact.position.y - origin.y)
                        if hypot(net.x, net.y) > hypot(observed[contact.id]?.x ?? 0, observed[contact.id]?.y ?? 0) { observed[contact.id] = net }
                        if firstEvidence == nil && hypot(net.x, net.y) > 1.0 / 4095 { firstEvidence = input.time }
                    } else { origins[contact.id] = contact.position }
                }
            }
            contacts = decoded.contacts
            let frame = TouchFrame(time: input.time, contacts: contacts, lifts: baseline ? nil : decoded.lifts, scanTime: decoded.scanTime)
            emitted += engine.advance(frame).map { (input.time, $0) }
        }
        for _ in 0..<180 {
            emitted += engine.advance(TouchFrame(time: tick, contacts: [], isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60
        }
        let direct = emitted.compactMap { _, e -> Double? in if case let .scroll(x, y) = e { return scenario.name.hasPrefix("horizontal") ? x : y }; return nil }
        let glide = emitted.compactMap { _, e -> Double? in if case let .momentum(x, y) = e { return scenario.name.hasPrefix("horizontal") ? x : y }; return nil }
        let buttons = emitted.compactMap { _, e -> Int? in if case let .buttonDown(_, button, _) = e { return button }; return nil }
        let moves = emitted.contains { if case .move = $0.1 { return true }; return false }
        let magnify = emitted.contains { if case .magnify = $0.1 { return true }; return false }
        var ok = true
        if scenario.name == "unobservable" {
            // At rest a completely frozen pair is deliberately treated as a
            // right-click, even though it can also be an unobserved swipe.
            if buttons == [1] && direct.isEmpty && !magnify { metrics.acceptedInvisibleAtRest += 1 }
            else { ok = false; metrics.missing += 1 }
        } else if scenario.name == "pinch-one" {
            // The same observations can be a swipe with one frozen contact.
            if magnify && direct.isEmpty { }
            else if !magnify && emitted.contains(where: { if case .scroll = $0.1 { return true }; return false }) { metrics.acceptedOneFingerPinch += 1 }
            else { ok = false; metrics.missing += 1 }
        } else if scenario.kind == "scroll" {
            let ratio = abs(direct.reduce(0, +) / scenario.displacement); metrics.distanceRatio.append(ratio)
            if ratio < 0.8 { metrics.trueDistanceUnder80 += 1 }
            let bestObserved = observed.values.map { scenario.name.hasPrefix("horizontal") ? abs($0.x) : abs($0.y) }.max() ?? 0
            let observedRatio = bestObserved > 0 ? abs(direct.reduce(0, +)) / bestObserved : 0
            if observedRatio < 0.8 || observedRatio > 1.35 { ok = false; metrics.missing += 1 }
            if buttons.count > 0 || moves || magnify { ok = false; metrics.badInput += 1 }
            if direct.contains(where: { $0 * scenario.displacement < -0.00001 }) { ok = false; metrics.reversals += 1 }
            if !glide.isEmpty { metrics.coasts += 1 }
            if scenario.duration <= 0.32 && glide.isEmpty { ok = false; metrics.missing += 1 }
            if let maxStep = direct.map({ abs($0) }).max() {
                metrics.steps.append(maxStep)
                if maxStep > abs(scenario.displacement / scenario.duration) / 60 * 1.5 { ok = false; metrics.stepTooLarge += 1 }
            }
            let firstScroll = emitted.first { if case .scroll = $0.1 { return true }; return false }?.0
            if let firstEvidence, let firstScroll, firstScroll - firstEvidence > 1.0 / 60 + 0.0001 {
                if scenario.name.hasPrefix("horizontal") { metrics.acceptedHorizontalLate += 1 }
                else { ok = false; metrics.evidenceLate += 1 }
            }
            if scenario.duration <= 0.32, let firstGlide = glide.first {
                let release = abs(scenario.displacement / scenario.duration)
                let actual = abs(firstGlide) * 60
                // Guided trackpad flicks begin momentum faster than their
                // contact samples. Reject a lost launch or an excessive jump.
                if actual < release * 0.75 || actual > release * 4.5 { ok = false; metrics.glideMismatch += 1 }
            }
            var buckets: [Int: Int] = [:]
            for (time, event) in emitted {
                switch event {
                case .scroll, .momentum: buckets[Int((time * 60).rounded()), default: 0] += 1
                default: break
                }
            }
            if buckets.values.contains(where: { $0 > 1 }) { ok = false; metrics.refreshCollisions += 1 }
        } else if scenario.kind == "pinch" {
            // An initially frozen opposing finger is ambiguous with a scroll.
            // Scrolling may precede recognition, but observable opposing
            // movement must still produce a magnification gesture.
            if !magnify { ok = false; metrics.missing += 1 }
        }
        else if scenario.kind == "two-tap" { if buttons != [1] { ok = false; metrics.missing += 1 } }
        else if scenario.kind == "tap" { if buttons != [0] { ok = false; metrics.missing += 1 } }
        else if scenario.kind == "drag" { if buttons != [0] || !moves { ok = false; metrics.missing += 1 } }
        else if scenario.kind == "long" { if buttons != [1] { ok = false; metrics.missing += 1 } }
        if let index = arguments.firstIndex(of: "--trace"), index + 1 < arguments.count,
           scenario.name == arguments[index + 1], seed == (arguments.firstIndex(of: "--seed").flatMap { $0 + 1 < arguments.count ? UInt64(arguments[$0 + 1]) : nil } ?? seedBase) {
            fputs("\(scenario.name) seed=\(seed) evidence=\(String(describing: firstEvidence)) ratio=\(direct.reduce(0,+) / scenario.displacement)\n", stderr)
            for (time, event) in emitted { fputs("\(String(format: "%.4f", time)) \(event)\n", stderr) }
        }
        metrics.cases += 1; if ok { metrics.passed += 1 }
        if !ok { metrics.failures[scenario.name, default: 0] += 1 }
    }
    // A fresh touch catches a glide without producing a click or zoom.
    do {
        let flick = scenarios.first { $0.name == "flick" }!
        let invisible = scenarios.first { $0.name == "unobservable" }!
        let inputs = simulated(flick, seed, &metrics) + shifted(simulated(invisible, seed &+ 900, &metrics), by: 0.4)
        var engine = GestureEngine(), contacts: [Contact] = [], emitted: [(Double, GestureEvent)] = [], tick = 1.0 / 60
        for input in inputs {
            while tick < input.time { emitted += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60 }
            let decoded = try descriptor.decode(reportID: 16, payload: Data(input.bytes.dropFirst()))
            contacts = decoded.contacts
            emitted += engine.advance(TouchFrame(time: input.time, contacts: contacts, lifts: baseline ? nil : decoded.lifts, scanTime: decoded.scanTime)).map { (input.time, $0) }
        }
        for _ in 0..<60 { emitted += engine.advance(TouchFrame(time: tick, contacts: [], isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60 }
        let bad = emitted.contains { t, e in
            guard t >= 0.4 else { return false }
            if case .buttonDown = e { return true }; if case .move = e { return true }; if case .magnify = e { return true }; return false
        }
        let coastEnded = emitted.contains { t, e in (0.4...0.58).contains(t) && e == .momentumEnd }
        let coastContinued = emitted.contains { t, e in
            guard (0.41...0.58).contains(t) else { return false }
            if case .momentum = e { return true }; return false
        }
        metrics.cases += 1
        if !bad && coastEnded && !coastContinued { metrics.passed += 1 }
        else { metrics.failures["frozen-on-glide", default: 0] += 1; metrics.missing += 1; if bad { metrics.badInput += 1 } }
    }
    for (name, firstDistance) in [("repeated", -0.20), ("fast-on-slow", -0.065)] {
        let first = Segment(name: name, fingers: 2, duration: 0.30, displacement: firstDistance, kind: "scroll")
        let second = Segment(name: name, fingers: 2, duration: 0.19, displacement: -0.24, kind: "scroll")
        let inputs = simulated(first, seed, &metrics) + shifted(simulated(second, seed &+ 700, &metrics), by: 0.55)
        var engine = GestureEngine(), contacts: [Contact] = [], emitted: [(Double, GestureEvent)] = [], tick = 1.0 / 60
        for input in inputs {
            while tick < input.time { emitted += engine.advance(TouchFrame(time: tick, contacts: contacts, isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60 }
            let decoded = try descriptor.decode(reportID: 16, payload: Data(input.bytes.dropFirst()))
            contacts = decoded.contacts
            emitted += engine.advance(TouchFrame(time: input.time, contacts: contacts, lifts: baseline ? nil : decoded.lifts, scanTime: decoded.scanTime)).map { (input.time, $0) }
        }
        for _ in 0..<120 { emitted += engine.advance(TouchFrame(time: tick, contacts: [], isTimer: true)).map { (tick, $0) }; tick += 1.0 / 60 }
        let windowEvents = emitted.compactMap { t, e -> Double? in
            guard (0.55...0.80).contains(t) else { return nil }
            if case .scroll = e { return t }; if case .momentum = e { return t }; return nil
        }
        let stopped = emitted.contains { t, e in (0.55...0.80).contains(t) && (e == .scrollEnd || e == .momentumEnd) }
        let bad = emitted.contains { _, e in if case .buttonDown = e { return true }; if case .move = e { return true }; if case .magnify = e { return true }; return false }
        let before = emitted.compactMap { t, e -> Double? in
            guard (0.40..<0.55).contains(t) else { return nil }
            if case let .momentum(_, y) = e { return abs(y) }
            if case let .scroll(_, y) = e { return abs(y) }
            return nil
        }.max() ?? 0
        let after = emitted.compactMap { t, e -> Double? in
            guard (0.65..<1.2).contains(t) else { return nil }
            if case let .momentum(_, y) = e { return abs(y) }
            if case let .scroll(_, y) = e { return abs(y) }
            return nil
        }.max() ?? 0
        let faster = name == "repeated" ? after > 0 : after >= before * 1.5
        if !stopped || windowEvents.isEmpty || bad || before == 0 || !faster { metrics.missing += 1 }
        if bad { metrics.badInput += 1 }
        metrics.cases += 1
        if stopped && !windowEvents.isEmpty && !bad && before > 0 && faster { metrics.passed += 1 }
        else { metrics.failures[name, default: 0] += 1 }
    }
}
func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
let score = 100 * Double(metrics.passed) / Double(max(1, metrics.cases))
var output: [String: Any] = ["split": split, "baseline": baseline, "acceptedInvisibleAtRest": metrics.acceptedInvisibleAtRest, "acceptedOneFingerPinch": metrics.acceptedOneFingerPinch, "acceptedHorizontalLate": metrics.acceptedHorizontalLate, "trueDistanceUnder80": metrics.trueDistanceUnder80, "score": score, "cases": metrics.cases, "passed": metrics.passed, "badInput": metrics.badInput, "missing": metrics.missing, "reversals": metrics.reversals, "evidenceLate": metrics.evidenceLate, "stepTooLarge": metrics.stepTooLarge, "glideMismatch": metrics.glideMismatch, "refreshCollisions": metrics.refreshCollisions, "meanDistanceRatio": mean(metrics.distanceRatio), "meanMaximumStep": mean(metrics.steps), "coasts": metrics.coasts, "reports": metrics.reports, "meanCadenceMs": mean(metrics.cadence) * 1000, "meanHoldMs": mean(metrics.holds) * 1000, "recreations": metrics.recreations, "failures": metrics.failures]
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
let data = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
