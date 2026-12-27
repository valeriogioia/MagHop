// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Saved contacts")
struct SavedContactsTests {
    typealias Harness = BlockingModelTests.Harness

    nonisolated static let now = BlockingModelTests.now
    nonisolated static let english = Locale(identifier: "en")
    nonisolated static let alex = Data(hex: "8d4901a134ef48028483c56a72049a6c")!
    nonisolated static let twin = Data(hex: "f20b857946dcf3ab310955a931238d01")!
    nonisolated static let maya = Data(hex: "ee1475a82264881531d6b3ecfe264670")!
    nonisolated static let luca = Data(hex: "755fdabc7a4c21defceecdf3acbb63a8")!

    /// The address of a made-up person.
    nonisolated static func address(_ index: Int) -> Data {
        Data([UInt8(index >> 8), UInt8(index & 0xFF)] + [UInt8](repeating: 0x5C, count: 14))
    }

    /// Reports an announce of `minutes` ago.
    func hear(
        _ destination: Data, _ name: String?, minutesAgo minutes: Double = 1, status: PublicStatusExtension = .absent,
        in harness: Harness
    ) {
        harness.model.handle(.peer(PeerAnnouncement(
            destination: destination, displayName: name, identityHash: destination,
            heardAt: Self.now.addingTimeInterval(-minutes * 60), hops: 2, rawPacket: Data([0x01]) + destination,
            publicStatus: status
        )))
    }

    /// The twelve people of the boards, with Luca blocked.
    func boardHarness() async throws -> Harness {
        let harness = try await Harness()
        for peer in DemoNetwork.savedPeers {
            hear(
                peer.destination, peer.name, minutesAgo: peer.heardSecondsAgo / 60,
                status: DemoNetwork.publicStatus(of: peer), in: harness
            )
        }
        await SavedContactBoard.all.prepare(harness.model)
        return harness
    }

    /// The address book of a harness in English order.
    func book(_ harness: Harness, _ surface: ActivePeerSurface = .wide, locale: Locale = english) -> SavedContactsModel {
        SavedContactsModel(contacts: harness.contacts, surface: surface, locale: locale, now: { Self.now })
    }

    /// The results of `text` over people made by hand.
    func results(_ text: String, over names: [String?], locale: Locale = english) -> SavedContactResults {
        let order = SavedContactOrder(names.enumerated().map { index, name in
            SavedContactOrder.Entry(destination: Data(repeating: UInt8(index + 1), count: 16), name: name)
        }, locale: locale)
        let rows = order.places.map {
            SavedContactRow(
                destination: $0.entry.destination, name: $0.entry.name, section: $0.section, isAmbiguous: $0.isAmbiguous
            )
        }
        return SavedContactResults(rows: rows, query: PeerSearchQuery(text))
    }

    /// The rows of `results` in order.
    func rows(_ results: SavedContactResults) -> [SavedContactRow] { results.sections.flatMap(\.rows) }

    // MARK: - Who belongs here

    @Test("Everybody saved is listed by letter: never heard, long ago, offline and blocked")
    func everybody() async throws {
        let harness = try await boardHarness()
        let results = book(harness).results(now: Self.now)
        #expect(results.sections.map(\.letter) == ["A", "E", "I", "K", "L", "M", "N", "S", "Z", "佐"])
        #expect(rows(results).map(\.title) == DemoNetwork.savedPeople.map(\.name))
        #expect(results.destinations == DemoNetwork.savedPeople.map(\.destination))
        #expect(results.countText == "12 contacts")
        #expect(results.state == .people && results.showsField)
        #expect(results.title == nil && results.offerTitle == nil)
    }

    @Test("People who are not saved never appear, also when the search names them")
    func unsaved() async throws {
        let harness = try await boardHarness()
        hear(Self.address(1), "Alex Unsaved", in: harness)
        harness.receive("Hi", from: BlockingModelTests.peer)
        let book = book(harness)
        #expect(book.results(now: Self.now).total == 12)
        for text in ["Alex", Self.address(1).hex] {
            book.text = text
            #expect(!book.results(now: Self.now).destinations.contains(Self.address(1)))
        }
        // Saving somebody shows them at once.
        harness.contacts.save(Self.address(1))
        #expect(book.results(now: Self.now).destinations == [Self.address(1)])
        #expect(book.results(now: Self.now).countText == "1 of 13 contacts")
    }

    @Test("An address is listed once, and a removed conversation keeps its contact")
    func once() async throws {
        let harness = try await Harness()
        harness.contacts.save(BlockingModelTests.peer, alias: "Ada")
        harness.contacts.save(BlockingModelTests.peer, alias: "Someone else")
        harness.receive("Hi")
        #expect(await harness.model.deleteChat(with: BlockingModelTests.peer) == .deleted(count: 1))
        let results = book(harness).results(now: Self.now)
        #expect(rows(results).map(\.title) == ["Ada"])
        #expect(results.countText == "1 contact")
    }

    @Test("There is no limit to how many or how old")
    func noLimit() async throws {
        let harness = try await Harness()
        for index in 0..<300 {
            harness.contacts.save(Self.address(index), alias: "Person \(index)")
        }
        #expect(book(harness).results(now: Self.now.addingTimeInterval(10 * 365 * 86_400)).destinations.count == 300)
    }

    @Test("A contact without a saved name shows the announced one, and without any its address")
    func names() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.address(1))
        harness.contacts.save(Self.address(2))
        harness.contacts.save(Self.address(3))
        hear(Self.address(1), "Zoë", in: harness)
        hear(Self.address(3), "\u{200B}\u{3164}", in: harness)
        let book = book(harness)
        let results = book.results(now: Self.now)
        #expect(results.sections.map(\.letter) == ["Z", "#"])
        #expect(rows(results).map(\.title) == ["Zoë", "Unnamed · 5c5c", "Unnamed · 5c5c"])
        #expect(rows(results).map(\.shortAddress) == [nil, "00025c…5c5c", "00035c…5c5c"])
        #expect(rows(results).last?.accessibilityLabel == "Unnamed, Address ending in 5 c 5 c")
        // A new announced name moves the person to another letter.
        hear(Self.address(1), "Bea", in: harness)
        #expect(book.results(now: Self.now).sections.map(\.letter) == ["B", "#"])
    }

    // MARK: - Order

    @Test("Sections follow the alphabet of the language", arguments: [
        ("en", ["Åsa", "Zoe", "Adam", "Ñico", "Nora"], ["A", "N", "Z"]),
        ("sv", ["Åsa", "Zoe", "Adam", "Ñico", "Nora"], ["A", "N", "Z", "Å"]),
        ("es", ["Ñico", "Nora", "Olga", "Ángel"], ["A", "N", "Ñ", "O"]),
        ("de", ["Östen", "Otto", "Paul", "ßeta"], ["O", "P", "S"]),
        ("tr", ["İpek", "Irmak", "ırmak", "ipek"], ["I", "İ"]),
        ("ru", ["Ёлка", "Елена", "Йосиф", "Иван"], ["Е", "И", "Й"]),
        ("vi", ["Ấn", "Ẩn", "An", "Ậu"], ["A", "Â"]),
        ("ar", ["أحمد", "احمد", "سارة"], ["ا", "س"]),
        ("ko", ["김영희", "강민", "이영"], ["ㄱ", "ㅇ"]),
        ("en", ["josé", "JANE", "ｊｏｈｎ"], ["J"]),
        ("en", ["佐藤", "Zoe", "Дмитрий", "דנה"], ["Z", "Д", "ד", "佐"]),
    ])
    func letters(language: String, names: [String], letters: [String]) {
        let results = results("", over: names, locale: Locale(identifier: language))
        #expect(results.sections.map(\.letter) == letters)
        #expect(results.destinations.count == names.count)
    }

    @Test("Names that start with something else come last", arguments: [
        "3rd floor", "🌙 Noor", "(Bob)", "_x_", "\u{0301}", "👩‍🚀",
    ])
    func otherSection(name: String) {
        let results = results("", over: [name, "Zoe", nil])
        #expect(results.sections.map(\.letter) == ["Z", "#"])
        #expect(results.sections.last?.rows.count == 2)
    }

    @Test("# comes after the letters of every writing system", arguments: ["en", "it", "sv", "ru", "ar", "he", "ja", "zh", "ko"])
    func otherSectionLast(language: String) {
        let names: [String?] = [
            "7", "٣ نور", "🌲 Pine", "🇮🇹", "@home", "«Eva»", "", "   ", nil,
            "Zoe", "Дмитрий", "سارة", "דנה", "佐藤", "강민",
        ]
        let results = results("", over: names, locale: Locale(identifier: language))
        #expect(results.sections.last?.letter == "#")
        #expect(results.sections.last?.rows.count == 9)
        #expect(results.sections.dropLast().allSatisfy { $0.letter != "#" })
        #expect(results.destinations.count == names.count)
    }

    @Test("# stays last while searching")
    func otherSectionLastFiltered() {
        let results = results("no", over: ["🌙 Noor", "Zeno", "2 Nora", "Dino", "Дмитрий", "Åno", "Bea"], locale: Locale(identifier: "sv"))
        #expect(results.sections.map(\.letter) == ["D", "Z", "Å", "#"])
        #expect(results.sections.last?.rows.count == 2)
        #expect(results.countText == "5 of 7 contacts")
    }

    @Test("Names are ordered as a reader expects, with numbers by value and equal names by address")
    func order() {
        let results = results("", over: ["Node 10", "node 9", "Alex", "álex", "Alex", "Nóra"])
        #expect(rows(results).map(\.title).first == "Alex")
        #expect(rows(results).filter { $0.title == "Alex" }.map { $0.destination[0] } == [3, 5])
        #expect(results.sections.map { $0.rows.map(\.title) }.last == ["node 9", "Node 10", "Nóra"])
        let spaced = self.results("", over: ["\u{200F}  Bea", "Ada"])
        #expect(spaced.sections.map(\.letter).sorted() == ["A", "B"])
    }

    @Test("People under one letter stay together, in the order the arrows use")
    func contiguous() {
        let results = results("", over: ["さくら", "サトウ", "しろ", "Ada", "あい", "sam", "ſam", "Śara"])
        #expect(Set(results.sections.map(\.letter)).count == results.sections.count)
        #expect(results.destinations == rows(results).map(\.destination))
    }

    // MARK: - Search

    @Test("The boards' search: two of twelve, and one namesake by address keeps the address")
    func boardSearch() async throws {
        let book = book(try await boardHarness())
        book.text = "Alex"
        var results = book.results(now: Self.now)
        #expect(results.countText == "2 of 12 contacts")
        #expect(rows(results).map(\.shortAddress) == ["8d4901…9a6c", "f20b85…8d01"])
        for text in ["8d4901", "8D49 01A1", " 9a6c ", Self.alex.hex.uppercased()] {
            book.text = text
            results = book.results(now: Self.now)
            #expect(results.destinations == [Self.alex])
            #expect(rows(results).first?.shortAddress == "8d4901…9a6c")
            #expect(results.countText == "1 of 12 contacts")
        }
    }

    @Test("Names in several scripts are found, ignoring case and accents", arguments: [
        ("zoe astrom", "Zoë Åström"), ("GARCIA", "Sofia García"), ("ines", "Inés Vidal"), ("結衣", "佐藤 結衣"),
        ("noor  ali", "Noor Ali"), ("  kai ", "Kai Nakamura"),
    ])
    func scripts(text: String, name: String) async throws {
        let book = book(try await boardHarness())
        book.text = text
        #expect(rows(book.results(now: Self.now)).map(\.title) == [name])
    }

    @Test("Emoji, right-to-left and combined names are found", arguments: [
        ("🛰", "Zoë 🛰️"), ("👍", "Sam 👍🏽"), ("احمد", "سارة أحمد"), ("דנה", "דָּנָה לוי"), ("이영", "이영희"), ("किर", "किरण"),
    ])
    func moreScripts(text: String, name: String) {
        #expect(rows(results(text, over: [name, "Kai"])).map(\.title) == [name])
    }

    @Test("The announced name of somebody saved under another one is not searched, nor the status")
    func savedNameOnly() async throws {
        let book = book(try await boardHarness())
        for text in ["Juniper", "hike", "Unnamed", "Blocked", "8d4901…9a6c"] {
            book.text = text
            #expect(book.results(now: Self.now).state == .noMatch, "\(text)")
        }
    }

    @Test("Blank words show everybody", arguments: ["", " ", "\n\t", "\u{200B}"])
    func blank(text: String) async throws {
        let book = book(try await boardHarness())
        book.text = text
        #expect(book.results(now: Self.now).countText == "12 contacts")
    }

    // MARK: - Rows

    @Test("Rows show the status, or the address of namesakes, or the block, and speak it")
    func rowLines() async throws {
        let results = book(try await boardHarness()).results(now: Self.now)
        let maya = try #require(results.contact(Self.maya))
        #expect(maya.status == "On a hike 🏔️" && maya.shortAddress == nil && !maya.isBlocked)
        #expect(maya.accessibilityLabel == "Maya Chen, On a hike 🏔️, Address ending in 4 6 7 0")
        let luca = try #require(results.contact(Self.luca))
        #expect(luca.isBlocked && luca.shortAddress == "755fda…63a8")
        #expect(luca.accessibilityLabel == "Luca Rossi, Blocked, Address ending in 6 3 a 8")
        let alex = try #require(results.contact(Self.alex))
        #expect(alex.accessibilityLabel == "Alex Park, Address ending in 9 a 6 c")
        #expect(rows(results).filter { $0.shortAddress != nil }.count == 3)
    }

    @Test("A block hides the status and photo at once, and unblocking keeps the contact")
    func block() async throws {
        let harness = try await boardHarness()
        let book = book(harness)
        await harness.model.block(Self.maya)
        let row = try #require(book.results(now: Self.now).contact(Self.maya))
        #expect(row.isBlocked && row.status == nil && row.name == "Maya Chen")
        #expect(harness.model.profilePhoto(for: Self.maya) == nil)
        book.text = "maya"
        #expect(book.results(now: Self.now).destinations == [Self.maya])
        await harness.model.unblock(Self.maya)
        #expect(book.results(now: Self.now).contact(Self.maya)?.isBlocked == false)
        #expect(book.results(now: Self.now).total == 12)
    }

    @Test("Names that look the same count as namesakes, and a namesake's status gives way")
    func namesakes() {
        let results = results("", over: ["Alex Park", "ALEX  PÁRK", "Alex\u{200B} Park", "Alex Parker"])
        #expect(rows(results).filter { $0.shortAddress == nil }.map(\.title) == ["Alex Parker"])
        let row = SavedContactRow(destination: Self.alex, name: "Alex", section: "A", status: "Busy", isAmbiguous: true)
        #expect(row.status == nil && row.shortAddress != nil)
    }

    // MARK: - Words

    @Test("Counts and empty lists have their words on every device")
    func words() {
        let none = results("Robin", over: ["Ada", "Bea"])
        #expect(none.state == .noMatch && none.showsField)
        #expect(none.countText == "0 of 2 contacts")
        #expect(none.title == "No matching contacts" && none.offerTitle == "Clear search")
        #expect(none.message(on: .phone) == "Try a different name or address.")
        #expect(none.spokenCount(on: .phone) == "No matching contacts.")
        #expect(none.spokenCount(on: .wide) == "0 of 2 contacts")
        #expect(results("ada", over: ["Ada"]).countText == "1 of 1 contact")

        for text in ["", "Robin"] {
            let empty = results(text, over: [])
            #expect(empty.state == .noContacts && !empty.showsField && empty.countText == nil)
            #expect(empty.title == "No contacts yet" && empty.offerTitle == "Add contact")
            #expect(empty.message(on: .phone) == "Save a contact to find them here, even before your first chat.")
            #expect(empty.message(on: .duo) == "Save a contact to find them here.")
            #expect(empty.message(on: .wide) == "Save a name and LXMF address to find them here.")
        }
    }

    @Test("The count is spoken once, 400 ms after the last edit, and never for a live change")
    func spoken() async throws {
        let harness = try await boardHarness()
        let clock = SteppedClock()
        let book = SavedContactsModel(
            contacts: harness.contacts, surface: .wide, locale: Self.english, clock: clock, now: { Self.now }
        )
        harness.contacts.save(Self.address(1), alias: "Alexis")
        harness.contacts.remove(Self.address(1))
        await settle()
        #expect(clock.sleeperCount == 0)
        for text in ["A", "Al", "Alex"] {
            book.text = text
            #expect(await becomes { clock.sleeps(until: .milliseconds(400)) })
            clock.advance(by: .milliseconds(399))
            await settle()
            #expect(book.announcement == nil)
        }
        clock.advance(by: .milliseconds(1))
        #expect(await becomes { book.announcement?.text == "2 of 12 contacts" })
        #expect(book.announcement?.number == 1)
        // Showing a contact just saved is silent, and so is leaving.
        #expect(book.reveal(Self.maya) == .row(Self.maya))
        book.text = "a"
        book.cancelAnnouncement()
        clock.advance(by: .seconds(1))
        await settle()
        #expect(book.announcement?.number == 1)
    }

    /// Leaves the tasks that are ready time to run.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(60))
    }

    /// Waits until `condition` holds; false when it does not within 10 s.
    private func becomes(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    // MARK: - Details and Back

    @Test("Back restores the words, the place and the row; an edit goes to the top")
    func back() async throws {
        let harness = try await boardHarness()
        let book = book(harness)
        book.text = "a"
        book.topRow = Self.luca
        book.open(Self.maya)
        #expect(book.selection == Self.maya && book.text == "a")
        #expect(book.back() == .row(Self.maya))
        #expect(book.selection == nil && book.text == "a" && book.topRow == Self.luca)
        book.text = "al"
        #expect(book.topRow == nil)

        // The row left meanwhile: removed, renamed out of the search, or the last one.
        book.open(Self.alex)
        harness.contacts.setAlias("Bob", for: Self.alex)
        #expect(book.back() == .field)
        book.clear()
        book.open(Self.alex)
        harness.contacts.remove(Self.alex)
        #expect(book.results(now: Self.now).contact(Self.alex) == nil)
        #expect(book.back() == .field)
        book.open(Self.alex)
        #expect(book.selection == nil, "not saved any more")
        for contact in harness.contacts.contacts { harness.contacts.remove(contact.destination) }
        #expect(book.results(now: Self.now).focus(keeping: .row(Self.maya)) == .offer)
        #expect(book.back() == .screen)
    }

    @Test("The open contact is the address chosen, also when names and order change")
    func pinned() async throws {
        let harness = try await boardHarness()
        let book = book(harness)
        book.open(Self.twin)
        harness.contacts.setAlias("Aaron", for: Self.alex)
        harness.contacts.setAlias("Zed", for: Self.twin)
        #expect(book.selection == Self.twin)
        book.text = "Aaron"
        #expect(book.results(now: Self.now).contact(Self.twin)?.title == "Zed", "found though the search hides it")
    }

    @Test("Add contact returns to the whole list at the new row")
    func reveal() async throws {
        let harness = try await boardHarness()
        let book = book(harness)
        book.text = "Alex"
        harness.contacts.save(Self.address(7), alias: "Theo")
        #expect(book.reveal(Self.address(7)) == .row(Self.address(7)))
        #expect(book.text.isEmpty && book.topRow == Self.address(7))
        #expect(book.reveal(Self.address(8)) == .field, "nobody was saved")
    }

    @Test("Browsing sends nothing and changes no chat, draft, unread count or contact")
    func readOnly() async throws {
        let harness = try await boardHarness()
        harness.receive("Hi", from: Self.maya)
        harness.model.setDraft("Half a message", for: Self.maya)
        let calls = harness.engine.calls
        let peers = harness.model.peers
        let messages = harness.model.messages(with: Self.maya).count
        let contacts = harness.contacts.contacts
        #expect(harness.model.knownPeer(Self.maya)?.unreadCount == 1)

        let book = book(harness)
        for text in ["Maya", Self.alex.hex, "nobody", ""] {
            book.text = text
            let results = book.results(now: Self.now)
            for key in [ActivePeerKey.down, .up, .confirm, .find] {
                _ = book.press(key, focus: .field, in: results)
            }
            book.open(Self.maya)
            _ = book.press(.escape, focus: nil, in: results)
            book.back()
        }
        #expect(harness.engine.calls == calls)
        #expect(harness.model.peers == peers)
        #expect(harness.model.messages(with: Self.maya).count == messages)
        #expect(harness.model.draft(for: Self.maya) == "Half a message")
        #expect(harness.contacts.contacts == contacts)
        #expect(harness.contacts.startedConversations.isEmpty)
    }

    // MARK: - Keyboard

    @Test("The arrows cross the sections without wrapping, and Return opens a row")
    func arrows() async throws {
        let book = book(try await boardHarness())
        let results = book.results(now: Self.now)
        let all = results.destinations
        #expect(book.press(.find, focus: nil, in: results) == .focus(.field))
        #expect(book.press(.down, focus: .field, in: results) == .focus(.row(all[0])))
        #expect(book.press(.up, focus: .row(all[0]), in: results) == .focus(.field))
        for index in 0..<all.count - 1 {
            #expect(book.press(.down, focus: .row(all[index]), in: results) == .focus(.row(all[index + 1])))
            #expect(book.press(.up, focus: .row(all[index + 1]), in: results) == .focus(.row(all[index])))
        }
        #expect(book.press(.down, focus: .row(all[11]), in: results) == .handled)
        #expect(book.press(.confirm, focus: .row(all[3]), in: results) == .open(all[3]))
        #expect(book.press(.confirm, focus: .row(Self.address(1)), in: results) == .focus(.field), "gone")
        #expect(book.press(.down, focus: nil, in: results) == .ignored)
    }

    @Test("Return in the field opens the first match on iPad and Mac, and is Done on iPhone")
    func returnInField() async throws {
        let harness = try await boardHarness()
        let wide = book(harness)
        #expect(wide.press(.confirm, focus: .field, in: wide.results(now: Self.now)) == .handled)
        wide.text = "Alex"
        #expect(wide.press(.confirm, focus: .field, in: wide.results(now: Self.now)) == .open(Self.alex))
        for surface in [ActivePeerSurface.phone, .duo] {
            let book = book(harness, surface)
            book.isEditing = true
            book.text = "Alex"
            #expect(book.press(.confirm, focus: .field, in: book.results(now: Self.now)) == .focus(.screen))
            #expect(!book.isEditing && book.text == "Alex")
        }
    }

    @Test("The offers answer the keys: Clear search, and Add contact when nobody is saved")
    func offers() async throws {
        let harness = try await boardHarness()
        let book = book(harness)
        book.text = "Robin"
        let none = book.results(now: Self.now)
        #expect(book.press(.down, focus: .field, in: none) == .focus(.offer))
        #expect(book.press(.up, focus: .offer, in: none) == .focus(.field))
        #expect(book.press(.confirm, focus: .offer, in: none) == .focus(.field))
        #expect(book.text.isEmpty)

        let empty = self.book(try await Harness())
        let nobody = empty.results(now: Self.now)
        #expect(empty.press(.confirm, focus: .offer, in: nobody) == .addContact)
        #expect(empty.press(.up, focus: .offer, in: nobody) == .handled)
        #expect(empty.press(.find, focus: .offer, in: nobody) == .ignored)
        #expect(empty.press(.escape, focus: .offer, in: nobody) == .close)
    }

    @Test("Escape goes out one step at a time")
    func escape() async throws {
        let harness = try await boardHarness()
        let book = book(harness)
        book.text = "Alex"
        book.open(Self.alex)
        let results = book.results(now: Self.now)
        #expect(book.press(.escape, focus: nil, isConfirming: true, in: results) == .cancelConfirmation)
        #expect(book.press(.confirm, focus: .row(Self.alex), isConfirming: true, in: results) == .ignored)
        #expect(book.press(.down, focus: .row(Self.alex), in: results) == .ignored, "the details cover the list")
        #expect(book.press(.escape, focus: nil, in: results) == .back)
        #expect(book.back() == .row(Self.alex))
        #expect(book.press(.escape, focus: .row(Self.alex), in: results) == .focus(.field))
        #expect(book.text.isEmpty)
        #expect(book.press(.escape, focus: .field, in: results) == .close)
    }

    @Test("On iPhone Duo the list stays usable beside the details, and editing closes them")
    func duo() async throws {
        let book = book(try await boardHarness(), .duo)
        book.open(Self.alex)
        let results = book.results(now: Self.now)
        #expect(book.press(.down, focus: .row(Self.alex), in: results) == .focus(.row(Self.twin)))
        #expect(book.press(.escape, focus: .row(Self.alex), in: results) == .back)
        book.isEditing = true
        #expect(book.selection == nil)
        book.text = "Alex"
        #expect(book.press(.escape, focus: .field, in: results) == .focus(.field))
        #expect(book.isEditing && book.text.isEmpty)
        #expect(book.press(.escape, focus: .field, in: results) == .focus(.screen))
        #expect(!book.isEditing)
        #expect(book.press(.escape, focus: .screen, in: results) == .close)
        book.isEditing = true
        book.open(Self.maya)
        #expect(!book.isEditing && book.selection == Self.maya)
    }

    // MARK: - Speed and boards

    @Test("1,000 contacts are listed and searched")
    func manyContacts() async throws {
        let harness = try await Harness()
        let names = ["Léa Tran", "佐藤 結衣", "سارة أحمد", "Zoë Åström 🛰️", String(repeating: "Long name 👩‍🚀 ", count: 12)]
        let file = harness.directory.url.appendingPathComponent("many.json")
        let store = ContactStore(file: file)
        for index in 0..<1_000 {
            store.insert(SavedContact(
                destination: Self.address(index), alias: index % 9 == 0 ? nil : "\(names[index % 5]) \(index)", savedAt: Self.now
            ))
            if index % 18 == 0 { hear(Self.address(index), "Announced \(index)", status: .text("Busy"), in: harness) }
        }
        let contacts = ContactsModel(messenger: harness.model, store: store)

        func best(_ body: () -> Void) -> Double {
            (0..<5).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                body()
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            }.min() ?? .infinity
        }
        func text(_ milliseconds: Double) -> String { String(format: "%.1f ms", milliseconds) }
        let first = best {
            PeerNameKeys.forgetAll()
            _ = SavedContactsModel(contacts: contacts, surface: .phone, locale: Self.english).results(now: Self.now)
        }
        let book = SavedContactsModel(contacts: contacts, surface: .phone, locale: Self.english)
        let all = book.results(now: Self.now)
        #expect(all.destinations.count == 1_000)
        #expect(Set(all.sections.map(\.letter)).count == all.sections.count)
        let everybody = rows(all)
        var figures = ["opening \(text(first))", "redrawing \(text(best { _ = book.results(now: Self.now) }))"]
        for words in ["lea tran 99", "5c5c", "nobody", "a"] {
            book.text = words
            let whole = best { _ = book.results(now: Self.now) }
            let query = PeerSearchQuery(words)
            let filter = best { _ = SavedContactResults(rows: everybody, query: query) }
            figures.append("\(words) \(text(whole)), of which filter \(text(filter))")
        }
        print("saved contacts, 1,000 people: \(figures.joined(separator: "; "))")
        book.text = "5C 5C"
        #expect(book.results(now: Self.now).countText == "1000 of 1000 contacts")
        book.text = "announced 990"
        #expect(book.results(now: Self.now).destinations.count == 1)
    }

    @Test("Each board shows its state")
    func boards() async throws {
        defer { SavedContactBoard.requested = nil }
        for board in SavedContactBoard.allCases {
            #expect(SavedContactBoard(screen: board.rawValue) == board)
            let harness = board == .empty ? try await Harness() : try await boardHarness()
            let book = book(harness)
            SavedContactBoard.requested = board
            let edits = await SavedContactBoard.play(book)
            let results = book.results(now: Self.now)
            #expect(edits == !board.text.isEmpty && book.text == board.text)
            #expect(book.selection == board.selection)
            #expect(SavedContactBoard.requested == nil)
            switch board {
            case .empty: #expect(results.state == .noContacts)
            case .noMatch: #expect(results.state == .noMatch)
            case .search: #expect(results.countText == "2 of 12 contacts")
            case .blocked: #expect(results.contact(Self.luca)?.isBlocked == true && board.selection == Self.luca)
            case .all, .details, .offline: #expect(results.countText == "12 contacts")
            }
        }
        #expect(SavedContactBoard(screen: "contact") == nil)
        #expect(DemoScenario.savedContacts.people.count == DemoNetwork.peers.count + DemoNetwork.savedPeers.count)
    }
}
