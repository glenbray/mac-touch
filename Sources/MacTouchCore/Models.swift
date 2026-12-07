import Foundation

public struct Point: Codable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    func distance(to other: Point) -> Double { hypot(x - other.x, y - other.y) }
}

public struct Contact: Codable, Equatable {
    public var id: Int
    public var position: Point
    public var isPalm: Bool
    public var rawX: Int?
    public var rawY: Int?
    public init(id: Int, position: Point, isPalm: Bool = false, rawX: Int? = nil, rawY: Int? = nil) {
        self.id = id; self.position = position; self.isPalm = isPalm; self.rawX = rawX; self.rawY = rawY
    }
}

/// A complete snapshot of active contacts, using normalized display coordinates.
public struct TouchFrame: Codable, Equatable {
    public var time: Double
    public var contacts: [Contact]
    public var isTimer: Bool
    public var lifts: [Contact]?
    public var scanTime: Int?
    public init(time: Double, contacts: [Contact], isTimer: Bool = false, lifts: [Contact]? = nil, scanTime: Int? = nil) {
        self.time = time; self.contacts = contacts; self.isTimer = isTimer; self.lifts = lifts; self.scanTime = scanTime
    }
}

public enum SwipeDirection: Equatable { case left, right, up, down }

public enum GestureEvent: Equatable {
    case move(Point)
    case gestureLocation(Point)
    case buttonDown(Point, button: Int, clickCount: Int)
    case buttonUp(Point, button: Int, clickCount: Int)
    case scroll(dx: Double, dy: Double)
    case scrollEnd
    case momentum(dx: Double, dy: Double)
    case momentumEnd
    case magnify(Double)
    case gestureEnd
    case systemSwipe(SwipeDirection)
}

public struct GestureSettings: Codable {
    public var tapMaximumDuration = 0.6
    public var doubleTapInterval = 0.4
    public var longPressDuration = 0.6
    public var movementTolerance = 2.0
    public var secondFingerGracePeriod = 0.18
    public var doubleTapDistance = 5.0
    public var twoFingerTapMaximumDuration = 0.3
    public var scrollThreshold = 1.5
    public var pinchThreshold = 4.5
    public var momentumDecay = 2.002
    public var momentumMinimumSpeed = 10.0
    public var momentumStartSpeed = 150.0
    public var momentumReleaseWindow = 0.08
    public var multiTouchSmoothing = 0.75
    public var threeFingerSwipeMM = 20.0
    public var threeFingerSwipeDuration = 0.6
    public var displayWidthMM = 345.0
    public var displayHeightMM = 194.0
    public var displayWidthPoints = 1920.0
    public var displayHeightPoints = 1080.0
    public init() {}
    private enum CodingKeys: String, CodingKey { case tapMaximumDuration, doubleTapInterval, longPressDuration, movementTolerance, secondFingerGracePeriod, doubleTapDistance, twoFingerTapMaximumDuration, scrollThreshold, pinchThreshold, momentumDecay, momentumMinimumSpeed, momentumStartSpeed, momentumReleaseWindow, multiTouchSmoothing, threeFingerSwipeMM, threeFingerSwipeDuration, displayWidthMM, displayHeightMM, displayWidthPoints, displayHeightPoints }
    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tapMaximumDuration = try values.decodeIfPresent(Double.self, forKey: .tapMaximumDuration) ?? tapMaximumDuration
        doubleTapInterval = try values.decodeIfPresent(Double.self, forKey: .doubleTapInterval) ?? doubleTapInterval
        longPressDuration = try values.decodeIfPresent(Double.self, forKey: .longPressDuration) ?? longPressDuration
        movementTolerance = try values.decodeIfPresent(Double.self, forKey: .movementTolerance) ?? movementTolerance
        secondFingerGracePeriod = try values.decodeIfPresent(Double.self, forKey: .secondFingerGracePeriod) ?? secondFingerGracePeriod
        doubleTapDistance = try values.decodeIfPresent(Double.self, forKey: .doubleTapDistance) ?? doubleTapDistance
        twoFingerTapMaximumDuration = try values.decodeIfPresent(Double.self, forKey: .twoFingerTapMaximumDuration) ?? twoFingerTapMaximumDuration
        scrollThreshold = try values.decodeIfPresent(Double.self, forKey: .scrollThreshold) ?? scrollThreshold
        pinchThreshold = try values.decodeIfPresent(Double.self, forKey: .pinchThreshold) ?? pinchThreshold
        momentumDecay = try values.decodeIfPresent(Double.self, forKey: .momentumDecay) ?? momentumDecay
        momentumMinimumSpeed = try values.decodeIfPresent(Double.self, forKey: .momentumMinimumSpeed) ?? momentumMinimumSpeed
        momentumStartSpeed = try values.decodeIfPresent(Double.self, forKey: .momentumStartSpeed) ?? momentumStartSpeed
        momentumReleaseWindow = try values.decodeIfPresent(Double.self, forKey: .momentumReleaseWindow) ?? momentumReleaseWindow
        multiTouchSmoothing = try values.decodeIfPresent(Double.self, forKey: .multiTouchSmoothing) ?? multiTouchSmoothing
        threeFingerSwipeMM = try values.decodeIfPresent(Double.self, forKey: .threeFingerSwipeMM) ?? threeFingerSwipeMM
        threeFingerSwipeDuration = try values.decodeIfPresent(Double.self, forKey: .threeFingerSwipeDuration) ?? threeFingerSwipeDuration
        displayWidthMM = try values.decodeIfPresent(Double.self, forKey: .displayWidthMM) ?? displayWidthMM
        displayHeightMM = try values.decodeIfPresent(Double.self, forKey: .displayHeightMM) ?? displayHeightMM
        displayWidthPoints = try values.decodeIfPresent(Double.self, forKey: .displayWidthPoints) ?? displayWidthPoints
        displayHeightPoints = try values.decodeIfPresent(Double.self, forKey: .displayHeightPoints) ?? displayHeightPoints
    }
    /// Sets the display geometry. macOS reports a display with no size in its
    /// EDID at 72 dpi. That is a placeholder, so the measured size already in
    /// these settings stays in use for such a display.
    public mutating func setDisplay(widthPoints: Double, heightPoints: Double, reportedWidthMM: Double, reportedHeightMM: Double) {
        displayWidthPoints = widthPoints; displayHeightPoints = heightPoints
        let placeholder = abs(reportedWidthMM - widthPoints * 25.4 / 72) < 1 && abs(reportedHeightMM - heightPoints * 25.4 / 72) < 1
        guard reportedWidthMM > 0, reportedHeightMM > 0, !placeholder else { return }
        displayWidthMM = reportedWidthMM; displayHeightMM = reportedHeightMM
    }
}

public struct DeviceProfile: Codable {
    public struct Axis: Codable { public let minimum: Double; public let maximum: Double }
    public let name: String
    public let vendorID: Int
    public let productID: Int
    public let maximumContacts: Int
    public let deviceModeReportID: Int?
    public let nativeMouseFilter: Bool
    public let xAxis: Axis?
    public let yAxis: Axis?
    public let gestures: GestureSettings
    private enum CodingKeys: String, CodingKey { case name, vendorID, productID, maximumContacts, deviceModeReportID, nativeMouseFilter, xAxis, yAxis, gestures }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        vendorID = try values.decode(Int.self, forKey: .vendorID)
        productID = try values.decode(Int.self, forKey: .productID)
        maximumContacts = try values.decode(Int.self, forKey: .maximumContacts)
        deviceModeReportID = try values.decodeIfPresent(Int.self, forKey: .deviceModeReportID)
        nativeMouseFilter = try values.decodeIfPresent(Bool.self, forKey: .nativeMouseFilter) ?? false
        xAxis = try values.decodeIfPresent(Axis.self, forKey: .xAxis)
        yAxis = try values.decodeIfPresent(Axis.self, forKey: .yAxis)
        gestures = try values.decodeIfPresent(GestureSettings.self, forKey: .gestures) ?? GestureSettings()
    }
    public static func load(from url: URL) throws -> DeviceProfile {
        try JSONDecoder().decode(DeviceProfile.self, from: Data(contentsOf: url))
    }
}
