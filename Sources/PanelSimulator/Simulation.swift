import Foundation
import MacTouchCore

// Fixed seeds make the panel artefacts and scoring reproducible across builds.
struct Generator {
    var state: UInt64
    mutating func random() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double(state >> 11) / Double(UInt64(1) << 53) }
}
struct Input: Codable, Equatable { let time: Double; let bytes: [UInt8] }
struct ReplayFile: Codable { let descriptor: String; let reports: [Input]; let targetX: Double; let targetY: Double }
struct Segment {
    let name: String
    let fingers: Int
    let duration: Double
    let displacement: Double
    let kind: String
}
struct Metrics {
    var cases = 0, passed = 0, badInput = 0, missing = 0, reversals = 0
    var distanceRatio: [Double] = [], steps: [Double] = [], coasts = 0, reports = 0
    var cadence: [Double] = [], holds: [Double] = [], recreations = 0
    var failures: [String: Int] = [:]
    var evidenceLate = 0, falseJumps = 0, glideMismatch = 0, refreshCollisions = 0
    var acceptedInvisibleAtRest = 0, acceptedOneFingerPinch = 0, acceptedHorizontalLate = 0, trueDistanceUnder80 = 0
}
/// How fast a coast may start, as a multiple of the finger's true speed: not a
/// lost launch, not an excessive jump. Guided trackpad flicks begin momentum
/// faster than their contact samples. The coast is capped by the travel the
/// panel showed, so a flick it half hides starts at 0.72 of the finger's speed.
let launchBounds = 0.7...4.5
func raw(_ t: Double, _ contacts: [(Int, Bool, Point)]) -> Input {
    var bytes = [UInt8](repeating: 0, count: 64); bytes[0] = 16
    for (slot, item) in contacts.prefix(10).enumerated() {
        let index = 1 + slot * 6
        let x = Int((min(1, max(0, item.2.x)) * 4095).rounded()), y = Int((min(1, max(0, item.2.y)) * 4095).rounded())
        bytes[index] = item.1 ? 1 : 0; bytes[index + 1] = UInt8(item.0)
        bytes[index + 2] = UInt8(x & 255); bytes[index + 3] = UInt8(x >> 8)
        bytes[index + 4] = UInt8(y & 255); bytes[index + 5] = UInt8(y >> 8)
    }
    bytes[61] = UInt8(min(contacts.count, 10))
    let scan = Int((t * 10000).rounded()) & 65535
    bytes[62] = UInt8(scan & 255); bytes[63] = UInt8(scan >> 8)
    return Input(time: t, bytes: bytes)
}
func simulated(_ segment: Segment, _ seed: UInt64, _ metrics: inout Metrics) -> [Input] {
    var rng = Generator(state: seed), time = 0.0, last = 0.0, output: [Input] = []
    var hold = (0..<segment.fingers).map { _ in 0.020 + 0.060 * rng.random() }
    if segment.kind == "pinch" && segment.name != "pinch-one" {
        // Guided panel pinches freeze for hundreds of milliseconds and the
        // second contact often starts reporting movement much later.
        hold[0] = 0.18 + 0.08 * rng.random()
        hold[1] = hold[0] + 0.10 + 0.08 * rng.random()
    }
    metrics.holds += hold
    // In 144 recorded two-finger swipes the panel dropped and froze a contact
    // only in swipes shorter than 0.24 s. Longer ones were tracked to the lift.
    let drop = segment.name != "unobservable" && segment.kind == "scroll" && segment.duration < 0.25 && rng.random() < 0.78
    let freezeSecond = segment.name != "held-oscillation" && segment.kind == "scroll" && !segment.name.hasPrefix("horizontal") && segment.name != "unobservable" && rng.random() < 0.85
    if drop { metrics.recreations += 1 }
    let gapStart = min(segment.duration - 0.04, 0.065 + hold[0] * 0.30), gapEnd = gapStart + 0.022
    func truePoint(_ id: Int, _ t: Double) -> Point {
        let progress: Double
        if segment.kind == "drag" { progress = max(0, min(1, (t - 0.68) / max(0.01, segment.duration - 0.68))) }
        else { progress = max(0, min(1, t / segment.duration)) }
        if segment.name == "held-oscillation" { return Point(x: 0.42 + Double(id) * 0.10, y: 0.5 + segment.displacement * sin(2 * .pi * min(t, segment.duration) / 0.8)) }
        if segment.name == "horizontal-one-frozen" { return Point(x: 0.4 + Double(id) * 0.2 + segment.displacement * progress, y: 0.5) }
        if segment.kind == "pinch" { return Point(x: 0.4 + Double(id) * 0.2 + (segment.name == "pinch-one" && id == 0 ? 0 : (id == 0 ? -1 : 1) * segment.displacement * progress), y: 0.5) }
        if segment.name == "horizontal" { return Point(x: 0.42 + Double(id) * 0.10 + segment.displacement * progress, y: 0.65) }
        return Point(x: 0.42 + Double(id) * 0.10, y: 0.65 + segment.displacement * progress)
    }
    var finalLiftSent = false
    while !finalLiftSent {
        let dt = 0.008 + sqrt(rng.random()) * 0.004
        if !output.isEmpty { time += dt; metrics.cadence.append(time - last) }
        last = time
        var contacts: [(Int, Bool, Point)] = []
        for id in 0..<segment.fingers {
            if time >= segment.duration {
                // Lift positions reveal motion after the panel's tracked path.
                let liftTime = (segment.name == "unobservable" || (segment.name == "horizontal-one-frozen" && id == 0) || (freezeSecond && id == 1)) ? 0 : ((drop && id == 0) ? gapEnd : segment.duration)
                contacts.append((id, false, truePoint(id, liftTime)))
            } else if drop && id == 0 && time >= gapStart && time < gapEnd {
                if time - dt < gapStart { contacts.append((id, false, truePoint(id, 0))) }
            } else {
                let frozenAfterRecreate = drop && id == 0 && time >= gapEnd
                let measuredTime = (segment.name == "unobservable" || (segment.name == "horizontal-one-frozen" && id == 0) || (freezeSecond && id == 1) || (drop && id == 0 && time < gapStart)) ? 0 : (frozenAfterRecreate ? gapEnd : max(0, time - hold[id]))
                contacts.append((id, true, truePoint(id, measuredTime)))
            }
        }
        output.append(raw(time, contacts)); metrics.reports += 1
        finalLiftSent = time >= segment.duration
    }
    output.append(raw(time + 0.01, []))
    return output
}
func shifted(_ inputs: [Input], by offset: Double) -> [Input] {
    inputs.map { input in
        var bytes = input.bytes
        let time = input.time + offset, scan = Int((time * 10000).rounded()) & 65535
        bytes[62] = UInt8(scan & 255); bytes[63] = UInt8(scan >> 8)
        return Input(time: time, bytes: bytes)
    }
}
