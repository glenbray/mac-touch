import XCTest
@testable import MacTouchCore

final class TouchStartupTests: XCTestCase {
    func testAutomaticStartAndManualOff() {
        XCTAssertTrue(TouchStartupPolicy.shouldStart(manuallyDisabled: false, permissionsGranted: true, active: false))
        XCTAssertFalse(TouchStartupPolicy.shouldStart(manuallyDisabled: true, permissionsGranted: true, active: false))
        XCTAssertFalse(TouchStartupPolicy.shouldStart(manuallyDisabled: false, permissionsGranted: false, active: false))
        XCTAssertFalse(TouchStartupPolicy.shouldStart(manuallyDisabled: false, permissionsGranted: true, active: true))
    }
}
