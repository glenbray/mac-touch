import AppKit
import MacTouchCore
import MacTouchInput
import MacTouchOutput

extension AppDelegate {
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
}
