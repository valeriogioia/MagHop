// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine keeps to tell a suspension from a destination that does not answer.
struct SuspensionState: Sendable {
    /// The time of the latest tick, or of the start of the run before its first one.
    var lastTick: Date?
    /// When the latest suspension ended, as far as the ticks noticed.
    var resumedAt: Date?
    /// New starts granted to a link, or to the wait for its path, since it last opened or failed.
    var restarts: [OutboundLinkPurpose: Int] = [:]
}

/// Suspensions while a link opens.
///
/// The clock goes on while the app or the Mac is suspended, but no packet is read: a link that
/// was opening then expires although its destination may have answered. The engine notices a
/// suspension by its tick, which comes much later than planned. A link that was opening across
/// such a gap says nothing about its destination: when it expires, it is replaced by a new link,
/// without counting a failure, and the inbox check and the messages that wait for it go on. A
/// late proof of the old link would not help, since the other side has given that link up.
///
/// The new link has the full timeout again, and that one counts, unless another gap interrupts
/// it. So a gap costs at most one new link request for each link that was opening, and after
/// `maximumRestarts` in a row the next timeout counts whatever the gaps.
extension EngineCore {
    /// Seconds between two ticks from which the time between them counts as a suspension: well
    /// above what a busy device delays a tick, and below the shortest timeout of a link (12 s).
    static let suspensionGap: TimeInterval = 5
    /// Seconds after a return within which the end of an older connection is put down to the time
    /// away: the system reports a dead socket at the first read or write.
    static let awayGrace: TimeInterval = 10
    /// Most new starts in a row for one link.
    static let maximumRestarts = 3

    /// Seconds without a tick that count as a suspension.
    private var suspensionLimit: TimeInterval { max(Self.suspensionGap, 3 * configuration.tickInterval) }

    /// Whether the device was suspended since the previous tick. A connection that ends before the
    /// next one ended with the suspension.
    func sleptSinceLastTick(at time: Date) -> Bool {
        suspension.lastTick.map { time.timeIntervalSince($0) >= suspensionLimit } ?? false
    }

    /// Whether the device was suspended after `start`, also when no tick noticed it yet. What was on
    /// its way meanwhile may have failed for that alone.
    func wasSuspended(since start: Date, at time: Date) -> Bool {
        sleptSinceLastTick(at: time) || suspension.resumedAt.map { start < $0 } ?? false
    }

    /// Whether a connection that just ended was opened before the latest suspension and ended with
    /// it: its end was reported before the first tick after it, or within `awayGrace` of that tick.
    /// What was on its way then is not lost for its size.
    func endedWithSuspension(connectedAt: Date, at time: Date) -> Bool {
        if sleptSinceLastTick(at: time) { return true }
        guard let resumedAt = suspension.resumedAt else { return false }
        return connectedAt < resumedAt && time.timeIntervalSince(resumedAt) <= Self.awayGrace
    }

    /// Notices a suspension since the previous tick, or since the run started, and marks what it
    /// interrupted: the links that were opening, a list of messages on its way, and the waits
    /// for a path to a relay, which start again.
    func noteSuspension(at time: Date) {
        let previous = suspension.lastTick
        let wasSuspended = sleptSinceLastTick(at: time)
        suspension.lastTick = time
        forgetSettledRestarts()
        guard let previous, wasSuspended else { return }
        let limit = suspensionLimit
        suspension.resumedAt = time
        voidRunningFiles()
        log(String(format: "SUSPENDED for %.0f s", time.timeIntervalSince(previous)))
        if time.timeIntervalSince(previous) >= configuration.returnAbsence {
            returnedAt = time
        }
        // The time asleep is no time a recipient left a message unanswered.
        for id in outboundOrder {
            guard let since = outbound[id]?.directSince else { continue }
            outbound[id]?.directSince = since.addingTimeInterval(max(0, time.timeIntervalSince(max(previous, since))))
        }
        // Nor is it time in which large packets did not arrive.
        for linkID in Array(links.keys) {
            links[linkID]?.initiator.noteSuspension()
        }
        for id in Array(responders.keys) {
            responders[id]?.noteSuspension()
        }
        for (linkID, link) in links where link.initiator.state == .pending {
            // A link requested after the gap, before this tick, was not interrupted.
            guard time.timeIntervalSince(link.initiator.requestedAt) >= limit else { continue }
            links[linkID]?.wasSuspended = true
        }
        if let run = inboxSync, case .listing = run.phase, let asked = run.listRequestedAt,
           time.timeIntervalSince(asked) >= limit {
            inboxSync?.listWasSuspended = true
        }
        for (purpose, until) in linkPathWaits where time >= until {
            guard case .relay(let node) = purpose, takeRestart(of: purpose) else { continue }
            log("PATH to \(node.hex): waiting again after the suspension")
            linkPathWaits[purpose] = time.addingTimeInterval(max(0, configuration.linkPathWait))
            requestPath(for: node)
        }
    }

    /// Whether a connection that just ended was opened before the app was last away (suspended, or
    /// in the background) and ended within `awayGrace` of its return: the socket died meanwhile,
    /// and the engine only learns it now, so the reconnect needs no backoff. A connection opened
    /// after the return never counts, so this skips one backoff per return.
    ///
    /// Only in the foreground, and not for a public hub other than our own servers, whose pace
    /// stays as it is.
    func endedWhileAway(connectedAt: Date, endpoint: NodeEndpoint) -> Bool {
        guard publicHubAccess == .afterDelay,
              scope(of: endpoint) == .local || configuration.isOwnServer(host: endpoint.host) else { return false }
        let time = now()
        var returns = [foregroundVisitStart, suspension.resumedAt].compactMap { $0 }
        if sleptSinceLastTick(at: time) {
            // The socket reported its end before the first tick after the suspension.
            returns.append(time)
        }
        return returns.contains { connectedAt < $0 && time.timeIntervalSince($0) <= Self.awayGrace }
    }

    /// Replaces the links that expired while opening across a suspension by new ones, before
    /// `tickLinks` would count them as failures.
    func restartSuspendedLinks(at time: Date) {
        let expired = links.filter { _, link in
            link.wasSuspended && link.initiator.state == .pending
                && time >= link.initiator.requestedAt.addingTimeInterval(link.initiator.establishmentTimeout)
        }
        for (linkID, link) in expired where takeRestart(of: link.purpose) {
            // As the reference does with a link whose proof never came, nothing is sent.
            links[linkID] = nil
            log("LINK \(linkID.hex) to \(link.purpose.destination.hex) interrupted by a suspension; opening a new one")
            resumePathWaiters(for: link.purpose.destination)
        }
    }

    /// Counts a new start for `purpose`. Returns false after `maximumRestarts` in a row.
    private func takeRestart(of purpose: OutboundLinkPurpose) -> Bool {
        let count = suspension.restarts[purpose] ?? 0
        guard count < Self.maximumRestarts else {
            suspension.restarts[purpose] = nil
            return false
        }
        suspension.restarts[purpose] = count + 1
        return true
    }

    /// Forgets the new starts of links that are not opening any more: they opened or failed.
    private func forgetSettledRestarts() {
        guard !suspension.restarts.isEmpty else { return }
        suspension.restarts = suspension.restarts.filter { purpose, _ in
            openingLinks[purpose] != nil || linkPathWaits[purpose] != nil
                || links.values.contains { $0.purpose == purpose && $0.initiator.state == .pending }
        }
    }
}
