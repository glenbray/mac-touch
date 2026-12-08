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
    func testShippedProfileMatchesTheDefaultsTheTestsUse() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Profiles/sis-0457-0819.json")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let shipped = try encoder.encode(DeviceProfile.load(from: url).gestures), defaults = try encoder.encode(GestureSettings())
        XCTAssertEqual(String(decoding: shipped, as: UTF8.self), String(decoding: defaults, as: UTF8.self))
    }
    func testPlaceholderDisplaySizeKeepsMeasuredSize() {
        var settings = GestureSettings()
        settings.setDisplay(widthPoints: 1920, heightPoints: 1080, reportedWidthMM: 677.33, reportedHeightMM: 381)
        XCTAssertEqual(settings.displayWidthMM, 345)
        XCTAssertEqual(settings.displayHeightMM, 194)
        settings.setDisplay(widthPoints: 1920, heightPoints: 1080, reportedWidthMM: 0, reportedHeightMM: 0)
        XCTAssertEqual(settings.displayWidthMM, 345)
    }
    func testReportedDisplaySizeReplacesMeasuredSize() {
        var settings = GestureSettings()
        settings.setDisplay(widthPoints: 1512, heightPoints: 982, reportedWidthMM: 344, reportedHeightMM: 223)
        XCTAssertEqual(settings.displayWidthMM, 344)
        XCTAssertEqual(settings.displayHeightMM, 223)
        XCTAssertEqual(settings.displayWidthPoints, 1512)
    }
}
