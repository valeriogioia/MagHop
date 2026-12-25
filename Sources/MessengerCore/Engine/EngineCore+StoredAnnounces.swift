// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// An engine that takes from the app when the contacts of the persisted announces were last heard.
///
/// Optional on top of `MessengerEngine`. An announce only says when the contact made it, by the
/// contact's own clock, which may be wrong.
public protocol LastHeardRestoring: MessengerEngine {
    /// Gives the times for the `knownPeers` of the next `start`, by destination hash.
    func restoreLastHeard(_ times: [Data: Date]) async
}

extension LXMFMessengerEngine: LastHeardRestoring {
    /// Gives the times for the `knownPeers` of the next `start`. See `LastHeardRestoring`.
    public func restoreLastHeard(_ times: [Data: Date]) async {
        await core.restoreLastHeard(times)
    }
}

/// Announces that waited somewhere before they reached us.
///
/// A server answers a path request with the last announce it kept, maybe hours old, whoever asked,
/// and some servers send the announces they kept again after a connect. That shows a route, not that
/// the contact is there now.
extension EngineCore {
    /// Keeps the times for the next `start` (see `LastHeardRestoring`).
    func restoreLastHeard(_ times: [Data: Date]) {
        restoredLastHeard = times
    }

    /// When the contact was heard, for an announce that is no sign that it is there now; nil for a
    /// fresh announce, which counts from its arrival. Call it before the announce is learned.
    ///
    /// - A copy of an announce we had already says nothing new: the known time stays. It may come
    ///   from another server a moment later, or hours later from a server that sends its stored ones.
    /// - The answer to a path request counts from when the contact made the announce. The contact's
    ///   clock may be wrong: the time is never before we last heard the contact, or a new name would
    ///   count as older than the one we know, and an announce from the future says nothing new about
    ///   it. Only for a contact never heard before is there no better time than the arrival then.
    /// - Any other announce is fresh, whatever its time says: servers pass an announce on when it
    ///   arrives.
    func storedAnnounceTime(_ announce: Announce, packet: Packet, at time: Date) -> Date? {
        let destination = announce.destinationHash
        let known = peers.entry(for: destination)
        let isCopy = known?.randomHash == announce.randomHash
            || router.path(to: destination, at: time)?.randomBlobs.contains(announce.randomHash) ?? false
        guard isCopy || packet.context == AnnounceBuilder.pathResponseContext else { return nil }
        let made = announce.emittedAt.flatMap { $0 <= time ? $0 : nil }
        guard let known else { return made ?? time }
        let heardAt = known.announcement.heardAt
        guard !isCopy, let made else { return heardAt }
        return max(heardAt, made)
    }
}
