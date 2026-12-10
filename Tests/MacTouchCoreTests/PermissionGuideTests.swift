import XCTest
@testable import MacTouchCore

final class PermissionGuideTests: XCTestCase {
    private func snap(_ im: Bool, _ ax: Bool) -> PermissionSnapshot { PermissionSnapshot(inputMonitoring: im, accessibility: ax) }

    func testAsksForInputMonitoringBeforeAccessibility() {
        var guide = PermissionGuide()
        XCTAssertEqual(guide.next(snap(false, false)), .grant(.inputMonitoring))
        XCTAssertEqual(guide.next(snap(false, true)), .grant(.inputMonitoring))
    }

    func testMovesToAccessibilityThenOffersRelaunchOnce() {
        var guide = PermissionGuide()
        XCTAssertEqual(guide.next(snap(false, false)), .grant(.inputMonitoring))
        XCTAssertEqual(guide.next(snap(true, false)), .grant(.accessibility))
        XCTAssertEqual(guide.next(snap(true, true)), .relaunch)
        XCTAssertEqual(guide.next(snap(true, true)), .relaunch)
        guide.dismissRelaunch()
        XCTAssertEqual(guide.next(snap(true, true)), .finished)
    }

    func testAccessibilityAloneNeedsNoRelaunch() {
        var guide = PermissionGuide()
        XCTAssertEqual(guide.next(snap(true, false)), .grant(.accessibility))
        XCTAssertEqual(guide.next(snap(true, true)), .finished)
    }

    func testAlreadyGrantedFinishesImmediately() {
        var guide = PermissionGuide()
        XCTAssertEqual(guide.next(snap(true, true)), .finished)
    }

    func testRevokedPermissionIsAskedForAgain() {
        var guide = PermissionGuide()
        XCTAssertEqual(guide.next(snap(true, true)), .finished)
        XCTAssertEqual(guide.next(snap(true, false)), .grant(.accessibility))
    }

    func testSettingsURLsTargetTheExactPanes() {
        XCTAssertEqual(PermissionKind.inputMonitoring.settingsURL.absoluteString, "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        XCTAssertEqual(PermissionKind.accessibility.settingsURL.absoluteString, "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func testPlacementPrefersRightThenLeftAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 300, height: 260)
        let right = PermissionPanelPlacement.frame(panelSize: size, settings: CGRect(x: 100, y: 100, width: 700, height: 600), screen: screen)
        XCTAssertEqual(right.minX, 812)
        XCTAssertEqual(right.midY, 400)
        let left = PermissionPanelPlacement.frame(panelSize: size, settings: CGRect(x: 600, y: 100, width: 800, height: 600), screen: screen)
        XCTAssertEqual(left.maxX, 588)
        let none = PermissionPanelPlacement.frame(panelSize: size, settings: nil, screen: screen)
        XCTAssertTrue(screen.contains(none))
        let tall = PermissionPanelPlacement.frame(panelSize: size, settings: CGRect(x: 0, y: 700, width: 700, height: 200), screen: screen)
        XCTAssertLessThanOrEqual(tall.maxY, 900)
    }
}
