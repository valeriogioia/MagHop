// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How the transfers of one message over one route to its contact failed.
struct FailedTransfers: Sendable, Equatable {
    /// A route to a contact.
    struct Route: Hashable, Sendable {
        let interface: InterfaceID
        let nextHop: Data?
        let hops: Int
    }

    /// The most bytes of the message that left in one transfer.
    private(set) var farthest = 0
    /// How long the message waits after the latest failure; nil when that transfer got farther than
    /// every earlier one.
    private(set) var wait: TimeInterval?
    /// When the latest transfer failed.
    private(set) var failedAt = Date.distantPast

    /// Counts a transfer that ended after `completed` bytes. One that got farther than before ends
    /// the wait, since the route carries the message; any other starts it, then doubles it.
    mutating func add(completed: Int, first: TimeInterval, maximum: TimeInterval, at time: Date) {
        wait = completed > farthest ? nil : min(wait.map { $0 * 2 } ?? first, maximum)
        farthest = max(farthest, completed)
        failedAt = time
    }

    /// When the wait ends, or nil when it is over or there is none. A clock that was set back ends it.
    func waitEnd(at time: Date) -> Date? {
        guard let wait, time >= failedAt, time < failedAt.addingTimeInterval(wait) else { return nil }
        return failedAt.addingTimeInterval(wait)
    }
}

/// A limit on how often a contact's proofs and messages start a file again.
///
/// A transfer that stopped starts from zero, and each proof and each new message of the contact makes
/// what waits for it go at once (`contactIsThere`). On a slow route, where a large file fails again and
/// again, each short text of the contact would cost up to two more partial uploads. So on a route measured
/// as slow (`isSlow`), a message that fails without getting farther than before waits, from
/// `retryInterval` up to `maximumRetryInterval`, before such a sign starts it again. Each route has its
/// own wait, so a new one is used at once. On a fast route, or without a measurement, a sign always starts
/// the message: there a file usually fails because the contact closed its app. Attempts that never sent a
/// part cost little and do not count, nor does the loss of our own connection to the server. Texts of one
/// packet, the scheduled attempts and those after an announce, which have a limit of their own, do not
/// change.
extension EngineCore {
    /// Counts the failure of the transfer that a message has in flight over a link to its contact.
    func noteFailedTransfer(_ message: inout OutboundMessage) {
        guard isConnected, running, message.directTransfer?.representation == .resource, let route = message.transferRoute,
              // Our own connection was lost: that says nothing about the route beyond it.
              connections[route.interface]?.number == route.connection,
              let completed = message.reportedProgress?.completed, completed > 0 else { return }
        let key = FailedTransfers.Route(interface: route.interface, nextHop: route.nextHop, hops: route.hops)
        message.failedTransfers[key, default: FailedTransfers()].add(
            completed: completed, first: configuration.retryInterval, maximum: configuration.maximumRetryInterval, at: now()
        )
    }

    /// Whether the present route to a contact is measured as slow for files: one text and its proof took
    /// more than `repeatMaximumAnswerTime` at best (`answer`), or a full packet does at the rate of the
    /// latest files.
    func isSlow(to destination: Data, answer: TimeInterval?, at time: Date) -> Bool {
        slowTextTime(to: destination, answer: answer, at: time) != nil || slowTextTime(to: destination, answer: nil, at: time) != nil
    }

    /// Whether a message waits although its contact is there, because its transfers fail on the present
    /// route, a slow one. One that goes only to the contact itself starts when that wait ends, when its
    /// next attempt is later; one that a relay may take keeps its next attempt there.
    func holdsFile(_ id: UUID, at time: Date) -> Bool {
        guard let message = outbound[id], case .retryWait(let next) = message.phase,
              let path = router.path(to: message.destination, at: time),
              let end = message.failedTransfers[.init(interface: path.interface, nextHop: path.nextHop, hops: path.hops)]?.waitEnd(at: time)
        else { return false }
        log(String(format: "MESSAGE %@: the contact is there, but the transfer keeps failing; not before %.0f s from now",
                   id.uuidString, end.timeIntervalSince(time)))
        if message.stage == .direct, end < next {
            outbound[id]?.phase = .retryWait(until: end)
            reportAttemptState(id)
        }
        return true
    }
}
