// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What confirmed the delivery of one of our messages.
public enum DeliveryConfirmationSource: String, Codable, Equatable, Sendable {
    /// A packet proof from the recipient's device (direct delivery).
    case deliveryProof
    /// A delivery receipt from the recipient's app (after it collected the message from a relay).
    case deliveryReceipt
}

/// How and when the delivery of one of our messages was confirmed, for Message info.
public struct DeliveryConfirmation: Codable, Equatable, Sendable {
    /// What confirmed it.
    public var source: DeliveryConfirmationSource
    /// When this device received the confirmation. A receipt names the message only, so the
    /// message may have arrived earlier.
    public var confirmedAt: Date

    /// Creates a confirmation.
    public init(source: DeliveryConfirmationSource, confirmedAt: Date) {
        self.source = source
        self.confirmedAt = confirmedAt
    }
}

/// A received message the app owes a delivery receipt, not yet in a receipt message.
struct QueuedReceipt: Codable, Equatable, Sendable {
    /// The sender of the message, who gets the receipt.
    var peer: Data
    /// The LXMF hash of the message.
    var messageHash: Data
    /// When the message was received.
    var receivedAt: Date
}

/// A receipt message handed to the engine and not finished yet. It is handed again, identical,
/// after a relaunch until its window ends.
struct PendingReceipt: Codable, Equatable, Sendable {
    /// The id given to `DeliveryReceiptHandling.sendDeliveryReceipt`.
    var id: UUID
    /// The recipient of the receipt.
    var peer: Data
    /// The hashes it names.
    var messageHashes: [Data]
    /// The LXMF timestamp of the receipt message.
    var issuedAt: Date
    /// When the engine stops trying.
    var retryUntil: Date
}

/// A contact whose marker was seen.
struct ReceiptSupportEntry: Codable, Equatable, Sendable {
    /// The contact's `lxmf.delivery` destination hash.
    var destination: Data
    /// When the marker was first seen on a verified message from it.
    var since: Date
}

/// The delivery receipt bookkeeping the store keeps in `receipts.json`.
struct ReceiptLedger: Codable, Equatable, Sendable {
    /// Contacts whose marker was seen.
    var support: [ReceiptSupportEntry] = []
    /// Received messages waiting to be named in a receipt, oldest first.
    var queued: [QueuedReceipt] = []
    /// Receipt messages handed to the engine and not finished.
    var pending: [PendingReceipt] = []
    /// Hashes of received messages already answered (or queued), oldest first, so that each
    /// message gets one receipt across launches.
    var answered: [Data] = []
    /// When the latest receipt messages were created, for the hourly limit.
    var sentTimes: [Date] = []
    /// The first launch of a version with delivery receipts: outbound messages from before it
    /// certainly did not request one.
    var introducedAt: Date?

    /// Most hashes remembered in `answered`.
    static let answeredCapacity = 2048
    /// Most contacts remembered in `support`.
    static let supportCapacity = 1024
    /// Most messages waiting in `queued`.
    static let queueCapacity = 512
}

/// Delivery receipts in the store: hashes of our messages, confirmations, contact support, and
/// the receipts this device owes.
extension MessengerStore {
    /// When this store first ran with delivery receipts; nil only before it was loaded.
    public var receiptsAvailableSince: Date? {
        receiptLedger.introducedAt
    }

    /// Writes since when messages carry the markers with the next flush, unless it is saved already:
    /// a relaunch must decide the same for a message as before.
    func keepIntroductions() {
        if receiptsIntroductionUnsaved {
            receiptsDirty = true
        }
        if profilesIntroductionUnsaved {
            profilesDirty = true
        }
        if statusesIntroductionUnsaved {
            statusesDirty = true
        }
    }

    /// Records the LXMF hash the engine built for one of our messages, and whether it asked for
    /// a receipt. The first choice the engine reports is kept, in place of the one stored before it was
    /// built. Returns the message when it changed.
    @discardableResult
    public func recordOutboundMessage(id: UUID, messageHash: Data, requestsReceipt: Bool) -> StoredMessage? {
        keepIntroductions()
        return mutateOutbound(id) { message in
            guard message.outboundHash != messageHash || message.requestsReceipt == nil else { return false }
            if message.outboundHash == nil || message.requestsReceipt == nil { message.requestsReceipt = requestsReceipt }
            message.outboundHash = Data(messageHash)
            return true
        }
    }

    /// Applies a delivery receipt from `source` naming `messageHash`: the outbound message to
    /// that peer with that hash, which asked for a receipt and is not delivered yet, becomes
    /// delivered, confirmed by a receipt at `confirmedAt`. A failed, expired, or stopped message
    /// is delivered too: later evidence wins. Returns the message, or nil when no message
    /// matches (unknown or deleted hash, another sender, no request, already delivered).
    @discardableResult
    public func applyDeliveryReceipt(messageHash: Data, from source: Data, at confirmedAt: Date) -> StoredMessage? {
        guard messageHash.count == 32, let match = messages(with: source).first(where: {
            $0.direction == .outbound && $0.peer == source && $0.outboundHash == messageHash
        }) else { return nil }
        return mutateOutbound(match.id) { message in
            guard message.requestsReceipt == true, message.peer == source else { return false }
            let current = message.delivery ?? .queued
            let next = DeliveryState.delivered(at: confirmedAt)
            guard current.accepts(next) else { return false }
            message.delivery = next
            message.confirmation = DeliveryConfirmation(source: .deliveryReceipt, confirmedAt: confirmedAt)
            return true
        }
    }

    /// The contacts whose marker was seen, with the time it was first seen.
    public var receiptSupport: [Data: Date] {
        Dictionary(receiptLedger.support.map { ($0.destination, $0.since) }, uniquingKeysWith: min)
    }

    /// Records that a verified message from `destination` carried the marker. Returns true when
    /// the contact was not known to support receipts.
    @discardableResult
    func recordReceiptSupport(_ destination: Data, at date: Date) -> Bool {
        guard destination.count == 16, !receiptLedger.support.contains(where: { $0.destination == destination }) else {
            return false
        }
        receiptLedger.support.append(ReceiptSupportEntry(destination: Data(destination), since: date))
        if receiptLedger.support.count > ReceiptLedger.supportCapacity {
            receiptLedger.support.removeFirst(receiptLedger.support.count - ReceiptLedger.supportCapacity)
        }
        receiptsDirty = true
        return true
    }

    /// Queues a receipt for a received message, unless it was answered already. Returns true
    /// when it was queued.
    @discardableResult
    func queueReceipt(for messageHash: Data, from peer: Data, receivedAt: Date) -> Bool {
        guard messageHash.count == 32, peer.count == 16, !receiptLedger.answered.contains(messageHash) else { return false }
        receiptLedger.answered.append(Data(messageHash))
        if receiptLedger.answered.count > ReceiptLedger.answeredCapacity {
            receiptLedger.answered.removeFirst(receiptLedger.answered.count - ReceiptLedger.answeredCapacity)
        }
        receiptLedger.queued.append(QueuedReceipt(peer: Data(peer), messageHash: Data(messageHash), receivedAt: receivedAt))
        if receiptLedger.queued.count > ReceiptLedger.queueCapacity {
            receiptLedger.queued.removeFirst(receiptLedger.queued.count - ReceiptLedger.queueCapacity)
        }
        receiptsDirty = true
        return true
    }

    /// Remembers a received message as answered without queueing a receipt (it arrived while
    /// Send delivery receipts was off), so that turning the setting on never answers it later.
    func skipReceipt(for messageHash: Data) {
        guard messageHash.count == 32, !receiptLedger.answered.contains(messageHash) else { return }
        receiptLedger.answered.append(Data(messageHash))
        if receiptLedger.answered.count > ReceiptLedger.answeredCapacity {
            receiptLedger.answered.removeFirst(receiptLedger.answered.count - ReceiptLedger.answeredCapacity)
        }
        receiptsDirty = true
    }

    /// Whether some received messages wait to be named in a receipt.
    var hasQueuedReceipts: Bool {
        !receiptLedger.queued.isEmpty
    }

    /// The receipt messages handed to the engine and not finished.
    var pendingReceipts: [PendingReceipt] {
        receiptLedger.pending
    }

    /// Forgets queued receipts older than `window` and pending ones whose window ended.
    func expireReceipts(now: Date, window: TimeInterval) {
        let queued = receiptLedger.queued.filter { now.timeIntervalSince($0.receivedAt) < window }
        let pending = receiptLedger.pending.filter { now < $0.retryUntil }
        let times = receiptLedger.sentTimes.filter { now.timeIntervalSince($0) < 3600 }
        guard queued != receiptLedger.queued || pending != receiptLedger.pending || times != receiptLedger.sentTimes else {
            return
        }
        receiptLedger.queued = queued
        receiptLedger.pending = pending
        receiptLedger.sentTimes = times
        receiptsDirty = true
    }

    /// Turns the queued receipts of the oldest waiting peer into one pending receipt message
    /// (up to `LXMFDeliveryReceipt.maximumHashesPerReceipt` hashes), unless `limit` receipt
    /// messages were created within the last hour. Returns it, or nil when nothing is queued or
    /// the limit is reached.
    func nextReceiptBatch(now: Date, window: TimeInterval, limit: Int, maximumHashes: Int) -> PendingReceipt? {
        guard let peer = receiptLedger.queued.first?.peer else { return nil }
        guard receiptLedger.sentTimes.filter({ now.timeIntervalSince($0) < 3600 }).count < limit else { return nil }
        var hashes: [Data] = []
        receiptLedger.queued.removeAll { entry in
            guard entry.peer == peer, hashes.count < maximumHashes else { return false }
            hashes.append(entry.messageHash)
            return true
        }
        let pending = PendingReceipt(
            id: UUID(), peer: peer, messageHashes: hashes, issuedAt: now.asStored, retryUntil: now.addingTimeInterval(window)
        )
        receiptLedger.pending.append(pending)
        receiptLedger.sentTimes.append(now)
        receiptsDirty = true
        return pending
    }

    /// When the next receipt message may be created under the hourly `limit`; nil when now.
    func nextReceiptSlot(now: Date, limit: Int) -> Date? {
        let recent = receiptLedger.sentTimes.filter { now.timeIntervalSince($0) < 3600 }.sorted()
        guard recent.count >= limit, let oldest = recent.first else { return nil }
        return oldest.addingTimeInterval(3600)
    }

    /// Forgets a pending receipt once the engine finished it. Returns true when it was pending.
    @discardableResult
    func finishReceipt(id: UUID) -> Bool {
        guard receiptLedger.pending.contains(where: { $0.id == id }) else { return false }
        receiptLedger.pending.removeAll { $0.id == id }
        receiptsDirty = true
        return true
    }

    /// Whether `id` is a receipt message this device is sending.
    func isPendingReceipt(_ id: UUID) -> Bool {
        receiptLedger.pending.contains { $0.id == id }
    }

    /// Drops every receipt not sent yet (Send delivery receipts turned off): the queue and the
    /// pending messages. Returns the ids of the pending ones, for the engine to stop. The
    /// answered hashes stay, so turning the setting on again never sends a backlog.
    func dropReceiptWork() -> [UUID] {
        let ids = receiptLedger.pending.map(\.id)
        guard !ids.isEmpty || !receiptLedger.queued.isEmpty else { return [] }
        receiptLedger.pending = []
        receiptLedger.queued = []
        receiptsDirty = true
        return ids
    }
}
