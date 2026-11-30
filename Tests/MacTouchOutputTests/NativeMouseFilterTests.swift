import XCTest
@testable import MacTouchOutput
final class NativeMouseFilterTests: XCTestCase {
    func testOnlyNativeMouseOnActiveDisplayIsSuppressed() {
        let bounds = CGRect(x: 100, y: 0, width: 300, height: 200), inside = CGPoint(x: 200, y: 100)
        XCTAssertTrue(NativeMouseFilter.shouldSuppress(active: true, processID: 0, marker: 0, location: inside, bounds: bounds))
        XCTAssertFalse(NativeMouseFilter.shouldSuppress(active: false, processID: 0, marker: 0, location: inside, bounds: bounds))
        XCTAssertFalse(NativeMouseFilter.shouldSuppress(active: true, processID: 7, marker: 0, location: inside, bounds: bounds))
        XCTAssertFalse(NativeMouseFilter.shouldSuppress(active: true, processID: 0, marker: EventPoster.syntheticMarker, location: inside, bounds: bounds))
        XCTAssertFalse(NativeMouseFilter.shouldSuppress(active: true, processID: 0, marker: 0, location: .zero, bounds: bounds))
    }
}
