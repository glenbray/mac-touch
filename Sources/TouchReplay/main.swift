import Foundation
import MacTouchCore

if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--trace" { exit(traceReport(Array(CommandLine.arguments.dropFirst(2)))) }
guard CommandLine.arguments.count == 2 else { fputs("Usage: touch-replay RECORDING.jsonl\n       touch-replay --trace TRACE.jsonl [--descriptor FILE] [--mm WIDTHxHEIGHT] [--gap SECONDS]\n", stderr); exit(2) }
do {
    let recording = try Recording(contents: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
    let parser = try HIDTouchDescriptor(data: recording.device.reportDescriptor)
    let reports = recording.reports.filter { parser.accepts(reportID: Int($0.reportID)) }
    let events = try replay(recording, reportIncludesID: true)
    var counts: [String: Int] = [:]
    for item in events {
        let name: String
        switch item.event {
        case .move: name = "move"
        case .gestureLocation: name = "gestureLocation"
        case .buttonDown(_, let button, _): name = button == 1 ? "right-down" : "left-down"
        case .buttonUp(_, let button, _): name = button == 1 ? "right-up" : "left-up"
        case .scroll: name = "scroll"
        case .scrollEnd: name = "scroll-end"
        case .momentum: name = "momentum"
        case .momentumEnd: name = "momentum-end"
        case .magnify: name = "magnify"
        case .gestureEnd: name = "gesture-end"
        case .systemSwipe: name = "system-swipe"
        }
        counts[name, default: 0] += 1
        print(String(format: "%.3f %@", item.time, String(describing: item.event)))
    }
    fputs("Read \(recording.reports.count) reports, \(reports.count) digitizer reports; events: \(counts)\n", stderr)
} catch { fputs("Replay failed: \(error)\n", stderr); exit(1) }
