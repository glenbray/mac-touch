import ApplicationServices
import MacTouchCore
import XCTest
@testable import MacTouchOutput

/// Intent: trackpad pinches and Cmd plus, minus and 0 count toward a window's zoom; the app's own
/// posted pinches, already counted by the gesture engine, do not count twice.
final class ZoomEventReaderTests: XCTestCase {
    private func key(_ code: CGKeyCode, _ character: String, flags: CGEventFlags) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
        let units = Array(character.utf16)
        event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        event.flags = flags
        return event
    }
    func testZoomShortcutsAreRead() throws {
        XCTAssertEqual(ZoomEventReader.read(try key(24, "=", flags: .maskCommand)), .zoomIn)
        XCTAssertEqual(ZoomEventReader.read(try key(27, "-", flags: .maskCommand)), .zoomOut)
        XCTAssertEqual(ZoomEventReader.read(try key(29, "0", flags: .maskCommand)), .actualSize)
    }
    func testTypingAndOtherShortcutsAreNotZoom() throws {
        XCTAssertNil(ZoomEventReader.read(try key(29, "0", flags: [])))
        XCTAssertNil(ZoomEventReader.read(try key(24, "=", flags: [.maskCommand, .maskAlternate])))
        XCTAssertNil(ZoomEventReader.read(try key(8, "c", flags: .maskCommand)))
    }
    func testAnotherSourcesPinchIsReadAndTheAppsOwnIsNot() throws {
        let pinch = try XCTUnwrap(EventPoster.gestureEvent(kind: 8, value: 0.25, phase: 2, location: .zero))
        guard case .magnify(let step)? = ZoomEventReader.read(pinch) else { return XCTFail("pinch not read") }
        XCTAssertEqual(step, 0.25, accuracy: 0.001)
        pinch.setIntegerValueField(.eventSourceUserData, value: EventPoster.syntheticMarker)
        XCTAssertNil(ZoomEventReader.read(pinch))
    }
}
