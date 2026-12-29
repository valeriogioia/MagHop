// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// What a key leads to in **Contacts**. The screen carries it out.
public enum SavedContactKeyResult: Equatable, Sendable {
    /// The key is not for the list: the system handles it.
    case ignored
    /// The key is used up and nothing changes.
    case handled
    /// Moves the focus.
    case focus(ActivePeerFocus)
    /// Opens the details of a contact (`SavedContactsModel.open(_:)`).
    case open(Data)
    /// Opens Add contact.
    case addContact
    /// Closes the Unblock confirmation without unblocking.
    case cancelConfirmation
    /// Goes from the details back to the list (`SavedContactsModel.back()`).
    case back
    /// Closes Contacts and returns to where it was opened.
    case close
}

/// The address book of the identity in use, behind **Contacts** in Chats. The screen owns one
/// while Contacts is open, so the words, the person chosen and the place in the list survive the
/// details, Add contact, a new size and a new posture.
///
/// Everything comes from this device: browsing asks nothing of the network, sends nothing, and
/// changes no conversation, draft, or unread count.
@MainActor
@Observable
public final class SavedContactsModel {
    /// The words in the field, exactly as typed. Changing them is an edit: the list goes back to
    /// its top.
    public var text = "" {
        didSet {
            guard text != oldValue else { return }
            query = PeerSearchQuery(text)
            topRow = nil
            announcer.schedule { [weak self] in
                guard let self else { return nil }
                return results(now: now()).spokenCount(on: surface)
            }
        }
    }
    /// Whether the field is being edited. The screen sets it with the focus of the field. On
    /// iPhone Duo editing closes the details beside the list.
    public var isEditing = false {
        didSet {
            if isEditing, surface == .duo { selection = nil }
        }
    }
    /// The full address of the person whose details are open; nil on the list alone.
    public private(set) var selection: Data?
    /// The address of the first row on screen, kept by the screen while the list scrolls, to
    /// return to the same place; nil for the top.
    @ObservationIgnored public var topRow: Data?
    /// The latest count to speak. Post it when it changes; live changes never set it.
    public var announcement: SearchAnnouncement? { announcer.latest }

    /// The words, prepared for comparing.
    private var query = PeerSearchQuery("")
    /// The last order worked out. Comparing names in the order of a language is slow, and the
    /// names change far less often than the screen is drawn.
    @ObservationIgnored private var order: SavedContactOrder?

    /// The contacts and, through them, the app model.
    @ObservationIgnored public let contacts: ContactsModel
    /// The device the screen is on.
    @ObservationIgnored public let surface: ActivePeerSurface
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let announcer: SearchAnnouncer
    @ObservationIgnored private let now: () -> Date

    /// Creates the address book.
    ///
    /// - Parameters:
    ///   - contacts: The contacts of the app model.
    ///   - surface: The device the screen is on.
    ///   - locale: The language whose alphabet orders the names; nil for that of the device.
    ///   - clock: The clock of the announcement, replaceable in tests.
    ///   - now: The time a spoken count is taken at, replaceable in tests.
    public init(
        contacts: ContactsModel, surface: ActivePeerSurface, locale: Locale? = nil,
        clock: any Clock<Duration> = ContinuousClock(), now: @escaping () -> Date = Date.init
    ) {
        self.contacts = contacts
        self.surface = surface
        self.locale = locale ?? SavedContactOrder.deviceLocale
        self.now = now
        announcer = SearchAnnouncer(clock: clock)
    }

    // MARK: - Reading

    /// What the list shows at `now`. Read it in the body of the screen, which follows the words,
    /// the contacts, their names and statuses, and the blocks.
    public func results(now: Date) -> SavedContactResults {
        let messenger = contacts.messenger
        let rows = currentOrder().places.map { place in
            let destination = place.entry.destination
            return SavedContactRow(
                destination: destination, name: place.entry.name, section: place.section,
                isBlocked: messenger.isBlocked(destination),
                status: messenger.personalStatus(for: destination, at: now)?.text, isAmbiguous: place.isAmbiguous
            )
        }
        return SavedContactResults(rows: rows, query: query)
    }

    /// Everybody saved in order, worked out again only when somebody or a name changed.
    private func currentOrder() -> SavedContactOrder {
        let entries = contacts.contacts.map { contact in
            SavedContactOrder.Entry(
                destination: contact.destination,
                name: ActivePeerText.visibleName(contact.alias ?? contacts.announcedName(contact.destination))
            )
        }
        if let order, order.entries == entries { return order }
        let order = SavedContactOrder(entries, locale: locale)
        self.order = order
        return order
    }

    // MARK: - Editing

    /// Clear search: takes the words away and shows everybody. The field keeps the focus.
    public func clear() {
        text = ""
    }

    /// Done: ends editing and keeps the words.
    public func endEditing() {
        isEditing = false
    }

    /// Drops a count that was not spoken yet, when the screen goes away.
    public func cancelAnnouncement() {
        announcer.cancel()
    }

    // MARK: - Details

    /// Opens the details of a contact. The words and the place in the list stay. An address that
    /// is not saved opens nothing.
    public func open(_ destination: Data) {
        guard contacts.isSaved(destination) else { return }
        isEditing = false
        selection = destination
    }

    /// Goes back from the details to the list, with the same words and place.
    ///
    /// - Returns: Where the focus goes: the row of the person, or the field when the row is gone,
    ///   for example after Remove contact, or Add contact when nobody is left.
    @discardableResult
    public func back() -> ActivePeerFocus {
        let previous = selection
        selection = nil
        guard let previous else { return .screen }
        return results(now: now()).focus(keeping: .row(previous)) ?? .screen
    }

    /// Remove from Contacts, after the question: forgets a saved contact and closes its details. The
    /// words and the place in the list stay.
    ///
    /// - Returns: Where the focus goes: the next row, else the one before, else Clear search or Add
    ///   contact. Nil when the change could not be saved: the contact and its details are then still
    ///   there.
    public func remove(_ destination: Data) -> ActivePeerFocus? {
        let shown = results(now: now()).destinations
        let neighbor = ActivePeerFocus.neighbor(of: destination, offset: 1, in: shown)
            ?? ActivePeerFocus.neighbor(of: destination, offset: -1, in: shown)
        guard contacts.remove(destination) else { return nil }
        if selection == destination { selection = nil }
        if topRow == destination { topRow = neighbor }
        if contacts.contacts.isEmpty {
            // Without the field nothing could take the words away.
            clear()
            cancelAnnouncement()
        }
        return results(now: now()).focus(keeping: neighbor.map { .row($0) } ?? .offer)
    }

    /// Shows a contact that Add contact just saved in the whole list: takes the words away in
    /// silence and puts the row on screen.
    ///
    /// - Returns: Where the focus goes.
    @discardableResult
    public func reveal(_ destination: Data) -> ActivePeerFocus {
        selection = nil
        isEditing = false
        clear()
        cancelAnnouncement()
        let results = results(now: now())
        guard results.contact(destination) != nil else { return results.showsField ? .field : .offer }
        topRow = destination
        return .row(destination)
    }

    // MARK: - Keyboard

    /// Answers a key.
    ///
    /// The arrows move by row across the sections without wrapping, and the up arrow on the first
    /// row returns to the field. Escape closes the confirmation, then the details, then clears
    /// the words, then ends editing on iPhone Duo, then closes Contacts.
    ///
    /// - Parameters:
    ///   - key: The key.
    ///   - focus: Where the focus is; nil when nothing of the list has it.
    ///   - isConfirming: Whether the Unblock confirmation is open.
    ///   - results: What the list shows.
    public func press(
        _ key: ActivePeerKey, focus: ActivePeerFocus?, isConfirming: Bool = false, in results: SavedContactResults
    ) -> SavedContactKeyResult {
        if isConfirming { return key == .escape ? .cancelConfirmation : .ignored }
        if key == .escape { return escape() }
        // The details cover the list, except beside it on iPhone Duo.
        if selection != nil, surface != .duo { return .ignored }
        switch key {
        case .down: return down(from: focus, in: results)
        case .up: return up(from: focus, in: results)
        case .confirm: return confirm(focus, in: results)
        case .find: return results.showsField ? .focus(.field) : .ignored
        case .escape: return .ignored
        }
    }

    /// From the field to the first row, or to Clear search; from a row to the next.
    private func down(from focus: ActivePeerFocus?, in results: SavedContactResults) -> SavedContactKeyResult {
        switch focus {
        case .field: return .focus(results.destinations.first.map { .row($0) } ?? .offer)
        case .row(let destination):
            guard results.destinations.contains(destination) else { return moveToKept(focus, in: results) }
            let next = ActivePeerFocus.neighbor(of: destination, offset: 1, in: results.destinations)
            return next.map { .focus(.row($0)) } ?? .handled
        case .offer: return .handled
        case nil, .section, .screen: return .ignored
        }
    }

    /// From a row to the one above, and from the first row or Clear search to the field.
    private func up(from focus: ActivePeerFocus?, in results: SavedContactResults) -> SavedContactKeyResult {
        switch focus {
        case .row(let destination):
            guard results.destinations.contains(destination) else { return moveToKept(focus, in: results) }
            let previous = ActivePeerFocus.neighbor(of: destination, offset: -1, in: results.destinations)
            return .focus(previous.map { .row($0) } ?? .field)
        case .offer: return results.showsField ? .focus(.field) : .handled
        case nil, .field, .section, .screen: return .ignored
        }
    }

    /// Opens the row or the offer that has the focus. In the field it opens the first match on
    /// iPad and Mac, and is Done on iPhone.
    private func confirm(_ focus: ActivePeerFocus?, in results: SavedContactResults) -> SavedContactKeyResult {
        switch focus {
        case .row(let destination):
            return results.destinations.contains(destination) ? .open(destination) : moveToKept(focus, in: results)
        case .offer:
            switch results.state {
            case .people: return moveToKept(focus, in: results)
            case .noContacts: return .addContact
            case .noMatch:
                clear()
                return .focus(.field)
            }
        case .field:
            guard surface == .wide else {
                endEditing()
                return .focus(.screen)
            }
            guard !results.query.isBlank, let first = results.destinations.first else { return .handled }
            return .open(first)
        case nil, .section, .screen: return .ignored
        }
    }

    /// One step out of Contacts.
    private func escape() -> SavedContactKeyResult {
        if selection != nil { return .back }
        if !text.isEmpty {
            clear()
            return .focus(.field)
        }
        if surface == .duo, isEditing {
            endEditing()
            return .focus(.screen)
        }
        return .close
    }

    /// Moves the focus off something that left the list.
    private func moveToKept(_ focus: ActivePeerFocus?, in results: SavedContactResults) -> SavedContactKeyResult {
        results.focus(keeping: focus).map { .focus($0) } ?? .ignored
    }
}
