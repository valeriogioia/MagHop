// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Active peer actions")
struct ActivePeersTests {
    typealias Harness = BlockingModelTests.Harness

    nonisolated static let now = BlockingModelTests.now
    nonisolated static let nina = Data(hex: "f781cb3e604792d88043e5cb3bbaea30")!
    nonisolated static let maya = Data(hex: "ee1475a82264881531d6b3ecfe264670")!
    nonisolated static let unnamed = Data(hex: "2ea9c0a0112233445566778899004cc3")!

    /// Reports a peer heard `minutes` ago on the first server, and that server as connected.
    func hear(_ destination: Data, _ name: String?, minutesAgo minutes: Double, in harness: Harness) {
        let server = harness.model.settings.servers.primary.id
        let at = Self.now.addingTimeInterval(-minutes * 60)
        harness.model.handle(.serverStatus(id: server, .connected))
        harness.model.handle(.connection(.connected))
        harness.model.handle(.peer(Fixture.announce(destination, name: name, heardAt: at)))
        harness.model.handle(.heard(destination: destination, server: server, at: at))
    }

    /// The rows of the Connection screen.
    func rows(_ harness: Harness, now: Date = ActivePeersTests.now) -> [ActivePeerRow] {
        let servers = ServersModel(model: harness.model)
        return harness.contacts.activePeerRows(servers.activePeers(now: now)) { servers.lastHeard($0) }
    }

    /// Whether anything was handed to the engine for sending.
    func sentAnything(_ harness: Harness) -> Bool {
        harness.engine.calls.contains {
            switch $0 {
            case .send, .sendAttachments, .sendReply, .sendContact, .sendProfile, .sendStatus, .sendReaction, .announce, .lookUpPath: true
            default: false
            }
        }
    }

    @Test("Each state offers its own actions, and a block wins over a saved contact")
    func states() async throws {
        let harness = try await Harness(saved: [Self.maya])
        #expect(harness.contacts.activePeerState(Self.nina) == .new)
        #expect(harness.contacts.activePeerState(Self.maya) == .saved)
        #expect(await harness.model.block(Self.maya) == .changed)
        #expect(harness.contacts.activePeerState(Self.maya) == .blocked)
        #expect(ActivePeerState.new.actions == [.message, .addContact])
        #expect(ActivePeerState.saved.actions == [.message, .contactDetails])
        #expect(ActivePeerState.blocked.actions == [.unblock])
    }

    @Test("Rows keep the order, prefer the local name, and show an address only where it is needed")
    func rowNames() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.maya, alias: "Maya Chen")
        hear(Self.unnamed, nil, minutesAgo: 26, in: harness)
        hear(Self.maya, "mc", minutesAgo: 11, in: harness)
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let list = rows(harness)
        #expect(list.map(\.destination) == [Self.nina, Self.maya, Self.unnamed])
        #expect(list.map(\.title) == ["Nina Vale", "Maya Chen", "Unnamed"])
        #expect(list.map(\.state) == [.new, .saved, .new])
        #expect(list.map(\.shortAddress) == [nil, nil, "2ea9c0…4cc3"])
        #expect(list[1].accessibilityLabel(now: Self.now)
            == "Maya Chen, In contacts, Last heard 11 min ago, Address ending in 4 6 7 0")
    }

    /// Reports a personal status of a peer: private, or public in an announce heard `minutes` ago.
    func note(_ text: String, of destination: Data, revision: UInt64 = 1, publicMinutesAgo minutes: Double? = nil, in harness: Harness) {
        guard let minutes else {
            harness.model.handle(.statusMessage(IncomingStatusMessage(
                source: destination, payload: .status(revision: revision, text: text), receivedAt: Self.now, route: .direct
            )))
            return
        }
        let at = Self.now.addingTimeInterval(-minutes * 60)
        harness.model.handle(.peer(PeerAnnouncement(
            destination: destination, displayName: "Nina Vale", identityHash: Data(repeating: 0xEE, count: 16), heardAt: at, hops: 1,
            rawPacket: Data("announce".utf8) + destination, publicStatus: .text(text)
        )))
    }

    @Test("VoiceOver reads the whole status after the name, and never where it comes from")
    func spokenStatus() async throws {
        let harness = try await Harness(saved: [Self.maya])
        hear(Self.maya, "Maya Chen", minutesAgo: 11, in: harness)
        let long = "On the trail until sunset. Back this evening."
        let row = try #require(rows(harness).first)
        let match = try #require(ActivePeerResults(rows: [row], query: PeerSearchQuery("maya"), connection: .connected).matches.first)
        #expect(match.accessibilityLabel(now: Self.now) == "Maya Chen, In contacts, Last heard 11 min ago, Address ending in 4 6 7 0")
        for provenance in [StatusProvenance.privateContact, .publicAnnounce] {
            let status = PeerPersonalStatus(text: long, provenance: provenance, updatedAt: Self.now)
            #expect(match.accessibilityLabel(now: Self.now, status: status)
                == "Maya Chen, Status, \u{2068}\(long)\u{2069}, In contacts, Last heard 11 min ago, Address ending in 4 6 7 0")
        }
    }

    @Test("A status changes neither the order, the count and the times of the list, nor what a search finds")
    func statusLeavesTheListAlone() async throws {
        let harness = try await Harness()
        hear(Self.maya, "Maya Chen", minutesAgo: 11, in: harness)
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let search = ActivePeerSearchModel(contacts: harness.contacts)
        let before = search.results(now: Self.now)
        try #require(before.destinations == [Self.nina, Self.maya])
        note("On a hike", of: Self.maya, in: harness)
        try #require(harness.model.personalStatus(for: Self.maya, at: Self.now)?.text == "On a hike")
        #expect(search.results(now: Self.now) == before)
        search.text = "hike"
        #expect(search.results(now: Self.now).state == .noMatch)
        search.text = ""
        harness.model.handle(.statusMessage(IncomingStatusMessage(
            source: Self.maya, payload: .removal(revision: 2), receivedAt: Self.now, route: .direct
        )))
        #expect(harness.model.personalStatus(for: Self.maya, at: Self.now) == nil)
        #expect(search.results(now: Self.now) == before)
    }

    @Test("An open choice shows the status until it is withdrawn, expires, or the person is blocked, and asks for none")
    func statusOfTheChoice() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        #expect(peers.personalStatus(at: Self.now) == nil)
        peers.open(try #require(rows(harness).first))
        let calls = harness.engine.calls.count
        #expect(peers.personalStatus(at: Self.now) == nil)
        // A public one goes 24 hours after the announce, whenever the person was heard since.
        note("Back Monday", of: Self.nina, publicMinutesAgo: 4, in: harness)
        let status = try #require(peers.personalStatus(at: Self.now))
        #expect(status.secondaryLine(activity: "Last heard 5 min ago") == "Public · Last heard 5 min ago")
        #expect(peers.personalStatus(at: Self.now.addingTimeInterval(24 * 3_600)) == nil)
        note("At the lake", of: Self.nina, in: harness)
        #expect(peers.personalStatus(at: Self.now)?.sourceLabel == "Shared privately")
        #expect(harness.engine.calls.count == calls, "no status is asked for")
        // Another identity in use: the choice shows nothing of it.
        let identity = harness.model.ownDestination
        peers.currentIdentity = { Data(repeating: 0x44, count: 16) }
        #expect(peers.personalStatus(at: Self.now) == nil)
        peers.currentIdentity = { identity }
        #expect(peers.personalStatus(at: Self.now)?.text == "At the lake")
        #expect(await harness.model.block(Self.nina) == .changed)
        #expect(peers.personalStatus(at: Self.now) == nil)
        #expect(peers.selection?.destination == Self.nina, "the choice stays open")
    }

    @Test("Names that look alike show the address, also when the contact of that name is not active")
    func duplicateNames() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Zoë", minutesAgo: 5, in: harness)
        hear(Self.unnamed, "ZOE", minutesAgo: 6, in: harness)
        #expect(rows(harness).map(\.showsAddress) == [true, true])

        let other = try await Harness()
        other.contacts.save(Self.maya, alias: "Maya Chen")
        hear(Self.nina, "maya chen", minutesAgo: 5, in: other)
        #expect(rows(other).map(\.showsAddress) == [true])
    }

    @Test("A contact's name with invisible or other blank characters shows the address", arguments: [
        "Maya Chen\u{200B}", "Ma\u{200B}ya Chen", "Maya Chen\u{2800}", "Maya\u{3164}Chen", "Maya\u{00A0}Chen",
        "Maya  Chen", "Maya\u{200D} Chen", "Maya Chen\u{FE0F}", "Maya\u{034F} Chen",
    ])
    func hiddenDifferences(name: String) async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.maya, alias: "Maya Chen")
        hear(Self.nina, name, minutesAgo: 5, in: harness)
        #expect(rows(harness).map(\.showsAddress) == [true])
    }

    @Test("A name nobody can see counts as none", arguments: ["\u{3164}", "\u{2800}", "\u{200B}", " \u{3164}\u{200D} "])
    func invisibleName(name: String) async throws {
        let harness = try await Harness()
        hear(Self.nina, name, minutesAgo: 5, in: harness)
        let row = try #require(rows(harness).first)
        #expect(row.title == "Unnamed")
        #expect(row.shortAddress == "f781cb…ea30")
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(row)
        #expect(peers.title == "Unnamed")
        peers.perform(.addContact)
        #expect(peers.draftName.isEmpty)
        peers.draftName = name
        #expect(!peers.canSave)
    }

    @Test("Emoji joined into one and different names keep their row without an address")
    func visibleNames() async throws {
        let harness = try await Harness()
        harness.contacts.save(Self.maya, alias: "Maya Chen")
        hear(Self.nina, "Nina 👩‍🚀", minutesAgo: 5, in: harness)
        let row = try #require(rows(harness).first)
        #expect(row.title == "Nina 👩‍🚀")
        #expect(!row.showsAddress)
    }

    @Test("The choice stays on its person while rows move, expire and disconnect")
    func staysBound() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(try #require(rows(harness).first))
        peers.perform(.addContact)
        peers.draftName = "Nina from the lake"

        hear(Self.maya, "Nina Vale", minutesAgo: 1, in: harness)
        #expect(rows(harness).first?.destination == Self.maya)
        #expect(peers.selection?.destination == Self.nina)

        #expect(rows(harness, now: Self.now.addingTimeInterval(40 * 60)).isEmpty)
        await harness.model.disconnect()
        #expect(rows(harness).isEmpty)
        #expect(peers.waitsForConnection)
        #expect(peers.lastHeard == Self.now.addingTimeInterval(-300))
        #expect(peers.step == .review)
        #expect(peers.draftName == "Nina from the lake")
        #expect(peers.saveContact())
        #expect(harness.contacts.contact(Self.nina)?.alias == "Nina from the lake")
        #expect(!harness.contacts.isSaved(Self.maya))
        #expect(!sentAnything(harness))
    }

    @Test("Review contact starts from the announced name, or empty, and needs a name")
    func review() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        hear(Self.unnamed, nil, minutesAgo: 26, in: harness)
        let list = rows(harness)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(list[0])
        #expect(!harness.contacts.isSaved(Self.nina))
        #expect(peers.perform(.addContact) == nil)
        #expect(peers.draftName == "Nina Vale")
        #expect(!harness.contacts.isSaved(Self.nina), "opening the review writes nothing")
        peers.stepBack()
        #expect(peers.step == .choice)

        peers.open(list[1])
        peers.perform(.addContact)
        #expect(peers.draftName.isEmpty)
        peers.draftName = "  \n "
        #expect(!peers.canSave)
        #expect(!peers.saveContact())
        peers.draftName = " Sam "
        #expect(peers.saveContact())
        #expect(harness.contacts.contact(Self.unnamed)?.alias == "Sam")
        #expect(peers.selection == nil)
        #expect(peers.savedContact == Self.unnamed)
        #expect(peers.messageSavedContact() == Self.unnamed)
        #expect(peers.savedContact == nil)
        #expect(!sentAnything(harness))
    }

    @Test("A block made meanwhile stops every action")
    func blockedMeanwhile() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let row = try #require(rows(harness).first)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(row)
        await harness.model.block(Self.nina)
        #expect(peers.perform(.message) == nil)
        #expect(peers.selection != nil, "the choice stays and offers Unblock")
        #expect(peers.state.actions == [.unblock])

        await harness.model.unblock(Self.nina)
        peers.perform(.addContact)
        await harness.model.block(Self.nina)
        #expect(!peers.saveContact())
        #expect(peers.step == .choice)
        #expect(!harness.contacts.isSaved(Self.nina))
    }

    @Test("Unblock asks first, then goes back to the choice and sends nothing")
    func unblock() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        await harness.model.block(Self.nina)
        let row = try #require(rows(harness).first)
        #expect(row.state == .blocked)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(row)
        #expect(await !peers.confirmUnblock(), "not without the confirmation")
        peers.perform(.unblock)
        #expect(peers.step == .confirmUnblock)
        #expect(harness.model.isBlocked(Self.nina))
        peers.stepBack()
        #expect(harness.model.isBlocked(Self.nina))
        peers.perform(.unblock)
        #expect(await peers.confirmUnblock())
        #expect(peers.step == .choice)
        #expect(peers.state.actions == [.message, .addContact])
        #expect(!sentAnything(harness))
    }

    @Test("Unblock works for a second person while the first one still runs")
    func unblockTwo() async throws {
        let harness = try await Harness(saved: [Self.maya])
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        hear(Self.maya, "Maya Chen", minutesAgo: 1, in: harness)
        await harness.model.block(Self.nina)
        await harness.model.block(Self.maya)
        let list = rows(harness)
        let nina = try #require(list.first { $0.destination == Self.nina })
        let maya = try #require(list.first { $0.destination == Self.maya })
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        peers.unblock = { destination in
            if destination == Self.nina { for await _ in gate { break } }
            return await harness.model.unblock(destination)
        }

        peers.open(nina)
        peers.perform(.unblock)
        let first = Task { await peers.confirmUnblock() }
        await expectEventually { peers.isWorking }
        #expect(await !peers.confirmUnblock(), "once per person")
        peers.close()

        peers.open(maya)
        #expect(!peers.isWorking)
        peers.perform(.unblock)
        #expect(await peers.confirmUnblock())
        #expect(peers.step == .choice)
        #expect(!harness.model.isBlocked(Self.maya))
        #expect(harness.model.isBlocked(Self.nina))

        // The first one ends while the choice still shows the second.
        open.yield()
        #expect(await first.value)
        #expect(!harness.model.isBlocked(Self.nina))
        #expect(peers.selection?.destination == Self.maya)
        #expect(harness.engine.calls.last == .setBlockedDestinations([]))
    }

    @Test("An unblock that ends late leaves Review contact as it is")
    func unblockEndsLate() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        await harness.model.block(Self.nina)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        peers.unblock = { destination in
            // Applied on this device, while the engine still takes it up.
            let result = await harness.model.unblock(destination)
            for await _ in gate { break }
            return result
        }
        peers.open(try #require(rows(harness).first))
        peers.perform(.unblock)
        let unblock = Task { await peers.confirmUnblock() }
        await expectEventually { peers.state == .new }
        peers.perform(.addContact)
        peers.draftName = "Nina"
        open.yield()
        #expect(await unblock.value)
        #expect(peers.step == .review)
        #expect(peers.draftName == "Nina")
    }

    @Test("A closed choice keeps showing its person and does nothing more")
    func closing() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(try #require(rows(harness).first))
        peers.perform(.addContact)
        peers.close()
        #expect(peers.selection == nil)
        #expect(peers.shown?.destination == Self.nina)
        #expect(peers.title == "Nina Vale")
        #expect(peers.lastHeard == Self.now.addingTimeInterval(-300))
        #expect(peers.step == .review)
        #expect(!peers.saveContact())
        #expect(peers.perform(.message) == nil)
        #expect(!harness.contacts.isSaved(Self.nina))
        peers.open(try #require(rows(harness).first))
        #expect(peers.step == .choice)
        #expect(peers.draftName.isEmpty)
    }

    @Test("A choice of another identity closes instead of acting")
    func otherIdentity() async throws {
        let harness = try await Harness()
        hear(Self.nina, "Nina Vale", minutesAgo: 5, in: harness)
        let peers = ActivePeerActionsModel(contacts: harness.contacts)
        peers.open(try #require(rows(harness).first))
        peers.currentIdentity = { Self.maya }
        #expect(peers.perform(.message) == nil)
        #expect(peers.selection == nil)
    }

    @Test("Focus goes back to the address, its section, or the screen")
    func focus() {
        #expect(ActivePeerFocus.restored(for: Self.nina, rows: [Self.maya, Self.nina]) == .row(Self.nina))
        #expect(ActivePeerFocus.restored(for: Self.nina, rows: [Self.maya]) == .section)
        #expect(ActivePeerFocus.restored(for: Self.nina, rows: nil) == .screen)
        let list = [Self.nina, Self.maya]
        #expect(ActivePeerFocus.neighbor(of: Self.nina, offset: 1, in: list) == Self.maya)
        #expect(ActivePeerFocus.neighbor(of: Self.nina, offset: -1, in: list) == nil)
    }

    @Test("Times and addresses read as on the boards")
    func texts() {
        #expect(ActivePeerText.lastHeard(Self.now.addingTimeInterval(-300), now: Self.now) == "Last heard 5 min ago")
        #expect(ActivePeerText.lastHeard(Self.now, now: Self.now) == "Last heard just now")
        #expect(ActivePeerText.lastHeard(nil, now: Self.now) == "Not heard yet")
        #expect(ActivePeerText.spokenAddress(Self.nina)
            == "f 7 8 1, c b 3 e, 6 0 4 7, 9 2 d 8, 8 0 4 3, e 5 c b, 3 b b a, e a 3 0")
    }
}
