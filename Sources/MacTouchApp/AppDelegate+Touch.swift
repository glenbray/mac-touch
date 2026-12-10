import AppKit
import MacTouchCore
import MacTouchInput
import MacTouchOutput

extension AppDelegate {
    func enable() { startTouch(automatic: false) }
    func startTouch(automatic: Bool) {
        guard !enabled else { return }
        if automatic { automaticStartAttempted = true }
        guard permissionsGranted else {
            status.button?.title = "Touch: permission needed"; toggleItem?.title = "Turn On / Off — permissions needed"
            if !automatic { guidePermissions(then: { [weak self] in self?.startTouch(automatic: false) }) }; return
        }
        guard let screen = targetScreen(), let number = screenID(screen) else {
            status.button?.title = "Touch: select display"
            if !automatic { message("Select the touch display in the Touch Display menu first.") }; return
        }
        do {
            guard let profiles = Bundle.main.resourceURL?.appendingPathComponent("Profiles") else { throw LiveTouchError.notFound }
            let catalog = try ProfileCatalog(directory: profiles)
            var selected: DeviceProfile?
            for candidate in catalog.profiles {
                do {
                    guard let executable = Bundle.main.executableURL else { throw LiveTouchError.watchdog }
                    if candidate.nativeMouseFilter {
                        let filter = NativeMouseFilter(displayBounds: CGDisplayBounds(number))
                        try filter.start(); nativeMouseFilter = filter
                    }
                    try source.start(profile: candidate, watchdogExecutable: executable); selected = candidate; break
                } catch LiveTouchError.notFound { nativeMouseFilter?.stop(); nativeMouseFilter = nil; continue }
                catch { nativeMouseFilter?.stop(); nativeMouseFilter = nil; throw error }
            }
            guard let profile = selected else { throw LiveTouchError.notFound }
            self.profile = profile
            var settings = profile.gestures
            let millimeters = CGDisplayScreenSize(number), bounds = CGDisplayBounds(number)
            settings.setDisplay(widthPoints: bounds.width, heightPoints: bounds.height, reportedWidthMM: millimeters.width, reportedHeightMM: millimeters.height)
            settings.doubleTapInterval = max(NSEvent.doubleClickInterval, 0.4)
            let zoom = engine.zoom
            engine = GestureEngine(settings: settings)
            engine.zoom = zoom
            let observer = ZoomObserver { [weak self] input, window in self?.engine.zoom.note(input, window: window) }
            try observer.start(); zoomObserver = observer
            let trace = diagnostic
            poster = EventPoster(displayBounds: CGDisplayBounds(number), observer: { trace?.posted($0) })
            let key = "calibration-\(profile.vendorID)-\(profile.productID)-\(displayIdentity(number))"
            let saved = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Calibration.self, from: $0) }
            calibration = saved.flatMap { $0.isPlausible ? $0 : nil } ?? .identity
            enabled = true; status.button?.title = "Touch ✓"
            displayTicker = try DisplayTicker(displayID: number) { [weak self] in
                guard let self, !self.previousContacts.isEmpty || self.engine.hasMomentum else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - self.lastWallTime
                let time = self.lastFrameTime + elapsed
                self.process(TouchFrame(time: time, contacts: self.previousContacts, isTimer: true))
            }
        } catch {
            source.stop(); nativeMouseFilter?.stop(); nativeMouseFilter = nil; zoomObserver?.stop(); zoomObserver = nil; poster = nil; enabled = false
            status.button?.title = "Touch: waiting for device"
            if case LiveTouchError.notFound = error { devicePresent = false; automaticStartAttempted = false; updateStartup(); return }
            if !automatic { message("Could not start touch input: \(error)") }
        }
    }
    func disable(deviceDisconnected: Bool = false) {
        calibrationTimer?.invalidate(); calibrationTimer = nil
        if let calibrationRun { try? calibrationRun.finish(result: "cancelled"); self.calibrationRun = nil }
        calibrationWindow?.close(); calibrationWindow = nil; calibrationView = nil; calibrationPoints = []
        displayTicker?.stop(); displayTicker = nil
        for event in engine.cancel() { try? poster?.post(event) }
        source.stop(deviceDisconnected: deviceDisconnected); nativeMouseFilter?.stop(); nativeMouseFilter = nil
        zoomObserver?.stop(); zoomObserver = nil
        poster = nil; enabled = false; previousContacts = []
        returnGeneration += 1; pointerAnchor = nil
        status.button?.title = "Touch"
    }
    func process(_ frame: TouchFrame) {
        let before = engine.diagnosticState
        let events = engine.advance(frame)
        diagnostic?.transition(time: frame.time, before: before, after: engine.diagnosticState)
        for event in events {
            switch event {
            case .move: break
            case .gestureLocation(let point):
                if let bounds = poster?.displayBounds {
                    engine.zoom.window = WindowLookup.window(at: CGPoint(x: bounds.minX + point.x * bounds.width, y: bounds.minY + point.y * bounds.height))
                    engine.zoom.screenZoomed = ScreenZoom.isZoomedIn
                }
            case .buttonDown(_, let button, let count):
                view?.label = button == 1 ? "Right-click" : (count > 1 ? "Double-click / drag" : "Click / drag")
            case .buttonUp: break
            case .scroll, .scrollEnd: view?.label = "Two-finger scroll"
            case .momentum, .momentumEnd: view?.label = "Scroll momentum"
            case .magnify, .gestureEnd: view?.label = "Pinch zoom"
            case .systemSwipe(let direction): view?.label = "System swipe \(direction)"
            }
            do { try poster?.post(event) }
            catch PostingError.unsupportedGesture { view?.label = "Gesture recognised; posting is not supported yet" }
            catch { fail(error) }
        }
    }
    func fail(_ error: Error) { disable(); message("Touch input stopped: \(error)") }
    func message(_ text: String) { let alert = NSAlert(); alert.messageText = "mac-touch"; alert.informativeText = text; alert.runModal() }
}
