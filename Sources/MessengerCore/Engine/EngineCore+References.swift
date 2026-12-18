// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Replies and reactions in the engine: the reply fields of outgoing messages, reaction messages
/// sent for the app, and reactions received from peers.
extension EngineCore {
    /// The fields of a message's content: its attachments, then its reply reference. Markers are
    /// appended after them when the message is built.
    static func contentFields(attachments: LXMFAttachmentFields, reply: OutgoingReply?) -> [MsgPackPair] {
        attachments.pairs + (reply?.fields ?? [])
    }

    /// Checks the reply reference of a message before it is accepted. Reports the failure and
    /// returns false when the original's hash is not a full LXMF hash.
    func replyAcceptable(_ id: UUID, reply: OutgoingReply?) -> Bool {
        guard let reply, reply.fields == nil else { return true }
        log("MESSAGE \(id) refused: the reply names an invalid message hash")
        emit(.outbound(id: id, status: .failed(reason: "The original message is not valid")))
        return false
    }

    /// Starts sending a reaction message: the hidden message pipeline, with the fallback text as
    /// content and without any marker.
    func sendReaction(id: UUID, to destination: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date) {
        let logName: String
        switch change {
        case .react(_, let replacing): logName = replacing ? "changed reaction" : "reaction"
        case .remove: logName = "reaction removal"
        }
        sendHiddenMessage(
            id: id, to: destination, fields: change.fields(target: target), prefix: "REACTION", logName: logName,
            issuedAt: issuedAt, retryUntil: retryUntil, content: change.fallbackText
        )
    }

    /// Handles a received message whose fields hold a reaction: reports it, with its signature
    /// verdict, and keeps it out of the conversation in every case (its content is only a
    /// fallback line). Returns nil when the message holds no reaction, else whether it was
    /// reported as a message (never).
    func receiveReaction(_ delivery: LinkLXMFDelivery, route: DeliveryRoute, at time: Date) -> Bool? {
        let message = delivery.message
        let target: Data
        let emoji: String?
        switch LXMFReaction.parse(fields: message.fields) {
        case .none:
            return nil
        case .malformed:
            reportedMessages.insert(message.hash)
            log("REACTION <  \(route.rawValue) from \(message.sourceHash.hex): unreadable payload; ignored")
            return false
        case .reaction(let original, let value):
            target = original
            emoji = value
        case .removal(let original):
            target = original
            emoji = nil
        }
        // Remembered, so that a later signature check of an unknown sender is reported.
        reportedMessages.insert(message.hash)
        guard delivery.signature != .invalid else {
            log("REACTION <  \(route.rawValue) from \(message.sourceHash.hex): signature invalid; ignored")
            return false
        }
        guard message.sourceHash != ownDestination else {
            log("REACTION <  from ourselves; ignored")
            return false
        }
        let sentAt = message.timestamp.isFinite && abs(message.timestamp) < 1e11 ? Date(timeIntervalSince1970: message.timestamp) : time
        let signature = Self.signature(delivery.signature)
        log("REACTION <  \(route.rawValue) from \(message.sourceHash.hex): \(emoji == nil ? "removal" : "reaction")"
            + " to \(target.prefix(8).hex), signature \(signature)")
        emit(.reaction(IncomingReaction(
            messageHash: message.hash, source: message.sourceHash, target: target, emoji: emoji, sentAt: sentAt,
            receivedAt: time, signature: signature, route: route
        )))
        return false
    }
}
