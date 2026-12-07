import Foundation

/// The path of a scroll as a panel reports it, kept to measure its speed.
/// A contact can be reported frozen for 0.2 s and then jump to where the
/// finger really is, so speed is measured between position changes and over
/// at least `window` seconds, never between two neighbouring reports.
struct TravelHistory {
    private typealias Sample = (time: Double, position: Point)
    private var began: Sample = (0, Point(x: 0, y: 0))
    private var samples: [Sample] = []
    private let window = 0.1
    /// No report stays frozen this long while a finger moves, so after a longer gap speed is measured afresh.
    private let longestFreeze = 0.3

    mutating func start(at time: Double) { began = (time, Point(x: 0, y: 0)); samples = [began] }

    /// Call when the position changes, not on every report.
    mutating func record(_ position: Point, at time: Double) {
        if let last = samples.last, time - last.time > longestFreeze { began = last; samples = [last] }
        samples.append((time, position))
        while samples.count > 2, time - samples[1].time >= window { samples.removeFirst() }
    }

    /// Travel per second at `time`, which is the time of the latest report
    /// that showed any finger moving. It is the speed since the newest change
    /// at least `window` old, so a swipe that slows down coasts less. A swipe
    /// that speeds up is held to its speed as a whole, which is what the coast
    /// strength was set against.
    func velocity(at time: Double, width: Double, height: Double) -> Point {
        guard let first = samples.first, let last = samples.last, time > first.time else { return Point(x: 0, y: 0) }
        func rate(from sample: Sample) -> Point {
            let seconds = time - sample.time
            return Point(x: (last.position.x - sample.position.x) / seconds, y: (last.position.y - sample.position.y) / seconds)
        }
        let recent = rate(from: first), whole = rate(from: began)
        let recentSpeed = hypot(recent.x * width, recent.y * height), wholeSpeed = hypot(whole.x * width, whole.y * height)
        guard recentSpeed > wholeSpeed else { return recent }
        return Point(x: recent.x * wholeSpeed / recentSpeed, y: recent.y * wholeSpeed / recentSpeed)
    }
}
