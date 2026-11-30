import Foundation
import IOKit.hid
import MacTouchCore

/// Observes matching devices without seizing or changing their mode.
public final class TouchDeviceMonitor {
    private var manager: IOHIDManager?
    public var onChange: ((Bool) -> Void)?
    public init() {}
    public func start(profiles: [DeviceProfile]) throws {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches = profiles.map { [kIOHIDVendorIDKey: $0.vendorID, kIOHIDProductIDKey: $0.productID] }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<TouchDeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { [weak monitor] in monitor?.refresh() }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<TouchDeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { [weak monitor] in monitor?.refresh() }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
            throw LiveTouchError.manager(result)
        }
        self.manager = manager
        refresh()
    }
    public func refresh() {
        guard let manager else { return }
        let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        onChange?(!devices.isEmpty)
    }
    public func stop() {
        guard let manager else { return }
        self.manager = nil
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
    deinit { stop() }
}
