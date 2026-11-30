import XCTest
@testable import MacTouchCore

final class CalibrationTests: XCTestCase {
    let targets = [Point(x: 0.1, y: 0.1), Point(x: 0.9, y: 0.1), Point(x: 0.9, y: 0.9), Point(x: 0.1, y: 0.9)]
    func testExactTargetTapsProduceIdentity() throws {
        let transform = try Calibration.fit(device: targets, display: targets)
        for p in targets + [Point(x: 0, y: 0), Point(x: 1, y: 1)] {
            XCTAssertEqual(transform.map(p).x, p.x, accuracy: 1e-9)
            XCTAssertEqual(transform.map(p).y, p.y, accuracy: 1e-9)
        }
    }
    func testKnownOffsetAndScale() throws {
        let raw = targets.map { Point(x: 0.1 + 0.8 * $0.x, y: 0.1 + 0.8 * $0.y) }
        let transform = try Calibration.fit(device: raw, display: targets)
        let point = transform.map(Point(x: 0.3, y: 0.7))
        XCTAssertEqual(point.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(point.y, 0.75, accuracy: 1e-9)
    }
    func testRejectCollinearCalibration() {
        let points = [Point(x: 0, y: 0), Point(x: 0.5, y: 0.5), Point(x: 1, y: 1)]
        XCTAssertThrowsError(try Calibration.fit(device: points, display: points))
    }
    func testRejectReflectionsAxisSwapAndWildScale() {
        let reflected = targets.map { Point(x: 1 - $0.x, y: $0.y) }
        let swapped = targets.map { Point(x: $0.y, y: $0.x) }
        let tiny = targets.map { Point(x: 0.5 + 0.02 * $0.x, y: 0.5 + 0.02 * $0.y) }
        for points in [reflected, swapped, tiny] { XCTAssertThrowsError(try Calibration.fit(device: points, display: targets)) }
        let bad = Calibration(a: -14.681786367, b: 14.032265533, c: 0.664563801, d: -28.404548684, e: 29.09330232, f: 0.2369055)
        XCTAssertFalse(bad.isPlausible)
        XCTAssertFalse(Calibration(a: 1, b: 0, c: 1, d: 0, e: 1, f: 0).isPlausible)
    }
    func testFiveTargetsDropOneOutlier() throws {
        let desired = targets + [Point(x: 0.5, y: 0.5)]
        var raw = desired; raw[4] = Point(x: 0.75, y: 0.2)
        let result = try Calibration.robustFit(device: raw, display: desired)
        XCTAssertEqual(result.droppedIndex, 4)
        XCTAssertEqual(result.calibration.map(Point(x: 0.3, y: 0.7)).x, 0.3, accuracy: 1e-8)
        raw[0] = Point(x: 0.9, y: 0.9)
        XCTAssertThrowsError(try Calibration.robustFit(device: raw, display: desired))
    }
    func testSettledMedianIgnoresExtraContactAndLiftJitter() {
        var sampler = CalibrationSampler()
        func frame(_ t: Double, _ y: Double, extra: Bool = false) -> TouchFrame {
            let one = Contact(id: 7, position: Point(x: 0.3, y: y))
            return TouchFrame(time: t, contacts: [one] + (extra ? [Contact(id: 8, position: Point(x: 0.9, y: 0.9))] : []))
        }
        XCTAssertFalse(sampler.append(frame(0, 0.1)))
        XCTAssertFalse(sampler.append(frame(0.03, 0.4, extra: true)))
        XCTAssertFalse(sampler.append(frame(0.04, 0.41)))
        XCTAssertFalse(sampler.append(frame(0.05, 0.4)))
        XCTAssertFalse(sampler.append(frame(0.08, 0.95)))
        XCTAssertTrue(sampler.append(TouchFrame(time: 0.09, contacts: [])))
        XCTAssertEqual(sampler.contactID, 7)
        XCTAssertEqual(sampler.median?.y ?? -1, 0.4, accuracy: 1e-9)
    }
    func testRejectInconsistentFourthTouch() {
        var points = targets; points[3] = Point(x: 0.4, y: 0.55)
        XCTAssertThrowsError(try Calibration.fit(device: points, display: targets))
    }
}
