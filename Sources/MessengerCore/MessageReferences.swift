// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// Replies (RM-081) and emoji reactions (RM-076): the contract between the engine and the app.
// See `LXMFReply` and `LXMFReaction` in RNSKit for the wire format, and TECHNICAL.md.
//
// - A reply is an ordinary message whose fields name the original by its LXMF hash, with an
//   optional short excerpt. Its text stays readable for clients that ignore the reference.
// - A reaction is a small LXMF message of its own that names the original by its LXMF hash. Its
//   content is a fallback line for clients that do not read it; this app never shows that line:
//   the engine reports a reaction with `.reaction`, never with `.received`.

/// The reference an outgoing reply carries: the original's LXMF hash and the excerpt sent with
/// it. Stored with the message, so a retry or a relaunch rebuilds the same LXMF message.
public struct OutgoingReply: Codable, Equatable, Hashable, Sendable {
    /// The full LXMF hash of the original (32 bytes).
    public var messageHash: Data
    /// The excerpt sent in the quote field (`LXMFReply.excerpt(of:)`); nil for none.
    public var quote: String?

    /// Creates a reference.
    public init(messageHash: Data, quote: String? = nil) {
        self.messageHash = Data(messageHash)
        self.quote = quote
    }

    /// The LXMF fields of the reference, or nil when the hash is not 32 bytes.
    public var fields: [MsgPackPair]? {
        try? LXMFReply.fields(replyingTo: messageHash, quote: quote)
    }
}

/// The reply reference read from a received message. Untrusted: the app resolves it against
/// the messages of the same conversation before it shows anything of the original.
public enum InboundReply: Equatable, Sendable {
    /// The message answers the message with this LXMF hash; `quote` is the sender's excerpt.
    case reference(messageHash: Data, quote: String?)
    /// The message carries a reply field that does not match the format: the original is
    /// unavailable, the message itself stays readable.
    case malformed

    /// Converts what RNSKit read from the fields; nil when the message is not a reply.
    init?(_ content: LXMFReply.Content) {
        switch content {
        case .none: return nil
        case .malformed: self = .malformed
        case .reference(let reference): self = .reference(messageHash: reference.messageHash, quote: reference.quote)
        }
    }
}

/// A change of the owner's reaction to one message, as handed to the engine.
public enum ReactionChange: Codable, Equatable, Hashable, Sendable {
    /// Reacts with `emoji`; `replacing` tells whether it replaces an earlier reaction, which only
    /// changes the fallback text ("Changed reaction to 👍." instead of "Reacted 👍 to a message.").
    case react(emoji: String, replacing: Bool)
    /// Withdraws the reaction.
    case remove

    /// The emoji the change sets, nil for a removal.
    public var emoji: String? {
        if case .react(let emoji, _) = self { return emoji }
        return nil
    }

    /// The fallback text other clients show.
    public var fallbackText: String {
        switch self {
        case .react(let emoji, false): return LXMFReaction.addedFallback(emoji)
        case .react(let emoji, true): return LXMFReaction.changedFallback(emoji)
        case .remove: return LXMFReaction.removedFallback
        }
    }

    /// The LXMF fields of the change for the original `target`, or nil when out of bounds.
    func fields(target: Data) -> [MsgPackPair]? {
        switch self {
        case .react(let emoji, _): return try? LXMFReaction.reactionFields(target: target, emoji: emoji)
        case .remove: return try? LXMFReaction.removalFields(target: target)
        }
    }
}

/// A reaction received from a peer. The engine reports it whatever its signature verdict; the
/// app applies it only once the signature is valid (a `.signatureUpdated` may follow).
public struct IncomingReaction: Equatable, Sendable {
    /// The LXMF hash of the reaction message: drops duplicates and breaks ties.
    public var messageHash: Data
    /// The author: the sender's `lxmf.delivery` destination.
    public var source: Data
    /// The LXMF hash of the original message.
    public var target: Data
    /// The emoji, or nil when the author withdrew its reaction.
    public var emoji: String?
    /// The author's time in the reaction message: orders the author's changes.
    public var sentAt: Date
    /// When this device received it.
    public var receivedAt: Date
    /// The signature verdict at the time of receipt.
    public var signature: MessageSignature
    /// How it reached this device.
    public var route: DeliveryRoute

    /// Creates an incoming reaction.
    public init(
        messageHash: Data, source: Data, target: Data, emoji: String?, sentAt: Date, receivedAt: Date,
        signature: MessageSignature, route: DeliveryRoute = .direct
    ) {
        self.messageHash = Data(messageHash)
        self.source = Data(source)
        self.target = Data(target)
        self.emoji = emoji
        self.sentAt = sentAt
        self.receivedAt = receivedAt
        self.signature = signature
        self.route = route
    }
}

/// An engine that sends replies and reactions. `LXMFMessengerEngine` implements it.
public protocol MessageReferencing: MessengerEngine {
    /// Sends, or hands back after a stop or a relaunch (`lastAttemptAt` not nil), a message that
    /// answers another one: its text, attachments and the reply reference. The same values
    /// rebuild the same LXMF message, so a retry keeps its hash and its reference. See
    /// `MessengerEngine.send(id:to:content:sentAt:retryUntil:)` and `AttachmentSending`.
    func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        reply: OutgoingReply, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async

    /// Sends a reaction message to `destination`: the change for the original `target`, with the
    /// fallback text as content, written at `issuedAt`, with the normal delivery (directly, else
    /// through a relay) until `retryUntil`. It carries no marker. Progress is reported with
    /// `.outbound(id:status:)` events. Calling it again with the same values rebuilds the same
    /// message (Try again retries only this change).
    func sendReaction(id: UUID, to destination: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date) async
}

extension LXMFMessengerEngine: MessageReferencing {
    /// Sends or resumes a reply (see `MessageReferencing`).
    public func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        reply: OutgoingReply, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        if let lastAttemptAt {
            await core.resume(
                id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil, lastAttemptAt: lastAttemptAt,
                attachments: attachments, directOnly: directOnly, reply: reply
            )
        } else {
            await core.send(
                id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil,
                attachments: attachments, directOnly: directOnly, reply: reply
            )
        }
    }

    /// Sends a reaction message (see `MessageReferencing`).
    public func sendReaction(
        id: UUID, to destination: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date
    ) async {
        await core.sendReaction(id: id, to: destination, target: target, change: change, issuedAt: issuedAt, retryUntil: retryUntil)
    }
}
