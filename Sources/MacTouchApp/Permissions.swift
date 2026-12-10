import AppKit
import ApplicationServices
import MacTouchOutput

/// Writes the app's own permission state as JSON, then exits. A status check must be
/// launched through LaunchServices (open), or macOS attributes it to the launching terminal.
func writePermissionStatus(to path: String) -> Never {
    let probe = PermissionProbe.snapshot
    let result: [String: Any] = ["accessibility": probe.accessibility, "inputMonitoring": probe.inputMonitoring, "inputMonitoringPreflight": CGPreflightListenEventAccess()]
    guard let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) else { exit(1) }
    do { try data.write(to: URL(fileURLWithPath: path)) } catch { exit(1) }
    exit(0)
}

/// Shows both system prompts so the app is listed in Privacy & Security, waits for
/// the grants, then exits. The normal launch never prompts on its own.
func requestPermissionsAndWait() -> Never {
    _ = CGRequestListenEventAccess(); EventPoster.requestAccessibility()
    let deadline = Date().addingTimeInterval(3600)
    while Date() < deadline, !(CGPreflightListenEventAccess() && EventPoster.accessibilityGranted) {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }
    exit(0)
}

/// Makes SIGTERM take the normal quit path, so the device mode is restored and a
/// capture can be stopped from a script without an Apple Event.
func quitOnTerminateSignal() -> DispatchSourceSignal {
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler { NSApp.terminate(nil) }
    source.resume()
    return source
}
