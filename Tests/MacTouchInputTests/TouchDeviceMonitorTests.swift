import XCTest
import MacTouchCore
import MacTouchInput

final class TouchDeviceMonitorTests: XCTestCase {
    func testInitialMissingDeviceIsReportedWithoutSeizing() throws {
        let data = Data(#"{"name":"Absent test device","vendorID":65535,"productID":65535,"maximumContacts":2}"#.utf8)
        let profile = try JSONDecoder().decode(DeviceProfile.self, from: data)
        let monitor = TouchDeviceMonitor()
        var values: [Bool] = []
        monitor.onChange = { values.append($0) }
        try monitor.start(profiles: [profile])
        XCTAssertEqual(values, [false])
        monitor.stop()
    }
}
