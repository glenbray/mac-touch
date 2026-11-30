import Foundation

/// Integrates exponentially decaying normalized screen-distance per second.
public struct MomentumScroll {
    private var velocityX: Double
    private var velocityY: Double
    private var time: Double
    public let decayPerSecond: Double
    public let minimumSpeed: Double
    private let width: Double
    private let height: Double
    public init(velocityX: Double, velocityY: Double, time: Double, decayPerSecond: Double = 5, minimumSpeed: Double = 0.01, width: Double = 1, height: Double = 1) {
        self.velocityX = velocityX; self.velocityY = velocityY; self.time = time
        self.decayPerSecond = max(decayPerSecond, 0.001); self.minimumSpeed = max(minimumSpeed, 0)
        self.width = width; self.height = height
    }
    public mutating func advance(to next: Double) -> GestureEvent? {
        guard next > time, hypot(velocityX * width, velocityY * height) >= minimumSpeed else { return nil }
        let dt = next - time, factor = exp(-decayPerSecond * dt)
        let scale = (1 - factor) / decayPerSecond
        let event = GestureEvent.scroll(dx: velocityX * scale, dy: velocityY * scale)
        velocityX *= factor; velocityY *= factor; time = next
        return event
    }
    public var isFinished: Bool { hypot(velocityX * width, velocityY * height) < minimumSpeed }
    public var velocity: Point { Point(x: velocityX, y: velocityY) }
}
