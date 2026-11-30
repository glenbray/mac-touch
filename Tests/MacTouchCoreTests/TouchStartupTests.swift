import XCTest
@testable import MacTouchCore

final class TouchStartupTests: XCTestCase {
    func testAutomaticStartAndManualOff() {
        XCTAssertTrue(TouchStartupPolicy.shouldStart(manuallyDisabled: false, permissionsGranted: true, active: false))
        XCTAssertFalse(TouchStartupPolicy.shouldStart(manuallyDisabled: true, permissionsGranted: true, active: false))
        XCTAssertFalse(TouchStartupPolicy.shouldStart(manuallyDisabled: false, permissionsGranted: false, active: false))
        XCTAssertFalse(TouchStartupPolicy.shouldStart(manuallyDisabled: false, permissionsGranted: true, active: true))
    }
    func testDeviceRemovalAndArrivalRespectManualOffAndPermissions() {
        func action(_ present: Bool, _ disabled: Bool = false, _ access: Bool = true, _ active: Bool = false) -> TouchStartupPolicy.DeviceAction {
            TouchStartupPolicy.deviceAction(present: present, manuallyDisabled: disabled, permissionsGranted: access, active: active)
        }
        XCTAssertEqual(action(false), .wait)
        XCTAssertEqual(action(true), .start)
        XCTAssertEqual(action(true, false, true, true), .wait)
        XCTAssertEqual(action(false, false, true, true), .stop)
        XCTAssertEqual(action(true), .start)
        XCTAssertEqual(action(true, true), .wait)
        XCTAssertEqual(action(true, false, false), .wait)
    }
    func testBlockedDriverRequiresUSBDeviceAndRunningUPDDWithoutHID() {
        XCTAssertTrue(TouchStartupPolicy.blockedByUPDD(hidPresent: false, usbPresent: true, upddRunning: true))
        XCTAssertFalse(TouchStartupPolicy.blockedByUPDD(hidPresent: true, usbPresent: true, upddRunning: true))
        XCTAssertFalse(TouchStartupPolicy.blockedByUPDD(hidPresent: false, usbPresent: false, upddRunning: true))
        XCTAssertFalse(TouchStartupPolicy.blockedByUPDD(hidPresent: false, usbPresent: true, upddRunning: false))
    }
}
