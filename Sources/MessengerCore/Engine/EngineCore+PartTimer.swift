// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Asks for the missing parts of incoming files as soon as they count as lost.
///
/// The tick of the engine runs once a second. That would add up to a second to every loss, often more
/// than the wait itself. So while a resource arrives, one task sleeps until its deadline
/// (`ResourceReceiver.deadline`), which every part moves. Nothing runs when no resource arrives.
extension EngineCore {
    /// The shortest sleep, in seconds.
    private static let shortestPartWait: TimeInterval = 0.02
    /// Deadlines that move closer are seen after this time, or after half of the rest when that is longer.
    private static let partWaitStep: TimeInterval = 0.1

    /// Starts the timer when a resource arrives and none runs.
    func watchIncomingParts() {
        guard partTimer == nil, running, nextPartDeadline != nil else { return }
        let run = runNumber
        partTimer = Task { [weak self] in
            while !Task.isCancelled, let wait = await self?.tickParts(run: run) {
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// When the next resource that arrives asks for missing parts. Links by radio have a time of their own
    /// (`RadioLinkClock`), and the tick is fast enough for them.
    private var nextPartDeadline: Date? {
        (responders.filter { $0.key != Self.radioInterface }.values.compactMap(\.nextPartDeadline) + links.values.compactMap(\.initiator.transfers?.nextPartDeadline)).min()
    }

    /// Runs the timers of the links whose parts are overdue. Returns the seconds to sleep, or nil when
    /// nothing arrives any more.
    private func tickParts(run: Int) -> TimeInterval? {
        guard isCurrent(run), !Task.isCancelled else { return nil }
        let time = now()
        // After a suspension the tick comes first: it tells the links that the device slept.
        if !sleptSinceLastTick(at: time) {
            for id in onlineInterfaces where responders[id]?.nextPartDeadline.map({ time >= $0 }) == true {
                if let output = responders[id]?.tick(at: time) { apply(output, on: id) }
            }
            for linkID in Array(links.keys) where links[linkID]?.initiator.transfers?.nextPartDeadline.map({ time >= $0 }) == true {
                guard let output = links[linkID]?.initiator.tick(at: time) else { continue }
                process(output, linkID: linkID)
            }
        }
        guard let next = nextPartDeadline else {
            partTimer = nil
            return nil
        }
        let rest = next.timeIntervalSince(now())
        return max(Self.shortestPartWait, min(rest, max(Self.partWaitStep, rest / 2)))
    }
}
