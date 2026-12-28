// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

extension MockMessengerEngine: MessageReferencing {
    /// Records the reply; in demo mode, plays it like a message with the same text and
    /// attachments.
    public func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        reply: OutgoingReply, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        record(.sendReply(id: id, to: destination, content: content, reply: reply))
        guard behavior == .demo else {
            emit(.outbound(id: id, status: .queued))
            return
        }
        if attachments.isEmpty {
            await send(id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil)
        } else {
            await send(
                id: id, to: destination, content: content, attachments: attachments, directOnly: directOnly, sentAt: sentAt,
                retryUntil: retryUntil
            )
        }
    }

    /// Records the reaction change and reports it queued; in demo mode, delivered a moment later.
    public func sendReaction(
        id: UUID, to destination: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date
    ) async {
        record(.sendReaction(id: id, to: destination, target: target, change: change))
        emit(.outbound(id: id, status: .queued))
        guard behavior == .demo else { return }
        later(0.4) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
    }
}

extension MockMessengerEngine: ContactSharing {
    /// Records the contact card; in demo mode, plays it like a message with the same text.
    public func send(
        id: UUID, to destination: Data, content: String, contact: SharedContact, sentAt: Date, retryUntil: Date?,
        lastAttemptAt: Date?
    ) async {
        record(.sendContact(id: id, to: destination, content: content, contact: contact, resumed: lastAttemptAt != nil))
        guard behavior == .demo else {
            emit(.outbound(id: id, status: .queued))
            return
        }
        await send(id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil)
    }
}
#endif
