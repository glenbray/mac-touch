import Foundation

public enum CalibrationError: Error { case insufficientPoints, degenerate }

/// Affine mapping from normalized device coordinates to normalized display coordinates.
public struct Calibration: Codable, Equatable {
    public let a: Double, b: Double, c: Double, d: Double, e: Double, f: Double
    public static let identity = Calibration(a: 1, b: 0, c: 0, d: 0, e: 1, f: 0)
    public func map(_ p: Point) -> Point {
        Point(x: a * p.x + b * p.y + c, y: d * p.x + e * p.y + f)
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
        return Calibration(a: normal[0][3], b: normal[1][3], c: normal[2][3],
                           d: normal[0][4], e: normal[1][4], f: normal[2][4])
    }
}
