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
    /// The signature of the message is not verified, or is invalid: offer nothing. While it is not
    /// verified the card says only that (see `StoredMessage.withheldContactReason`); while it is invalid
    /// the card is hidden like any body.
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
        let stored = store.addOutbound(
            id: id, to: recipient, text: card.fallbackText, at: now(), sharedContact: card, requestsReceipt: receiptChoiceOfNewMessages
        )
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
    /// How many recipients **Recent** lists at most.
    public static let recentLimit = 3

    /// What the recipient gets. It stays as shown when the opened picker hears a new name.
    public let offer: ContactShareOffer
    /// The words in the field, exactly as typed. A recipient whom they hide is not chosen any more,
    /// so that the card never goes to somebody out of sight.
    public var text = "" {
        didSet {
            guard text != oldValue else { return }
            if let selection, !results().destinations.contains(selection) { self.selection = nil }
            announcer.schedule { [weak self] in
                guard let self else { return nil }
                return ContactShareText.spokenCount(results().destinations.count)
            }
        }
    }
    /// Whether the card is being handed over, or was.
    public private(set) var isSending = false
    /// Whether the picker was closed: what Send says afterwards has nobody to hear it.
    @ObservationIgnored private var isClosed = false

    /// The address chosen, which may have become unavailable since (see `recipient`).
    private var selection: Data?
    /// The people written with last when the picker opened, newest first. They do not change
    /// places while somebody is choosing.
    @ObservationIgnored private let recent: [Data]
    /// The last order worked out (see `SavedContactsModel`).
    @ObservationIgnored private var order: SavedContactOrder?
    @ObservationIgnored private let contacts: ContactsModel
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let announcer: SearchAnnouncer

    /// Opens the picker for a saved contact; nil when it cannot be shared.
    ///
    /// - Parameters:
    ///   - destination: The contact to share.
    ///   - contacts: The contacts of the app model.
    ///   - locale: The language whose alphabet orders the names; nil for that of the device.
    ///   - clock: The clock of the announcement, replaceable in tests.
    public init?(
        sharing destination: Data, contacts: ContactsModel, locale: Locale? = nil, clock: any Clock<Duration> = ContinuousClock()
    ) {
        guard let offer = contacts.shareOffer(for: destination) else { return nil }
        self.offer = offer
        self.contacts = contacts
        self.locale = locale ?? SavedContactOrder.deviceLocale
        announcer = SearchAnnouncer(clock: clock)
        var written: [(destination: Data, date: Date)] = []
        for contact in contacts.contacts where contacts.canShare(destination, with: contact.destination) {
            guard let last = contacts.messenger.lastMessage(with: contact.destination) else { continue }
            written.append((contact.destination, last.orderingTime))
        }
        written.sort { first, second in
            first.date == second.date ? first.destination.hex < second.destination.hex : first.date > second.date
        }
        recent = written.prefix(Self.recentLimit).map(\.destination)
    }

    /// The app model, to show the people.
    public var messenger: MessengerModel { contacts.messenger }

    /// The recipients to show: **Recent**, then the others by letter; while searching all
    /// matches by letter. `.noContacts` when nobody can get the card, `.noMatch` when the search
    /// finds nobody. A row shows the short address when another saved contact has the same name,
    /// listed or not.
    public func results() -> SavedContactResults {
        let query = PeerSearchQuery(text)
        let places = currentOrder().places.filter { contacts.canShare(offer.card.destination, with: $0.entry.destination) }
        let first = query.isBlank ? recent.compactMap { address in places.first { $0.entry.destination == address } } : []
        let rows = first.map { row($0, section: ContactShareText.recent) }
            + places.filter { place in !first.contains { $0.entry.destination == place.entry.destination } }
            .map { row($0, section: $0.section) }
        return SavedContactResults(rows: rows, query: query)
    }

    /// The row of one recipient under `section`.
    private func row(_ place: SavedContactOrder.Place, section: String) -> SavedContactRow {
        SavedContactRow(destination: place.entry.destination, name: place.entry.name, section: section, isAmbiguous: place.isAmbiguous)
    }

    /// The recipient chosen, while the card can still go to them; Send is disabled when nil.
    public var recipient: Data? {
        selection.flatMap { contacts.canShare(offer.card.destination, with: $0) ? $0 : nil }
    }

    /// Chooses the recipient in place of an earlier one.
    public func select(_ destination: Data) {
        guard contacts.canShare(offer.card.destination, with: destination) else { return }
        selection = destination
    }

    /// A tap on a recipient's row: chooses them, or on iPad and Mac takes the choice back when they
    /// had it.
    public func choose(_ destination: Data, on surface: ActivePeerSurface) {
        if surface == .wide, recipient == destination {
            selection = nil
        } else {
            select(destination)
        }
    }

    /// Answers a hardware key like the list of Contacts: the arrows move by row across the sections,
    /// Return or Space on a row chooses it (`.open`), and Return in the field chooses the first match
    /// on iPad and Mac and is Done on iPhone.
    ///
    /// - Parameters:
    ///   - key: The key.
    ///   - focus: Where the focus is; nil when nothing of the list has it.
    ///   - surface: The device.
    ///   - results: What the list shows.
    public func press(
        _ key: ActivePeerKey, focus: ActivePeerFocus?, on surface: ActivePeerSurface, in results: SavedContactResults
    ) -> SavedContactKeyResult {
        let rows = results.destinations
        switch (key, focus) {
        case (.escape, _): return .close
        case (.find, _): return results.showsField ? .focus(.field) : .ignored
        case (.down, .field?): return rows.first.map { .focus(.row($0)) } ?? (results.state == .noMatch ? .focus(.offer) : .handled)
        case (.down, .row(let destination)?):
            return ActivePeerFocus.neighbor(of: destination, offset: 1, in: rows).map { .focus(.row($0)) } ?? .handled
        case (.up, .row(let destination)?):
            return .focus(ActivePeerFocus.neighbor(of: destination, offset: -1, in: rows).map { .row($0) } ?? .field)
        case (.up, .offer?): return .focus(.field)
        case (.confirm, .row(let destination)?): return rows.contains(destination) ? .open(destination) : .ignored
        case (.confirm, .offer?):
            text = ""
            return .focus(.field)
        case (.confirm, .field?):
            guard surface == .wide else { return .focus(.screen) }
            return rows.first.map { .open($0) } ?? .handled
        default: return .ignored
        }
    }

    /// Takes the choice back when the card can no longer go to the person chosen, who was removed or
    /// blocked while the picker was open, or whom a new name took out of the search result.
    ///
    /// - Returns: Whether somebody was chosen: then say so once (`ContactShareText.refusal`).
    public func dropUnavailableRecipient() -> Bool {
        guard let selection, !results().destinations.contains(selection) else { return false }
        self.selection = nil
        return true
    }

    /// The words of the send button.
    public func sendTitle(on surface: ActivePeerSurface) -> String {
        guard let row = recipient.flatMap({ results().contact($0) }) else { return ContactShareText.send }
        return ContactShareText.send(to: row, on: surface)
    }

    /// What VoiceOver reads for the send button: the whole name and the end of the address.
    public var spokenSendTitle: String {
        guard let row = recipient.flatMap({ results().contact($0) }) else { return ContactShareText.send }
        return "Send to \(row.name ?? ActivePeerText.unnamed), address ending in \(ActivePeerText.spelled(row.destination.hex.suffix(4)))"
    }

    /// The count to speak after the search was edited.
    public var announcement: SearchAnnouncement? { announcer.latest }

    /// The picker is on screen, again after something covered it.
    public func open() {
        isClosed = false
    }

    /// The picker closes: a count that was not spoken yet is dropped, and a Send under way opens no
    /// chat any more.
    public func close() {
        isClosed = true
        announcer.cancel()
    }

    /// Send: hands the card over once, however often it is pressed. A recipient who is unavailable
    /// is not chosen any more afterwards, and the picker stays usable.
    ///
    /// - Returns: The id of the message, or why nothing was sent; nil when the card is already on its
    ///   way, or when the picker was closed in the meantime.
    @discardableResult
    public func send() async -> Result<UUID, ContactShareRefusal>? {
        guard !isSending else { return nil }
        guard let selection, results().destinations.contains(selection) else {
            self.selection = nil
            return .failure(.recipientUnavailable)
        }
        isSending = true
        let result = await contacts.share(offer, with: selection)
        // Sent once: only a refusal leaves the picker usable.
        if case .failure(let refusal) = result {
            isSending = false
            if refusal == .recipientUnavailable { self.selection = nil }
        }
        return isClosed ? nil : result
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

/// The words of **Share contact**, of its card in a chat and of **Review contact** for a card.
///
/// Names come from other people, so every sentence keeps their direction their own.
public enum ContactShareText {
    /// The command and the title of the picker.
    public static let share = "Share contact"
    /// The heading over the recipients.
    public static let sendTo = "Send to"
    /// The section of the people written with last.
    public static let recent = "Recent"
    /// The VoiceOver label of the field.
    public static let fieldLabel = "Search recipients"
    /// The send button while nobody is chosen.
    public static let send = "Send"
    /// The title in place of the recipients when nobody else is saved.
    public static let nobody = "No other contacts"
    /// The line under `nobody`.
    public static func nobodyMessage(on surface: ActivePeerSurface) -> String {
        surface == .phone ? "Save another MagHop contact to share this card." : "Save another contact to share this card."
    }
    /// The title of the review of a card.
    public static let review = "Review contact"
    /// The button of a card, and what the review does.
    public static let add = "Add contact"
    /// The button of a card whose address is saved or blocked.
    public static let view = "View contact"
    /// The button of the review.
    public static let save = "Save contact"
    /// The confirmation in the chat.
    public static let saved = "Contact saved"
    /// Shown when the contact could not be written; the button then says Try again.
    public static let saveFailed = "Couldn’t save contact."
    /// In place of the form for a blocked address.
    public static let blocked = "This address is blocked."
    /// The title of a card with our own address, which offers nothing.
    public static let ownAddress = "This is your address"
    /// Shown when a saved contact is gone before it opens, or when the message of a card is gone, or
    /// stopped being trusted, before Save contact.
    public static let unavailable = "This contact is no longer available."

    /// The first word of a name, isolated; the whole name when it is one word.
    static func firstName(_ name: String) -> String {
        "\u{2068}\(name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name)\u{2069}"
    }

    /// What leaves the device, under the preview of the card.
    public static func note(_ card: SharedContact) -> String {
        ActivePeerText.visibleName(card.name) == nil
            ? "Only the LXMF address will be sent." : "Only the public name and LXMF address will be sent."
    }

    /// "Send to Maya"; a namesake keeps the whole name and an address that tells them apart.
    static func send(to row: SavedContactRow, on surface: ActivePeerSurface) -> String {
        guard let name = row.name else { return "Send to \(row.title)" }
        guard let address = row.shortAddress else { return "Send to \(firstName(name))" }
        return "Send to \u{2068}\(name)\u{2069} · \(surface == .phone ? String(row.destination.hex.suffix(4)) : address)"
    }

    /// What VoiceOver says after the search was edited.
    static func spokenCount(_ count: Int) -> String {
        count == 0 ? "No matching contacts." : count == 1 ? "1 recipient" : "\(count) recipients"
    }

    /// Who sent a card, on its review.
    public static func sharedBy(_ sender: String?) -> String {
        sender.map { "Shared by \u{2068}\($0)\u{2069}" } ?? "Shared by you"
    }

    /// The advice of the review: the sender cannot say who a third person is.
    public static func advice(_ card: SharedContact) -> String {
        let person = ActivePeerText.visibleName(card.name).map(firstName) ?? "this person"
        return "Check the address with \(person) before sharing sensitive information."
    }

    /// What VoiceOver reads for a verified card in a chat, after its sender: the public name, or that
    /// the address is ours, and the end of the address.
    public static func spokenCard(_ card: SharedContact, isOwn: Bool = false) -> String {
        "Contact card, \(isOwn ? ownAddress : card.title), address ending in \(ActivePeerText.spelled(card.destination.hex.suffix(4)))"
    }

    /// Why the card did not go out: over the send button, or where Share contact was chosen.
    public static func refusal(_ refusal: ContactShareRefusal) -> String {
        switch refusal {
        case .contactUnavailable: "You can no longer share this contact."
        case .recipientUnavailable: "This recipient is unavailable. Choose someone else."
        }
    }
}
