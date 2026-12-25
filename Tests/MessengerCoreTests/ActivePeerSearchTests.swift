// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Search of active peers")
struct ActivePeerSearchTests {
    typealias Harness = BlockingModelTests.Harness

    nonisolated static let now = BlockingModelTests.now
    nonisolated static let nina = Data(hex: "f781cb3e604792d88043e5cb3bbaea30")!
    nonisolated static let twin = Data(hex: "6142a34ab5463543a1967b015bf4da1f")!
    nonisolated static let maya = Data(hex: "ee1475a82264881531d6b3ecfe264670")!
    nonisolated static let kai = Data(hex: "78225647b68e2a04bca731ac7f2eb096")!
    nonisolated static let unnamed = Data(hex: "2ea9c0a0112233445566778899004cc3")!
    nonisolated static let unknown = "ab9d3021f810ee5b69a1305a4322bcaf"

    /// Reports a peer heard `minutes` ago on `server`, the first one by default, as connected.
    func hear(_ destination: Data, _ name: String?, minutesAgo minutes: Double, on server: UUID? = nil, in harness: Harness) {
        let server = server ?? harness.model.settings.servers.primary.id
        let at = Self.now.addingTimeInterval(-minutes * 60)
        connect(harness, server: server)
        harness.model.handle(.peer(Fixture.announce(destination, name: name, heardAt: at)))
        harness.model.handle(.heard(destination: destination, server: server, at: at))
    }

    /// Reports `server`, the first one by default, as connected.
    func connect(_ harness: Harness, server: UUID? = nil) {
        harness.model.handle(.serverStatus(id: server ?? harness.model.settings.servers.primary.id, .connected))
        harness.model.handle(.connection(.connected))
    }

    /// Reports the connection to the only server as dropped.
    func drop(_ harness: Harness) {
        let lost = ConnectionStatus.waitingToReconnect(retryAt: Self.now, reason: "No data from the node for 30 s")
        harness.model.handle(.serverStatus(id: harness.model.settings.servers.primary.id, lost))
        harness.model.handle(.connection(lost))
    }

    /// The people of the boards without the crowd: namesakes, an alias, a blocked and an unnamed
    /// person.
    func board() async throws -> Harness {
        let harness = try await Harness()
        harness.contacts.save(Self.maya, alias: "Maya Chen")
        hear(Self.unnamed, nil, minutesAgo: 26, in: harness)
        hear(Self.kai, "Kai Brooks", minutesAgo: 18, in: harness)
        hear(Self.maya, "Juniper", minutesAgo: 11, in: harness)
        hear(Self.twin, "Nina Vale", minutesAgo: 8, in: harness)
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        await harness.model.block(Self.kai)
        return harness
    }

    /// The results of `text` in Connection.
    func search(_ text: String, in harness: Harness, now: Date = ActivePeerSearchTests.now) -> ActivePeerResults {
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.text = text
        return search.results(now: now)
    }

    /// The results of `text` over rows made by hand, with the addresses 0101…, 0202…, and so on.
    func results(_ text: String, over names: [String?]) -> ActivePeerResults {
        let rows = names.enumerated().map { index, name in
            ActivePeerRow(
                destination: Data(repeating: UInt8(index + 1), count: 16), name: name, state: .new, lastHeard: nil,
                showsAddress: false
            )
        }
        return ActivePeerResults(rows: rows, query: PeerSearchQuery(text), connection: .connected)
    }

    // MARK: - Matching

    @Test("An empty or blank search shows everybody in the order of the list", arguments: ["", " ", " \t\n", "\u{200B}"])
    func blank(text: String) async throws {
        let results = search(text, in: try await board())
        #expect(results.destinations == [Self.nina, Self.twin, Self.maya, Self.kai, Self.unnamed])
        #expect(results.matches.allSatisfy { $0.announcedAs == nil })
        #expect(results.heading(on: .phone) == "Active peers · 5")
        #expect(results.state == .people)
    }

    @Test("Names match in part, ignoring case, accents and extra spaces", arguments: [
        ("nina", "Nina Vale"), ("NINA", "Nina Vale"), ("a va", "Nina Vale"), ("  nina    vale ", "Nina Vale"),
        ("nina\u{00A0}vale", "Nina Vale"), ("nina vale", " Nina   Vale"), ("lea", "Léa Tran"), ("LÉA", "Lea Tran"),
        ("andre", "Andre\u{0301} Silva"), ("André", "ANDRE SILVA"), ("müller", "Lara Muller"), ("ｎｉｎａ", "Nina"),
        ("結衣", "佐藤 結衣"), ("이영", "이영희"), ("\u{110B}\u{1175}", "이영희"),
    ])
    func names(text: String, name: String) {
        #expect(results(text, over: [name]).matches.count == 1)
    }

    @Test("Other words match nobody", arguments: ["ninavale", "nina  x", "vale nina", "zz", "nina vale jr"])
    func otherNames(text: String) {
        #expect(results(text, over: ["Nina Vale", nil]).matches.isEmpty)
    }

    @Test("Emoji, right-to-left and mixed names are found", arguments: [
        ("🛰", "Zoë Åström 🛰️"), ("🛰️", "Zoë Åström 🛰"), ("👩‍🚀", "Nina 👩‍🚀"), ("👍", "Sam 👍🏽"),
        ("سارة", "سارة أحمد"), ("احمد", "سارة أحمد"), ("דנה", "דָּנָה לוי"), ("sara", "سارة Sara 🌙"),
        ("がき", "か\u{3099}き"), ("किर", "किरण"),
    ])
    func scripts(text: String, name: String) {
        #expect(results(text, over: [name, "Kai Brooks"]).matches.map(\.row.name) == [name])
    }

    @Test("Parts of the full address match, ignoring case and whitespace", arguments: [
        "f781cb", "F781CB", "ea30", "792d88", "79 2d 88", " f781 cb3e\n6047 92d8 ", "f781cb3e604792d88043e5cb3bbaea30",
        "f781cb3e 604792d8 8043e5cb 3bbaea30",
    ])
    func addresses(text: String) async throws {
        let results = search(text, in: try await board())
        #expect(results.destinations == [Self.nina])
        #expect(results.matches.first?.row.shortAddress == "f781cb…ea30", "the namesake keeps the address")
    }

    @Test("What is not hexadecimal, or longer than an address, matches no address", arguments: [
        "f781cg", "f781…ea30", "0xf781", "ｆ７８１", "f781cb3e604792d88043e5cb3bbaea3000",
    ])
    func noAddress(text: String) async throws {
        #expect(search(text, in: try await board()).matches.isEmpty)
    }

    @Test("Words that are also digits match names and addresses")
    func wordsAndDigits() {
        let names: [String?] = ["Ada", nil, nil, nil, nil, nil, nil, nil, nil, nil]
        #expect(results("ada", over: names).destinations == [Data(repeating: 1, count: 16)])
        #expect(results("a0a", over: names).destinations == [Data(repeating: 10, count: 16)])
    }

    @Test("A contact is found by the announced name too, which is explained only then")
    func announcedName() async throws {
        let harness = try await board()
        let found = try #require(search("juni", in: harness).matches.first)
        #expect(found.id == Self.maya)
        #expect(found.row.title == "Maya Chen")
        #expect(found.announcedAs == "Juniper")
        #expect(found.announcedText == "Announced as \u{2068}Juniper\u{2069}")
        #expect(found.accessibilityLabel(now: Self.now) == "Maya Chen, Announced as \u{2068}Juniper\u{2069}, In contacts, "
            + "Last heard 11 min ago, Address ending in 4 6 7 0")
        #expect(search("maya", in: harness).matches.first?.announcedText == nil)
        #expect(search("ee1475", in: harness).matches.first?.announcedText == nil)
        // Both names contain the letter: the one shown explains the match.
        #expect(search("n", in: harness).matches.first { $0.id == Self.maya }?.announcedText == nil)
        // Somebody not saved under another name has nothing to explain.
        #expect(search("vale", in: harness).matches.allSatisfy { $0.announcedText == nil })
    }

    @Test("An announced name cannot break its line or turn the text around it")
    func hostileAnnouncedName() {
        let row = ActivePeerRow(
            destination: Self.maya, name: "Maya", announcedName: "Juni\nper\u{202E}x", state: .saved, lastHeard: nil,
            showsAddress: false
        )
        let found = ActivePeerResults(rows: [row], query: PeerSearchQuery("juni"), connection: .connected)
        #expect(found.matches.first?.announcedText == "Announced as \u{2068}Juni per_x\u{2069}")
    }

    @Test("Namesakes and unnamed people keep the short address when one is left")
    func duplicates() async throws {
        let harness = try await board()
        #expect(search("Nina", in: harness).matches.map(\.row.shortAddress) == ["f781cb…ea30", "6142a3…da1f"])
        #expect(search("6142", in: harness).matches.map(\.row.shortAddress) == ["6142a3…da1f"])
        #expect(search("4cc3", in: harness).matches.map(\.row.shortAddress) == ["2ea9c0…4cc3"])
        #expect(search("kai", in: harness).matches.map(\.row.shortAddress) == [nil])
        #expect(search("kai", in: harness).matches.map(\.row.state) == [.blocked])
        // The rows are those of the list without a search.
        let all = search("", in: harness).matches.map(\.row)
        #expect(search("n", in: harness).matches.map(\.row).allSatisfy(all.contains))
    }

    @Test("A very long name is found by its end, and a pasted document finds nobody")
    func longText() {
        let long = String(repeating: "Observatory 🛰️ ", count: 200) + "Ridge"
        #expect(results("ridge", over: [long]).matches.count == 1)
        let document = String(repeating: "Nina Vale ", count: 100_000)
        let found = results(document, over: ["Nina Vale", nil])
        #expect(found.state == .noMatch)
        #expect(found.offer?.text == document)
    }

    @Test("Folded names are kept up to a limit, and give the same matches again")
    func keptNames() {
        let first = PeerNameKeys.of("Léa  Tran")
        #expect(first.look == "lea tran")
        #expect(PeerNameKeys.of("Léa  Tran").search == first.search)
        for index in 0...PeerNameKeys.capacity { _ = PeerNameKeys.of("Flood \(index)") }
        #expect(PeerNameKeys.keptCount <= PeerNameKeys.capacity)
        #expect(results("lea", over: ["Léa  Tran"]).matches.count == 1)
    }

    // MARK: - Which people

    @Test("Connection searches every connected server once, a server only its own people")
    func scopes() async throws {
        let harness = try await board()
        let servers = ServersModel(model: harness.model)
        #expect(await servers.add(ServerDraft(name: "Field Hub", host: "hub.example.org")).isSaved)
        let other = servers.servers[1].id
        connect(harness)
        hear(Self.nina, "Nina Vale", minutesAgo: 2, on: other, in: harness)

        let everywhere = search("nina", in: harness)
        #expect(everywhere.destinations == [Self.nina, Self.twin])
        #expect(everywhere.matches.first?.row.lastHeard == Self.now.addingTimeInterval(-120), "the newest time counts")
        #expect(everywhere.total == 5)

        let one = ActivePeerSearchModel(contacts: harness.contacts, server: other)
        one.text = "nina"
        #expect(one.results(now: Self.now).destinations == [Self.nina])
        #expect(one.results(now: Self.now).heading(on: .wide) == "Active peers · 1 of 1")
        #expect(one.results(now: Self.now).isServer)
        one.text = "maya"
        #expect(one.results(now: Self.now).state == .noMatch)

        // The other server drops: its list goes, Connection keeps the people of the first.
        harness.model.handle(.serverStatus(id: other, .waitingToReconnect(retryAt: Self.now, reason: "closed")))
        #expect(one.results(now: Self.now).state == .disconnected)
        #expect(search("nina", in: harness).matches.first?.row.lastHeard == Self.now.addingTimeInterval(-300))
    }

    @Test("People heard exactly 30 minutes ago are searched, those before are not")
    func window() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 30, in: harness)
        #expect(search("nina", in: harness).matches.count == 1)
        #expect(search("nina", in: harness, now: Self.now.addingTimeInterval(1)).state == .noPeers)
    }

    // MARK: - States and words

    @Test("The heading counts everybody, or the matches of everybody")
    func headings() async throws {
        let harness = try await board()
        #expect(search("nina", in: harness).heading(on: .phone) == "Active peers · 2 of 5")
        #expect(search("nina", in: harness).countText == "2 of 5")
        #expect(search("robin", in: harness).heading(on: .wide) == "Active peers · 0 of 5")
        #expect(search("", in: harness).heading(on: .duo) == "Active peers · 5")
    }

    @Test("Nobody matches: Search in New chat carries the exact words")
    func noMatch() async throws {
        let results = search(" Robin  É ", in: try await board())
        #expect(results.state == .noMatch)
        #expect(results.title == "No matching peers")
        for surface in [ActivePeerSurface.phone, .duo, .wide] {
            #expect(results.message(on: surface) == "Try a different name or address.")
        }
        let offer = try #require(results.offer)
        #expect(offer.actionTitle == "Search in New chat")
        #expect(offer.text == " Robin  É ")
        #expect(offer.fieldText == " Robin  É ")
        #expect(offer.address == nil)
        #expect(results.fullAddress == nil)
    }

    @Test("A complete address outside the list is reviewed in New chat", arguments: [
        unknown, unknown.uppercased(), " ab9d3021 f810ee5b\n69a1305a 4322bcaf ",
    ])
    func unlistedAddress(text: String) async throws {
        let results = search(text, in: try await board())
        #expect(results.state == .unlistedAddress(Data(hex: Self.unknown)!))
        #expect(results.title == "No matching peers")
        #expect(results.fullAddress == Self.unknown)
        #expect(results.message(on: .phone) == nil)
        #expect(results.message(on: .duo) == "This address isn’t in the active list.")
        #expect(results.message(on: .wide) == "Check the full address before starting a chat.")
        let offer = try #require(results.offer)
        #expect(offer.actionTitle == "Review in New chat")
        #expect(offer.text == text)
        #expect(offer.fieldText == Self.unknown)
    }

    @Test("31 or 33 digits are words to search, not an address to review", arguments: [
        String(unknown.dropLast()), unknown + "0", "g" + unknown.dropFirst(),
    ])
    func incompleteAddress(text: String) async throws {
        let results = search(text, in: try await board())
        #expect(results.state == .noMatch)
        #expect(results.offer?.actionTitle == "Search in New chat")
    }

    @Test("A connected list without people")
    func noPeers() async throws {
        let harness = try await Harness()
        connect(harness)
        let results = search("", in: harness)
        #expect(results.state == .noPeers)
        #expect(!results.showsField)
        #expect(results.title == "No active peers")
        #expect(results.heading(on: .phone) == "Active peers · 0")
        #expect(results.message(on: .phone) == "Listening for announces. You can still message a known address.")
        #expect(results.message(on: .duo) == "People will appear here as you hear from them.")
        #expect(results.message(on: .wide) == "No one has been heard in the last 30 minutes.")
        #expect(results.offer == nil)
    }

    @Test("A disconnected list, and one that connects for the first time")
    func disconnected() async throws {
        let harness = try await board()
        await harness.model.disconnect()
        let results = search("", in: harness)
        #expect(results.state == .disconnected)
        #expect(!results.showsField)
        #expect(results.title == "Disconnected")
        #expect(results.heading(on: .phone) == "Active peers · 0")
        #expect(results.heading(on: .wide) == "Active peers")
        #expect(results.message(on: .phone) == "Peers appear when you reconnect.")
        #expect(results.message(on: .duo) == "Reconnect to see active peers.")
        #expect(results.message(on: .wide) == "Connect to see active peers.")
        let server = ActivePeerSearchModel(contacts: harness.contacts, server: harness.model.settings.servers.primary.id)
        #expect(server.results(now: Self.now).message(on: .phone) == "Peers appear here when the server is connected.")

        let connecting = ActivePeerResults(rows: [], query: PeerSearchQuery(""), connection: .connecting)
        #expect(connecting.title == "No recent peers")
        #expect(connecting.message(on: .phone) == "Peers appear here after they announce.")
    }

    @Test("Every connection phase leads to a state")
    func phases() {
        let expected: [(ConnectionPhase, ActivePeerConnection)] = [
            (.connected, .connected), (.connecting, .connecting), (.delayed(until: Self.now, reason: ""), .connecting),
            (.off, .disconnected), (.lost(retryAt: nil, reason: ""), .disconnected),
            (.unreachable(retryAt: nil, reason: ""), .disconnected), (.localNetworkDenied, .disconnected),
        ]
        for (phase, connection) in expected {
            #expect(ActivePeerConnection(phase) == connection)
            #expect(ActivePeerConnection(ServerStatus.connection(phase)) == connection)
        }
        #expect(ActivePeerConnection(ServerStatus.disconnected) == .disconnected)
    }

    @Test("The field and the words survive an empty list and a dropped connection")
    func liveChanges() async throws {
        let harness = try await board()
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.isEditing = true
        search.text = "nina"
        #expect(search.results(now: Self.now).countText == "2 of 5")

        // Somebody who matches arrives, somebody else too, and a namesake expires.
        hear(Data(repeating: 9, count: 16), "Nina Frost", minutesAgo: 0, in: harness)
        hear(Data(repeating: 8, count: 16), "Robin Ellis", minutesAgo: 0, in: harness)
        #expect(search.results(now: Self.now).countText == "3 of 7")
        let later = Self.now.addingTimeInterval(23 * 60)
        #expect(search.results(now: later).destinations == [Data(repeating: 9, count: 16), Self.nina])

        let empty = search.results(now: Self.now.addingTimeInterval(40 * 60))
        #expect(empty.state == .noPeers)
        #expect(empty.showsField)
        #expect(empty.countText == "0")
        #expect(empty.offer == nil, "an empty list is no failed search")

        drop(harness)
        let dropped = search.results(now: Self.now)
        #expect(dropped.state == .disconnected)
        #expect(dropped.showsField)
        #expect(search.text == "nina")

        // Editing an empty field keeps it too; after Done only words do.
        search.text = ""
        #expect(search.results(now: Self.now).showsField)
        search.endEditing()
        #expect(!search.results(now: Self.now).showsField)
        search.text = "nina"
        #expect(search.results(now: Self.now).showsField)

        connect(harness)
        #expect(search.results(now: Self.now).countText == "3 of 7", "the words apply again")
    }

    // MARK: - VoiceOver

    @Test("The words of the spoken count")
    func spokenCounts() async throws {
        let harness = try await board()
        #expect(search("nina", in: harness).spokenCount == "2 matches among 5 active peers.")
        #expect(search("kai", in: harness).spokenCount == "1 match among 5 active peers.")
        #expect(search("robin", in: harness).spokenCount == "No matches among 5 active peers.")
        #expect(search("", in: harness).spokenCount == "5 active peers.")
        #expect(results("nina", over: ["Nina"]).spokenCount == "1 match among 1 active peer.")
        #expect(search("nina", in: harness, now: Self.now.addingTimeInterval(3_600)).spokenCount == "No active peers.")
        drop(harness)
        #expect(search("nina", in: harness).spokenCount == "Disconnected.")
    }

    @Test("One count is spoken, 400 ms after the last edit")
    func announcesOnce() async throws {
        let harness = try await board()
        let clock = SteppedClock()
        let search = ActivePeerSearchModel(contacts: harness.contacts, clock: clock, now: { Self.now })
        for text in ["n", "ni", "nin", "nina"] {
            search.text = text
            #expect(await becomes { clock.sleeps(until: .milliseconds(400)) })
            clock.advance(by: .milliseconds(399))
            await settle()
            #expect(search.announcement == nil)
        }
        clock.advance(by: .milliseconds(1))
        #expect(await becomes { search.announcement?.text == "2 matches among 5 active peers." })
        #expect(search.announcement?.number == 1)
        clock.advance(by: .seconds(5))
        await settle()
        #expect(search.announcement?.number == 1)

        // The same count after another edit is spoken again.
        search.text = "nina "
        #expect(await becomes { clock.sleeps(until: .milliseconds(400)) })
        clock.advance(by: .milliseconds(400))
        #expect(await becomes { search.announcement?.number == 2 })
        #expect(search.announcement?.text == "2 matches among 5 active peers.")
    }

    @Test("Arrivals, expiry, a disconnect and an unchanged text are silent; the count is the latest")
    func silentChanges() async throws {
        let harness = try await board()
        let clock = SteppedClock()
        let search = ActivePeerSearchModel(contacts: harness.contacts, clock: clock, now: { Self.now })
        search.text = ""
        hear(Data(repeating: 9, count: 16), "Nina Frost", minutesAgo: 0, in: harness)
        _ = search.results(now: Self.now.addingTimeInterval(3_600))
        drop(harness)
        connect(harness)
        search.isEditing = true
        search.endEditing()
        await settle()
        #expect(clock.sleeperCount == 0)
        #expect(search.announcement == nil)

        // Who arrives between the edit and the announcement is counted, once.
        search.text = "nina"
        #expect(await becomes { clock.sleeps(until: .milliseconds(400)) })
        hear(Data(repeating: 8, count: 16), "Nina Reed", minutesAgo: 0, in: harness)
        clock.advance(by: .milliseconds(400))
        #expect(await becomes { search.announcement?.text == "4 matches among 7 active peers." })

        // Leaving the screen drops what was not spoken yet.
        search.text = "n"
        #expect(await becomes { clock.sleeps(until: .milliseconds(400)) })
        search.cancelAnnouncement()
        clock.advance(by: .seconds(1))
        await settle()
        #expect(search.announcement?.number == 1)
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

    // MARK: - Keyboard

    @Test("The arrows go from the field through the rows and back without wrapping")
    func arrows() async throws {
        let harness = try await board()
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.text = "nina"
        let results = search.results(now: Self.now)
        #expect(search.press(.find, focus: nil, in: results) == .focus(.field))
        #expect(search.press(.down, focus: .field, in: results) == .focus(.row(Self.nina)))
        #expect(search.press(.down, focus: .row(Self.nina), in: results) == .focus(.row(Self.twin)))
        #expect(search.press(.down, focus: .row(Self.twin), in: results) == .handled)
        #expect(search.press(.up, focus: .row(Self.twin), in: results) == .focus(.row(Self.nina)))
        #expect(search.press(.up, focus: .row(Self.nina), in: results) == .focus(.field))
        #expect(search.press(.up, focus: .field, in: results) == .ignored)
        #expect(search.press(.down, focus: nil, in: results) == .ignored)
        #expect(search.press(.confirm, focus: .row(Self.twin), in: results) == .open(results.matches[1].row))
        #expect(search.press(.confirm, focus: .field, in: results) == .open(results.matches[0].row))
        search.clear()
        #expect(search.press(.confirm, focus: .field, in: search.results(now: Self.now)) == .handled)
    }

    @Test("Without a match the arrows reach the offer, and Return opens New chat")
    func offerKeys() async throws {
        let harness = try await board()
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.text = "Robin"
        let results = search.results(now: Self.now)
        #expect(search.press(.down, focus: .field, in: results) == .focus(.offer))
        #expect(search.press(.down, focus: .offer, in: results) == .handled)
        #expect(search.press(.up, focus: .offer, in: results) == .focus(.field))
        #expect(search.press(.confirm, focus: .field, in: results) == .handled)
        #expect(search.press(.confirm, focus: .offer, in: results) == .newChat(NewChatSearch("Robin")))

        drop(harness)
        let dropped = search.results(now: Self.now)
        #expect(dropped.focus(keeping: .offer) == .field)
        #expect(search.press(.down, focus: .field, in: dropped) == .handled)
        #expect(search.press(.confirm, focus: .offer, in: dropped) == .focus(.field))
    }

    @Test("Escape closes the choice, clears the words, leaves the field, and is then free")
    func escape() async throws {
        let harness = try await board()
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.isEditing = true
        search.text = "nina"
        let results = search.results(now: Self.now)
        #expect(search.press(.escape, focus: .row(Self.nina), isChoiceOpen: true, in: results) == .stepBack)
        #expect(search.press(.down, focus: .row(Self.nina), isChoiceOpen: true, in: results) == .ignored)
        #expect(search.text == "nina")
        #expect(search.press(.escape, focus: .row(Self.nina), in: results) == .focus(.field))
        #expect(search.text.isEmpty)
        #expect(search.isEditing)
        let all = search.results(now: Self.now)
        #expect(all.countText == "5")
        #expect(search.press(.escape, focus: .field, in: all) == .focus(.screen))
        #expect(!search.isEditing)
        #expect(search.press(.escape, focus: .screen, in: all) == .ignored)
        #expect(search.press(.escape, focus: nil, in: all) == .ignored)
    }

    @Test("Command-F does nothing without a field")
    func findWithoutField() async throws {
        let harness = try await Harness()
        connect(harness)
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        #expect(search.press(.find, focus: nil, in: search.results(now: Self.now)) == .ignored)
    }

    @Test("The focus follows its person, and goes to the field when they leave")
    func keptFocus() async throws {
        let harness = try await board()
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.text = "nina"
        // The twin is heard again and moves to the first place.
        hear(Self.twin, "Nina Vale", minutesAgo: 0, in: harness)
        let moved = search.results(now: Self.now)
        #expect(moved.destinations == [Self.twin, Self.nina])
        #expect(moved.focus(keeping: .row(Self.nina)) == .row(Self.nina))

        let later = search.results(now: Self.now.addingTimeInterval(26 * 60))
        #expect(later.destinations == [Self.twin])
        #expect(later.focus(keeping: .row(Self.nina)) == .field)
        #expect(search.press(.down, focus: .row(Self.nina), in: later) == .focus(.field))
        #expect(search.press(.confirm, focus: .row(Self.nina), in: later) == .focus(.field), "opens nobody else")
        #expect(later.focus(afterChoiceOf: Self.nina) == .field)
        #expect(later.focus(afterChoiceOf: Self.twin) == .row(Self.twin))
        #expect(later.focus(afterChoiceOf: Self.nina, isSectionShown: false) == .screen)
        #expect(later.focus(keeping: nil) == nil)
        #expect(later.focus(keeping: .screen) == .screen)

        // Without words the field leaves with the last person.
        search.clear()
        let empty = search.results(now: Self.now.addingTimeInterval(3_600))
        #expect(empty.focus(keeping: .row(Self.twin)) == .section)
    }

    // MARK: - The choice and New chat

    @Test("The choice stays on its person when the row leaves the search, and checks the block again")
    func choice() async throws {
        let harness = try await board()
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        search.text = "6142"
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        guard case .open(let row) = search.press(.confirm, focus: .row(Self.twin), in: search.results(now: Self.now)) else {
            Issue.record("Return on a row opens it")
            return
        }
        peers.open(row)
        search.text = "maya"
        #expect(peers.selection?.destination == Self.twin)
        #expect(search.results(now: Self.now.addingTimeInterval(3_600)).state == .noPeers)
        drop(harness)
        #expect(peers.selection?.destination == Self.twin)

        await harness.model.block(Self.twin)
        #expect(peers.perform(.message) == nil, "blocked since the choice opened")
        #expect(peers.state == .blocked)
        #expect(harness.model.isBlocked(Self.twin))
    }

    @Test("New chat finds with the same words who was heard earlier, spaces in the address included", arguments: [
        "Robin", "  robin   ellis ", "b7cfd021 af663f64", "RÓBIN",
    ])
    func widerSearch(text: String) async throws {
        let harness = try await board()
        let robin = Data(hex: "b7cfd021af663f6472b2036174b87b2a")!
        hear(robin, "Robin Ellis", minutesAgo: 65, in: harness)
        let offer = try #require(search(text, in: harness).offer)
        let sections = harness.contacts.newChatSections(matching: offer.fieldText, now: Self.now)
        #expect(sections.earlier.map(\.destination) == [robin])
        #expect(sections.saved.isEmpty && sections.active.isEmpty)
        #expect(harness.contacts.newChatAddressReview(for: offer.fieldText, in: sections) == nil)
    }

    @Test("Reviewing an address checks contacts, blocks and the own address, and changes nothing")
    func addressReview() async throws {
        let harness = try await board()
        let contacts = harness.contacts
        func review(_ text: String) -> NewChatAddressReview? {
            contacts.newChatAddressReview(for: text, in: contacts.newChatSections(matching: text, now: Self.now))
        }
        let destination = Data(hex: Self.unknown)!
        let new = try #require(review(Self.unknown))
        #expect(new.fullAddress == Self.unknown)
        #expect(new.state == .new && !new.isOwn && new.canMessage)
        #expect(new.note == "Check this address with your contact before messaging.")
        #expect(review("ab9d3021 f810ee5b 69a1305a 4322bcaf") == new)
        #expect(review("<\(Self.unknown)>") == new)
        #expect(review("Robin") == nil)
        #expect(review(Self.nina.hex) == nil, "New chat already lists her")

        // Blocked while the review is open: Message opens nothing.
        await harness.model.block(destination)
        #expect(contacts.openReviewedAddress(new) == nil)
        let blocked = try #require(review(Self.unknown))
        #expect(!blocked.canMessage)
        #expect(blocked.note == "You blocked this address. Unblock it to send messages.")
        #expect(harness.model.isBlocked(destination))
        await harness.model.unblock(destination)
        #expect(contacts.startedConversations.isEmpty)
        #expect(contacts.openReviewedAddress(new) == destination)

        let own = try #require(review(harness.model.ownDestination.hex))
        #expect(own.isOwn && !own.canMessage)
        #expect(own.note == "This is your own address. Enter another destination.")
        #expect(contacts.openReviewedAddress(own) == nil)
        #expect(!contacts.isSaved(destination))
    }

    @Test("Searching asks nothing of the engine, saves nobody and unblocks nobody")
    func staysLocal() async throws {
        let harness = try await board()
        let saved = harness.contacts.contacts
        let calls = harness.engine.calls.count
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        for text in ["nina", "juniper", "robin", Self.unknown, Self.kai.hex, ""] {
            search.text = text
            let results = search.results(now: Self.now)
            _ = results.offer.map { harness.contacts.newChatSections(matching: $0.fieldText, now: Self.now) }
        }
        #expect(harness.engine.calls.count == calls)
        #expect(harness.contacts.contacts == saved)
        #expect(harness.model.isBlocked(Self.kai))
        #expect(harness.contacts.startedConversations.isEmpty)
    }

    // MARK: - Size and boards

    @Test("1,000 people are filtered on each edit, with the time it takes")
    func manyPeople() async throws {
        let harness = try await Harness()
        let names = ["Léa Tran", "佐藤 結衣", "سارة أحمد", "Zoë Åström 🛰️", String(repeating: "Long name 👩‍🚀 ", count: 12)]
        for index in 0..<1_000 {
            let destination = Data([UInt8(index >> 8), UInt8(index & 0xFF)] + [UInt8](repeating: 0x5C, count: 14))
            hear(destination, index % 9 == 0 ? nil : "\(names[index % 5]) \(index)", minutesAgo: Double(index) / 50, in: harness)
            if index % 10 == 0 { harness.contacts.save(destination, alias: "Contact \(index)") }
        }
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        let all = search.results(now: Self.now)
        try #require(all.total == 1_000)
        let rows = all.matches.map(\.row)

        func best(_ body: () -> Void) -> Double {
            (0..<5).map { _ in
                let start = DispatchTime.now().uptimeNanoseconds
                body()
                return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            }.min() ?? .infinity
        }
        let list = best { _ = search.results(now: Self.now) }
        var figures = ["everybody \(String(format: "%.1f", list)) ms"]
        for text in ["lea tran 99", "5c5c", "nobody", "a"] {
            search.text = text
            let whole = best { _ = search.results(now: Self.now) }
            let query = PeerSearchQuery(text)
            let filter = best { _ = ActivePeerResults(rows: rows, query: query, connection: .connected) }
            figures.append("\(text) \(String(format: "%.1f", whole)) ms, of which filter \(String(format: "%.1f", filter)) ms")
        }
        print("active peer search over 1,000 people: \(figures.joined(separator: "; "))")
        search.text = "5C 5C"
        #expect(search.results(now: Self.now).matches.count == 1_000)
        search.text = "contact 990"
        #expect(search.results(now: Self.now).matches.count == 1)
    }

    @Test("The search boards have their 34 people, and each board its state")
    func boards() async throws {
        let harness = try await Harness()
        for peer in DemoNetwork.searchPeers.reversed() {
            hear(peer.destination, peer.name, minutesAgo: peer.heardSecondsAgo / 60, in: harness)
        }
        await PeerSearchBoard.prepare(harness.model)
        #expect(Set(DemoNetwork.searchPeers.map(\.destination)).count == 35)

        let all = search("", in: harness)
        #expect(all.heading(on: .phone) == "Active peers · 34")
        #expect(all.matches.filter { $0.row.state == .saved }.count == 6)
        #expect(all.matches.filter { $0.row.state == .blocked }.map(\.row.name) == ["Kai Brooks"])
        #expect(all.matches.filter { $0.row.name == nil }.count == 1)
        #expect(all.matches.filter { $0.row.showsAddress }.count == 3)

        let matches = search(PeerSearchBoard.matches.text, in: harness)
        #expect(matches.countText == "2 of 34")
        #expect(matches.destinations == [Self.nina, Self.twin])
        let one = search(PeerSearchBoard.one.text, in: harness)
        #expect(one.matches.map(\.row.name) == ["Maya Chen"])
        #expect(one.matches.first?.announcedAs == "Juniper")
        #expect(search(PeerSearchBoard.noMatch.text, in: harness).state == .noMatch)
        #expect(!harness.contacts.newChatSections(matching: "Robin", now: Self.now).earlier.isEmpty)
        #expect(search(PeerSearchBoard.address.text, in: harness).fullAddress == Self.unknown)
        for board in PeerSearchBoard.allCases {
            #expect(PeerSearchBoard(screen: board.rawValue) == board)
            #expect(board.scenario == (board == .zero ? .peerSearchQuiet : .peerSearch))
        }
        #expect(PeerSearchBoard(screen: "peers-new") == nil)
    }
}

/// A clock that moves only when a test moves it.
private final class SteppedClock: Clock, @unchecked Sendable {
    /// A time since the clock was made.
    struct Instant: InstantProtocol {
        var offset: Duration = .zero

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private let lock = NSLock()
    private var time = Instant()
    private var sleepers: [UUID: (deadline: Instant, continuation: CheckedContinuation<Void, any Error>)] = [:]
    private var cancelled: Set<UUID> = []

    var now: Instant { lock.withLock { time } }
    let minimumResolution = Duration.zero

    /// How many tasks sleep now.
    var sleeperCount: Int { lock.withLock { sleepers.count } }

    /// Whether one task sleeps, and wakes `duration` from now.
    func sleeps(until duration: Duration) -> Bool {
        lock.withLock { sleepers.count == 1 && sleepers.values.first?.deadline == time.advanced(by: duration) }
    }

    /// Sleeps until the clock is moved to `deadline`, or the task is cancelled.
    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let outcome: Result<Void, any Error>? = lock.withLock {
                    if cancelled.remove(id) != nil { return .failure(CancellationError()) }
                    if deadline <= time { return .success(()) }
                    sleepers[id] = (deadline, continuation)
                    return nil
                }
                if let outcome { continuation.resume(with: outcome) }
            }
        } onCancel: {
            let sleeper = lock.withLock {
                let sleeper = sleepers.removeValue(forKey: id)
                if sleeper == nil { cancelled.insert(id) }
                return sleeper
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the clock and wakes who slept long enough.
    func advance(by duration: Duration) {
        let due = lock.withLock {
            time = time.advanced(by: duration)
            let due = sleepers.filter { $0.value.deadline <= time }
            for id in due.keys { sleepers[id] = nil }
            return due.values.map(\.continuation)
        }
        due.forEach { $0.resume() }
    }
}
