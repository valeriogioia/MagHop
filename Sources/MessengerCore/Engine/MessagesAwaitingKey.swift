// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A received message whose signature waits for its sender's key, as the app saves it so that
/// the check still runs after a relaunch: the packed message as it arrived, and where and when
/// it came from.
///
/// Everything read back from disk is untrusted: the engine unpacks the bytes again and checks
/// that hash, source and destination match before the message waits again
/// (`LinkLXMFReceiver.restorePending`).
public struct MessageAwaitingKey: Codable, Equatable, Sendable {
    /// Hash of the message (32 bytes).
    public var messageHash: Data
    /// The sender's `lxmf.delivery` destination (16 bytes).
    public var source: Data
    /// When the message was received.
    public var receivedAt: Date
    /// The route it came by.
    public var route: DeliveryRoute
    /// The packed LXMF message, as received.
    public var packed: Data

    /// Creates a saved message.
    public init(messageHash: Data, source: Data, receivedAt: Date, route: DeliveryRoute, packed: Data) {
        self.messageHash = messageHash
        self.source = source
        self.receivedAt = receivedAt
        self.route = route
        self.packed = packed
    }

    /// Length of a message hash.
    public static let hashLength = 32
    /// Length of a source destination hash.
    public static let sourceLength = 16
    /// Most messages kept waiting, as in the engine (`LinkLXMFReceiver.pendingCapacity`).
    public static let capacity = LinkLXMFReceiver.pendingCapacity
    /// Most bytes of packed messages kept waiting, all together
    /// (`LinkLXMFReceiver.pendingByteCapacity`).
    public static let byteCapacity = LinkLXMFReceiver.pendingByteCapacity
    /// Seconds a message waits before it is dropped: seven days (`LinkLXMFReceiver.pendingLifetime`).
    public static let lifetime = LinkLXMFReceiver.pendingLifetime
    /// Largest packed message kept, the engine's incoming limit
    /// (`EngineConfiguration.maximumIncomingResourceSize`).
    public static let maximumSize = EngineConfiguration().maximumIncomingResourceSize

    /// Whether the fields have the right shape and the message has not expired at `now`: the
    /// first check of an entry read from disk. Only the engine checks the bytes themselves.
    public func isPlausible(at now: Date, maximumSize: Int = Self.maximumSize) -> Bool {
        messageHash.count == Self.hashLength && source.count == Self.sourceLength
            && !packed.isEmpty && packed.count <= min(maximumSize, Self.byteCapacity)
            && receivedAt.timeIntervalSince1970.isFinite
            && receivedAt >= now.addingTimeInterval(-Self.lifetime)
    }

    /// Keeps the newest messages within `capacity` and `byteCapacity`, dropping the oldest.
    ///
    /// - Returns: The kept messages, oldest first, and the hashes of the dropped ones.
    static func bounded(
        _ messages: [MessageAwaitingKey],
        capacity: Int = Self.capacity,
        byteCapacity: Int = Self.byteCapacity
    ) -> (kept: [MessageAwaitingKey], dropped: [Data]) {
        var kept = messages.sorted { $0.receivedAt < $1.receivedAt }
        var dropped: [Data] = []
        var bytes = kept.reduce(0) { $0 + $1.packed.count }
        while !kept.isEmpty, kept.count > capacity || bytes > byteCapacity {
            let oldest = kept.removeFirst()
            bytes -= oldest.packed.count
            dropped.append(oldest.messageHash)
        }
        return (kept, dropped)
    }
}

/// What changed in the set of messages that wait for their sender's key
/// (`MessengerEvent.messagesAwaitingKey`).
public struct MessagesAwaitingKeyChange: Equatable, Sendable {
    /// Messages that started waiting, oldest first.
    public var added: [MessageAwaitingKey]
    /// Hashes of the messages that no longer wait: checked (valid or invalid), expired, pushed
    /// out by the limits, from a blocked sender, or forgotten with their chat.
    public var removed: [Data]

    /// Creates a change.
    public init(added: [MessageAwaitingKey], removed: [Data]) {
        self.added = added
        self.removed = removed
    }
}

/// An engine whose messages waiting for their sender's key survive a relaunch.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, it reports every change of
/// the waiting set (`MessengerEvent.messagesAwaitingKey`), the app saves it with the identity's
/// data (`MessengerStore.messagesAwaitingKey`), and hands the saved messages back once per launch
/// before the first `start`. The signature is then checked when the sender's announce arrives,
/// for up to `MessageAwaitingKey.lifetime`.
public protocol SenderKeyWaitPersisting: MessengerEngine {
    /// Puts back the messages saved in an earlier launch. Call it before `start`, after the
    /// block list. Messages that are not valid, expired, or from a blocked sender are reported
    /// as removed. Each sender gets one more request for its announce after the connection.
    func restoreMessagesAwaitingKey(_ messages: [MessageAwaitingKey]) async

    /// Stops waiting for the key of every message from `sources` (a deleted chat): they are
    /// never checked, and are reported as removed.
    func forgetMessagesAwaitingKey(from sources: Set<Data>) async
}

extension LXMFMessengerEngine: SenderKeyWaitPersisting {
    /// Puts back the saved messages. See `SenderKeyWaitPersisting`.
    public func restoreMessagesAwaitingKey(_ messages: [MessageAwaitingKey]) async {
        await core.restoreMessagesAwaitingKey(messages)
    }

    /// Forgets the waiting messages of `sources`. See `SenderKeyWaitPersisting`.
    public func forgetMessagesAwaitingKey(from sources: Set<Data>) async {
        await core.forgetMessagesAwaitingKey(from: sources)
    }
}

#if DEBUG
extension MockMessengerEngine: SenderKeyWaitPersisting {
    /// Records the hashes of the restored messages.
    public func restoreMessagesAwaitingKey(_ messages: [MessageAwaitingKey]) async {
        record(.restoreMessagesAwaitingKey(messages.map(\.messageHash)))
    }

    /// Records the forgotten sources.
    public func forgetMessagesAwaitingKey(from sources: Set<Data>) async {
        record(.forgetMessagesAwaitingKey(sources))
    }
}
#endif

extension EngineCore {
    /// Reports the changes of the waiting set to the app, and drops the held hidden messages and
    /// routes of messages that no longer wait. Called after every step that can change the set
    /// (a message, an announce, a link identity, the tick, the block list, a forgotten chat).
    func syncMessagesAwaitingKey() {
        let hashes = receiver.pendingMessageHashes
        let current = Set(hashes)
        guard current != reportedAwaitingKey else { return }
        let removed = reportedAwaitingKey.subtracting(current)
        let added = receiver.pendingMessages.filter { !reportedAwaitingKey.contains($0.messageHash) }.map { pending in
            MessageAwaitingKey(
                messageHash: pending.messageHash,
                source: pending.sourceHash,
                receivedAt: pending.receivedAt,
                route: awaitingKeyRoutes[pending.messageHash] ?? .direct,
                packed: pending.packed
            )
        }
        for hash in removed {
            deliveriesAwaitingKey[hash] = nil
            awaitingKeyRoutes[hash] = nil
        }
        reportedAwaitingKey = current
        emit(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: added, removed: removed.sorted { $0.hex < $1.hex })))
    }

    /// Puts back the messages saved in an earlier launch (`SenderKeyWaitPersisting`): each one
    /// waits again, counts as reported (so its late signature is reported), a hidden one
    /// (receipt, profile photo, personal status) is held again, and its sender gets a lookup
    /// with one request left (see `restoreSenderKeyLookup`).
    func restoreMessagesAwaitingKey(_ saved: [MessageAwaitingKey]) {
        let time = now()
        receiver.maximumPendingSize = configuration.maximumIncomingResourceSize
        var restored = 0
        for entry in saved.sorted(by: { $0.receivedAt < $1.receivedAt }) {
            guard entry.isPlausible(at: time, maximumSize: configuration.maximumIncomingResourceSize),
                  !refusedSources.refuses(source: entry.source),
                  let delivery = receiver.restorePending(LinkLXMFPendingMessage(
                      messageHash: entry.messageHash, sourceHash: entry.source, packed: entry.packed,
                      linkID: Self.opportunisticLinkID, receivedAt: entry.receivedAt
                  ), at: time) else { continue }
            restored += 1
            reportedMessages.insert(entry.messageHash)
            awaitingKeyRoutes[entry.messageHash] = entry.route
            // The same test as on arrival: receipts and profile or status messages are held.
            if receiveDeliveryReceipt(delivery, route: entry.route, at: entry.receivedAt) != nil
                || receiveProfileMessage(delivery, route: entry.route, at: entry.receivedAt) != nil {
                holdUntilVerified(delivery, route: entry.route, at: entry.receivedAt)
            }
            restoreSenderKeyLookup(entry.source, since: entry.receivedAt)
        }
        // The saved messages count as reported: those not restored are reported as removed.
        reportedAwaitingKey.formUnion(saved.map(\.messageHash))
        log("SENDER KEYS \(restored) of \(saved.count) saved message\(saved.count == 1 ? "" : "s") wait again for their sender's key")
        syncMessagesAwaitingKey()
    }

    /// Stops waiting for the key of a message that is dropped before it is reported (for
    /// another destination, or from a blocked sender), so it is never kept or saved.
    func dropFromAwaitingKey(_ delivery: LinkLXMFDelivery) {
        guard delivery.isPendingVerification else { return }
        let hash = delivery.message.hash
        receiver.removePending { $0.messageHash == hash }
    }

    /// Stops waiting for the key of the messages from `sources` (a deleted chat).
    func forgetMessagesAwaitingKey(from sources: Set<Data>) {
        guard !sources.isEmpty else { return }
        receiver.removePending { sources.contains($0.sourceHash) }
        for source in sources {
            senderKeyLookups[source] = nil
        }
        syncMessagesAwaitingKey()
    }
}
