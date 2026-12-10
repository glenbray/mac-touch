import AppKit
import ApplicationServices
import MacTouchCore
import MacTouchInput
import MacTouchOutput
import Darwin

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
    var zoomObserver: ZoomObserver?
    var diagnostic: TouchDiagnostic?
    var guidedCapture: GuidedCapture?
    var guidedReconnectTimer: Timer?
    var replayInput: ReplayInput?
    var filterGeneration = 0
    var displayTicker: DisplayTicker?
    var startupTimer: Timer?
    let permissionFlow = PermissionFlow()
    var permissionGuideOffered = false
    var permissionsGranted: Bool { PermissionProbe.snapshot.allGranted }
    func guidePermissions(then proceed: (() -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        permissionFlow.start(completion: proceed, onCancel: onCancel)
    }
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
            let begin = { [weak self] in
                guard let self else { return }
                do { self.diagnostic = try TouchDiagnostic(path: CommandLine.arguments[2]) }
                catch { fputs("Could not start diagnostic: \(error)\n", stderr); NSApp.terminate(nil); return }
                self.enable()
                if !self.enabled { NSApp.terminate(nil); return }
                if CommandLine.arguments[1] == "--diagnose-touch" { DispatchQueue.main.asyncAfter(deadline: .now() + 20) { NSApp.terminate(nil) } }
            }
            if permissionsGranted { begin() } else { guidePermissions(then: begin, onCancel: { NSApp.terminate(nil) }) }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--guided-touch" {
            let begin = { [weak self] in
                guard let self else { return }
                do { self.diagnostic = try TouchDiagnostic(path: CommandLine.arguments[2]) }
                catch { fputs("Could not start guided diagnostic: \(error)\n", stderr); NSApp.terminate(nil); return }
                self.enable()
                guard self.enabled, let screen = self.targetScreen(), let diagnostic = self.diagnostic else { NSApp.terminate(nil); return }
                let capture = GuidedCapture(screen: screen, diagnostic: diagnostic)
                self.guidedCapture = capture; capture.start()
                self.guidedReconnectTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    guard let self, !self.enabled else { return }
                    self.startTouch(automatic: true)
                }
            }
            if permissionsGranted { begin() } else { guidePermissions(then: begin, onCancel: { NSApp.terminate(nil) }) }
            return
        }
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--permission-panel-snapshot" {
            guidePermissions()
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                let ok = self?.permissionFlow.writeSnapshot(to: CommandLine.arguments[2]) ?? false
                exit(ok ? 0 : 1)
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
        let access = permissionsGranted
        if !access {
            status.button?.title = "Touch: permission needed"; toggleItem?.title = "Turn On / Off — permissions needed"
            if !permissionGuideOffered {
                permissionGuideOffered = true
                guidePermissions(then: { [weak self] in self?.automaticStartAttempted = false; self?.updateStartup() })
            }
            return
        }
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
        let action = TouchStartupPolicy.deviceAction(present: present, manuallyDisabled: defaults.bool(forKey: "touch-manually-disabled"), permissionsGranted: permissionsGranted, active: enabled)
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
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--permission-status" { writePermissionStatus(to: CommandLine.arguments[2]) }
if CommandLine.arguments.count == 2, CommandLine.arguments[1] == "--request-permissions" { requestPermissionsAndWait() }
let app = NSApplication.shared
let terminateSignal = quitOnTerminateSignal()
// Replay never opens the HID device, so it can run alongside the live app.
let isReplay = (CommandLine.arguments.count == 3 || CommandLine.arguments.count == 5) && CommandLine.arguments[1] == "--replay-touch"
// The panel snapshot only draws a window, so it can run beside the live app.
let isPanelSnapshot = CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--permission-panel-snapshot"
let instance = isReplay || isPanelSnapshot ? nil : SingleInstance()
if !isReplay && !isPanelSnapshot && instance == nil {
    let alert = NSAlert(); alert.messageText = "mac-touch is already running"
    alert.informativeText = "Quit the running mac-touch before starting another instance or recording a diagnostic."
    alert.runModal(); exit(1)
}
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--record-trackpad" {
    let delegate = TrackpadRecorder(path: CommandLine.arguments[2])
    app.delegate = delegate; app.run()
} else if let delegate = NativeScrollTestDelegate(arguments: CommandLine.arguments) {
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
