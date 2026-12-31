// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Who wrote the original of a reply or the author of a reaction.
public enum MessageAuthor: Equatable, Hashable, Sendable {
    /// The owner of this identity ("You", "Replying to yourself").
    case you
    /// The peer of the conversation.
    case peer(Data)
}

/// The reply target of a conversation's draft, shown above the composer ("Replying to Alice"
/// and up to two lines of the original).
public struct ReplyTarget: Equatable, Sendable {
    /// The id of the original message.
    public let messageID: UUID
    /// Who wrote it.
    public let author: MessageAuthor
    /// Its text, or a safe label for an attachment-only message ("Photo", "Voice note", a file
    /// name). The screen shows up to two lines.
    public let excerpt: String
}

/// The quote a reply shows above its own text.
public enum ReplyQuote: Equatable, Sendable {
    /// The original is in this conversation and safe to show: its author and excerpt, and its id
    /// for Show original message.
    case original(messageID: UUID, author: MessageAuthor, excerpt: String)
    /// The original is missing, removed, unsafe, malformed or outside this conversation: show
    /// "Original message unavailable" without a name, text or tap target.
    case unavailable

    /// The text shown for an unavailable original.
    public static let unavailableText = "Original message unavailable"
}

/// What the composer explains about its reply target.
public enum ReplyDraftNotice: Equatable, Sendable {
    /// The original disappeared or became ineligible before sending: the reference was cleared,
    /// the draft kept, and nothing was sent so the user can review it.
    case originalUnavailable

    /// The text of the notice.
    public var text: String {
        ReplyQuote.unavailableText
    }
}

/// Replies to individual messages (RM-081, `mvp-replies` and `mvp-reply-details`): the draft's
/// reply target, eligibility, sending with the reference, and resolving quotes.
extension MessengerModel {
    // MARK: Eligibility

    /// Whether `message` may be answered or reacted to: a writable (not blocked) conversation and
    /// a stable message ID, from a verified incoming message, or from one of ours that was Sent,
    /// Stored for delivery or Delivered. Messages pending verification, with an invalid
    /// signature (even revealed), with active attempts, failed or stopped are not.
    public func canReference(_ message: StoredMessage) -> Bool {
        guard !isBlocked(message.peer), Self.stableHash(of: message) != nil, !message.isCheckingAttachment else { return false }
        switch message.direction {
        case .inbound:
            return message.signature == .valid || message.signature == nil
        case .outbound:
            switch message.delivery {
            case .sent?, .storedForDelivery?, .delivered?: return true
            default: return false
            }
        }
    }

    /// The LXMF hash that identifies a message on the wire: the received hash of an incoming
    /// message, the built hash of one of ours. Nil until the engine reported it.
    static func stableHash(of message: StoredMessage) -> Data? {
        let hash = message.direction == .inbound ? message.messageHash : message.outboundHash
        guard let hash, hash.count == LXMFReply.messageHashLength else { return nil }
        return hash
    }

    // MARK: Draft target

    /// The reply target of a conversation's draft, or nil. It is checked again on every read:
    /// a source that disappeared or became ineligible clears it and sets the notice.
    public func replyTarget(for destination: Data) -> ReplyTarget? {
        guard let id = replyTargets[destination] else { return nil }
        guard let original = message(id, with: destination), canReference(original) else { return nil }
        return ReplyTarget(messageID: id, author: author(of: original), excerpt: Self.excerpt(of: original))
    }

    /// Selects `messageID` as the reply target of its conversation's draft, replacing any
    /// earlier target. The draft text and attachments are kept. Returns false when the message is
    /// unknown or not eligible.
    @discardableResult
    public func setReplyTarget(_ messageID: UUID, in destination: Data) -> Bool {
        guard let original = message(messageID, with: destination), canReference(original) else { return false }
        replyTargets[destination] = messageID
        replyNotices[destination] = nil
        return true
    }

    /// Cancel reply: clears the reply target and its notice; the draft is kept.
    public func cancelReply(in destination: Data) {
        replyTargets[destination] = nil
        replyNotices[destination] = nil
    }

    /// What the composer explains about the reply target, if anything.
    public func replyNotice(for destination: Data) -> ReplyDraftNotice? {
        replyNotices[destination]
    }

    /// The reference a new message to `destination` carries: the draft's target, checked again
    /// now. When the target is no longer available, it is cleared, the notice is set and `stop`
    /// comes back true, so the send stops and the user reviews the draft.
    func takeReplyReference(for destination: Data) -> (reply: OutgoingReply?, stop: Bool) {
        guard let id = replyTargets[destination] else { return (nil, false) }
        guard let original = message(id, with: destination), canReference(original),
              let hash = Self.stableHash(of: original) else {
            replyTargets[destination] = nil
            replyNotices[destination] = .originalUnavailable
            return (nil, true)
        }
        let visible = original.previewText
        let quote = visible.isEmpty ? nil : LXMFReply.excerpt(of: visible)
        return (OutgoingReply(messageHash: hash, quote: quote), false)
    }

    /// Clears the reply target after its message was stored.
    func finishReply(for destination: Data) {
        replyTargets[destination] = nil
        replyNotices[destination] = nil
    }

    // MARK: Reading

    /// The quote a message shows, or nil when it is not a reply. The original is resolved among
    /// the messages of the same conversation by its LXMF hash; it is available only when it is
    /// still eligible to show (an incoming original needs a valid signature).
    public func replyQuote(for message: StoredMessage) -> ReplyQuote? {
        guard let reply = message.reply else { return nil }
        guard let original = resolveOriginal(reply, in: message.peer), original.id != message.id else { return .unavailable }
        return .original(messageID: original.id, author: author(of: original), excerpt: Self.excerpt(of: original))
    }

    /// The original a reply answers, for Show original message; nil when it is unavailable.
    public func originalMessage(forReply message: StoredMessage) -> StoredMessage? {
        guard case .original(let id, _, _)? = replyQuote(for: message) else { return nil }
        return self.message(id, with: message.peer)
    }

    /// The message of the conversation with `peer` that `reply` names, when it is safe to show.
    func resolveOriginal(_ reply: StoredReply, in peer: Data) -> StoredMessage? {
        guard let hash = reply.messageHash else { return nil }
        return resolveMessage(hash: hash, in: peer)
    }

    /// The message of the conversation with `peer` whose LXMF hash is `hash`, when it is safe to
    /// show: one of ours, or an incoming one with a valid signature.
    func resolveMessage(hash: Data, in peer: Data) -> StoredMessage? {
        guard hash.count == LXMFReply.messageHashLength else { return nil }
        return messages(with: peer).first { candidate in
            switch candidate.direction {
            case .inbound:
                return candidate.messageHash == hash && (candidate.signature == .valid || candidate.signature == nil)
            case .outbound:
                return candidate.outboundHash == hash
            }
        }
    }

    /// The author of a stored message.
    func author(of message: StoredMessage) -> MessageAuthor {
        message.direction == .outbound ? .you : .peer(message.peer)
    }

    /// The excerpt of a message for a quote or a reply target: its visible text (without the
    /// automatic file name label of a received photo), or a safe label for an attachment-only
    /// message ("Photo", "Voice note", a file name).
    public static func excerpt(of message: StoredMessage) -> String {
        PhotoCaption.summary(of: message)
    }

    // MARK: Sending

    /// Hands a stored outbound message to the engine: with its reply reference through
    /// `MessageReferencing`, with its contact card through `ContactSharing`, with attachments
    /// through `AttachmentSending`, else as text, resuming its pacing when `resuming` (after a stop or a relaunch).
    func dispatchOutbound(_ message: StoredMessage, resuming: Bool) async {
        if message.sendsByRadio == true { await (engine as? LXMFMessengerEngine)?.sendByRadio([message.id]) }
        if let reply = message.reply?.outgoing, let referencing = engine as? any MessageReferencing {
            var fields = LXMFAttachmentFields()
            if let records = message.attachments {
                guard let stored = store.attachmentFiles.fields(for: records, messageID: message.id) else {
                    await sendWithAttachments(message, resumingFrom: resuming ? message.lastAttemptAt : nil)
                    return
                }
                fields = stored
            }
            await referencing.send(
                id: message.id, to: message.peer, content: message.text, attachments: fields,
                directOnly: message.sendsDirectly == true, reply: reply, sentAt: message.date,
                retryUntil: message.retryDeadline, lastAttemptAt: resuming ? (message.lastAttemptAt ?? message.date) : nil
            )
            return
        }
        if let contact = message.sharedContact, let sharing = engine as? any ContactSharing {
            await sharing.send(
                id: message.id, to: message.peer, content: message.text, contact: contact, sentAt: message.date,
                retryUntil: message.retryDeadline, lastAttemptAt: resuming ? (message.lastAttemptAt ?? message.date) : nil
            )
            return
        }
        // An engine without replies or contact cards sends the text alone: it stays readable.
        if message.hasAttachments {
            await sendWithAttachments(message, resumingFrom: resuming ? message.lastAttemptAt : nil)
            return
        }
        if resuming, let pacing = engine as? any PacingPersisting {
            await pacing.resume(
                id: message.id, to: message.peer, content: message.text, sentAt: message.date,
                retryUntil: message.retryDeadline, lastAttemptAt: message.lastAttemptAt
            )
        } else {
            await engine.send(
                id: message.id, to: message.peer, content: message.text, sentAt: message.date, retryUntil: message.retryDeadline
            )
        }
    }
}
