import XCTest
@testable import MacTouchCore

final class HIDDescriptorTests: XCTestCase {
    // Touchscreen, one finger, tip bit + padding, ID, 16-bit X/Y, report ID 16.
    let descriptor = Data([0x05,0x0d,0x09,0x04,0xa1,0x01,0x85,0x10,
        0x09,0x22,0xa1,0x02,0x09,0x42,0x15,0x00,0x25,0x01,0x75,0x01,0x95,0x01,0x81,0x02,
        0x95,0x07,0x81,0x03,0x75,0x08,0x09,0x51,0x26,0xff,0x00,0x95,0x01,0x81,0x02,
        0x05,0x01,0x26,0xff,0x0f,0x75,0x10,0x09,0x30,0x81,0x02,0x09,0x31,0x81,0x02,0xc0,0xc0])
    func testDecodeDigitizerContactAndLift() throws {
        let parser = try HIDTouchDescriptor(data: descriptor)
        let contacts = try parser.contacts(reportID: 16, payload: Data([1, 7, 0xff, 0x0f, 0x00, 0x00]))
        XCTAssertEqual(contacts, [Contact(id: 7, position: Point(x: 1, y: 0), rawX: 4095, rawY: 0)])
        XCTAssertEqual(try parser.contacts(reportID: 16, payload: Data([0, 7, 0xff, 0x0f, 0, 0])), [])
        XCTAssertThrowsError(try parser.contacts(reportID: 16, payload: Data([1, 7])))
    }
    func testSiSDescriptorWithSyntheticTwoContacts() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sis-descriptor", withExtension: "bin"))
        let parser = try HIDTouchDescriptor(data: Data(contentsOf: url))
        var payload = [UInt8](repeating: 0, count: 63)
        payload.replaceSubrange(0..<6, with: [1, 3, 0xff, 0x0f, 0, 0])
        payload.replaceSubrange(6..<12, with: [1, 9, 0, 0, 0xff, 0x0f])
        payload[60] = 2
        XCTAssertEqual(try parser.contacts(reportID: 16, payload: Data(payload)), [
            Contact(id: 3, position: Point(x: 1, y: 0), rawX: 4095, rawY: 0),
            Contact(id: 9, position: Point(x: 0, y: 1), rawX: 0, rawY: 4095)
        ])
    }
    func testRejectTruncatedDescriptor() {
        XCTAssertThrowsError(try HIDTouchDescriptor(data: descriptor.dropLast()))
    }
}
