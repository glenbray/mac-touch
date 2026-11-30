import Foundation

public enum CalibrationError: Error { case insufficientPoints, degenerate, implausible }

/// Affine mapping from normalized device coordinates to normalized display coordinates.
public struct Calibration: Codable, Equatable {
    public let a: Double, b: Double, c: Double, d: Double, e: Double, f: Double
    public static let identity = Calibration(a: 1, b: 0, c: 0, d: 0, e: 1, f: 0)
    public func map(_ p: Point) -> Point {
        Point(x: a * p.x + b * p.y + c, y: d * p.x + e * p.y + f)
    }
    /// Only modest corrections to the descriptor's top-left normalized mapping
    /// are safe. Reject rotations, axis swaps, reflections, and extreme extrapolation.
    public var isPlausible: Bool {
        guard [a, b, c, d, e, f].allSatisfy(\.isFinite),
              (0.5...2.0).contains(a), (0.5...2.0).contains(e),
              abs(b) <= 0.35, abs(d) <= 0.35, a * e - b * d >= 0.25 else { return false }
        return [Point(x: 0, y: 0), Point(x: 1, y: 0), Point(x: 1, y: 1), Point(x: 0, y: 1)].allSatisfy {
            let p = map($0)
            return (-0.35...1.35).contains(p.x) && (-0.35...1.35).contains(p.y)
        }
    }
    public static func fit(device: [Point], display: [Point]) throws -> Calibration {
        guard device.count >= 3, device.count == display.count else { throw CalibrationError.insufficientPoints }
        // Least-squares affine fit; the fourth point helps average touch error.
        var normal = Array(repeating: Array(repeating: 0.0, count: 5), count: 3)
        for (p, target) in zip(device, display) {
            let v = [p.x, p.y, 1.0]
            for row in 0..<3 {
                for column in 0..<3 { normal[row][column] += v[row] * v[column] }
                normal[row][3] += v[row] * target.x; normal[row][4] += v[row] * target.y
            }
        }
        for column in 0..<3 {
            let pivot = (column..<3).max { abs(normal[$0][column]) < abs(normal[$1][column]) }!
            guard abs(normal[pivot][column]) > 1e-9 else { throw CalibrationError.degenerate }
            normal.swapAt(column, pivot)
            let divisor = normal[column][column]
            for j in column..<5 { normal[column][j] /= divisor }
            for row in 0..<3 where row != column {
                let factor = normal[row][column]
                for j in column..<5 { normal[row][j] -= factor * normal[column][j] }
            }
        }
        let result = Calibration(a: normal[0][3], b: normal[1][3], c: normal[2][3],
                                 d: normal[0][4], e: normal[1][4], f: normal[2][4])
        guard result.isPlausible, zip(device, display).allSatisfy({ p, target in
            let mapped = result.map(p)
            return hypot(mapped.x - target.x, mapped.y - target.y) <= 0.1
        }) else { throw CalibrationError.implausible }
        return result
    }
}
