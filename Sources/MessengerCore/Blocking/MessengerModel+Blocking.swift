// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Why a pasted or typed address cannot be blocked (Settings → Privacy → Blocked contacts →
/// Block by address).
public enum BlockAddressError: Error, Equatable, Sendable {
    /// The entry is not an LXMF address, or is the user's own address.
    case invalid(ContactAddressError)
    /// The address is already blocked.
    case alreadyBlocked

    /// The message shown under the field. The entry stays editable.
    public var message: String {
        switch self {
        case .invalid(.ownAddress):
            return "This is your own address. You can’t block it."
        case .invalid(let error):
            return error.message
        case .alreadyBlocked:
            return "This address is already blocked."
        }
    }
}

/// What a block or unblock did.
public enum BlockChangeResult: Equatable, Sendable {
    /// The change is durable and applies now.
    case changed
    /// Nothing to do: the destination was already in the requested state.
    case unchanged
    /// The destination is not a 16-byte address or is the user's own address.
    case invalid
    /// The change could not be saved; the previous state is kept. Offer Try again.
    case failed(String)

    /// Whether the destination is now in the requested state.
    public var isInEffect: Bool {
        self == .changed || self == .unchanged
    }
}

/// The safety state of a conversation, for the banner, the composer and the header menu.
public enum ConversationSafety: Equatable, Sendable {
    /// A normal conversation.
    case normal
    /// An unsaved sender wrote first and the user has not answered: show the inline banner with
    /// Add contact, Block and Report (`mvp-blStranger`).
    case firstContact
    /// The destination is blocked: the transcript is read only and the footer offers Unblock
    /// instead of the composer (`mvp-blConfirm`, read-only chat).
    case blocked

    /// Whether the composer is replaced by the blocked footer.
    public var isReadOnly: Bool {
        self == .blocked
    }
}

/// Whether a destination may be picked as a recipient (New chat, Find by name, scanned codes).
public enum RecipientAvailability: Equatable, Sendable {
    /// It can be messaged.
    case available
    /// It is blocked: keep the row visible, marked Blocked, and unavailable for sending.
    case blocked
    /// It is the user's own address.
    case ownAddress
}

/// What Delete chat did.
public enum ChatDeletionResult: Equatable, Sendable {
    /// The local messages and attachments are gone.
    case deleted(count: Int)
    /// The conversation file could not be removed; everything is kept.
    case failed(String)
}

/// Local blocking in the app model (RM-064).
///
/// A block applies to one full `lxmf.delivery` destination of the current identity, on this
/// device only, even offline. It never sends a packet: the engine drops the destination's
/// traffic before accepting it (`BlockFiltering`), and the model drops whatever still reaches it.
/// See docs/blocking.md for the mapping to the boards.
extension MessengerModel {
    // MARK: - State

    /// Whether `destination` is blocked.
    public func isBlocked(_ destination: Data) -> Bool {
        !blockedDestinations.isEmpty && blockedDestinations.contains(destination)
    }

    /// The blocked destinations with the time each was blocked, oldest first, for Settings →
    /// Privacy → Blocked contacts (names come from `ContactsModel.blockedContacts()`).
    public var blockedEntries: [BlockedDestination] {
        blockList.entries
    }

    /// The blocked destinations to put in the next encrypted backup, in ascending byte order.
    public var blockedDestinationsForBackup: [Data] {
        blockedDestinations.sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// The safety state of the conversation with `destination`.
    public func conversationSafety(with destination: Data) -> ConversationSafety {
        if isBlocked(destination) {
            return .blocked
        }
        guard !savedContacts.contains(destination) else { return .normal }
        let messages = messages(with: destination)
        let hasInbound = messages.contains { $0.direction == .inbound }
        let hasOutbound = messages.contains { $0.direction == .outbound }
        return hasInbound && !hasOutbound ? .firstContact : .normal
    }

    /// Whether an empty conversation offers Add contact: with somebody heard on this device who
    /// is neither saved nor blocked, such as an active peer opened with Message.
    public func offersContactBeforeFirstMessage(with destination: Data) -> Bool {
        destination != ownDestination && !isBlocked(destination) && !savedContacts.contains(destination)
            && knownPeer(destination) != nil && messages(with: destination).isEmpty
    }

    /// Whether a message can be sent to `destination` now: a valid address, not our own, not
    /// blocked. `send` checks the same again at send time.
    public func canSend(to destination: Data) -> Bool {
        recipientAvailability(of: destination) == .available && destination.count == ContactAddress.byteCount
    }

    /// Whether `destination` may be picked as a recipient.
    public func recipientAvailability(of destination: Data) -> RecipientAvailability {
        if destination == ownDestination {
            return .ownAddress
        }
        return isBlocked(destination) ? .blocked : .available
    }

    /// Checks an address entered in Block by address: surrounding whitespace is trimmed, exactly
    /// 32 hexadecimal digits are accepted in any case, the user's own address and an address
    /// already blocked are rejected. Nothing is truncated and nothing is blocked yet: the UI
    /// reviews the full destination, then calls `block(_:)`.
    public func validateBlockAddress(_ text: String) -> Result<Data, BlockAddressError> {
        switch ContactAddress.parse(text, ownDestination: ownDestination) {
        case .failure(let error):
            return .failure(.invalid(error))
        case .success(let destination):
            return isBlocked(destination) ? .failure(.alreadyBlocked) : .success(destination)
        }
    }

    // MARK: - Block and unblock

    /// Blocks `destination` on this device, after the user confirmed.
    ///
    /// The list is written first; only a durable change applies. Then, without sending anything:
    /// the engine drops the destination's traffic from now on; its chat leaves Chats and its
    /// unread count and notifications go; pending sends to it stop (they stay in the read-only
    /// transcript as stopped); queued delivery receipts, profile photos and statuses for it are
    /// dropped. The saved contact, the transcript and the drafts stay. An activity line records
    /// the change.
    @discardableResult
    public func block(_ destination: Data) async -> BlockChangeResult {
        guard destination.count == ContactAddress.byteCount, destination != ownDestination else { return .invalid }
        do {
            guard try blockList.add(destination, at: now()) else { return .unchanged }
        } catch {
            return .failed(error.description)
        }
        blockedDestinations = blockList.destinations
        store.updateProtectedPeers(savedContacts.union(blockedDestinations))
        recordActivity("BLOCK \(destination.hex): applied on this device, nothing sent")
        await applyBlockListToEngine()

        // Inbox row, unread count and notifications.
        store.markRead(destination)
        // Pending sends stop; they stay in the transcript as stopped.
        var stopped: [UUID] = []
        for message in store.messages(with: destination)
        where message.direction == .outbound && (message.delivery ?? .queued).isInProgress {
            if store.markStopped(id: message.id) != nil {
                if message.isAwaitingPreparation { endPreparation(of: message.id) } else { stopped.append(message.id) }
            }
            outboundTransfers[message.id] = nil
            outboundAttempts[message.id] = nil
        }
        // Queued and pending delivery receipts to it.
        for pending in store.pendingReceipts where pending.peer == destination {
            store.finishReceipt(id: pending.id)
            stopped.append(pending.id)
        }
        inboundTransfers[destination] = nil
        // Its messages waiting for its key are never checked (the engine drops them too).
        store.removeMessagesAwaitingKey(from: destination)
        saveNow()
        reloadPeers()
        reloadConversation(destination)
        for id in stopped {
            await stopEngineSending(id: id)
        }
        // Profile photos and statuses on their way stop, without an invalidation or a removal.
        profileWork.dirtyPeers.insert(destination)
        scheduleProfileFlush(after: 0)
        statusWork.dirtyPeers.insert(destination)
        scheduleStatusFlush(after: 0)
        // Reaction changes on their way are cancelled; the chips stay read-only.
        await cancelReactionChanges(with: destination)
        replyTargets[destination] = nil
        return .changed
    }

    /// Unblocks `destination`, after the user confirmed once.
    ///
    /// Only future exchanges resume: content dropped while blocked is not recovered, no receipt
    /// is backfilled, and nothing is sent (no unblock signal, no profile photo or status until the
    /// next exchange makes the usual eligibility checks run again).
    @discardableResult
    public func unblock(_ destination: Data) async -> BlockChangeResult {
        do {
            guard try blockList.remove(destination) else { return .unchanged }
        } catch {
            return .failed(error.description)
        }
        blockedDestinations = blockList.destinations
        store.updateProtectedPeers(savedContacts.union(blockedDestinations))
        recordActivity("UNBLOCK \(destination.hex): applied on this device, nothing sent")
        await applyBlockListToEngine()
        reloadPeers()
        reloadConversation(destination)
        return .changed
    }

    // MARK: - Delete chat

    /// Deletes the local messages and attachments of the conversation with `destination` (Delete
    /// chat), after its own confirmation. The saved contact and the block preference stay;
    /// pending sends of the conversation stop. Nothing is recalled from the network.
    @discardableResult
    public func deleteChat(with destination: Data) async -> ChatDeletionResult {
        let removed: [StoredMessage]
        let reactionChanges = store.pendingReactions(with: destination)
        // Messages stored on a relay whose copy still waits for the MagHop inbox.
        let copies = Set(store.relayCopies(at: now()).map(\.id))
        do {
            removed = try store.deleteConversation(with: destination)
        } catch {
            return .failed("Couldn’t delete the chat.")
        }
        // Before anything waits: what they still bring would be written again.
        for message in removed where message.isAwaitingPreparation { endPreparation(of: message.id) }
        setDraft("", for: destination)
        // A thread started from New chat or Contact details stays in Chats while it has no
        // message; forget it, or the deleted chat comes back as an empty row until relaunch.
        ContactsModel.existingShared(for: self)?.forgetStartedConversation(destination)
        attachmentDrafts[destination] = nil
        removeVideo(for: destination)
        inboundTransfers[destination] = nil
        saveNow()
        reloadPeers()
        reloadConversation(destination)
        for message in removed where message.direction == .outbound {
            let delivery = message.delivery ?? .queued
            if case .storedForDelivery = delivery {
                // A relay holds it, but the engine may still send copies straight to the contact.
                await stopEngineSending(id: message.id)
            }
            // The engine never heard of a message whose photo or video was not ready.
            guard delivery.isInProgress, !message.isAwaitingPreparation else { continue }
            outboundTransfers[message.id] = nil
            outboundAttempts[message.id] = nil
            await stopEngineSending(id: message.id)
        }
        for message in removed where copies.contains(message.id) {
            await stopEngineSending(id: message.id)
        }
        // Reaction changes on their way stop with the chat (the store discarded them).
        for change in reactionChanges {
            await engine.stopSending(id: change.id)
        }
        // Its messages waiting for the sender's key went with the store's chat; the engine
        // stops waiting for them too.
        await (engine as? any SenderKeyWaitPersisting)?.forgetMessagesAwaitingKey(from: [destination])
        await (engine as? any ContactRouteForgetting)?.forgetRoutes(to: [destination])
        replyTargets[destination] = nil
        replyNotices[destination] = nil
        return .deleted(count: removed.count)
    }

    // MARK: - Internals

    /// Hands the block list to the engine, when it applies one itself.
    func applyBlockListToEngine() async {
        guard let filtering = engine as? any BlockFiltering else { return }
        var applied: Set<Data>
        repeat {
            applied = blockedDestinations
            await filtering.setBlockedDestinations(applied)
            // Two changes at once can reach the engine in either order: the older one is
            // followed by the list that applies now.
        } while applied != blockedDestinations
    }

    /// Whether an engine event comes from a blocked destination and must be dropped before any
    /// other handling: messages (with attachments and voice notes), delivery receipts, profile
    /// and status messages, and incoming transfers. Drops are logged without content.
    func dropsBlockedEvent(_ event: MessengerEvent) -> Bool {
        guard !blockedDestinations.isEmpty else { return false }
        let source: Data?
        let kind: String
        switch event {
        case .received(let inbound):
            source = inbound.source
            kind = "message"
        case .deliveryReceipt(let receipt):
            source = receipt.source
            kind = "delivery receipt"
        case .profileMessage(let message):
            source = message.source
            kind = "profile message"
        case .statusMessage(let message):
            source = message.source
            kind = "status message"
        case .reaction(let reaction):
            source = reaction.source
            kind = "reaction"
        case .inboundTransfer(let transfer):
            source = transfer.sender
            kind = "transfer"
        default:
            return false
        }
        guard let source, isBlocked(source) else { return false }
        if kind != "transfer" {
            recordActivity("DROP <  \(kind) from blocked \(source.hex) (app)")
        }
        return true
    }

    /// Writes one line of the model's own to the activity log, when one listens.
    func recordActivity(_ line: String) {
        activityLineHandler?(line)
    }
}
