// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import Testing

@Suite("Contacts and its details")
struct ContactsRoutesTests {
    private let maya = Data(repeating: 0xEE, count: 16)
    private let luca = Data(repeating: 0x75, count: 16)

    /// The pushed details of a contact.
    private func details(_ destination: Data) -> MainRoute { .contact(destination, offersMessage: true) }

    /// One column: a pushed contact is the chosen one, and Back chooses nobody.
    @Test func followsThePathInOneColumn() {
        let opened = ContactsRoutes(path: [.contacts, details(maya)], selection: nil).settled(hasPanes: false, previous: [.contacts])
        #expect(opened == ContactsRoutes(path: [.contacts, details(maya)], selection: maya))
        let back = ContactsRoutes(path: [.contacts], selection: maya)
            .settled(hasPanes: false, previous: [.contacts, details(maya)])
        #expect(back == ContactsRoutes(path: [.contacts], selection: nil))
    }

    /// Opening the device moves the details from the path to the pane, closing it moves them back,
    /// also under what they pushed. The chat behind stays.
    @Test func keepsTheContactWhenTheDeviceFolds() {
        let closed: [MainRoute] = [.chat(luca), .contacts, details(maya), .deliveryPath(maya)]
        let open: [MainRoute] = [.chat(luca), .contacts, .deliveryPath(maya)]
        let unfolded = ContactsRoutes(path: closed, selection: maya).settled(hasPanes: true, previous: closed)
        #expect(unfolded == ContactsRoutes(path: open, selection: maya))
        #expect(ContactsRoutes(path: open, selection: maya).settled(hasPanes: true, previous: closed) == unfolded)
        #expect(ContactsRoutes(path: open, selection: maya).settled(hasPanes: false, previous: open).path == closed)
        let alone = ContactsRoutes(path: [.contacts], selection: maya).settled(hasPanes: false, previous: [.contacts])
        #expect(alone.path == [.contacts, details(maya)])
    }

    /// Add contact is a step of the list: folding the device over it opens no details below it.
    @Test func addContactLeavesTheDetails() {
        let path: [MainRoute] = [.contacts, .addContact]
        let settled = ContactsRoutes(path: path, selection: maya).settled(hasPanes: false, previous: path)
        #expect(settled == ContactsRoutes(path: path, selection: nil))
    }

    /// Without Contacts in the path nothing changes.
    @Test func leavesOtherPathsAlone() {
        let routes = ContactsRoutes(path: [.chat(maya), .contact(maya)], selection: nil)
        #expect(routes.settled(hasPanes: true, previous: []) == routes)
    }

    /// Contacts has the whole opened iPhone Duo, and the chat stays behind it.
    @Test func fillsTheOpenedDuo() {
        let path: [MainRoute] = [.chat(maya), .contacts]
        #expect(SplitRoutes.fillsDuo(path))
        #expect(SplitRoutes(path: path).selectedDestination == maya)
        #expect(!SplitRoutes.fillsDuo([.chat(maya), .addContact]))
    }

    /// Share contact and Review contact have the whole opened iPhone Duo and their own Close. Share
    /// contact is a sheet of its own only when it opens from the inspector of an iPad window.
    @Test func contactTasksCloseThemselves() {
        let review = MainRoute.reviewSharedContact(SharedContactSource(peer: luca, message: UUID()))
        #expect(review.hasOwnClose && review.opensSheetBesideChats)
        #expect(MainRoute.shareContact(maya).hasOwnClose && !MainRoute.shareContact(maya).opensSheetBesideChats)
        #expect(MainRoute.shareContact(maya, inOwnSheet: true).opensSheetBesideChats)
        #expect(!MainRoute.contacts.hasOwnClose && !details(maya).hasOwnClose)
        #expect(SplitRoutes.fillsDuo([.chat(luca), review]))
        #expect(SplitRoutes(path: [.chat(luca), review]).selectedDestination == luca)
    }

    /// A card has Add contact for a new address, View contact for a saved or blocked one, and
    /// nothing for our own address or a signature that was not checked.
    @Test func cardsOfferOneAction() {
        #expect(SharedContactAction(.new) == .add)
        #expect(SharedContactAction(.saved) == .view && SharedContactAction(.blocked) == .view)
        #expect(SharedContactAction(.ownAddress) == nil && SharedContactAction(.unverified) == nil)
    }

    /// A visit starts with nothing typed; the details give the focus back to their row.
    @MainActor
    @Test func eachVisitStartsFresh() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("contacts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 99, count: 16))
        let contacts = ContactsModel.shared(for: MessengerModel(engine: engine, store: try MessengerStore(directory: directory)))
        contacts.save(maya, alias: "Maya Chen")
        let place = ContactsPlace()
        place.start(contacts: contacts, isDuo: false)
        place.book?.text = "maya"
        place.choose(maya)
        #expect(place.book?.selection == maya)
        place.choose(nil)
        #expect(place.nextFocus == .row(maya))
        #expect(place.book?.text == "maya")
        place.reveal(maya)
        #expect(place.saved == maya)
        #expect(place.book?.text == "")
        place.start(contacts: contacts, isDuo: false)
        #expect(place.book?.selection == nil && place.saved == nil && place.nextFocus == nil)
    }
}
