// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import MessengerCore
import Observation
import SwiftUI

/// The address book of an open Contacts, kept by the main screens, so the search, the chosen person
/// and the place in the list survive a resized iPad window and iPhone Duo opening, closing and
/// folding. Contacts opens fresh each time.
@MainActor
@Observable
final class ContactsPlace {
    /// The address book while Contacts is open.
    private(set) var book: SavedContactsModel?
    /// The contact that was just saved, until the list has shown it.
    var saved: Data?
    /// Where the list puts the focus next, after the details closed or a contact was saved.
    var nextFocus: ActivePeerFocus?
    /// What the list confirms for a moment, such as a removed contact.
    var notice: ContactNotice?

    /// Starts a visit, with nothing typed and nobody chosen.
    func start(contacts: ContactsModel, isDuo: Bool) {
        book = SavedContactsModel(contacts: contacts, surface: ActivePeerSurface(isDuo: isDuo))
        saved = nil
        nextFocus = nil
        notice = nil
    }

    /// Opens the details of a contact, or goes back to the list for nil. The focus then returns
    /// to the row.
    func choose(_ destination: Data?) {
        guard let book, book.selection != destination else { return }
        if let destination {
            book.open(destination)
        } else {
            nextFocus = book.back()
        }
    }

    /// Removes a contact after the question, closes its details and moves the focus to the next row.
    ///
    /// - Returns: False when the change could not be saved; nothing moves then.
    func remove(_ destination: Data) -> Bool {
        guard let book else { return false }
        let done = book.contacts.removalQuestion(for: destination)?.done
        guard let focus = book.remove(destination) else { return false }
        nextFocus = focus
        notice = done.map { ContactNotice(text: $0) }
        return true
    }

    /// Shows a contact that was just saved in the whole list.
    func reveal(_ destination: Data) {
        nextFocus = book?.reveal(destination)
        saved = destination
    }
}

/// Goes back to Contacts after Save contact in the Add contact opened there.
struct SavedContactReturn {
    /// Shows the saved contact in the list.
    let show: @MainActor (Data) -> Void
}

/// Opens the conversation with a contact as soon as it is saved, or found saved already: the end of Add a
/// friend in the guided setup.
struct SavedContactChat {
    /// Opens it.
    let open: @MainActor (Data) -> Void
}

extension EnvironmentValues {
    /// Set inside Add a friend: how Review contact opens the conversation; nil shows the contact.
    @Entry var savedContactChat: SavedContactChat?

    /// Set inside Contacts: where Save contact goes; nil opens the saved contact.
    @Entry var savedContactReturn: SavedContactReturn?
}

/// The routes of Contacts and the contact chosen in it, which are one thing said in two ways: a
/// route in one column, a pane beside the list (or above the fold) on iPhone Duo.
struct ContactsRoutes: Equatable {
    /// The main path.
    var path: [MainRoute]
    /// The chosen contact.
    var selection: Data?

    /// The same place for the present pose.
    ///
    /// With panes the details leave the path for the pane, also under a screen pushed over them.
    /// Without panes the chosen contact is pushed, unless Back just closed it.
    ///
    /// - Parameters:
    ///   - hasPanes: Whether the details have a pane.
    ///   - previous: The path before the last change.
    func settled(hasPanes: Bool, previous: [MainRoute]) -> ContactsRoutes {
        guard let index = path.firstIndex(of: .contacts) else { return self }
        var result = self
        let next = path.dropFirst(index + 1).first
        if case .contact(let destination, _)? = next {
            result.selection = destination
            if hasPanes { result.path.remove(at: index + 1) }
            return result
        }
        guard !hasPanes, let selection else { return result }
        let wasPushed = previous.dropFirst(index + 1).first == .contact(selection, offersMessage: true)
        if next == .addContact || (next == nil && wasPushed) {
            result.selection = nil
        } else {
            result.path.insert(.contact(selection, offersMessage: true), at: index + 1)
        }
        return result
    }
}
