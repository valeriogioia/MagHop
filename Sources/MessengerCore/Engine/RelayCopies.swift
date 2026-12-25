// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A message that went to another relay because the MagHop inbox was away, kept sealed until the
/// same bytes are left on the inbox too: a recipient whose app prefers the inbox checks no other
/// relay while the inbox answers.
///
/// The sealed bytes are the ones the first relay holds, so both copies have the same transient ID:
/// a recipient that already downloaded one does not download the other, and relays that exchange
/// messages keep one. Everything read back from disk is untrusted (`isPlausible`).
public struct RelayCopy: Codable, Equatable, Sendable {
    /// The app's id of the message.
    public var id: UUID
    /// The recipient's `lxmf.delivery` destination (16 bytes).
    public var recipient: Data
    /// When the first relay confirmed storing the message.
    public var storedAt: Date
    /// The message sealed for the recipient, followed by its propagation stamp.
    public var stamped: Data
    /// Uploads of this copy that failed.
    public var failures: Int

    /// Creates a copy to leave.
    public init(id: UUID, recipient: Data, storedAt: Date, stamped: Data, failures: Int = 0) {
        self.id = id
        self.recipient = recipient
        self.storedAt = storedAt
        self.stamped = stamped
        self.failures = failures
    }

    /// Largest sealed message copied, in bytes: the default limit of a relay (256 KB). Most relays
    /// refuse a larger message in the first place, and it is not worth sending twice over mobile data.
    public static let maximumSize = 256_000
    /// Most copies kept waiting.
    public static let capacity = 100
    /// Most bytes of copies kept waiting, all together.
    public static let byteCapacity = 10_000_000
    /// Seconds a copy waits before it is dropped: seven days, after which a relay not heard any more
    /// is not used either (`PropagationNodeSelector.Configuration.maximumAge`). Relays keep a
    /// message 30 days.
    public static let lifetime: TimeInterval = 7 * 24 * 3600

    /// The sealed message without its stamp.
    var sealed: Data {
        Data(stamped.dropLast(LXMFPropagationStamp.length))
    }

    /// The propagation stamp.
    var stamp: Data {
        Data(stamped.suffix(LXMFPropagationStamp.length))
    }

    /// The transient ID of the message on every relay.
    var transientID: Data {
        RNSHash.full(sealed)
    }

    /// Whether the fields have the right shape and the copy has not expired at `now`.
    public func isPlausible(at now: Date) -> Bool {
        recipient.count == RNSHash.truncatedLength && stamped.count <= Self.maximumSize
            && stamped.count > recipient.count + LXMFPropagationStamp.length && Data(stamped.prefix(recipient.count)) == recipient
            && failures >= 0 && storedAt.timeIntervalSince1970.isFinite
            && storedAt >= now.addingTimeInterval(-Self.lifetime)
            // A time far in the future (a clock that moved back) would never expire.
            && storedAt <= now.addingTimeInterval(86_400)
    }

    /// Keeps the newest copies within `capacity` and `byteCapacity`, dropping the oldest.
    ///
    /// - Returns: The ids of the dropped copies.
    static func dropped(
        from copies: some Collection<RelayCopy>, capacity: Int = Self.capacity, byteCapacity: Int = Self.byteCapacity
    ) -> [UUID] {
        var count = copies.count
        var bytes = copies.reduce(0) { $0 + $1.stamped.count }
        var dropped: [UUID] = []
        for copy in copies.sorted(by: { $0.storedAt < $1.storedAt }) where count > capacity || bytes > byteCapacity {
            count -= 1
            bytes -= copy.stamped.count
            dropped.append(copy.id)
        }
        return dropped
    }
}

/// What changed in the set of copies that wait for the MagHop inbox (`MessengerEvent.relayCopies`).
public struct RelayCopiesChange: Equatable, Sendable {
    /// Copies that started waiting, or changed.
    public var saved: [RelayCopy]
    /// Ids of the messages whose copy no longer waits: left on the inbox, no longer needed, or dropped.
    public var removed: [UUID]

    /// Creates a change.
    public init(saved: [RelayCopy] = [], removed: [UUID] = []) {
        self.saved = saved
        self.removed = removed
    }
}

/// An engine whose copies for the MagHop inbox survive a relaunch.
///
/// Optional on top of `MessengerEngine`: the engine reports every change
/// (`MessengerEvent.relayCopies`), the app saves it (`MessengerStore.relayCopies`), and hands the
/// saved copies back once per launch before the first `start`. `stopSending(id:)` also drops the
/// copy of a message: the app calls it when a receipt arrived or the message was deleted.
public protocol RelayCopyPersisting: MessengerEngine {
    /// Puts back the copies saved in an earlier launch. Call it before `start`, after the block
    /// list. Copies that are not valid, expired, or for a blocked recipient are reported as removed.
    func restoreRelayCopies(_ copies: [RelayCopy]) async
}

extension LXMFMessengerEngine: RelayCopyPersisting {
    /// Puts back the saved copies. See `RelayCopyPersisting`.
    public func restoreRelayCopies(_ copies: [RelayCopy]) async {
        await core.restoreRelayCopies(copies)
    }
}

#if DEBUG
extension MockMessengerEngine: RelayCopyPersisting {
    /// Records the ids of the restored copies.
    public func restoreRelayCopies(_ copies: [RelayCopy]) async {
        record(.restoreRelayCopies(copies.map(\.id)))
    }
}
#endif
