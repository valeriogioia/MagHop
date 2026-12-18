// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One author's reaction to one message, as accepted: the newest change by the author's time.
public struct StoredReaction: Codable, Equatable, Sendable {
    /// The conversation: the peer's `lxmf.delivery` destination.
    public var peer: Data
    /// The LXMF hash of the original message.
    public var target: Data
    /// The author: our own destination or the peer's.
    public var author: Data
    /// The emoji, or nil after a removal. A removal is kept, so that an older change arriving
    /// late never brings the reaction back.
    public var emoji: String?
    /// The author's time of the change (the LXMF timestamp): orders the author's changes.
    public var sentAt: Date
    /// The LXMF hash of the reaction message, when known: breaks ties of equal times.
    public var messageHash: Data?

    /// Creates a reaction record.
    public init(peer: Data, target: Data, author: Data, emoji: String?, sentAt: Date, messageHash: Data? = nil) {
        self.peer = peer
        self.target = target
        self.author = author
        self.emoji = emoji
        self.sentAt = sentAt
        self.messageHash = messageHash
    }

    /// Whether this record names the same author, message and conversation as `other`.
    func isSameSlot(as other: StoredReaction) -> Bool {
        peer == other.peer && target == other.target && author == other.author
    }

    /// Whether this change is newer than `other`: a later author's time, or the same time and a
    /// greater message hash, so every device picks the same winner.
    func isNewer(than other: StoredReaction) -> Bool {
        if sentAt != other.sentAt { return sentAt > other.sentAt }
        let lhs = messageHash ?? Data()
        let rhs = other.messageHash ?? Data()
        return rhs.lexicographicallyPrecedes(lhs)
    }
}

/// A change of the owner's reaction handed to the engine and not confirmed yet, or failed.
public struct PendingReaction: Codable, Equatable, Sendable {
    /// The id given to `MessageReferencing.sendReaction`.
    public var id: UUID
    /// The conversation.
    public var peer: Data
    /// The LXMF hash of the original message.
    public var target: Data
    /// The change.
    public var change: ReactionChange
    /// The LXMF timestamp of the reaction message: Try again rebuilds the same message.
    public var issuedAt: Date
    /// When the engine stops trying.
    public var retryUntil: Date
    /// Why it failed; nil while it is on its way.
    public var failure: String?
}

/// A reaction whose author is not verified yet: applied once its signature checks out.
struct UnverifiedReaction: Codable, Equatable, Sendable {
    /// The record to apply.
    var reaction: StoredReaction
    /// When this device received it.
    var receivedAt: Date
}

/// The reaction bookkeeping the store keeps in `reactions.json`.
struct ReactionLedger: Codable, Equatable, Sendable {
    /// The accepted reactions, removals included.
    var reactions: [StoredReaction] = []
    /// The owner's changes on their way or failed, at most one per message.
    var pending: [PendingReaction] = []
    /// Reactions waiting for their author's signature check.
    var unverified: [UnverifiedReaction] = []
    /// The hashes of reaction messages already applied, to drop duplicates across launches.
    var seen: [Data] = []

    /// Most reactions kept; the oldest changes go first.
    static let capacity = 10_000
    /// Most unverified reactions and remembered hashes kept.
    static let smallCapacity = 2048
}

/// Reactions in the store (`reactions.json`). A store of an earlier version has no file: it
/// starts with no reactions, and its other files are unchanged.
extension MessengerStore {
    /// The accepted reactions of a conversation, removals included.
    public func reactions(with peer: Data) -> [StoredReaction] {
        reactionLedger.reactions.filter { $0.peer == peer }
    }

    /// The owner's pending or failed changes of a conversation.
    public func pendingReactions(with peer: Data) -> [PendingReaction] {
        reactionLedger.pending.filter { $0.peer == peer }
    }

    /// The pending or failed change with this id.
    public func pendingReaction(id: UUID) -> PendingReaction? {
        reactionLedger.pending.first { $0.id == id }
    }

    /// Every pending change, for a relaunch.
    public var allPendingReactions: [PendingReaction] {
        reactionLedger.pending
    }

    /// Whether a reaction message was already applied.
    func hasApplied(reactionMessage hash: Data) -> Bool {
        reactionLedger.seen.contains(hash)
    }

    /// Applies a change when it is newer than the one held for the same author and message.
    /// Returns whether the visible state changed.
    @discardableResult
    public func applyReaction(_ reaction: StoredReaction) -> Bool {
        var applied = false
        mutateReactions { ledger in
            if let hash = reaction.messageHash {
                guard !ledger.seen.contains(hash) else { return }
                ledger.seen.append(hash)
            }
            if let index = ledger.reactions.firstIndex(where: { $0.isSameSlot(as: reaction) }) {
                guard reaction.isNewer(than: ledger.reactions[index]) else { return }
                let changed = ledger.reactions[index].emoji != reaction.emoji
                ledger.reactions[index] = reaction
                applied = changed
            } else {
                ledger.reactions.append(reaction)
                applied = reaction.emoji != nil
            }
        }
        return applied
    }

    /// Keeps a reaction until its author's signature is checked.
    func holdUnverified(_ reaction: StoredReaction, receivedAt: Date) {
        mutateReactions { ledger in
            guard !ledger.unverified.contains(where: { $0.reaction.messageHash == reaction.messageHash }) else { return }
            ledger.unverified.append(UnverifiedReaction(reaction: reaction, receivedAt: receivedAt))
        }
    }

    /// Takes the unverified reaction carried by the message with `hash` out of the waiting list.
    func takeUnverified(messageHash hash: Data) -> StoredReaction? {
        guard let index = reactionLedger.unverified.firstIndex(where: { $0.reaction.messageHash == hash }) else { return nil }
        let reaction = reactionLedger.unverified[index].reaction
        mutateReactions { _ = $0.unverified.remove(at: index) }
        return reaction
    }

    /// Records a change of the owner's reaction on its way, replacing any earlier pending or
    /// failed change for the same message.
    func addPendingReaction(_ pending: PendingReaction) {
        mutateReactions { ledger in
            ledger.pending.removeAll { $0.peer == pending.peer && $0.target == pending.target }
            ledger.pending.append(pending)
        }
    }

    /// Changes a pending change; returns it after the change, or nil when it is unknown.
    @discardableResult
    func updatePendingReaction(id: UUID, _ change: (inout PendingReaction) -> Void) -> PendingReaction? {
        guard let index = reactionLedger.pending.firstIndex(where: { $0.id == id }) else { return nil }
        var updated = reactionLedger.pending[index]
        change(&updated)
        mutateReactions { $0.pending[index] = updated }
        return updated
    }

    /// Forgets a pending change; returns it, or nil when it is unknown.
    @discardableResult
    func removePendingReaction(id: UUID) -> PendingReaction? {
        guard let pending = pendingReaction(id: id) else { return nil }
        mutateReactions { $0.pending.removeAll { $0.id == id } }
        return pending
    }

    /// Discards every reaction and pending change for the original `target` in the conversation
    /// with `peer` (the original was deleted). Returns the pending changes removed.
    @discardableResult
    func discardReactions(to target: Data, with peer: Data) -> [PendingReaction] {
        let removed = reactionLedger.pending.filter { $0.peer == peer && $0.target == target }
        mutateReactions { ledger in
            ledger.reactions.removeAll { $0.peer == peer && $0.target == target }
            ledger.pending.removeAll { $0.peer == peer && $0.target == target }
            ledger.unverified.removeAll { $0.reaction.peer == peer && $0.reaction.target == target }
        }
        return removed
    }

    /// Discards every reaction of a conversation (it was deleted). Returns the pending changes
    /// removed.
    @discardableResult
    func discardReactions(with peer: Data) -> [PendingReaction] {
        let removed = reactionLedger.pending.filter { $0.peer == peer }
        mutateReactions { ledger in
            ledger.reactions.removeAll { $0.peer == peer }
            ledger.pending.removeAll { $0.peer == peer }
            ledger.unverified.removeAll { $0.reaction.peer == peer }
        }
        return removed
    }

    /// Changes the ledger and marks it for the next flush when it changed.
    private func mutateReactions(_ change: (inout ReactionLedger) -> Void) {
        var ledger = reactionLedger
        change(&ledger)
        guard ledger != reactionLedger else { return }
        if ledger.reactions.count > ReactionLedger.capacity {
            ledger.reactions.sort { $0.sentAt < $1.sentAt }
            ledger.reactions.removeFirst(ledger.reactions.count - ReactionLedger.capacity)
        }
        if ledger.unverified.count > ReactionLedger.smallCapacity {
            ledger.unverified.removeFirst(ledger.unverified.count - ReactionLedger.smallCapacity)
        }
        if ledger.seen.count > ReactionLedger.smallCapacity {
            ledger.seen.removeFirst(ledger.seen.count - ReactionLedger.smallCapacity)
        }
        if ledger.pending.count > ReactionLedger.smallCapacity {
            ledger.pending.removeFirst(ledger.pending.count - ReactionLedger.smallCapacity)
        }
        reactionLedger = ledger
        reactionsDirty = true
    }
}
