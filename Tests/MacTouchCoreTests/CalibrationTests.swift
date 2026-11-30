import XCTest
@testable import MacTouchCore

final class CalibrationTests: XCTestCase {
    func testFitRotationAndScale() throws {
        let raw = [Point(x: 0, y: 0), Point(x: 1, y: 0), Point(x: 0, y: 1)]
        let targets = [Point(x: 1, y: 0), Point(x: 1, y: 1), Point(x: 0, y: 0)]
        let transform = try Calibration.fit(device: raw, display: targets)
        let result = transform.map(Point(x: 0.25, y: 0.75))
        XCTAssertEqual(result.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(result.y, 0.25, accuracy: 1e-9)
    }
    func testRejectCollinearCalibration() {
        let points = [Point(x: 0, y: 0), Point(x: 0.5, y: 0.5), Point(x: 1, y: 1)]
        XCTAssertThrowsError(try Calibration.fit(device: points, display: points))
    }
}
