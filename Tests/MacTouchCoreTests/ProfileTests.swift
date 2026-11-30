import XCTest
@testable import MacTouchCore
final class ProfileTests: XCTestCase {
    func testProfileUsesGestureDefaults() throws {
        let json = #"{"name":"Example","vendorID":1,"productID":2,"maximumContacts":5,"gestures":{"longPressDuration":0.8}}"#
        let profile = try JSONDecoder().decode(DeviceProfile.self, from: Data(json.utf8))
        XCTAssertEqual(profile.gestures.longPressDuration, 0.8)
        XCTAssertEqual(profile.gestures.movementTolerance, 2)
        XCTAssertNil(profile.deviceModeReportID)
    }
}
