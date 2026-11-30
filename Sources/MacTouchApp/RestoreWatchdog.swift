import AppKit
import IOKit.hid
import Foundation

/// The parent keeps stdin open while it owns the controller. EOF without the
/// clean-close marker means it died or failed to restore the original mode.
func runRestoreWatchdog(vendorID: Int, productID: Int, feature: [UInt8]) {
    FileHandle.standardOutput.write(Data([0x52]))
    let completion = FileHandle.standardInput.readDataToEndOfFile()
    if completion == Data([0x4e]) { return }
    for _ in 0..<50 {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID] as CFDictionary)
        if IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
            let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
            if devices.count == 1, let device = devices.first, IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess {
                var report = feature
                let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, Int(report[0]), &report, report.count)
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
                IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
                if result == kIOReturnSuccess { return }
            } else { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
        }
        Thread.sleep(forTimeInterval: 0.1)
    }
    let alert = NSAlert(); alert.messageText = "Reconnect the touch display"
    alert.informativeText = "mac-touch could not restore the controller's original mode after stopping. Disconnect and reconnect its USB-C cable."
    alert.runModal()
}
