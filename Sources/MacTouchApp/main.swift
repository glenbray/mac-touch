import AppKit
import ApplicationServices
import MacTouchCore
import MacTouchInput
import MacTouchOutput
import Darwin

/// The kernel releases this lock on exit, including crashes. Watchdogs bypass it.
final class SingleInstance {
    let descriptor: Int32
    init?() {
        descriptor = open("/tmp/org.mactouch.app-\(getuid()).lock", O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { close(descriptor); return nil }
        if NSRunningApplication.runningApplications(withBundleIdentifier: "org.mactouch.app").contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
            close(descriptor); return nil
        }
    }
    deinit { close(descriptor) }
}

final class TouchView: NSView {
    var contacts: [Contact] = [] { didSet { needsDisplay = true } }
    var label = "Waiting for touches" { didSet { needsDisplay = true } }
    var target: Point? { didSet { needsDisplay = true } }
    var calibrationTargets: [Point] = [] { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        label.draw(at: NSPoint(x: 20, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.labelColor])
        for other in calibrationTargets where other != target {
            let point = NSPoint(x: other.x * bounds.width, y: other.y * bounds.height)
            NSColor.secondaryLabelColor.withAlphaComponent(0.45).setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)); circle.lineWidth = 2; circle.stroke()
        }
        if let target {
            let point = NSPoint(x: target.x * bounds.width, y: target.y * bounds.height)
            NSColor.systemRed.setStroke()
            let circle = NSBezierPath(ovalIn: NSRect(x: point.x - 15, y: point.y - 15, width: 30, height: 30)); circle.lineWidth = 3; circle.stroke()
        }
        for contact in contacts {
            let point = NSPoint(x: contact.position.x * bounds.width, y: contact.position.y * bounds.height)
            NSColor.systemBlue.setFill(); NSBezierPath(ovalIn: NSRect(x: point.x - 20, y: point.y - 20, width: 40, height: 40)).fill()
            "\(contact.id)".draw(at: NSPoint(x: point.x + 24, y: point.y), withAttributes: [.foregroundColor: NSColor.labelColor])
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let source = LiveTouchSource()
    let deviceMonitor = TouchDeviceMonitor()
    var devicePresent = false
    var monitoredProfiles: [DeviceProfile] = []
    var automaticStartAttempted = false
    var displayObserver: NSObjectProtocol?
    let defaults: UserDefaults
    let testDefaultsDomain: String?
    init(defaults: UserDefaults = .standard, testDefaultsDomain: String? = nil) {
        self.defaults = defaults; self.testDefaultsDomain = testDefaultsDomain
        super.init()
    }
    var engine = GestureEngine()
    var poster: EventPoster?
    var nativeMouseFilter: NativeMouseFilter?
    var diagnostic: TouchDiagnostic?
    var guidedCapture: GuidedCapture?
    var guidedReconnectTimer: Timer?
    var replayInput: ReplayInput?
    var filterGeneration = 0
    var displayTicker: DisplayTicker?
    var startupTimer: Timer?
    var toggleItem: NSMenuItem?
    var previousContacts: [Contact] = []
    var lastFrameTime = 0.0
    var lastWallTime = 0.0
    var enabled = false
    var view: TouchView?
    var window: NSWindow?
    var profile: DeviceProfile?
    var selectedDisplay: UInt32?
    var pointerAnchor: CGPoint?
    var returnGeneration = 0
    var calibration = Calibration.identity
    var calibrationWindow: NSWindow?
    var calibrationTimer: Timer?
    var calibrationView: TouchView?
    var calibrationPoints: [Point] = []
    let calibrationTargets = [Point(x: 0.1, y: 0.1), Point(x: 0.9, y: 0.1), Point(x: 0.9, y: 0.9), Point(x: 0.1, y: 0.9), Point(x: 0.5, y: 0.5)]
    var calibrationSampler = CalibrationSampler()
    var calibrationRun: CalibrationRun?
    var waitingForLift = false
    var calibrationAwaitingFinalLift = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if (CommandLine.arguments.count == 3 || CommandLine.arguments.count == 5), CommandLine.arguments[1] == "--replay-touch" {
            let trace = CommandLine.arguments.count == 5 && CommandLine.arguments[3] == "--trace" ? CommandLine.arguments[4] : nil
            do { let replay = try ReplayInput(path: CommandLine.arguments[2], tracePath: trace); replayInput = replay; replay.start() }
            catch { fputs("Could not start touch replay: \(error)\n", stderr); NSApp.terminate(nil) }
            return
        }
        status.button?.title = "Touch"
        let menu = NSMenu()
        let toggleItem = menu.addItem(withTitle: "Turn On / Off", action: #selector(toggle), keyEquivalent: "")
        self.toggleItem = toggleItem
        menu.addItem(withTitle: "Touch Test", action: #selector(showTest), keyEquivalent: "")
        menu.addItem(withTitle: "Reset Calibration", action: #selector(resetCalibration), keyEquivalent: "")
        let screensItem = NSMenuItem(title: "Touch Display", action: nil, keyEquivalent: "")
        let screensMenu = NSMenu()
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let item = NSMenuItem(title: screen.localizedName, action: #selector(selectDisplay(_:)), keyEquivalent: "")
            item.representedObject = number; screensMenu.addItem(item)
        }
        screensItem.submenu = screensMenu; menu.addItem(screensItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q")
        status.menu = menu
        source.onFrame = { [weak self] frame in self?.handle(frame) }
        source.onReport = { [weak self] id, data, time in self?.diagnostic?.report(id: id, data: data, time: time) }
        source.onError = { [weak self] error in
            guard let self else { return }
            if case LiveTouchError.disconnected = error { self.disable(deviceDisconnected: true); self.deviceMonitor.refresh() }
            else { self.fail(error) }
        }
        if CommandLine.arguments.count == 3, ["--diagnose-touch", "--diagnose-touch-until-quit"].contains(CommandLine.arguments[1]) {
            do { diagnostic = try TouchDiagnostic(path: CommandLine.arguments[2]) }
            catch { fputs("Could not start diagnostic: \(error)\n", stderr); NSApp.terminate(nil); return }
            enable()
            if !enabled { NSApp.terminate(nil); return }
            if CommandLine.arguments[1] == "--diagnose-touch" { DispatchQueue.main.asyncAfter(deadline: .now() + 20) { NSApp.terminate(nil) } }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--guided-touch" {
            do { diagnostic = try TouchDiagnostic(path: CommandLine.arguments[2]) }
            catch { fputs("Could not start guided diagnostic: \(error)\n", stderr); NSApp.terminate(nil); return }
            enable()
            guard enabled, let screen = targetScreen(), let diagnostic else { NSApp.terminate(nil); return }
            let capture = GuidedCapture(screen: screen, diagnostic: diagnostic)
            guidedCapture = capture; capture.start()
            guidedReconnectTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self, !self.enabled else { return }
                self.startTouch(automatic: true)
            }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--calibration-self-test" {
            runCalibrationSelfTest(path: CommandLine.arguments[2]); return
        }
        if CommandLine.arguments.contains("--touch-test") { showTest() }
        if testDefaultsDomain == nil && !CommandLine.arguments.contains("--diagnose-touch") {
            displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.automaticStartAttempted = false
                self?.updateStartup()
            }
            deviceMonitor.onChange = { [weak self] present in self?.deviceChanged(present) }
            do {
                guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Profiles") else { throw LiveTouchError.notFound }
                monitoredProfiles = try ProfileCatalog(directory: directory).profiles
                try deviceMonitor.start(profiles: monitoredProfiles)
            } catch { status.button?.title = "Touch: monitor error" }
            updateStartup()
            let startupTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.updateStartup() }
            self.startupTimer = startupTimer
            RunLoop.main.add(startupTimer, forMode: .common)
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--touch-test-snapshot" {
            showTest()
            let start = [Contact(id: 1, position: Point(x: 0.35, y: 0.45)), Contact(id: 2, position: Point(x: 0.65, y: 0.45))]
            let moved = [Contact(id: 1, position: Point(x: 0.35, y: 0.55)), Contact(id: 2, position: Point(x: 0.65, y: 0.55))]
            process(TouchFrame(time: 0, contacts: start))
            process(TouchFrame(time: 0.1, contacts: moved))
            view?.contacts = moved
            let path = CommandLine.arguments[2]
            DispatchQueue.main.async { [weak self] in
                guard let view = self?.view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
                do { try data.write(to: URL(fileURLWithPath: path)) } catch { exit(1) }
                NSApp.terminate(nil)
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        replayInput?.stop(); replayInput = nil
        guidedReconnectTimer?.invalidate(); guidedReconnectTimer = nil
        guidedCapture?.stop(); guidedCapture = nil
        startupTimer?.invalidate(); startupTimer = nil
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        deviceMonitor.stop()
        disable()
        if let testDefaultsDomain { defaults.removePersistentDomain(forName: testDefaultsDomain) }
    }
    @objc func toggle() {
        if enabled {
            defaults.set(true, forKey: "touch-manually-disabled")
            disable(); status.button?.title = "Touch Off"
        } else {
            defaults.set(false, forKey: "touch-manually-disabled")
            startTouch(automatic: false)
        }
    }
    func updateStartup() {
        guard !defaults.bool(forKey: "touch-manually-disabled") else {
            if !enabled { status.button?.title = "Touch Off" }
            return
        }
        let access = CGPreflightListenEventAccess() && EventPoster.accessibilityGranted
        if !access { status.button?.title = "Touch: permission needed"; toggleItem?.title = "Turn On / Off — permissions needed"; return }
        toggleItem?.title = "Turn On / Off"
        if !devicePresent {
            let usbPresent = TouchDeviceMonitor.usbPresent(profiles: monitoredProfiles)
            let blocked = TouchStartupPolicy.blockedByUPDD(hidPresent: false, usbPresent: usbPresent, upddRunning: usbPresent && TouchDeviceMonitor.upddRunning())
            status.button?.title = blocked ? "Touch: blocked by another touch driver (UPDD)" : "Touch: waiting for device"
            return
        }
        if !automaticStartAttempted && TouchStartupPolicy.deviceAction(present: devicePresent, manuallyDisabled: false, permissionsGranted: access, active: enabled) == .start { startTouch(automatic: true) }
    }
    func deviceChanged(_ present: Bool) {
        if devicePresent != present { automaticStartAttempted = false }
        devicePresent = present
        let action = TouchStartupPolicy.deviceAction(present: present, manuallyDisabled: defaults.bool(forKey: "touch-manually-disabled"), permissionsGranted: CGPreflightListenEventAccess() && EventPoster.accessibilityGranted, active: enabled)
        if action == .stop { disable(deviceDisconnected: true) }
        updateStartup()
    }
    @objc func selectDisplay(_ sender: NSMenuItem) {
        if enabled { disable() }
        automaticStartAttempted = false
        selectedDisplay = (sender.representedObject as? NSNumber)?.uint32Value
        if let id = selectedDisplay { defaults.set(displayIdentity(id), forKey: "selected-display") }
        for item in sender.menu?.items ?? [] { item.state = item === sender ? .on : .off }
    }
    func screenID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    func displayIdentity(_ id: UInt32) -> String {
        "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }
    func targetScreen() -> NSScreen? {
        if let selectedDisplay { return NSScreen.screens.first { screenID($0) == selectedDisplay } }
        if let saved = defaults.string(forKey: "selected-display"),
           let match = NSScreen.screens.first(where: { screen in screenID(screen).map { displayIdentity($0) == saved } ?? false }) { return match }
        if let named = NSScreen.screens.first(where: { $0.localizedName == "PM1561P" }) { return named }
        let external = NSScreen.screens.filter { screen in screenID(screen).map { CGDisplayIsBuiltin($0) == 0 } ?? false }
        return external.count == 1 ? external[0] : nil
    }
    func enable() { startTouch(automatic: false) }
    func startTouch(automatic: Bool) {
        guard !enabled else { return }
        if automatic { automaticStartAttempted = true }
        guard CGPreflightListenEventAccess() else {
            status.button?.title = "Touch: permission needed"; toggleItem?.title = "Turn On / Off — permissions needed"
            if !automatic { _ = CGRequestListenEventAccess(); message("Allow Input Monitoring for mac-touch in System Settings.") }; return
        }
        guard EventPoster.accessibilityGranted else {
            status.button?.title = "Touch: permission needed"; toggleItem?.title = "Turn On / Off — permissions needed"
            if !automatic { EventPoster.requestAccessibility(); message("Allow Accessibility for mac-touch in System Settings.") }; return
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
            if millimeters.width > 0 && millimeters.height > 0 {
                settings.displayWidthMM = millimeters.width; settings.displayHeightMM = millimeters.height
            }
            settings.displayWidthPoints = bounds.width; settings.displayHeightPoints = bounds.height
            settings.doubleTapInterval = max(NSEvent.doubleClickInterval, 0.4)
            engine = GestureEngine(settings: settings)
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
            source.stop(); nativeMouseFilter?.stop(); nativeMouseFilter = nil; poster = nil; enabled = false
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
        poster = nil; enabled = false; previousContacts = []
        returnGeneration += 1; pointerAnchor = nil
        status.button?.title = "Touch"
    }
    func handle(_ frame: TouchFrame) {
        diagnostic?.record(frame)
        guidedCapture?.accept(frame)
        filterGeneration += 1
        let generation = filterGeneration
        if !frame.contacts.isEmpty { nativeMouseFilter?.contactActive = true }
        else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.filterGeneration == generation else { return }
                self.nativeMouseFilter?.contactActive = false
            }
        }
        if calibrationWindow != nil { handleCalibration(frame); return }
        if calibrationAwaitingFinalLift {
            if frame.contacts.isEmpty { calibrationAwaitingFinalLift = false }
            return
        }
        func mapContact(_ contact: Contact) -> Contact {
            let point = calibration.map(contact.position)
            return Contact(id: contact.id, position: Point(x: min(1, max(0, point.x)), y: min(1, max(0, point.y))), isPalm: contact.isPalm)
        }
        let mapped = frame.contacts.map(mapContact)
        let transformed = TouchFrame(time: frame.time, contacts: mapped, lifts: frame.lifts?.map(mapContact), scanTime: frame.scanTime)
        let hadContacts = !previousContacts.isEmpty
        if !hadContacts && !mapped.isEmpty {
            returnGeneration += 1
            if let point = CGEvent(source: nil)?.location, let bounds = poster?.displayBounds, !bounds.contains(point) { pointerAnchor = point }
            else { pointerAnchor = nil }
        }
        previousContacts = mapped; lastFrameTime = frame.time; lastWallTime = ProcessInfo.processInfo.systemUptime
        view?.contacts = mapped
        process(transformed)
        if hadContacts && mapped.isEmpty { schedulePointerReturn() }
    }
    func schedulePointerReturn() {
        guard let anchor = pointerAnchor, let lastTouchLocation = CGEvent(source: nil)?.location else { return }
        let generation = returnGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.enabled, self.returnGeneration == generation, self.previousContacts.isEmpty,
                  let current = CGEvent(source: nil)?.location,
                  hypot(current.x - lastTouchLocation.x, current.y - lastTouchLocation.y) < 2 else { return }
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: anchor, mouseButton: .left)?.post(tap: .cghidEventTap)
            self.pointerAnchor = nil
        }
    }
    func process(_ frame: TouchFrame) {
        let before = engine.diagnosticState
        let events = engine.advance(frame)
        diagnostic?.transition(time: frame.time, before: before, after: engine.diagnosticState)
        for event in events {
            switch event {
            case .move, .gestureLocation: break
            case .buttonDown(_, let button, let count):
                view?.label = button == 1 ? "Right-click" : (count > 1 ? "Double-click / drag" : "Click / drag")
            case .buttonUp: break
            case .scroll, .scrollEnd: view?.label = "Two-finger scroll"
            case .momentum, .momentumEnd: view?.label = "Scroll momentum"
            case .magnify, .gestureEnd: view?.label = "Pinch zoom"
            case .systemSwipe(let direction): view?.label = "Three-finger swipe \(direction)"
            }
            do { try poster?.post(event) }
            catch PostingError.unsupportedGesture { view?.label = "Gesture recognised; posting is not supported yet" }
            catch { fail(error) }
        }
    }
    func fail(_ error: Error) { disable(); message("Touch input stopped: \(error)") }
    func message(_ text: String) { let alert = NSAlert(); alert.messageText = "mac-touch"; alert.informativeText = text; alert.runModal() }
    @objc func calibrate() {
        guard enabled, let screen = targetScreen() else { message("Turn touch on and select its display before calibration."); return }
        for event in engine.cancel() { try? poster?.post(event) }
        waitingForLift = !previousContacts.isEmpty
        calibrationAwaitingFinalLift = false
        previousContacts = []; calibrationPoints = []; calibrationSampler = CalibrationSampler()
        if let calibrationRun { try? calibrationRun.finish(result: "restarted"); self.calibrationRun = nil }
        guard let displayID = screenID(screen) else { message("Could not identify the calibration display."); return }
        do { calibrationRun = try CalibrationRun(screen: screen, displayID: displayID, points: calibrationTargets, testRun: testDefaultsDomain != nil) }
        catch { message("Could not create the calibration diagnostic: \(error)"); return }
        let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
        w.level = .floating; w.isReleasedWhenClosed = false; w.setFrame(screen.frame, display: true)
        let v = TouchView(frame: NSRect(origin: .zero, size: screen.frame.size)); v.label = "Target 1 of 5: tap the red ring, then lift"; v.target = calibrationTargets[0]; v.calibrationTargets = calibrationTargets
        w.contentView = v; calibrationView = v; calibrationWindow = w
        w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        resetCalibrationTimer()
    }
    func resetCalibrationTimer() {
        calibrationTimer?.invalidate()
        calibrationTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in
            guard let self, self.calibrationWindow != nil else { return }
            try? self.calibrationRun?.finish(result: "rejected: timeout"); self.calibrationRun = nil
            self.calibrationWindow?.close(); self.calibrationWindow = nil; self.calibrationView = nil; self.calibrationPoints = []
            self.message("Calibration timed out. Try again when ready.")
        }
    }
    @objc func resetCalibration() {
        guard let profile, let screen = targetScreen(), let id = screenID(screen) else {
            message("Turn touch on and select its display before resetting calibration."); return
        }
        defaults.removeObject(forKey: "calibration-\(profile.vendorID)-\(profile.productID)-\(displayIdentity(id))")
        calibration = .identity
        message("Calibration reset for this display.")
    }
    func handleCalibration(_ frame: TouchFrame) {
        calibrationView?.contacts = frame.contacts
        guard calibrationPoints.count < calibrationTargets.count else { return }
        calibrationRun?.record(frame, target: calibrationPoints.count)
        if waitingForLift {
            if frame.contacts.isEmpty { waitingForLift = false }
            return
        }
        guard calibrationSampler.append(frame), let point = calibrationSampler.median else { return }
        let contactID = calibrationSampler.contactID
        calibrationSampler = CalibrationSampler()
        waitingForLift = !frame.contacts.isEmpty
        do { try calibrationRun?.finishTarget(index: calibrationPoints.count, id: contactID, median: point) }
        catch {
            try? calibrationRun?.finish(result: "rejected: diagnostic write failed: \(error)"); calibrationRun = nil
            calibrationTimer?.invalidate(); calibrationTimer = nil
            calibrationWindow?.close(); calibrationWindow = nil; calibrationView = nil; calibrationPoints = []
            message("Could not save the calibration diagnostic; previous calibration remains active."); return
        }
        calibrationPoints.append(point)
        if calibrationPoints.count < calibrationTargets.count {
            calibrationView?.label = "Target \(calibrationPoints.count + 1) of 5: tap the red ring, then lift"
            calibrationView?.target = calibrationTargets[calibrationPoints.count]
            resetCalibrationTimer(); return
        }
        calibrationTimer?.invalidate(); calibrationTimer = nil
        do {
            let result = try Calibration.robustFit(device: calibrationPoints, display: calibrationTargets)
            try calibrationRun?.finish(result: "accepted", fit: result.calibration, droppedIndex: result.droppedIndex)
            calibrationRun = nil
            if let profile, let screen = targetScreen(), let id = screenID(screen), let data = try? JSONEncoder().encode(result.calibration) {
                defaults.set(data, forKey: "calibration-\(profile.vendorID)-\(profile.productID)-\(displayIdentity(id))")
            }
            calibration = result.calibration
            calibrationWindow?.close(); calibrationWindow = nil; calibrationView = nil; calibrationPoints = []
            previousContacts = []; calibrationAwaitingFinalLift = waitingForLift
        } catch {
            try? calibrationRun?.finish(result: "rejected: \(error)"); calibrationRun = nil
            calibrationWindow?.close(); calibrationWindow = nil; calibrationView = nil; calibrationPoints = []
            calibrationAwaitingFinalLift = waitingForLift
            message("Calibration was rejected because the touches did not match the targets. The previous calibration is still active.")
        }
    }
    func runCalibrationSelfTest(path: String) {
        guard let screen = NSScreen.main, let id = screenID(screen) else { exit(1) }
        selectedDisplay = id; enabled = true
        func simulate(offset: Bool) -> (Calibration, [Int]) {
            calibration = .identity
            calibrate()
            var counts: [Int] = []
            for (index, target) in calibrationTargets.enumerated() {
                let raw = offset ? Point(x: 0.1 + 0.8 * target.x, y: 0.1 + 0.8 * target.y) : target
                handle(TouchFrame(time: Double(index), contacts: [Contact(id: 1, position: raw)]))
                handle(TouchFrame(time: Double(index) + 0.1, contacts: []))
                counts.append(calibrationPoints.count)
            }
            return (calibration, counts)
        }
        let (exact, exactCounts) = simulate(offset: false)
        let (offset, offsetCounts) = simulate(offset: true)
        let exactSample = exact.map(Point(x: 0.3, y: 0.7))
        let offsetSample = offset.map(Point(x: 0.3, y: 0.7))
        let passed = exactCounts == [1, 2, 3, 4, 0] && offsetCounts == [1, 2, 3, 4, 0] && calibrationWindow == nil && !calibrationAwaitingFinalLift && abs(exactSample.x - 0.3) < 1e-6 && abs(exactSample.y - 0.7) < 1e-6 && abs(offsetSample.x - 0.25) < 1e-6 && abs(offsetSample.y - 0.75) < 1e-6
        let result: [String: Any] = ["passed": passed, "exactCounts": exactCounts, "offsetCounts": offsetCounts, "exactX": exactSample.x, "exactY": exactSample.y, "offsetX": offsetSample.x, "offsetY": offsetSample.y, "isolatedDefaults": testDefaultsDomain != nil]
        guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) else { exit(1) }
        do { try data.write(to: URL(fileURLWithPath: path)) } catch { exit(1) }
        NSApp.terminate(nil)
    }
    @objc func showTest() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "Touch Test"; let v = TouchView(frame: w.contentView!.bounds); v.autoresizingMask = [.width, .height]; w.contentView = v
            view = v; window = w; w.center(); w.isReleasedWhenClosed = false
        }
        window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    @objc func quit() { NSApp.terminate(nil) }
}
if CommandLine.arguments.count == 7, CommandLine.arguments[1] == "--restore-watchdog" {
    let values = CommandLine.arguments.dropFirst(2).compactMap(Int.init)
    if values.count == 5 { runRestoreWatchdog(vendorID: values[0], productID: values[1], feature: Array(values[2...4]).map(UInt8.init)) }
    exit(0)
}
let app = NSApplication.shared
// Replay never opens the HID device, so it can run alongside the live app.
let isReplay = (CommandLine.arguments.count == 3 || CommandLine.arguments.count == 5) && CommandLine.arguments[1] == "--replay-touch"
let instance = isReplay ? nil : SingleInstance()
if !isReplay && instance == nil {
    let alert = NSAlert(); alert.messageText = "mac-touch is already running"
    alert.informativeText = "Quit the running mac-touch before starting another instance or recording a diagnostic."
    alert.runModal(); exit(1)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--record-trackpad" {
    let delegate = TrackpadRecorder(path: CommandLine.arguments[2])
    app.delegate = delegate; app.run()
} else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--native-scroll-self-test" {
    let delegate = NativeScrollTestDelegate(path: CommandLine.arguments[2])
    app.delegate = delegate; app.run()
} else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--seize-hold" {
    let delegate = SeizeHoldDelegate(path: CommandLine.arguments[2])
    app.delegate = delegate; app.run()
} else if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--self-test" {
    let delegate = SelfTestDelegate(path: CommandLine.arguments[2])
    app.delegate = delegate; app.run()
} else {
    let isSelfTest = CommandLine.arguments.contains("--calibration-self-test") || CommandLine.arguments.contains("--touch-test-snapshot")
    let domain = isSelfTest ? "org.mactouch.selftest.\(UUID().uuidString)" : nil
    let delegate = AppDelegate(defaults: domain.flatMap { UserDefaults(suiteName: $0) } ?? .standard, testDefaultsDomain: domain)
    app.delegate = delegate; withExtendedLifetime(instance) { app.run() }
}
