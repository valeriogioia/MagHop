// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

// Share contact: sending a saved contact as a card in a chat, and what a card offers. See
// "Sharing and removing saved contacts" in design/README.md.

/// What **Share contact** sends about one saved contact. Only `ContactsModel.shareOffer(for:)`
/// makes one, so a card on its way out can never hold a local label.
public struct ContactShareOffer: Equatable, Sendable {
    /// The card exactly as the recipient gets it: show it before Send.
    public let card: SharedContact

    /// Creates an offer; the name must be the announced one.
    fileprivate init(card: SharedContact) {
        self.card = card
    }
}

/// Why a contact card was not sent. Nothing was stored or sent.
public enum ContactShareRefusal: Error, Equatable, Sendable {
    /// The contact to share is not saved any more, or was blocked.
    case contactUnavailable
    /// The recipient is not saved any more, was blocked, or is the shared contact or ourselves.
    case recipientUnavailable
}

/// What a contact card offers now. A block wins over a saved contact.
public enum SharedContactState: Equatable, Sendable {
    /// Not saved: offer Add contact.
    case new
    /// A saved contact, found by the full address: offer View contact.
    case saved
    /// Our own address: offer nothing.
    case ownAddress
    /// Blocked on this device, saved or not: say so, and never offer Add contact.
    case blocked
    /// The signature of the message is not verified, or is invalid: offer nothing. The card itself
    /// follows `SignatureNotice`, like any body: hidden while the signature is invalid.
    case unverified
}

/// How saving the contact of a card went.
public enum SharedContactSaveResult: Equatable, Sendable {
    /// The contact is on disk.
    case saved(SavedContact)
    /// It was saved already; its label is unchanged.
    case alreadySaved(SavedContact)
    /// The card does not offer it (blocked, our own address, not verified), or the message is gone.
    case refused
    /// The file could not be written and nothing changed: offer Try again.
    case failed
}

extension ContactsModel {
    // MARK: - Sharing

    /// What sharing `destination` sends: the address and the name it announces, if one is known.
    /// Nil when it cannot be shared: it is not saved, is blocked, or is our own address.
    public func shareOffer(for destination: Data) -> ContactShareOffer? {
        guard canExchangeCard(destination) else { return nil }
        let name = ActivePeerText.visibleName(announcedName(destination)).flatMap(LXMFContactCard.publicName)
        return ContactShareOffer(card: SharedContact(destination: destination, name: name))
    }

    /// Whether the card of `subject` can go to `recipient` now: a saved contact, also when offline,
    /// who is not blocked, ourselves, or the subject.
    public func canShare(_ subject: Data, with recipient: Data) -> Bool {
        recipient != subject && canExchangeCard(recipient)
    }

    /// Sends the card of `offer` to one saved contact, as a message of their chat with the usual
    /// queue, receipts, relay rules and 24-hour window. Both people are checked again now. Drafts
    /// and reply targets stay, and no chat starts with the shared person.
    ///
    /// - Returns: The id of the message, or why nothing was sent.
    @discardableResult
    public func share(_ offer: ContactShareOffer, with recipient: Data) async -> Result<UUID, ContactShareRefusal> {
        guard canExchangeCard(offer.card.destination) else { return .failure(.contactUnavailable) }
        guard canShare(offer.card.destination, with: recipient) else { return .failure(.recipientUnavailable) }
        return .success(await messenger.sendContactCard(offer.card, to: recipient))
    }

    /// Whether a destination may be shared or receive a card: saved, not blocked, not our own.
    private func canExchangeCard(_ destination: Data) -> Bool {
        destination.count == ContactAddress.byteCount && isSaved(destination) && messenger.canSend(to: destination)
    }

    /// The saved contacts with the names they show, for `SavedContactOrder`.
    var orderEntries: [SavedContactOrder.Entry] {
        contacts.map { contact in
            SavedContactOrder.Entry(
                destination: contact.destination,
                name: ActivePeerText.visibleName(contact.alias ?? announcedName(contact.destination))
            )
        }
    }

    // MARK: - Receiving

    /// What the card of `message` offers now, by the full address; nil for a message without a card.
    /// Every card with the same address changes together when the contact is saved, removed or
    /// blocked.
    public func sharedContactState(of message: StoredMessage) -> SharedContactState? {
        guard let card = message.sharedContact else { return nil }
        guard SignatureNotice(message) == .none, card.destination.count == ContactAddress.byteCount else { return .unverified }
        if card.destination == messenger.ownDestination { return .ownAddress }
        if messenger.isBlocked(card.destination) { return .blocked }
        return isSaved(card.destination) ? .saved : .new
    }

    /// Save contact, on the review of a card: keeps the person on this device. The message, its
    /// signature and the address are checked again now. It never changes the label of a saved
    /// contact, never unblocks, and sends nothing.
    ///
    /// - Parameters:
    ///   - message: The message with the card.
    ///   - label: The local name typed; blank or nil for none. Offer the card's name as a suggestion:
    ///     without a label the contact shows only the name it announces, once it is heard.
    @discardableResult
    public func saveSharedContact(from message: StoredMessage, label: String? = nil) -> SharedContactSaveResult {
        guard let current = messenger.message(message.id, with: message.peer), let card = current.sharedContact,
              card.destination == message.sharedContact?.destination, let state = sharedContactState(of: current),
              state == .new || state == .saved else { return .refused }
        switch saveDurably(card.destination, alias: label) {
        case .saved(let contact)?: return .saved(contact)
        case .alreadySaved(let contact)?: return .alreadySaved(contact)
        case .rejected?: return .refused
        case nil: return .failed
        }
    }
}

extension MessengerModel {
    /// Stores a contact card as a message to `recipient` and hands it to the engine. The caller
    /// checked both people.
    fileprivate func sendContactCard(_ card: SharedContact, to recipient: Data) async -> UUID {
        let id = UUID()
        let stored = store.addOutbound(id: id, to: recipient, text: card.fallbackText, at: now(), sharedContact: card)
        saveNow()
        reloadPeers()
        reloadConversation(recipient)
        noteStatusConversation(with: recipient)
        await dispatchOutbound(stored, resuming: false)
        return id
    }
}

/// The **Share contact** picker: the card to send, the search, and the one recipient chosen. The
/// screen owns one while it is open. Nobody is chosen at first, and only `send()` sends.
@MainActor
@Observable
public final class ContactShareModel {
    /// What the recipient gets. It stays as shown when the opened picker hears a new name.
    public let offer: ContactShareOffer
    /// The words in the field, exactly as typed.
    public var text = ""
    /// Whether the card is being handed over, or was.
    public private(set) var isSending = false

    /// The address chosen, which may have become unavailable since (see `recipient`).
    private var selection: Data?
    /// The last order worked out (see `SavedContactsModel`).
    @ObservationIgnored private var order: SavedContactOrder?
    @ObservationIgnored private let contacts: ContactsModel
    @ObservationIgnored private let locale: Locale

    /// Opens the picker for a saved contact; nil when it cannot be shared.
    ///
    /// - Parameters:
    ///   - destination: The contact to share.
    ///   - contacts: The contacts of the app model.
    ///   - locale: The language whose alphabet orders the names; nil for that of the device.
    public init?(sharing destination: Data, contacts: ContactsModel, locale: Locale? = nil) {
        guard let offer = contacts.shareOffer(for: destination) else { return nil }
        self.offer = offer
        self.contacts = contacts
        self.locale = locale ?? SavedContactOrder.deviceLocale
    }

    /// The recipients to show at `now`, by letter: `.noContacts` when nobody can get the card,
    /// `.noMatch` when the search finds nobody. A row shows the short address when another saved
    /// contact has the same name, listed or not.
    public func results(now: Date) -> SavedContactResults {
        let messenger = contacts.messenger
        let rows = currentOrder().places.filter { contacts.canShare(offer.card.destination, with: $0.entry.destination) }.map { place in
            SavedContactRow(
                destination: place.entry.destination, name: place.entry.name, section: place.section,
                status: messenger.personalStatus(for: place.entry.destination, at: now)?.text, isAmbiguous: place.isAmbiguous
            )
        }
        return SavedContactResults(rows: rows, query: PeerSearchQuery(text))
    }

    /// The recipient chosen, while the card can still go to them; Send is disabled when nil.
    public var recipient: Data? {
        selection.flatMap { contacts.canShare(offer.card.destination, with: $0) ? $0 : nil }
    }

    /// Chooses the recipient in place of an earlier one. The search does not take the choice away.
    public func select(_ destination: Data) {
        guard contacts.canShare(offer.card.destination, with: destination) else { return }
        selection = destination
    }

    /// Send: hands the card over once, however often it is pressed.
    ///
    /// - Returns: The id of the message, or why nothing was sent; nil when the card is already on its
    ///   way.
    @discardableResult
    public func send() async -> Result<UUID, ContactShareRefusal>? {
        guard !isSending else { return nil }
        guard let selection else { return .failure(.recipientUnavailable) }
        isSending = true
        let result = await contacts.share(offer, with: selection)
        // Sent once: only a refusal leaves the picker usable.
        if case .failure = result { isSending = false }
        return result
    }

    /// Everybody saved in order, worked out again only when somebody or a name changed.
    private func currentOrder() -> SavedContactOrder {
        let entries = contacts.orderEntries
        if let order, order.entries == entries { return order }
        let order = SavedContactOrder(entries, locale: locale)
        self.order = order
        return order
    }
}
