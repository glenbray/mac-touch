import Foundation

public enum HIDDescriptorError: Error, Equatable { case truncated, invalid, unsupported }

/// Describes input fields from Digitizer/Finger collections in a HID report descriptor.
/// Bit offsets exclude the report-ID byte; callers pass the payload without that byte.
public struct HIDTouchDescriptor {
    struct Field {
        let reportID: Int, offset: Int, size: Int, usagePage: Int, usage: Int
        let minimum: Int, maximum: Int, finger: Int
    }
    private var fields: [Field] = []
    private struct Globals {
        var page = 0, logicalMin = 0, logicalMax = 0, reportSize = 0, reportCount = 0, reportID = 0
    }
    public init(data: Data) throws {
        let bytes = [UInt8](data)
        var i = 0, global = Globals(), stack: [Globals] = [], usages: [Int] = []
        var usageMin: Int?, offsets: [Int: Int] = [:], collections: [(Int, Int, Int?)] = []
        var nextFinger = 0
        while i < bytes.count {
            let prefix = Int(bytes[i]); i += 1
            if prefix == 0xfe {
                guard i + 2 <= bytes.count else { throw HIDDescriptorError.truncated }
                let n = Int(bytes[i]); i += 2
                guard i + n <= bytes.count else { throw HIDDescriptorError.truncated }; i += n; continue
            }
            let sizeCode = prefix & 3, size = sizeCode == 3 ? 4 : sizeCode
            guard i + size <= bytes.count else { throw HIDDescriptorError.truncated }
            var value = 0
            for n in 0..<size { value |= Int(bytes[i + n]) << (8 * n) }
            i += size
            let signed = size > 0 && value & (1 << (size * 8 - 1)) != 0 ? value - (1 << (size * 8)) : value
            let type = (prefix >> 2) & 3, tag = prefix >> 4
            if type == 1 {
                switch tag {
                case 0: global.page = value
                case 1: global.logicalMin = signed
                case 2: global.logicalMax = global.logicalMin < 0 ? signed : value
                case 7: global.reportSize = value
                case 8: guard value > 0 && value < 256 else { throw HIDDescriptorError.invalid }; global.reportID = value
                case 9: global.reportCount = value
                case 10: stack.append(global)
                case 11: guard let old = stack.popLast() else { throw HIDDescriptorError.invalid }; global = old
                default: break
                }
            } else if type == 2 {
                if tag == 0 { usages.append(value) }
                if tag == 1 { usageMin = value }
                if tag == 2, let min = usageMin, value >= min, value - min < 1024 { usages.append(contentsOf: min...value) }
            } else if type == 0 {
                switch tag {
                case 10:
                    let usage = usages.first ?? 0
                    let parent = collections.last?.2
                    let finger: Int?
                    if global.page == 13 && usage == 0x22 { finger = nextFinger; nextFinger += 1 } else { finger = parent }
                    collections.append((global.page, usage, finger))
                case 12:
                    guard !collections.isEmpty else { throw HIDDescriptorError.invalid }; collections.removeLast()
                case 8:
                    guard global.reportSize >= 0, global.reportSize <= 32, global.reportCount >= 0, global.reportCount <= 4096 else { throw HIDDescriptorError.unsupported }
                    let base = offsets[global.reportID, default: 0]
                    if value & 1 == 0, value & 2 != 0,
                       collections.contains(where: { $0.0 == 13 && $0.1 == 4 }) {
                        let finger = collections.last?.2 ?? -1
                        for n in 0..<global.reportCount {
                            let usage = usages.isEmpty ? 0 : usages[min(n, usages.count - 1)]
                            fields.append(Field(reportID: global.reportID, offset: base + n * global.reportSize,
                                                size: global.reportSize, usagePage: global.page, usage: usage,
                                                minimum: global.logicalMin, maximum: global.logicalMax, finger: finger))
                        }
                    }
                    offsets[global.reportID] = base + global.reportSize * global.reportCount
                default: break
                }
                usages.removeAll(); usageMin = nil
            }
        }
        guard collections.isEmpty, !fields.isEmpty else { throw HIDDescriptorError.invalid }
    }
    public func accepts(reportID: Int) -> Bool { fields.contains { $0.reportID == reportID } }
    public func contacts(reportID: Int, payload: Data, xAxis: DeviceProfile.Axis? = nil, yAxis: DeviceProfile.Axis? = nil) throws -> [Contact] {
        try decode(reportID: reportID, payload: payload, xAxis: xAxis, yAxis: yAxis).contacts
    }
    public struct DecodedFrame {
        public let contacts: [Contact]
        public let lifts: [Contact]
        public let scanTime: Int?
    }
    public func decode(reportID: Int, payload: Data, xAxis: DeviceProfile.Axis? = nil, yAxis: DeviceProfile.Axis? = nil) throws -> DecodedFrame {
        let bytes = [UInt8](payload)
        let matching = fields.filter { $0.reportID == reportID }
        guard !matching.isEmpty else { return DecodedFrame(contacts: [], lifts: [], scanTime: nil) }
        var fingers: [Int: [Int: (Int, Field)]] = [:]
        for field in matching {
            guard field.size > 0, field.offset + field.size <= bytes.count * 8 else { throw HIDDescriptorError.truncated }
            var value = 0
            for bit in 0..<field.size where bytes[(field.offset + bit) / 8] & (1 << ((field.offset + bit) % 8)) != 0 { value |= 1 << bit }
            if field.minimum < 0 && value & (1 << (field.size - 1)) != 0 { value -= 1 << field.size }
            fingers[field.finger, default: [:]][field.usagePage * 65536 + field.usage] = (value, field)
        }
        let global = fingers[-1] ?? [:]
        let count = global[13 * 65536 + 0x54]?.0
        let scanTime = global[13 * 65536 + 0x56]?.0
        var active: [Contact] = [], lifts: [Contact] = []
        let keys = fingers.keys.filter { $0 >= 0 }.sorted()
        for (slot, finger) in keys.enumerated() {
            if let count, slot >= count { break }
            guard let values = fingers[finger], let tip = values[13 * 65536 + 0x42],
                  let id = values[13 * 65536 + 0x51], let x = values[65536 + 0x30], let y = values[65536 + 0x31],
                  x.1.maximum > x.1.minimum, y.1.maximum > y.1.minimum else { continue }
            let xmin = xAxis?.minimum ?? Double(x.1.minimum), xmax = xAxis?.maximum ?? Double(x.1.maximum)
            let ymin = yAxis?.minimum ?? Double(y.1.minimum), ymax = yAxis?.maximum ?? Double(y.1.maximum)
            guard xmax > xmin, ymax > ymin else { continue }
            let contact = Contact(id: id.0, position: Point(x: (Double(x.0) - xmin) / (xmax - xmin),
                                                      y: (Double(y.0) - ymin) / (ymax - ymin)), rawX: x.0, rawY: y.0)
            if tip.0 != 0 { active.append(contact) } else if count != nil { lifts.append(contact) }
        }
        return DecodedFrame(contacts: active, lifts: lifts, scanTime: scanTime)
    }
}
