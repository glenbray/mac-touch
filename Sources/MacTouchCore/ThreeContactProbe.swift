import Foundation

extension GestureEngine {
    struct ThreeContactProbe {
        var pair: Set<Int>
        var origins: [Int: Point]
        var frames: [TouchFrame]
        var confirmations = 0
    }
    /// A third, stationary contact may be a panel artifact during a pinch.
    /// Defer classification until opposing pair movement or a three-finger
    /// translation is observable; replay the reports into the chosen path.
    /// Returns nil when the frame is not part of a probe.
    mutating func probeThirdContact(_ frame: TouchFrame) -> [GestureEvent]? {
        if var probe = threeProbe {
            if frame.isTimer { return [] }
            probe.frames.append(frame)
            let byID = frame.contacts.reduce(into: [Int: Point]()) { $0[$1.id] = $1.position }
            let pair = Array(probe.pair).sorted()
            let extra = probe.origins.keys.first { !probe.pair.contains($0) }!
            var choosePair = false, chooseThree = frame.contacts.count != 3 || frame.contacts.contains(where: \.isPalm) || probe.frames.count > 200
            if let a = byID[pair[0]], let b = byID[pair[1]], let c = byID[extra],
               let oa = probe.origins[pair[0]], let ob = probe.origins[pair[1]], let oc = probe.origins[extra] {
                let ax = (a.x - oa.x) * settings.displayWidthMM, ay = (a.y - oa.y) * settings.displayHeightMM
                let bx = (b.x - ob.x) * settings.displayWidthMM, by = (b.y - ob.y) * settings.displayHeightMM
                let da = hypot(ax, ay), db = hypot(bx, by), dc = distanceMM(c, oc)
                let separation = abs(distanceMM(a, b) - distanceMM(oa, ob))
                let opposite = da >= 1.5 && db >= 1.5 && ax * bx + ay * by < 0 && separation >= 6 && dc < 1.5
                probe.confirmations = opposite ? probe.confirmations + 1 : 0
                choosePair = probe.confirmations >= 2
                if dc >= 1.5 || (da >= 2 && db >= 2 && ax * bx + ay * by > 0) { chooseThree = true }
            }
            if !choosePair && !chooseThree { threeProbe = probe; return [] }
            threeProbe = nil; bypassThreeProbe = true
            var events: [GestureEvent] = []
            for item in probe.frames {
                if choosePair {
                    let contacts = item.contacts.filter { probe.pair.contains($0.id) }
                    let lifts = item.lifts?.filter { probe.pair.contains($0.id) }
                    events += advance(TouchFrame(time: item.time, contacts: contacts, lifts: lifts, scanTime: item.scanTime))
                } else { events += advance(item) }
            }
            bypassThreeProbe = false
            return events
        }
        if !frame.isTimer && frame.lifts != nil && panel.tracking && frame.contacts.count == 3 {
            let pair = panel.trackedFingerIDs
            let origins = frame.contacts.reduce(into: [Int: Point]()) { $0[$1.id] = $1.position }
            if pair.count == 2 && origins.count == 3 && pair.isSubset(of: Set(origins.keys)) {
                threeProbe = ThreeContactProbe(pair: pair, origins: origins, frames: [frame])
                return []
            }
        }
        return nil
    }
}
