import AppKit
import ApplicationServices
import MacTouchCore
import MacTouchOutput

/// Feeds a recorded HID stream into the same engine and event poster as live touch.
final class ReplayInput {
    struct Record: Decodable { let time: Double; let bytes: [UInt8] }
    struct File: Decodable { let descriptor: String; let reports: [Record]; let targetX: Double; let targetY: Double; let targetPID: Int32?; let legacy: Bool?; let cursorAway: Bool? }
    private let file: File
    private let descriptor: HIDTouchDescriptor
    private var engine: GestureEngine
    private var poster: EventPoster
    private var ticker: DisplayTicker?
    private var contacts: [Contact] = []
    private var offset: Point?
    private var startWall = 0.0
    private let bounds: CGRect
    private let resultURL: URL
    private var posted = 0
    private var failure: String?
    private var originalCursor: CGPoint?
    private var targetHitPID: Int32?
    private var replayCursorStart: CGPoint?
    private var visibleCursorMaxDistance = 0.0
    private var hiddenSamples = 0
    private var diagnostic: TouchDiagnostic?
    private var timers: [DispatchSourceTimer] = []
    private var late = 0.0
    init(path: String, tracePath: String? = nil) throws {
        resultURL = URL(fileURLWithPath: path + ".result.json")
        file = try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard let data = Data(base64Encoded: file.descriptor), !file.reports.isEmpty else { throw HIDDescriptorError.invalid }
        descriptor = try HIDTouchDescriptor(data: data)
        let target = CGPoint(x: file.targetX, y: file.targetY)
        guard let screen = NSScreen.screens.first(where: { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(id.uint32Value).contains(target)
        }), let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { throw HIDDescriptorError.invalid }
        bounds = CGDisplayBounds(id.uint32Value)
        var settings = GestureSettings()
        let size = CGDisplayScreenSize(id.uint32Value)
        settings.setDisplay(widthPoints: bounds.width, heightPoints: bounds.height, reportedWidthMM: size.width, reportedHeightMM: size.height)
        let trace = try tracePath.map { try TouchDiagnostic(path: $0) }
        diagnostic = trace
        engine = GestureEngine(settings: settings); poster = EventPoster(displayBounds: bounds, observer: { trace?.posted($0) })
        ticker = try DisplayTicker(displayID: id.uint32Value) { [weak self] in self?.tick() }
    }
    func start() {
        if let expectedPID = file.targetPID {
            func hitTest() -> (AXError, pid_t) {
                var hit: AXUIElement?, pid: pid_t = 0
                let status = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(file.targetX), Float(file.targetY), &hit)
                if let hit { AXUIElementGetPid(hit, &pid) }
                return (status, pid)
            }
            var (status, pid) = hitTest()
            if status == .success, pid != expectedPID {
                // Another app's window covers the target. A browser opened from a
                // background shell does not always come to the front by itself.
                NSRunningApplication(processIdentifier: expectedPID)?.activate(options: [.activateAllWindows])
                Thread.sleep(forTimeInterval: 0.5)
                (status, pid) = hitTest()
            }
            targetHitPID = pid
            guard status == .success, pid == expectedPID else {
                failure = "targetMismatch: expected \(expectedPID), got \(pid), AX \(status.rawValue)"
                writeResult(status: "failed"); NSApp.terminate(nil); return
            }
            originalCursor = CGEvent(source: nil)?.location
            guard CGWarpMouseCursorPosition((file.cursorAway == true ? CGPoint(x: 10, y: 10) : CGPoint(x: file.targetX, y: file.targetY))) == .success else {
                failure = "cursorWarpFailed"; writeResult(status: "failed"); NSApp.terminate(nil); return
            }
        }
        replayCursorStart = CGEvent(source: nil)?.location
        writeResult(status: "running")
        let first = file.reports[0].time
        startWall = ProcessInfo.processInfo.systemUptime + 2
        // asyncAfter may run a tenth of its delay late, which plays 0.1 s of reports in one burst.
        for report in file.reports {
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
            timer.schedule(deadline: .now() + max(0, report.time - first) + 2, leeway: .nanoseconds(0))
            timer.setEventHandler { [weak self] in self?.receive(report) }
            timer.resume(); timers.append(timer)
        }
        let duration = max(0, file.reports.last!.time - first)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 8) { NSApp.terminate(nil) }
    }
    private func receive(_ report: Record) {
        late = max(late, ProcessInfo.processInfo.systemUptime - startWall - (report.time - file.reports[0].time))
        guard let id = report.bytes.first, let decoded = try? descriptor.decode(reportID: Int(id), payload: Data(report.bytes.dropFirst())) else { return }
        if offset == nil, let point = decoded.contacts.first?.position {
            offset = Point(x: (file.targetX - bounds.minX) / bounds.width - point.x,
                           y: (file.targetY - bounds.minY) / bounds.height - point.y)
        }
        func map(_ contact: Contact) -> Contact {
            var value = contact
            if let offset { value.position = Point(x: contact.position.x + offset.x, y: contact.position.y + offset.y) }
            return value
        }
        contacts = decoded.contacts.map(map)
        post(engine.advance(TouchFrame(time: max(0, ProcessInfo.processInfo.systemUptime - startWall), contacts: contacts,
                                       lifts: file.legacy == true ? nil : decoded.lifts.map(map), scanTime: decoded.scanTime)))
    }
    private func tick() {
        guard startWall > 0, ProcessInfo.processInfo.systemUptime >= startWall, !contacts.isEmpty || engine.hasMomentum else { return }
        post(engine.advance(TouchFrame(time: ProcessInfo.processInfo.systemUptime - startWall, contacts: contacts, isTimer: true)))
    }
    private func post(_ events: [GestureEvent]) {
        if !events.isEmpty, let expectedPID = file.targetPID {
            var hit: AXUIElement?, pid: pid_t = 0
            let status = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(file.targetX), Float(file.targetY), &hit)
            if let hit { AXUIElementGetPid(hit, &pid) }
            guard status == .success, pid == expectedPID else {
                failure = "targetChanged: expected \(expectedPID), got \(pid), AX \(status.rawValue)"
                writeResult(status: "failed"); NSApp.terminate(nil); return
            }
        }
        for event in events {
            do {
                try poster.post(event); posted += 1
                if !poster.isCursorCaptured, let start = replayCursorStart, let point = CGEvent(source: nil)?.location {
                    visibleCursorMaxDistance = max(visibleCursorMaxDistance, hypot(point.x - start.x, point.y - start.y))
                } else { hiddenSamples += 1 }
            }
            catch {
                failure = String(describing: error)
                fputs("Replay posting failed: \(error)\n", stderr)
                writeResult(status: "failed")
                NSApp.terminate(nil); return
            }
        }
    }
    private func writeResult(status: String) {
        var result: [String: Any] = ["status": status, "accessibility": EventPoster.accessibilityGranted, "posted": posted]
        if let failure { result["error"] = failure }
        if let targetHitPID { result["targetHitPID"] = targetHitPID }
        if let start = replayCursorStart, let point = CGEvent(source: nil)?.location {
            result["cursorStart"] = [start.x, start.y]
            result["cursorCurrent"] = [point.x, point.y]
            result["visibleCursorMaxDistance"] = visibleCursorMaxDistance
            result["hiddenSamples"] = hiddenSamples
        }
        result["lateMs"] = (late * 10000).rounded() / 10
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: resultURL, options: .atomic) }
    }
    func stop() {
        ticker?.stop(); ticker = nil
        if failure == nil { post(engine.cancel()) }
        writeResult(status: failure == nil ? "complete" : "failed")
        if let originalCursor { CGWarpMouseCursorPosition(originalCursor) }
    }
}
