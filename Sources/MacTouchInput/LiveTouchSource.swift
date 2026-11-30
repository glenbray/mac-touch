import Foundation
import IOKit.hid
import MacTouchCore

public enum LiveTouchError: Error { case manager(Int32), notFound, ambiguous, open(Int32), descriptor, mode(Int32), malformedReport, watchdog, disconnected }

/// Owns a single seized HID device. Must be started/stopped on the same run loop.
/// A mode-feature override is intentionally supplied by the caller, not inferred
/// for devices which may implement a different feature-report layout.
public final class LiveTouchSource {
    public private(set) var originalMode: UInt8?
    public var onFrame: ((TouchFrame) -> Void)?
    public var onReport: ((Int, Data, Double) -> Void)?
    public var onError: ((Error) -> Void)?
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var parser: HIDTouchDescriptor?
    private var buffer: UnsafeMutablePointer<UInt8>?
    private var originalFeature: [UInt8]?
    private var xAxis: DeviceProfile.Axis?
    private var yAxis: DeviceProfile.Axis?
    private var maximumContacts = 0
    private var watchdogPipe: Pipe?
    private var watchdog: Process?
    private let startTime = DispatchTime.now().uptimeNanoseconds
    private var previousScan: Int?
    private var previousFrameTime: Double?
    private var previousHostTime: Double?
    public init() {}
    public func start(profile: DeviceProfile, watchdogExecutable: URL) throws {
        let vendorID = profile.vendorID, productID = profile.productID
        let deviceModeReportID = profile.deviceModeReportID
        xAxis = profile.xAxis; yAxis = profile.yAxis; maximumContacts = profile.maximumContacts
        guard device == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: productID] as CFDictionary)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue); throw LiveTouchError.manager(result) }
        self.manager = manager
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, removed in
            guard let context else { return }
            let source = Unmanaged<LiveTouchSource>.fromOpaque(context).takeUnretainedValue()
            guard let device = source.device, CFEqual(device, removed) else { return }
            DispatchQueue.main.async { [weak source] in source?.onError?(LiveTouchError.disconnected) }
        }, Unmanaged.passUnretained(self).toOpaque())
        do {
            let matches = Array(IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? [])
            guard !matches.isEmpty else { throw LiveTouchError.notFound }
            guard matches.count == 1 else { throw LiveTouchError.ambiguous }
            let device = matches[0]
            let opened = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
            guard opened == kIOReturnSuccess else { throw LiveTouchError.open(opened) }
            self.device = device
            guard let descriptor = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data else { throw LiveTouchError.descriptor }
            parser = try HIDTouchDescriptor(data: descriptor)
            if let reportID = deviceModeReportID {
                guard reportID > 0 && reportID < 256 else { throw LiveTouchError.descriptor }
                var feature = [UInt8(reportID), 0, 0], length = 3
                let read = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, reportID, &feature, &length)
                guard read == kIOReturnSuccess, length == 3, feature[0] == reportID else { throw LiveTouchError.mode(read) }
                originalMode = feature[1]
                let pipe = Pipe(), ready = Pipe(), helper = Process()
                helper.executableURL = watchdogExecutable
                helper.arguments = ["--restore-watchdog", String(vendorID), String(productID)] + feature.map(String.init)
                helper.standardInput = pipe; helper.standardOutput = ready; helper.standardError = FileHandle.nullDevice
                try helper.run()
                try? pipe.fileHandleForReading.close()
                try? ready.fileHandleForWriting.close()
                guard ready.fileHandleForReading.readData(ofLength: 1) == Data([0x52]) else { throw LiveTouchError.watchdog }
                watchdog = helper; watchdogPipe = pipe
                var changed = feature; changed[1] = 2
                let write = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, reportID, &changed, changed.count)
                originalFeature = feature
                guard write == kIOReturnSuccess else { throw LiveTouchError.mode(write) }
            }
            let size = max(4096, IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0)
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size); self.buffer = buffer
            IOHIDDeviceRegisterInputReportCallback(device, buffer, size, { context, result, _, _, reportID, report, length in
                guard let context else { return }
                let source = Unmanaged<LiveTouchSource>.fromOpaque(context).takeUnretainedValue()
                guard result == kIOReturnSuccess, let parser = source.parser, parser.accepts(reportID: Int(reportID)) else { return }
                let raw = Data(bytes: report, count: length)
                let time = Double(DispatchTime.now().uptimeNanoseconds - source.startTime) / 1_000_000_000
                source.onReport?(Int(reportID), raw, time)
                let payload: Data
                if reportID == 0 { payload = raw }
                else {
                    guard let first = raw.first, UInt32(first) == reportID else { source.onError?(LiveTouchError.malformedReport); return }
                    payload = raw.dropFirst()
                }
                do {
                    let decoded = try parser.decode(reportID: Int(reportID), payload: payload, xAxis: source.xAxis, yAxis: source.yAxis)
                    guard decoded.contacts.count <= source.maximumContacts else { source.onError?(LiveTouchError.malformedReport); return }
                    let frameTime = source.frameTime(host: time, scan: decoded.scanTime)
                    source.onFrame?(TouchFrame(time: frameTime, contacts: decoded.contacts, lifts: decoded.lifts, scanTime: decoded.scanTime))
                } catch { source.onError?(error) }
            }, Unmanaged.passUnretained(self).toOpaque())
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        } catch { stop(); throw error }
    }
    private func frameTime(host: Double, scan: Int?) -> Double {
        var result = host
        if let scan, let previousScan, let previousFrameTime, let previousHostTime, host - previousHostTime < 0.1 {
            let delta = (scan - previousScan + 65536) % 65536
            if delta > 0 && delta <= 500 { result = previousFrameTime + Double(delta) * 0.0001 }
        }
        if let previousFrameTime { result = max(result, previousFrameTime) }
        previousScan = scan; previousFrameTime = result; previousHostTime = host
        return result
    }
    public func stop(deviceDisconnected: Bool = false) {
        // A removed device cannot receive a restore report. Do not leave the
        // watchdog retrying a controller that is no longer on the bus.
        var restored = originalFeature == nil || deviceDisconnected
        if let device {
            if !deviceDisconnected, var feature = originalFeature {
                let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, Int(feature[0]), &feature, feature.count)
                restored = result == kIOReturnSuccess
                if !restored { fputs("Could not restore device mode; watchdog will retry.\n", stderr) }
            }
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        }
        if restored { try? watchdogPipe?.fileHandleForWriting.write(contentsOf: Data([0x4e])) }
        try? watchdogPipe?.fileHandleForWriting.close(); watchdogPipe = nil; watchdog = nil
        buffer?.deallocate(); buffer = nil; device = nil; parser = nil; originalFeature = nil
        previousScan = nil; previousFrameTime = nil; previousHostTime = nil
        if let manager {
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
    }
    deinit { stop() }
}
