import CoreVideo
import Foundation
import MacTouchOutput

/// Schedules gesture output on the selected display's refresh cadence.
final class DisplayTicker {
    private var link: CVDisplayLink?
    private let action: () -> Void
    init(displayID: UInt32, action: @escaping () -> Void) throws {
        self.action = action
        var link: CVDisplayLink?
        guard CVDisplayLinkCreateWithCGDisplay(displayID, &link) == kCVReturnSuccess, let link else { throw PostingError.cannotCreateEvent }
        self.link = link
        let status = CVDisplayLinkSetOutputCallback(link, { _, _, _, _, _, context in
            guard let context else { return kCVReturnError }
            let ticker = Unmanaged<DisplayTicker>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { [weak ticker] in ticker?.action() }
            return kCVReturnSuccess
        }, Unmanaged.passUnretained(self).toOpaque())
        guard status == kCVReturnSuccess, CVDisplayLinkStart(link) == kCVReturnSuccess else { throw PostingError.cannotCreateEvent }
    }
    func stop() { if let link { CVDisplayLinkStop(link); self.link = nil } }
    deinit { stop() }
}
