// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Remove from Contacts")
struct ContactRemovalTests {
    typealias Harness = BlockingModelTests.Harness

    nonisolated static let peer = BlockingModelTests.peer
    nonisolated static let other = BlockingModelTests.other
    nonisolated static let now = BlockingModelTests.now

    /// Reports an announce of `destination` with a public name.
    func hear(_ destination: Data, _ name: String?, in harness: Harness) {
        harness.model.handle(.peer(PeerAnnouncement(
            destination: destination, displayName: name, identityHash: destination,
            heardAt: Self.now.addingTimeInterval(-60), hops: 2, rawPacket: Data([0x01]) + destination, publicStatus: .absent
        )))
    }

    /// The address book of a harness.
    func book(_ harness: Harness) -> SavedContactsModel {
        SavedContactsModel(
            contacts: harness.contacts, surface: .phone, locale: Locale(identifier: "en"), now: { Self.now }
        )
    }

    /// Lets nothing be written in the folder of the contacts while `body` runs.
    func withoutWriting(_ harness: Harness, _ body: () throws -> Void) throws {
        let folder = harness.directory.url.path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        try body()
    }

    // MARK: - The contact file

    @Test("The entry is gone at once and after a relaunch, and nobody else's is touched")
    func persists() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.peer, alias: "Eli")
        harness.contacts.save(Self.other, alias: "Maya")
        #expect(harness.contacts.remove(Self.peer))
        #expect(harness.contacts.contacts.map(\.destination) == [Self.other])
        let relaunched = try await Harness(directory: harness.directory)
        #expect(relaunched.contacts.contacts.map(\.alias) == ["Maya"])
        #expect(!relaunched.contacts.isSaved(Self.peer))
        // Asking again is not an error.
        #expect(harness.contacts.remove(Self.peer))
        #expect(harness.contacts.removalQuestion(for: Self.peer) == nil)
    }

    @Test("Another identity on this device keeps its own entry")
    func otherIdentity() async throws {
        let second = Data(repeating: 0x77, count: 16)
        let first = try await Harness(saved: [Self.peer])
        let harness = try await Harness(directory: first.directory, saved: [Self.peer], owner: second)
        #expect(harness.contacts.remove(Self.peer))
        #expect(try await Harness(directory: first.directory).contacts.isSaved(Self.peer))
        #expect(!(try await Harness(directory: first.directory, owner: second).contacts.isSaved(Self.peer)))
    }

    @Test("When the file cannot be written the contact, its name and the open details stay, and trying again works")
    func failure() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.peer, alias: "Eli")
        harness.contacts.save(Self.other, alias: "Maya")
        let book = book(harness)
        book.text = "e"
        book.open(Self.peer)
        try withoutWriting(harness) {
            #expect(book.remove(Self.peer) == nil)
            #expect(!harness.contacts.remove(Self.peer))
        }
        #expect(harness.contacts.contact(Self.peer)?.alias == "Eli")
        #expect(harness.model.savedContacts == [Self.peer, Self.other])
        #expect(book.selection == Self.peer && book.text == "e")
        #expect(!harness.engine.calls.contains(.forgetRoutes([Self.peer])))
        #expect(try await Harness(directory: harness.directory).contacts.contact(Self.peer)?.alias == "Eli")

        #expect(book.remove(Self.peer) != nil)
        #expect(try await Harness(directory: harness.directory).contacts.contacts.map(\.destination) == [Self.other])
    }

    // MARK: - What stays

    @Test("Messages, unread count and the chat stay, and the person can still write")
    func conversationStays() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.peer, alias: "Eli")
        harness.receive("Hello")
        await harness.model.send("Hi Eli", to: Self.peer)
        let before = harness.model.messages(with: Self.peer)
        let chat = harness.model.chats().first { $0.id == Self.peer }
        #expect(before.count == 2)
        #expect(harness.contacts.remove(Self.peer))
        #expect(harness.model.messages(with: Self.peer) == before)
        #expect(chat != nil && harness.model.chats().first { $0.id == Self.peer }?.peer.unreadCount == chat?.peer.unreadCount)
        #expect(harness.model.canSend(to: Self.peer))
        harness.receive("Still here", hash: 2)
        #expect(harness.model.messages(with: Self.peer).count == 3)
        harness.model.saveNow()
        #expect(try await Harness(directory: harness.directory).model.messages(with: Self.peer).count == 3)
    }

    @Test("A blocked contact can be removed and stays blocked, also when saved again")
    func blockStays() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.peer, alias: "Luca")
        #expect(await harness.model.block(Self.peer) == .changed)
        #expect(harness.contacts.removalQuestion(for: Self.peer)?.message == "Your messages will stay. This address will stay blocked.")
        #expect(harness.contacts.remove(Self.peer))
        #expect(harness.model.isBlocked(Self.peer))
        #expect(harness.contacts.activePeerState(Self.peer) == .blocked)
        #expect(harness.contacts.blockedContacts().map(\.isSaved) == [false])
        harness.receive("Spam")
        #expect(harness.model.messages(with: Self.peer).isEmpty)
        let relaunched = try await Harness(directory: harness.directory)
        #expect(relaunched.model.isBlocked(Self.peer) && !relaunched.contacts.isSaved(Self.peer))
        relaunched.contacts.save(Self.peer)
        #expect(relaunched.model.isBlocked(Self.peer))
    }

    // MARK: - Names

    @Test("The public name or the address takes the place of the saved name, and the badge of active peers goes")
    func names() async throws {
        let harness = try await Harness()
        hear(Self.peer, "Juniper", in: harness)
        harness.contacts.save(Self.peer, alias: "Maya Chen")
        harness.contacts.save(Self.other, alias: "Eli")
        #expect(harness.contacts.activePeerState(Self.peer) == .saved)
        harness.contacts.remove(Self.peer)
        harness.contacts.remove(Self.other)
        #expect(harness.contacts.label(for: Self.peer) == "Juniper")
        #expect(harness.contacts.detail(for: Self.peer).title == "Juniper")
        #expect(!harness.contacts.detail(for: Self.peer).isSaved)
        #expect(harness.contacts.activePeerState(Self.peer) == .new)
        #expect(harness.contacts.label(for: Self.other) == "Unnamed · 2222")
        #expect(harness.contacts.shownNameCount("Maya Chen") == 0 && harness.contacts.shownNameCount("Juniper") == 1)
    }

    @Test("The question names the contact, with the address ending only for a namesake")
    func question() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.peer, alias: "Alex Park")
        let alone = try #require(harness.contacts.removalQuestion(for: Self.peer))
        #expect(alone.title == "Remove \u{2068}Alex Park\u{2069} from Contacts?")
        #expect(alone.message.hasSuffix("won’t receive updates you share only with contacts."))
        #expect(alone.done == "\u{2068}Alex Park\u{2069} removed from Contacts")
        // A name that looks the same, here the announced one, is a namesake too.
        hear(Self.other, "ALEX  park", in: harness)
        harness.contacts.save(Self.other)
        #expect(harness.contacts.removalQuestion(for: Self.peer)?.title == "Remove \u{2068}Alex Park\u{2069} · 1111 from Contacts?")
        #expect(harness.contacts.removalQuestion(for: Self.other)?.title == "Remove \u{2068}ALEX  park\u{2069} · 2222 from Contacts?")
        // Removing one leaves the other, which needs no address any more.
        harness.contacts.remove(Self.peer)
        #expect(harness.contacts.isSaved(Self.other))
        #expect(harness.contacts.removalQuestion(for: Self.other)?.title.contains("2222") == false)
        #expect(book(harness).results(now: Self.now).sections.first?.rows.first?.shortAddress == nil)

        let unnamed = Data(repeating: 0x5C, count: 16)
        harness.contacts.save(unnamed)
        #expect(harness.contacts.removalQuestion(for: unnamed)?.title == "Remove \u{2068}Unnamed · 5c5c\u{2069} from Contacts?")
    }

    // MARK: - The list

    @Test("The search and the place stay, the count follows, and the focus goes to the next row")
    func list() async throws {
        let harness = try await Harness()
        let people = (1...4).map { Data(repeating: UInt8($0), count: 16) }
        for (address, name) in zip(people, ["Ada", "Alan", "Alma", "Bea"]) { harness.contacts.save(address, alias: name) }
        let book = book(harness)
        book.text = "a"
        book.topRow = people[1]
        book.open(people[1])
        #expect(book.remove(people[1]) == .row(people[2]))
        #expect(book.selection == nil && book.text == "a" && book.topRow == people[2])
        #expect(book.results(now: Self.now).countText == "3 of 3 contacts")
        // The last row gives the focus to the one before.
        #expect(book.remove(people[3]) == .row(people[2]))
        // The last match leaves Clear search, and the last contact Add contact without a search.
        book.text = "alma"
        #expect(book.remove(people[2]) == .offer)
        #expect(book.results(now: Self.now).state == .noMatch && book.text == "alma")
        book.text = "ada"
        #expect(book.remove(people[0]) == .offer)
        #expect(book.results(now: Self.now).state == .noContacts && book.text.isEmpty)
    }

    @Test("Removing somebody else leaves the open details alone")
    func otherDetails() async throws {
        let harness = try await Harness(saved: [Self.peer, Self.other])
        let book = book(harness)
        book.open(Self.peer)
        #expect(book.remove(Self.other) == .row(Self.peer))
        #expect(book.selection == Self.peer)
    }

    // MARK: - Saving again

    @Test("The same person can be saved again as somebody new")
    func savedAgain() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.peer, alias: "Eli")
        harness.receive("Hello")
        harness.contacts.remove(Self.peer)
        #expect(harness.model.conversationSafety(with: Self.peer) == .firstContact)
        guard case .saved(let contact) = harness.contacts.save(Self.peer) else {
            Issue.record("not saved")
            return
        }
        #expect(contact.alias == nil, "the old name is forgotten")
        #expect(harness.model.conversationSafety(with: Self.peer) == .normal)
        #expect(harness.model.messages(with: Self.peer).count == 1)
        #expect(try await Harness(directory: harness.directory).contacts.isSaved(Self.peer))
    }

    // MARK: - Sharing only with contacts

    @Test("The photo for contacts stops: nothing newer goes out, also after a relaunch and for a blocked contact")
    func photoStops() async throws {
        typealias Photos = ProfilePhotoModelTests
        let harness = try await Photos.Harness()
        try harness.setPhoto()
        harness.receiveMessage(from: Photos.contact, marker: true)
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Photos.contact).count == 1)
        #expect(harness.contacts.remove(Photos.contact))
        #expect(!harness.model.isProfileEligible(Photos.contact))
        await harness.model.flushProfiles()
        try harness.setPhoto()
        harness.receiveMessage(from: Photos.contact, marker: true, hash: 9)
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Photos.contact).count == 1)
        harness.model.saveNow()
        let relaunched = try await Photos.Harness(directory: harness.directory, saved: [])
        await relaunched.model.flushProfiles()
        #expect(relaunched.engine.photos(to: Photos.contact).isEmpty)
        // A blocked contact hears nothing when it is removed.
        relaunched.contacts.save(Photos.contact)
        #expect(await relaunched.model.block(Photos.contact) == .changed)
        await relaunched.model.flushProfiles()
        relaunched.engine.reset()
        #expect(relaunched.contacts.remove(Photos.contact))
        await relaunched.model.flushProfiles()
        #expect(relaunched.engine.profiles.isEmpty)
    }

    @Test("The status for contacts stops, one shared with everybody I chat with goes on")
    func statusStops() async throws {
        typealias Statuses = PersonalStatusModelTests
        let harness = try await Statuses.Harness()
        harness.receiveStatus(.status(revision: 1, text: "Hi"))
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Statuses.contact) == ["Busy"])
        #expect(harness.contacts.remove(Statuses.contact))
        #expect(!harness.model.isStatusEligible(Statuses.contact))
        harness.model.saveOwnStatus(text: "Away", audience: .contacts)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Statuses.contact) == ["Busy"])
        harness.model.saveNow()
        let relaunched = try await Statuses.Harness(directory: harness.directory, saved: [])
        await relaunched.model.flushStatuses()
        #expect(relaunched.engine.texts(to: Statuses.contact).isEmpty)

        await relaunched.model.send("Hello", to: Statuses.contact)
        relaunched.model.saveOwnStatus(text: "Out", audience: .chats)
        await relaunched.model.flushStatuses()
        #expect(relaunched.engine.texts(to: Statuses.contact) == ["Out"])
    }
}
