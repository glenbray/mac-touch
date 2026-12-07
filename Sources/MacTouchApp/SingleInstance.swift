import AppKit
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
