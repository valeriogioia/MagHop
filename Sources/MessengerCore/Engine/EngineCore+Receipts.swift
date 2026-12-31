// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine keeps for delivery receipts (see `DeliveryReceiptHandling`).
struct EngineReceiptState: Sendable {
    /// Whether new messages carry the marker "accepts delivery receipts".
    var marksNewMessages = false
    /// The marker choice of messages the app hands back, used once when they are built.
    var overrides: [UUID: Bool] = [:]
    /// Ids of the receipt messages sent in this run, for the log.
    var receiptIDs = BoundedRecentSet<UUID>(capacity: 512)
}

/// Delivery receipts: the marker on outgoing messages, receipts sent on behalf of the app, and
/// receipts received from peers.
extension EngineCore {
    /// Sets whether the messages built from now on carry the marker.
    func setRequestsDeliveryReceipts(_ enabled: Bool) {
        guard receiptState.marksNewMessages != enabled else { return }
        receiptState.marksNewMessages = enabled
        log("RECEIPTS new messages \(enabled ? "accept" : "do not accept") delivery receipts")
    }

    /// Sets the marker choice of one message for the next time it is built.
    func setRequestsDeliveryReceipt(_ requests: Bool, forMessage id: UUID) {
        receiptState.overrides[id] = requests
        // Bounded: choices the app set for messages that were never built again are dropped.
        if receiptState.overrides.count > 1024, let any = receiptState.overrides.keys.first(where: { $0 != id }) {
            receiptState.overrides[any] = nil
        }
    }

    /// Whether the message `send` builds next for `id` will carry the marker: its recorded
    /// choice (a retry or a resume), else the setting for new messages. Reads the choice
    /// without using it up (`withReceiptMarker` does).
    func willCarryReceiptMarker(_ id: UUID) -> Bool {
        receiptState.overrides[id] ?? receiptState.marksNewMessages
    }

    /// Whether a message set aside carries exactly `attachments`, `reply` and `contact`, with or without
    /// the markers that `withProfileMarker` and `withReceiptMarker` added: then a retry or a resume
    /// reuses it (its hash, stamps and relay deposits) instead of building a new one. The markers are
    /// added here as they are there, since the profile marker joins the map of a contact card.
    func hasSameFields(
        _ earlier: OutboundMessage, attachments: LXMFAttachmentFields, reply: OutgoingReply? = nil, contact: SharedContact? = nil
    ) -> Bool {
        let fields = earlier.message.fields
        let plain = LXMFMessage(
            destinationHash: earlier.message.destinationHash, sourceHash: earlier.message.sourceHash,
            timestamp: earlier.message.timestamp, content: "",
            fields: Self.contentFields(attachments: attachments, reply: reply, contact: contact)
        )
        let profiles = [plain, plain.addingMeta(LXMFProfilePhoto.markerFields()), plain.addingMeta(LXMFPersonalStatus.markerFields())]
        return profiles.contains { marked in
            fields == marked.fields || fields == marked.addingFields(LXMFDeliveryReceipt.markerFields()).fields
        }
    }

    /// The message that `send` builds for `id`, with the marker when the message's choice (or,
    /// for a new message, the setting) asks for it. Reports its hash to the app.
    func withReceiptMarker(_ message: LXMFMessage, for id: UUID) -> LXMFMessage {
        let requests = receiptState.overrides.removeValue(forKey: id) ?? receiptState.marksNewMessages
        let built = requests ? message.addingFields(LXMFDeliveryReceipt.markerFields()) : message
        if let hash = try? built.hash() {
            emit(.outboundMessage(id: id, messageHash: hash, requestsReceipt: requests))
        }
        return built
    }

    /// The start of a log line about a transmission of `id`: `RECEIPT >  ` for a receipt message
    /// sent in this run, so that the activity log shows "Delivery receipt sent to …" rather than
    /// an ordinary message, else `MESSAGE >  `.
    func outboundLogPrefix(_ id: UUID) -> String {
        receiptState.receiptIDs.contains(id) ? "RECEIPT >  " : "MESSAGE >  "
    }

    /// Starts sending a receipt message: the same pipeline as `send`, without the content checks
    /// (its title and content are empty) and without the marker.
    func sendDeliveryReceipt(id: UUID, to destination: Data, messageHashes: [Data], issuedAt: Date, retryUntil: Date) {
        guard outbound[id] == nil else {
            log("RECEIPT \(id) is already being sent; ignored")
            return
        }
        if let node = retired[id]?.storedOn {
            log("RECEIPT \(id) is already stored on a relay; not sent again")
            emit(.outbound(id: id, status: .storedForDelivery(at: now(), node: node)))
            return
        }
        emit(.outbound(id: id, status: .queued))
        let timestamp = issuedAt.timeIntervalSince1970
        guard destination.count == RNSHash.truncatedLength, destination != ownDestination,
              timestamp.isFinite, let fields = try? LXMFDeliveryReceipt.receiptFields(messageHashes: messageHashes) else {
            emit(.outbound(id: id, status: .failed(reason: "The receipt is not valid")))
            return
        }
        // A receipt set aside by `stop()` starts over: it is rebuilt identically (same hash).
        if retired.removeValue(forKey: id) != nil {
            retiredOrder.removeAll { $0 == id }
        }
        let message = LXMFMessage(
            destinationHash: destination, sourceHash: ownDestination, timestamp: timestamp, content: "", fields: fields
        )
        var entry = OutboundMessage(
            id: id, destination: Data(destination), message: message, windowStart: now(), deadline: retryUntil
        )
        entry.radioUse = onceByRadio(id, issuedAt: issuedAt)
        entry.needsNoAlert = Self.needsNoAlert(message)
        outbound[id] = entry
        outboundOrder.append(id)
        receiptState.receiptIDs.insert(id)
        log("RECEIPT \(id) queued for \(destination.hex): \(messageHashes.count) message(s),"
            + " trying until \(clock.string(from: retryUntil))")
        advance(id)
    }

    /// Handles a received message whose fields hold a receipt: reports it when its signature is
    /// valid, and keeps it out of the conversation in every case. Returns nil when the message
    /// is not a receipt (a malformed payload of our type counts as no receipt, so its text, if
    /// any, is shown like any message), else whether it was reported.
    func receiveDeliveryReceipt(_ delivery: LinkLXMFDelivery, route: DeliveryRoute, at time: Date) -> Bool? {
        let message = delivery.message
        guard case .receipt(let receipt) = LXMFDeliveryReceipt.parse(fields: message.fields) else { return nil }
        reportedMessages.insert(message.hash)
        guard delivery.signature == .valid else {
            log("RECEIPT <  \(route.rawValue) from \(message.sourceHash.hex), hash \(message.hash.hex): signature"
                + " \(Self.signature(delivery.signature)); ignored")
            return false
        }
        guard message.sourceHash != ownDestination else {
            log("RECEIPT <  from ourselves; ignored")
            return false
        }
        log("RECEIPT <  \(route.rawValue) from \(message.sourceHash.hex) for "
            + receipt.messageHashes.map(\.hex).joined(separator: ", "))
        emit(.deliveryReceipt(IncomingDeliveryReceipt(
            source: message.sourceHash, messageHashes: receipt.messageHashes, receivedAt: time, route: route
        )))
        return false
    }

    /// Whether a received message asks for a delivery receipt (it carries the marker).
    static func requestsDeliveryReceipt(_ message: LXMFMessage.Unpacked) -> Bool {
        LXMFDeliveryReceipt.carriesMarker(message.fields)
    }

    /// Bytes the fields of a message add to its packed payload, beyond an empty fields map.
    static func fieldsOverhead(_ message: LXMFMessage) -> Int {
        guard !message.fields.isEmpty, let packed = try? MsgPack.encode(.map(message.fields)) else { return 0 }
        return packed.count - 1
    }
}

extension EngineCore {
    /// Whether the message carries no fields but the delivery receipt and profile photo ones
    /// (markers and hidden payloads), reply references and reactions: such a message can still
    /// travel as one opportunistic packet when it is small enough, while attachments always need
    /// a link or a relay.
    static func carriesOnlyReceiptFields(_ message: LXMFMessage) -> Bool {
        message.fields.allSatisfy { pair in
            pair.key == .int(LXMFDeliveryReceipt.customTypeField) || pair.key == .int(LXMFDeliveryReceipt.customDataField)
                || pair.key == .int(LXMFProfilePhoto.customMetaField) || pair.key == .int(LXMFReply.replyToField)
                || pair.key == .int(LXMFReply.replyQuoteField) || pair.key == .int(LXMFReaction.reactionField)
        }
    }
}
