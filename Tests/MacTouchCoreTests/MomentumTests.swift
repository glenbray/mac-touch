import XCTest
@testable import MacTouchCore
final class MomentumTests: XCTestCase {
    func testExponentialMomentumIsIndependentOfFrameRate() {
        var whole = MomentumScroll(velocityX: 2, velocityY: -1, time: 0, decayPerSecond: 2, minimumSpeed: 0)
        var split = whole
        guard case let .scroll(x, y)? = whole.advance(to: 1),
              case let .scroll(x1, y1)? = split.advance(to: 0.4),
              case let .scroll(x2, y2)? = split.advance(to: 1) else { return XCTFail("Expected scroll") }
        XCTAssertEqual(x, x1 + x2, accuracy: 1e-12)
        XCTAssertEqual(y, y1 + y2, accuracy: 1e-12)
        XCTAssertNil(split.advance(to: 0.9))
    }
}
