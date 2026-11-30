import Foundation
import IOKit.hid

struct Metadata: Encodable {
    let type = "device"
    let vendorID: Int
    let productID: Int
    let reportDescriptor: String
}

struct Record: Encodable {
    let elapsedNanoseconds: UInt64
    let reportID: UInt32
    let data: String
}

final class Recorder {
    let start = DispatchTime.now().uptimeNanoseconds
    let output: FileHandle
    var buffers: [UnsafeMutablePointer<UInt8>] = []
    var devices: [IOHIDDevice] = []
    var reports = 0
    var reportCounts: [UInt32: Int] = [:]
    let enableMultitouch: Bool
    var originalModes: [(IOHIDDevice, [UInt8])] = []
    init(path: String, enableMultitouch: Bool) throws {
        self.enableMultitouch = enableMultitouch
        guard FileManager.default.createFile(atPath: path, contents: nil),
              let file = FileHandle(forWritingAtPath: path) else {
            throw NSError(domain: "TouchRecorder", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create \(path)"])
        }
        output = file
    }
    func attach(_ device: IOHIDDevice) {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { fputs("Could not open device: \(result)\n", stderr); return }
        if enableMultitouch {
            var feature: [UInt8] = [7, 0, 0]
            var length = feature.count
            let getResult = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 7, &feature, &length)
            guard getResult == kIOReturnSuccess, length == 3, feature[0] == 7 else {
                fputs("Cannot read SiS device mode (result \(getResult), length \(length)). No mode changed.\n", stderr)
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)); return
            }
            var changed = feature; changed[1] = 2
            let setResult = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 7, &changed, changed.count)
            guard setResult == kIOReturnSuccess else {
                fputs("Cannot set SiS multitouch mode (result \(setResult)).\n", stderr)
                IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)); return
            }
            originalModes.append((device, feature))
            print("SiS mode switched from \(feature[1]) to multitouch; it will be restored at the end.")
        }
        let size = max(4096, (IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int ?? 0))
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        guard let descriptor = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data else {
            fputs("Device has no report descriptor.\n", stderr)
            if enableMultitouch, let saved = originalModes.popLast() {
                var original = saved.1
                _ = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 7, &original, original.count)
            }
            buffer.deallocate(); IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)); return
        }
        let metadata = Metadata(vendorID: 0x0457, productID: 0x0819, reportDescriptor: descriptor.base64EncodedString())
        if let encoded = try? JSONEncoder().encode(metadata) { output.write(encoded); output.write(Data([10])) }
        buffers.append(buffer); devices.append(device)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, size, { context, result, _, _, reportID, report, length in
            guard result == kIOReturnSuccess, let context = context else { return }
            let recorder = Unmanaged<Recorder>.fromOpaque(context).takeUnretainedValue()
            let record = Record(elapsedNanoseconds: DispatchTime.now().uptimeNanoseconds - recorder.start,
                                reportID: reportID, data: Data(bytes: report, count: length).base64EncodedString())
            if let data = try? JSONEncoder().encode(record) {
                recorder.output.write(data); recorder.output.write(Data([10])); recorder.reports += 1
                recorder.reportCounts[reportID, default: 0] += 1
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        print("Recording SiS 0457:0819. Reports are saved as JSON lines."); fflush(stdout)
    }
    func close() {
        for (device, var original) in originalModes {
            let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 7, &original, original.count)
            if result != kIOReturnSuccess { fputs("Could not restore device mode (\(result)); reconnect the screen.\n", stderr) }
        }
        for device in devices {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        for buffer in buffers { buffer.deallocate() }
        try? output.close()
    }
}

guard (3...4).contains(CommandLine.arguments.count), let seconds = Double(CommandLine.arguments[2]), seconds > 0, CommandLine.arguments.count == 3 || CommandLine.arguments[3] == "--multitouch" else {
    fputs("Usage: touch-recorder OUTPUT.jsonl SECONDS [--multitouch]\n", stderr); exit(2)
}
do {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: 0x0457, kIOHIDProductIDKey: 0x0819] as CFDictionary)
    IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    guard result == kIOReturnSuccess else {
        fputs("Cannot access HID devices (\(result)). Grant Input Monitoring to the terminal or recorder and retry.\n", stderr); exit(1)
    }
    let matched = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
    guard !matched.isEmpty else { fputs("No SiS 0457:0819 device found. Check the USB connection.\n", stderr); exit(1) }
    let recorder = try Recorder(path: CommandLine.arguments[1], enableMultitouch: CommandLine.arguments.count == 4)
    for device in matched { recorder.attach(device) }
    guard !recorder.devices.isEmpty else {
        recorder.close()
        try? FileManager.default.removeItem(atPath: CommandLine.arguments[1])
        fputs("No accessible SiS 0457:0819 device found. Check USB connection and Input Monitoring permission.\n", stderr); exit(1)
    }
    // Graceful termination restores the prior feature report. A force kill or crash
    // cannot be intercepted; unplug/replug the screen if that happens.
    signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN)
    let sources = [SIGINT, SIGTERM].map { number -> DispatchSourceSignal in
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { CFRunLoopStop(CFRunLoopGetMain()) }
        source.resume(); return source
    }
    CFRunLoopRunInMode(.defaultMode, seconds, false)
    sources.forEach { $0.cancel() }
    recorder.close()
    IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    print("Saved \(recorder.reports) reports to \(CommandLine.arguments[1]); report IDs: \(recorder.reportCounts).")
    if recorder.reports == 0 { exit(1) }
} catch { fputs("\(error)\n", stderr); exit(1) }
