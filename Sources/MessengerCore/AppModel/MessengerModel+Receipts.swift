// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Whether a contact's app was seen to support delivery receipts (contact details, Offline
/// delivery). Neither value reveals the contact's current setting.
public enum ReceiptSupport: Equatable, Sendable {
    /// A verified message from this destination carried the marker, first at `since`.
    case supported(since: Date)
    /// No such message was seen.
    case notSeenYet

    /// The value of the contact details row: "Supported" or "Not seen yet".
    public var text: String {
        switch self {
        case .supported: return "Supported"
        case .notSeenYet: return "Not seen yet"
        }
    }

    /// The explanation under the value.
    public var detail: String {
        switch self {
        case .supported: return "This contact’s app has requested receipts before. A reply isn’t guaranteed."
        case .notSeenYet: return "Their app may not send a receipt for offline messages."
        }
    }
}

/// The delivery receipt work of the app model that does not persist.
struct ReceiptWork {
    /// The pending flush of queued receipts.
    var flushTask: Task<Void, Never>?
    /// Messages that asked for a receipt but whose signature was not verified yet, by hash.
    var awaitingSignature: [Data: (source: Data, receivedAt: Date, propagated: Bool)] = [:]
}

/// Delivery receipts in the app model: the Send delivery receipts setting, answering messages
/// collected from a relay, and applying the receipts of our own messages.
extension MessengerModel {
    /// How long a receipt the app owes is kept and tried: queued receipts older than this are
    /// dropped, and a receipt message stops trying after it.
    public static let receiptWindow: TimeInterval = 12 * 3600
    /// Most receipt messages created per hour.
    public static let receiptsPerHour = 30
    /// How long received messages are collected before their receipts go out, so that one
    /// receipt names a whole inbox download.
    static let receiptCoalescingDelay: TimeInterval = 2

    /// Settings → Privacy → Send delivery receipts.
    public var sendsDeliveryReceipts: Bool {
        settings.sendsDeliveryReceipts
    }

    /// Turns Send delivery receipts on or off, for every contact. Off stops at once every
    /// receipt not sent yet and leaves the marker out of new messages; messages already sent
    /// keep their request, through their retries, and their late confirmations still count.
    /// Turning it on again never answers messages received meanwhile. Direct delivery proofs are
    /// not affected.
    public func setSendsDeliveryReceipts(_ enabled: Bool) async {
        guard settings.sendsDeliveryReceipts != enabled else { return }
        var updated = settings
        updated.sendsDeliveryReceipts = enabled
        settings = updated
        store.updateSettings(updated)
        let dropped = enabled ? [] : store.dropReceiptWork()
        if !enabled {
            receiptWork.flushTask?.cancel()
            receiptWork.flushTask = nil
            receiptWork.awaitingSignature = [:]
        }
        saveNow()
        guard let receipts = engine as? any DeliveryReceiptHandling else { return }
        await receipts.setRequestsDeliveryReceipts(enabled)
        for id in dropped {
            await engine.stopSending(id: id)
        }
    }

    /// Whether `destination` was seen to support delivery receipts.
    public func receiptSupport(of destination: Data) -> ReceiptSupport {
        receiptSupportSeen[destination].map { .supported(since: $0) } ?? .notSeenYet
    }

    // MARK: - Engine lifecycle

    /// Before the engine starts: the marker setting, and the marker choice of every message
    /// that will be handed back, so that each keeps the LXMF hash it was first built with.
    func prepareReceiptsForStart() async {
        guard let receipts = engine as? any DeliveryReceiptHandling else { return }
        await receipts.setRequestsDeliveryReceipts(settings.sendsDeliveryReceipts)
        for peer in store.peers where peer.hasConversation {
            for message in store.messages(with: peer.destination)
            where message.direction == .outbound && (message.delivery ?? .queued).isInProgress && !message.isAwaitingPreparation {
                await receipts.setRequestsDeliveryReceipt(message.requestsReceipt ?? false, forMessage: message.id)
            }
        }
    }

    /// Before Try again: the message keeps the marker choice it was first built with. Messages
    /// of earlier versions, which did not carry it, keep going without.
    func prepareReceiptChoice(for message: StoredMessage) async {
        guard let receipts = engine as? any DeliveryReceiptHandling else { return }
        await receipts.setRequestsDeliveryReceipt(message.requestsReceipt ?? false, forMessage: message.id)
    }

    /// After the engine started: the receipt messages still inside their window go back to
    /// it (identical, so a relay recognizes them), then the queued receipts.
    func resumeReceipts() async {
        guard settings.sendsDeliveryReceipts, let receipts = engine as? any DeliveryReceiptHandling else { return }
        store.expireReceipts(now: now(), window: Self.receiptWindow)
        for pending in store.pendingReceipts {
            // The block list takes precedence over receipt preferences.
            if isBlocked(pending.peer) {
                store.finishReceipt(id: pending.id)
                continue
            }
            await receipts.sendDeliveryReceipt(
                id: pending.id, to: pending.peer, messageHashes: pending.messageHashes, issuedAt: pending.issuedAt,
                retryUntil: pending.retryUntil
            )
        }
        await flushReceipts()
    }

    // MARK: - Events

    /// Applies the receipt side of an engine event. Returns true when the event concerned only
    /// receipts (it needs no other handling).
    func handleReceiptEvent(_ event: MessengerEvent) -> Bool {
        switch event {
        case .outboundMessage(let id, let messageHash, let requestsReceipt):
            if let message = store.recordOutboundMessage(id: id, messageHash: messageHash, requestsReceipt: requestsReceipt) {
                scheduleSave()
                reloadConversation(message.peer)
            }
            return true
        case .deliveryReceipt(let receipt):
            applyDeliveryReceipt(receipt)
            return true
        case .outbound(let id, let status):
            guard store.isPendingReceipt(id) else { return false }
            switch status {
            case .delivered, .storedForDelivery, .failed, .relayFailed:
                store.finishReceipt(id: id)
                scheduleSave()
            default:
                break
            }
            return true
        case .outboundAttempt(let id, _), .outboundSchedule(let id, _), .outboundRoute(let id, _):
            return store.isPendingReceipt(id)
        case .received(let inbound):
            noteReceivedForReceipts(inbound)
            return false
        case .signatureUpdated(let messageHash, let signature):
            if let waiting = receiptWork.awaitingSignature.removeValue(forKey: messageHash), signature == .valid {
                noteVerifiedMarker(messageHash: messageHash, source: waiting.source, receivedAt: waiting.receivedAt,
                                   propagated: waiting.propagated)
            }
            return false
        case .inboxSync(.finished), .inboxSync(.failed):
            if store.hasQueuedReceipts {
                scheduleReceiptFlush(after: 0)
            }
            return false
        default:
            return false
        }
    }

    /// Marks our messages named by a valid receipt as delivered: only those to the receipt's
    /// sender that asked for a receipt. Their remaining attempts stop. Unknown, deleted, or
    /// mismatched hashes change nothing.
    private func applyDeliveryReceipt(_ receipt: IncomingDeliveryReceipt) {
        var changed: [StoredMessage] = []
        for hash in receipt.messageHashes {
            if let message = store.applyDeliveryReceipt(messageHash: hash, from: receipt.source, at: receipt.receivedAt) {
                changed.append(message)
            }
        }
        guard !changed.isEmpty else { return }
        for message in changed {
            // A confirmed message with attachments has no transfer left to show.
            outboundTransfers[message.id] = nil
            outboundAttempts[message.id] = nil
            backgroundActivity?.sendingStopped(message.id)
        }
        saveNow()
        reloadConversation(receipt.source)
        let engine = engine
        Task {
            for message in changed {
                await engine.stopSending(id: message.id)
            }
        }
    }

    /// Notes a received message that carries the marker: the sender supports receipts, and a
    /// message collected from a relay gets one. A message whose signature is not verified yet
    /// waits for the verdict; one with an invalid signature gets nothing.
    private func noteReceivedForReceipts(_ inbound: InboundMessage) {
        guard inbound.requestsDeliveryReceipt, inbound.source != engine.ownDestination else { return }
        switch inbound.signature {
        case .valid:
            noteVerifiedMarker(messageHash: inbound.messageHash, source: inbound.source, receivedAt: inbound.receivedAt,
                               propagated: inbound.route == .propagated)
        case .unknownSender:
            receiptWork.awaitingSignature[inbound.messageHash] = (inbound.source, inbound.receivedAt, inbound.route == .propagated)
            if receiptWork.awaitingSignature.count > 256, let any = receiptWork.awaitingSignature.keys.first {
                receiptWork.awaitingSignature[any] = nil
            }
        case .invalid:
            break
        }
    }

    /// Records the support of a verified sender and, for a message collected from a relay
    /// while Send delivery receipts is on, queues its receipt once. Direct deliveries were
    /// already proved by the recipient, so they need none.
    private func noteVerifiedMarker(messageHash: Data, source: Data, receivedAt: Date, propagated: Bool) {
        let now = now()
        if store.recordReceiptSupport(source, at: now) {
            receiptSupportSeen = store.receiptSupport
            scheduleSave()
        }
        guard propagated else { return }
        guard settings.sendsDeliveryReceipts else {
            store.skipReceipt(for: messageHash)
            scheduleSave()
            return
        }
        if store.queueReceipt(for: messageHash, from: source, receivedAt: receivedAt) {
            scheduleSave()
            scheduleReceiptFlush(after: Self.receiptCoalescingDelay)
        }
    }

    // MARK: - Sending receipts

    /// Flushes the queued receipts after `delay`, unless a flush is already scheduled.
    func scheduleReceiptFlush(after delay: TimeInterval) {
        if delay == 0 {
            receiptWork.flushTask?.cancel()
            receiptWork.flushTask = nil
        }
        guard receiptWork.flushTask == nil else { return }
        receiptWork.flushTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            self.receiptWork.flushTask = nil
            await self.flushReceipts()
        }
    }

    /// Hands the queued receipts to the engine, one receipt message per peer, within the hourly
    /// limit; what the limit holds back goes out when a slot frees.
    func flushReceipts() async {
        guard settings.sendsDeliveryReceipts, isEngineRunning, let receipts = engine as? any DeliveryReceiptHandling else {
            return
        }
        let time = now()
        store.expireReceipts(now: time, window: Self.receiptWindow)
        var batches: [PendingReceipt] = []
        while let batch = store.nextReceiptBatch(
            now: time, window: Self.receiptWindow, limit: Self.receiptsPerHour,
            maximumHashes: LXMFDeliveryReceipt.maximumHashesPerReceipt
        ) {
            batches.append(batch)
        }
        // Saved before the engine has them, so a relaunch hands back the same receipts.
        saveNow()
        for batch in batches {
            // Never to a blocked destination, even when the receipt was queued before the block.
            if isBlocked(batch.peer) {
                store.finishReceipt(id: batch.id)
                scheduleSave()
                continue
            }
            await receipts.sendDeliveryReceipt(
                id: batch.id, to: batch.peer, messageHashes: batch.messageHashes, issuedAt: batch.issuedAt,
                retryUntil: batch.retryUntil
            )
        }
        if store.hasQueuedReceipts, let slot = store.nextReceiptSlot(now: time, limit: Self.receiptsPerHour) {
            scheduleReceiptFlush(after: max(1, slot.timeIntervalSince(time)))
        }
    }
}

/// The confirmation part of Message info for one of our messages (`mvp-receipt-info-*`): when a
/// relay stored it and which one, when its delivery was confirmed and by what, and why a
/// message stored on a relay may stay unconfirmed.
public struct OutboundConfirmationInfo: Equatable, Sendable {
    /// The Stored on relay row: when the relay confirmed storage; nil when no relay stored it.
    public let storedOnRelay: String?
    /// The relay's name under the Stored on relay row, when known.
    public let relayName: String?
    /// The Delivered row: when the confirmation arrived; nil until delivered.
    public let delivered: String?
    /// The Confirmed by row: "Delivery proof" or "Delivery receipt"; nil until delivered.
    public let confirmedBy: String?
    /// The explanation under the Delivery rows; nil when there is none.
    public let note: String?
    /// Whether the Status row is shown: until the message is delivered.
    public let showsStatus: Bool
    /// The Receipt request row of a stored message whose request is unknown ("Not recorded");
    /// nil hides it.
    public private(set) var receiptRequest: String?

    /// The note of a message confirmed by its recipient's device.
    public static let proofNote = "The recipient’s device confirmed delivery. This doesn’t mean the message was read."
    /// The note of a message confirmed by a delivery receipt, which names the message only: the
    /// time shown is when the confirmation arrived.
    public static let receiptNote = "The message may have arrived earlier."
    /// The note of a stored message that asked for a receipt from a contact seen to support them.
    public static let pendingNote = "A receipt can take hours to arrive. If none arrives, this message will stay at “Stored for delivery.”"
    /// The note of a stored message that asked for a receipt from a contact not seen to support them.
    public static let unknownSupportNote = "This contact’s app may not confirm offline delivery. “Stored for delivery” may be the last update."
    /// The note of a stored message sent while Send delivery receipts was off.
    public static let notRequestedNote = "Delivery receipts were off in Privacy when you sent this message. No receipt was requested."
    /// The note of a stored message sent before this device had delivery receipts.
    public static let preReceiptsNote = "This message was sent before delivery receipts were available."
    /// The Receipt request row of a stored message whose request was not recorded.
    public static let notRecorded = "Not recorded"

    /// Creates the confirmation part of Message info.
    ///
    /// - Parameters:
    ///   - message: The outbound message.
    ///   - now: The current time, for "Today" and "Yesterday".
    ///   - calendar: The calendar and time zone of the displayed times.
    ///   - locale: The locale of the displayed times.
    ///   - relayName: The name of the relay that stored the message, when known.
    ///   - receiptSupport: Whether the recipient was seen to support delivery receipts.
    ///   - receiptsAvailableSince: When this device first had delivery receipts: a message
    ///     without a recorded request sent before it certainly did not ask for one.
    public init(
        message: StoredMessage,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current,
        relayName: String? = nil,
        receiptSupport: ReceiptSupport = .notSeenYet,
        receiptsAvailableSince: Date? = nil
    ) {
        let state = message.delivery ?? .queued
        var storedAt = message.storedOnRelayAt
        if storedAt == nil, case .storedForDelivery(let at) = state {
            storedAt = at
        }
        storedOnRelay = storedAt.map { MessageInfo.describeRelative($0, now: now, calendar: calendar, locale: locale) }
        let name = relayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.relayName = storedAt != nil && name?.isEmpty == false ? name : nil
        if case .delivered(let at) = state {
            let confirmedAt = message.confirmation?.confirmedAt ?? at
            let time = MessageInfo.describeRelative(confirmedAt, now: now, calendar: calendar, locale: locale)
            // A receipt names the message only: the time is when the confirmation arrived.
            delivered = message.confirmation?.source == .deliveryReceipt
                ? Self.confirmedText(confirmedAt, relative: time, now: now, calendar: calendar, locale: locale) : time
            receiptRequest = nil
            showsStatus = false
            switch message.confirmation?.source {
            case .deliveryProof?:
                confirmedBy = "Delivery proof"
                note = Self.proofNote
            case .deliveryReceipt?:
                confirmedBy = "Delivery receipt"
                note = Self.receiptNote
            case nil:
                confirmedBy = "Not recorded"
                note = nil
            }
            return
        }
        delivered = nil
        confirmedBy = nil
        receiptRequest = nil
        showsStatus = true
        guard case .storedForDelivery = state else {
            note = nil
            return
        }
        switch message.requestsReceipt {
        case true?:
            if case .supported = receiptSupport {
                note = Self.pendingNote
            } else {
                note = Self.unknownSupportNote
            }
        case false?:
            note = Self.notRequestedNote
        case nil:
            if let since = receiptsAvailableSince, message.date < since {
                note = Self.preReceiptsNote
            } else {
                note = nil
                receiptRequest = Self.notRecorded
            }
        }
    }

    /// "Confirmed at 13:42" today, else "Confirmed yesterday at 23:50" or
    /// "Confirmed 10 Dec 2026 at 23:50".
    static func confirmedText(_ date: Date, relative: String, now: Date, calendar: Calendar, locale: Locale) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            let time = date.formatted(
                Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            )
            return "Confirmed at \(time)"
        }
        guard let first = relative.first, relative.hasPrefix("Yesterday") || relative.hasPrefix("Tomorrow") else {
            return "Confirmed \(relative)"
        }
        return "Confirmed \(first.lowercased())\(relative.dropFirst())"
    }
}

extension MessengerModel {
    /// Message info of one of our messages, with the name of the relay that stored it and the
    /// recipient's receipt support.
    public func outboundMessageInfo(_ message: StoredMessage, now: Date) -> OutboundMessageInfo {
        let relayName = message.storedOnRelay.flatMap { node in
            node == MagHopInbox.destination
                ? MagHopInbox.name
                : store.relays.first { $0.destination == node }?.name ?? (relay?.destination == node ? relay?.name : nil)
        }
        return OutboundMessageInfo(
            message: message, now: now, relayName: relayName, receiptSupport: receiptSupport(of: message.peer),
            receiptsAvailableSince: store.receiptsAvailableSince, attempt: attemptState(for: message),
            recipientName: reactionSenderName(message.peer), transfer: visibleOutboundTransfer(for: message),
            radioDecision: radioDecision(for: message), needsNewServer: needsNewServer(message),
            radioWait: radioTextWait(for: message),
            radioName: radio.flatMap { radio in radio.configuration.map { RadioPresentation($0, state: radio.state).name } }
        )
    }
}
