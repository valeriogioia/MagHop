// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// One author's reaction to a message, ready to show.
public struct MessageReaction: Equatable, Sendable {
    /// Who reacted.
    public let author: MessageAuthor
    /// The emoji.
    public let emoji: String
    /// Whether it is the owner's change still on its way (the chip shows a small clock).
    public let isPending: Bool

    /// Creates a reaction to show.
    public init(author: MessageAuthor, emoji: String, isPending: Bool) {
        self.author = author
        self.emoji = emoji
        self.isPending = isPending
    }
}

/// A chip on a message: one emoji with the number of people who chose it.
public struct ReactionChip: Equatable, Sendable {
    /// The emoji.
    public let emoji: String
    /// How many people chose it (1 or 2 in a one-to-one chat).
    public let count: Int
    /// Whether the owner is among them.
    public let includesYou: Bool
    /// Whether the owner's choice is still on its way.
    public let isPending: Bool

    /// Creates a chip.
    public init(emoji: String, count: Int, includesYou: Bool, isPending: Bool) {
        self.emoji = emoji
        self.count = count
        self.includesYou = includesYou
        self.isPending = isPending
    }
}

/// The owner's failed change, shown beside the message with Try again.
public struct ReactionFailure: Equatable, Sendable {
    /// The id of the failed change (`retryReaction(for:)` sends it again).
    public let changeID: UUID
    /// The change that failed.
    public let change: ReactionChange

    /// "Couldn’t send 👍" or "Couldn’t remove reaction".
    public var text: String {
        switch change {
        case .react(let emoji, _): return "Couldn’t send \(emoji)"
        case .remove: return "Couldn’t remove reaction"
        }
    }
}

/// The reactions of one message: what the chips, the author list and the quick bar show.
public struct MessageReactions: Equatable, Sendable {
    /// Every author's current reaction, the peer first, then the owner.
    public let entries: [MessageReaction]
    /// The owner's failed change, if any: the confirmed choice is shown meanwhile.
    public let failure: ReactionFailure?

    /// Creates the reactions of a message.
    public init(entries: [MessageReaction] = [], failure: ReactionFailure? = nil) {
        self.entries = entries
        self.failure = failure
    }

    /// The owner's current choice (pending, or confirmed), which the quick bar marks with a ring.
    public var ownEmoji: String? {
        entries.first { $0.author == .you }?.emoji
    }

    /// Whether the owner's change is on its way.
    public var isPending: Bool {
        entries.contains { $0.author == .you && $0.isPending }
    }

    /// The chips: matching choices combined, different ones side by side, in order of entries.
    public var chips: [ReactionChip] {
        var chips: [ReactionChip] = []
        for entry in entries {
            if let index = chips.firstIndex(where: { $0.emoji == entry.emoji }) {
                let chip = chips[index]
                chips[index] = ReactionChip(
                    emoji: chip.emoji, count: chip.count + 1, includesYou: chip.includesYou || entry.author == .you,
                    isPending: chip.isPending || entry.isPending
                )
            } else {
                chips.append(ReactionChip(emoji: entry.emoji, count: 1, includesYou: entry.author == .you, isPending: entry.isPending))
            }
        }
        return chips
    }

    /// Whether there is nothing to show.
    public var isEmpty: Bool {
        entries.isEmpty && failure == nil
    }
}

/// Emoji reactions (RM-076, `mvp-reactions`, `mvp-reaction-states`, `mvp-reaction-alerts`): one
/// reaction per person per message, sent as small LXMF messages, applied in the author's order,
/// with pending, failed and Try again states for the owner's changes. Reactions never change the
/// Chats order, previews, unread counts or the badge.
extension MessengerModel {
    /// How long the engine keeps trying to deliver a reaction change.
    public static let reactionWindow: TimeInterval = 24 * 3600

    // MARK: Reading

    /// The reactions of `message`: the accepted ones of both people, with the owner's pending
    /// change in place of its confirmed choice, or its failure beside the confirmed choice.
    public func reactions(for message: StoredMessage) -> MessageReactions {
        guard let hash = Self.stableHash(of: message) else { return MessageReactions() }
        let peer = message.peer
        let records = (conversationReactions[peer] ?? store.reactions(with: peer)).filter { $0.target == hash }
        let pending = (conversationPendingReactions[peer] ?? store.pendingReactions(with: peer)).first { $0.target == hash }
        var entries: [MessageReaction] = []
        if let theirs = records.first(where: { $0.author == peer }), let emoji = theirs.emoji {
            entries.append(MessageReaction(author: .peer(peer), emoji: emoji, isPending: false))
        }
        let confirmed = records.first { $0.author == ownDestination }?.emoji
        if let pending, pending.failure == nil {
            if let emoji = pending.change.emoji {
                entries.append(MessageReaction(author: .you, emoji: emoji, isPending: true))
            }
        } else if let confirmed {
            entries.append(MessageReaction(author: .you, emoji: confirmed, isPending: false))
        }
        let failure = pending.flatMap { item in item.failure == nil ? nil : ReactionFailure(changeID: item.id, change: item.change) }
        return MessageReactions(entries: entries, failure: failure)
    }

    /// Whether the quick bar and the reaction actions are offered for `message`: the same rule
    /// as Reply (`canReference(_:)`).
    public func canReact(to message: StoredMessage) -> Bool {
        canReference(message)
    }

    // MARK: Changing

    /// Reacts to `message` with `emoji`, replacing the owner's earlier choice. Choosing the
    /// current choice again changes nothing; a pending or failed change is superseded. Returns
    /// false when the message is not eligible or the emoji is not a single emoji.
    @discardableResult
    public func react(_ emoji: String, to message: StoredMessage) async -> Bool {
        guard canReact(to: message), LXMFReaction.isSingleEmoji(emoji), let target = Self.stableHash(of: message) else {
            return false
        }
        let current = reactions(for: message)
        if current.failure == nil, current.ownEmoji == emoji { return true }
        let earlierPending = store.pendingReactions(with: message.peer).first { $0.target == target }
        let confirmed = ownConfirmedReaction(to: target, in: message.peer)
        let replacing = confirmed?.emoji != nil || earlierPending?.change.emoji != nil
        await submitReaction(.react(emoji: emoji, replacing: replacing), target: target, peer: message.peer, superseding: earlierPending)
        return true
    }

    /// Removes the owner's reaction to `message` (tapping the checked choice or the You row).
    /// Returns false when there is nothing to remove or the message is not eligible.
    @discardableResult
    public func removeReaction(from message: StoredMessage) async -> Bool {
        guard canReact(to: message), let target = Self.stableHash(of: message) else { return false }
        let earlierPending = store.pendingReactions(with: message.peer).first { $0.target == target }
        let confirmed = ownConfirmedReaction(to: target, in: message.peer)
        guard confirmed?.emoji != nil || earlierPending?.change.emoji != nil else { return false }
        if case .remove? = earlierPending?.change, earlierPending?.failure == nil { return true }
        await submitReaction(.remove, target: target, peer: message.peer, superseding: earlierPending)
        return true
    }

    /// Try again: sends the failed change of `message` again, the same LXMF message, and nothing
    /// else. Returns false when there is no failed change or the chat is blocked.
    @discardableResult
    public func retryReaction(for message: StoredMessage) async -> Bool {
        guard let target = Self.stableHash(of: message), !isBlocked(message.peer),
              let failed = store.pendingReactions(with: message.peer).first(where: { $0.target == target && $0.failure != nil }) else {
            return false
        }
        let retryUntil = now().addingTimeInterval(Self.reactionWindow)
        store.updatePendingReaction(id: failed.id) {
            $0.failure = nil
            $0.retryUntil = retryUntil
        }
        saveNow()
        reloadReactions(message.peer)
        await (engine as? LXMFMessengerEngine)?.renewRadioAttempts(of: failed.id, to: message.peer)
        await handReactionToEngine(id: failed.id, peer: message.peer, target: target, change: failed.change,
                                   issuedAt: failed.issuedAt, retryUntil: retryUntil)
        return true
    }

    /// Dismisses the failure of `message`: the confirmed choice stays and nothing is sent.
    public func dismissReactionFailure(for message: StoredMessage) {
        guard let target = Self.stableHash(of: message),
              let failed = store.pendingReactions(with: message.peer).first(where: { $0.target == target && $0.failure != nil }) else {
            return
        }
        store.removePendingReaction(id: failed.id)
        saveNow()
        reloadReactions(message.peer)
    }

    /// Records a change, stops the change it supersedes, and hands it to the engine.
    private func submitReaction(_ change: ReactionChange, target: Data, peer: Data, superseding earlier: PendingReaction?) async {
        if let earlier {
            store.removePendingReaction(id: earlier.id)
            await engine.stopSending(id: earlier.id)
        }
        // Strictly after the owner's last change, so every device orders it last.
        var issuedAt = now().asStored
        let lastOwn = [ownConfirmedReaction(to: target, in: peer)?.sentAt, earlier?.issuedAt].compactMap { $0 }.max()
        if let lastOwn, issuedAt <= lastOwn {
            issuedAt = lastOwn.addingTimeInterval(0.001).asStored
        }
        let retryUntil = issuedAt.addingTimeInterval(Self.reactionWindow)
        let pending = PendingReaction(id: UUID(), peer: peer, target: target, change: change, issuedAt: issuedAt, retryUntil: retryUntil)
        store.addPendingReaction(pending)
        saveNow()
        reloadReactions(peer)
        await handReactionToEngine(id: pending.id, peer: peer, target: target, change: change, issuedAt: issuedAt, retryUntil: retryUntil)
    }

    /// Hands a change to an engine that sends reactions, or fails it at once.
    private func handReactionToEngine(id: UUID, peer: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date) async {
        guard let engine = engine as? any MessageReferencing else {
            failReaction(id: id, reason: "This version cannot send reactions")
            return
        }
        guard isEngineRunning else { return }
        await engine.sendReaction(id: id, to: peer, target: target, change: change, issuedAt: issuedAt, retryUntil: retryUntil)
    }

    /// The owner's accepted reaction record for `target`, removals included.
    private func ownConfirmedReaction(to target: Data, in peer: Data) -> StoredReaction? {
        store.reactions(with: peer).first { $0.target == target && $0.author == ownDestination }
    }

    /// Marks a pending change failed: the confirmed choice shows again, with Try again.
    private func failReaction(id: UUID, reason: String) {
        guard let pending = store.updatePendingReaction(id: id, { $0.failure = reason }) else { return }
        saveNow()
        reloadReactions(pending.peer)
    }

    // MARK: Events

    /// Handles the events of reactions: incoming reactions, late signature checks of reaction
    /// messages, and the progress of the owner's changes. Returns true when the event was one.
    func handleReactionEvent(_ event: MessengerEvent) -> Bool {
        switch event {
        case .reaction(let incoming):
            receiveReaction(incoming)
            return true
        case .signatureUpdated(let hash, let signature):
            guard let held = store.takeUnverified(messageHash: hash) else { return false }
            if signature == .valid {
                applyIncoming(held)
            } else {
                scheduleSave()
            }
            return true
        case .outbound(let id, let status):
            guard let pending = store.pendingReaction(id: id) else { return false }
            applyOutcome(status, of: pending)
            return true
        case .outboundAttempt(let id, _), .outboundSchedule(let id, _), .outboundRoute(let id, _), .outboundMessage(let id, _, _),
             .outboundTransfer(let id, _):
            return store.pendingReaction(id: id) != nil
        default:
            return false
        }
    }

    /// Applies the engine's status for one of the owner's changes. Relay storage or delivery
    /// confirms it; a final failure restores the confirmed choice with Try again. Statuses of a
    /// superseded change never reach here: it is no longer pending.
    private func applyOutcome(_ status: OutboundStatus, of pending: PendingReaction) {
        switch status {
        case .delivered, .storedForDelivery:
            store.removePendingReaction(id: pending.id)
            store.applyReaction(StoredReaction(
                peer: pending.peer, target: pending.target, author: ownDestination, emoji: pending.change.emoji, sentAt: pending.issuedAt
            ))
            saveNow()
            reloadReactions(pending.peer)
        case .failed(let reason):
            failReaction(id: pending.id, reason: reason)
        case .relayFailed(let failure):
            failReaction(id: pending.id, reason: failure.rawValue)
        default:
            break
        }
    }

    /// Takes a reaction from a peer: dropped when blocked or out of bounds, held until its author
    /// is verified, applied in the author's order otherwise.
    private func receiveReaction(_ incoming: IncomingReaction) {
        guard incoming.source.count == ContactAddress.byteCount, incoming.target.count == LXMFReaction.messageHashLength,
              incoming.source != ownDestination, !isBlocked(incoming.source),
              !store.hasApplied(reactionMessage: incoming.messageHash) else { return }
        let record = StoredReaction(
            peer: incoming.source, target: incoming.target, author: incoming.source, emoji: incoming.emoji,
            sentAt: incoming.sentAt, messageHash: incoming.messageHash
        )
        switch incoming.signature {
        case .valid:
            applyIncoming(record)
        case .unknownSender:
            store.holdUnverified(record, receivedAt: incoming.receivedAt)
            scheduleSave()
        case .invalid:
            return
        }
    }

    /// Applies a verified reaction of a peer and updates its quiet alert.
    private func applyIncoming(_ record: StoredReaction) {
        guard !isBlocked(record.peer) else { return }
        let changed = store.applyReaction(record)
        saveNow()
        reloadReactions(record.peer)
        if changed || record.emoji == nil {
            updateReactionAlert(for: record)
        }
    }

    /// Hands the pending changes to the engine again after a launch or a restart of the engine:
    /// a change whose window ended fails, one to a blocked chat is dropped.
    func resumePendingReactions() async {
        for pending in store.allPendingReactions where pending.failure == nil {
            if isBlocked(pending.peer) {
                store.removePendingReaction(id: pending.id)
                continue
            }
            guard pending.retryUntil > now() else {
                failReaction(id: pending.id, reason: "Not delivered")
                continue
            }
            await handReactionToEngine(
                id: pending.id, peer: pending.peer, target: pending.target, change: pending.change,
                issuedAt: pending.issuedAt, retryUntil: pending.retryUntil
            )
        }
        saveNow()
    }

    /// Cancels every pending or failed change of a conversation that was blocked: nothing is
    /// replayed after unblocking. The accepted chips stay, read-only.
    func cancelReactionChanges(with peer: Data) async {
        let pending = store.pendingReactions(with: peer)
        guard !pending.isEmpty else { return }
        for item in pending {
            store.removePendingReaction(id: item.id)
        }
        saveNow()
        reloadReactions(peer)
        for item in pending {
            await engine.stopSending(id: item.id)
        }
    }

    /// Copies a conversation's reactions from the store.
    func reloadReactions(_ peer: Data) {
        let reactions = store.reactions(with: peer)
        if conversationReactions[peer] != reactions {
            conversationReactions[peer] = reactions
        }
        let pending = store.pendingReactions(with: peer)
        if conversationPendingReactions[peer] != pending {
            conversationPendingReactions[peer] = pending
        }
    }

    // MARK: Notifications

    /// Shows, replaces or withdraws the quiet alert of a peer's reaction to one of the owner's
    /// messages: only in the background, for an available original of ours, and never for a
    /// muted or blocked chat. A removal withdraws the alert silently.
    private func updateReactionAlert(for record: StoredReaction) {
        guard let notifier = reactionNotifier else { return }
        let identifier = MessageNotification.reactionIdentifier(peer: record.peer, target: record.target)
        guard let emoji = record.emoji else {
            notifier.removeDelivered(identifier: identifier)
            return
        }
        guard !isInForeground, !isBlocked(record.peer), !isMuted(record.peer),
              let original = resolveMessage(hash: record.target, in: record.peer), original.direction == .outbound else { return }
        let name = reactionSenderName(record.peer)
        notifier.deliver(MessageNotification.reaction(
            peer: record.peer, target: record.target, emoji: emoji, senderName: name, badge: badgeUnreadCount,
            preview: reactionNotificationPreview
        ))
    }
}
