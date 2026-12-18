// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Strangers are forgotten after one day and the peer list holds up to 5000 peers, evicting
/// down to 4000; contacts and conversations are never dropped.
@MainActor
@Suite("Stranger retention and peer capacity")
struct StrangerRetentionTests {
    static let base = Date(timeIntervalSince1970: 1_800_000_000)
    static let day: TimeInterval = 86_400

    /// A 16-byte destination made from `index`, distinct for every index below 65536.
    static func destination(_ index: Int) -> Data {
        var bytes = [UInt8](repeating: 0x42, count: 16)
        bytes[0] = UInt8(truncatingIfNeeded: index >> 8)
        bytes[1] = UInt8(truncatingIfNeeded: index)
        return Data(bytes)
    }

    /// A clock the tests move by hand.
    final class Clock {
        /// The current time.
        var now: Date

        /// Creates a clock that reads `now`.
        init(_ now: Date) {
            self.now = now
        }
    }

    @Test("Pruning keeps contacts, chats and pending messages, and drops strangers older than a day")
    func pruneKeepsProtected() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let contact = Self.destination(1)
        let chat = Self.destination(2)
        let pending = Self.destination(3)
        let fresh = Self.destination(4)
        let stale = Self.destination(5)
        let old = Self.base.addingTimeInterval(-2 * Self.day)
        for destination in [contact, chat, pending, stale] {
            store.recordAnnouncement(Fixture.announce(destination, name: nil, heardAt: old))
        }
        store.recordAnnouncement(Fixture.announce(fresh, name: nil, heardAt: Self.base.addingTimeInterval(-Self.day + 60)))
        store.addInbound(Fixture.inbound(Fixture.hash(1), from: chat, at: old))
        store.addOutbound(id: UUID(), to: pending, text: "Hi", at: old)
        store.updateProtectedPeers([contact])
        let server = UUID()
        store.updateHeardPeers([server: [fresh: Self.base.addingTimeInterval(-60), stale: old]])

        let removed = store.pruneStrangers(now: Self.base)

        #expect(removed == [stale])
        #expect(Set(store.peers.map(\.destination)) == [contact, chat, pending, fresh])
        #expect(store.peer(chat)?.announcePacket != nil)
        #expect(store.heardPeers == [server: [fresh: Self.base.addingTimeInterval(-60)]])
        // A day later the fresh stranger goes too; the protected peers stay.
        store.pruneStrangers(now: Self.base.addingTimeInterval(Self.day))
        #expect(Set(store.peers.map(\.destination)) == [contact, chat, pending])
    }

    @Test("A stranger heard in the future, from a clock that moved back, is kept")
    func futureHeardKept() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.recordAnnouncement(Fixture.announce(Self.destination(1), name: nil, heardAt: Self.base.addingTimeInterval(3 * Self.day)))
        #expect(store.pruneStrangers(now: Self.base).isEmpty)
        #expect(store.peers.count == 1)
    }

    @Test("Going over 5000 peers evicts the oldest strangers down to 4000, never a protected peer")
    func capacityEvictsToFourThousand() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        #expect(store.limits.peers == 5000)
        #expect(store.limits.peersAfterEviction == 4000)
        let contact = Self.destination(60_000)
        let chat = Self.destination(60_001)
        // The protected peers are the oldest of all.
        store.recordAnnouncement(Fixture.announce(contact, name: nil, heardAt: Self.base.addingTimeInterval(-10)))
        store.updateProtectedPeers([contact])
        store.addInbound(Fixture.inbound(Fixture.hash(1), from: chat, at: Self.base.addingTimeInterval(-10)))
        for index in 0..<4998 {
            store.recordAnnouncement(Fixture.announce(Self.destination(index), name: nil, heardAt: Self.base.addingTimeInterval(Double(index))))
        }
        #expect(store.peers.count == 5000)

        store.recordAnnouncement(Fixture.announce(Self.destination(4998), name: nil, heardAt: Self.base.addingTimeInterval(4998)))

        #expect(store.peers.count == 4000)
        #expect(store.peer(contact) != nil)
        #expect(store.peer(chat) != nil)
        // 5001 peers, down to 4000: the 1001 oldest strangers left.
        #expect(store.peer(Self.destination(1000)) == nil)
        #expect(store.peer(Self.destination(1001)) != nil)
        #expect(store.peer(Self.destination(4998)) != nil)
    }

    @Test("Protected peers alone may exceed the capacity; nothing protected is evicted")
    func protectedOverCapacity() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url, limits: StoreLimits(peers: 3, peersAfterEviction: 2))
        store.updateProtectedPeers([Self.destination(1), Self.destination(2)])
        store.recordAnnouncement(Fixture.announce(Self.destination(1), name: nil, heardAt: Self.base))
        store.recordAnnouncement(Fixture.announce(Self.destination(2), name: nil, heardAt: Self.base))
        store.addInbound(Fixture.inbound(Fixture.hash(1), from: Self.destination(3)))
        store.recordAnnouncement(Fixture.announce(Self.destination(4), name: nil, heardAt: Self.base.addingTimeInterval(60)))
        #expect(Set(store.peers.map(\.destination)) == [Self.destination(1), Self.destination(2), Self.destination(3)])
    }

    @Test("The pruned peer list and heard.json survive a relaunch")
    func persistenceAfterPruning() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let contact = Self.destination(1)
        let fresh = Self.destination(2)
        let stale = Self.destination(3)
        let old = Self.base.addingTimeInterval(-2 * Self.day)
        store.recordAnnouncement(Fixture.announce(contact, name: "C", heardAt: old))
        store.recordAnnouncement(Fixture.announce(fresh, name: "F", heardAt: Self.base))
        store.recordAnnouncement(Fixture.announce(stale, name: "S", heardAt: old))
        let server = UUID()
        store.updateHeardPeers([server: [fresh: Self.base, stale: old]])
        try store.flush()
        store.updateProtectedPeers([contact])
        store.pruneStrangers(now: Self.base)
        try store.flush()

        let reopened = try MessengerStore(directory: directory.url)
        #expect(Set(reopened.peers.map(\.destination)) == [contact, fresh])
        #expect(reopened.peer(contact)?.displayName == "C")
        #expect(reopened.peer(contact)?.announcePacket == store.peer(contact)?.announcePacket)
        #expect(reopened.heardPeers == [server: [fresh: Self.base]])
        #expect(reopened.knownAnnouncePackets.count == 2)
    }

    @Test("Launch forgets old strangers but keeps saved contacts and chats")
    func launchPrunesWithContacts() async throws {
        let directory = try TemporaryDirectory()
        let own = Fixture.destination(0x99)
        let contact = Self.destination(1)
        let chat = Self.destination(2)
        let stale = Self.destination(3)
        let old = Self.base.addingTimeInterval(-2 * Self.day)
        do {
            let store = try MessengerStore(directory: directory.url)
            for destination in [contact, chat, stale] {
                store.recordAnnouncement(Fixture.announce(destination, name: nil, heardAt: old))
            }
            store.addInbound(Fixture.inbound(Fixture.hash(1), from: chat, at: old))
            try store.flush()
            let contacts = ContactStore(file: directory.url.appendingPathComponent("contacts-\(own.hex).json"))
            contacts.insert(SavedContact(destination: contact, savedAt: old))
            try contacts.flush()
        }

        let store = try MessengerStore(directory: directory.url)
        let engine = MockMessengerEngine(ownDestination: own, maximumContentLength: 20)
        let model = MessengerModel(engine: engine, store: store, now: { Self.base })
        #expect(model.peers.count == 3)
        await model.launch()

        #expect(Set(model.peers.map(\.destination)) == [contact, chat])
        #expect(store.protectedPeers == [contact])
        let reopened = try MessengerStore(directory: directory.url)
        #expect(Set(reopened.peers.map(\.destination)) == [contact, chat])
    }

    @Test("While the app runs, strangers are forgotten hourly, on the next announce")
    func hourlyPruning() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
        let clock = Clock(Self.base)
        let model = MessengerModel(engine: engine, store: store, now: { clock.now })
        await model.launch()
        #expect(model.lastStrangerPrune == Self.base)

        let early = Self.destination(1)
        model.handle(.peer(Fixture.announce(early, name: nil, heardAt: Self.base)))
        // A day and a half hour later the first stranger is too old, but the pass waits for
        // the hour since the last one: the announce right after launch did not run it.
        clock.now = Self.base.addingTimeInterval(Self.day + 1800)
        let late = Self.destination(2)
        model.handle(.peer(Fixture.announce(late, name: nil, heardAt: clock.now)))
        #expect(Set(model.peers.map(\.destination)) == [late])
        #expect(model.lastStrangerPrune == clock.now)

        // Within the hour nothing runs, even when a stranger got old meanwhile.
        clock.now = clock.now.addingTimeInterval(600)
        model.handle(.peer(Fixture.announce(Self.destination(3), name: nil, heardAt: clock.now.addingTimeInterval(-2 * Self.day))))
        #expect(model.peers.count == 2)
        clock.now = clock.now.addingTimeInterval(3600)
        await model.sceneDidBecomeActive()
        #expect(Set(model.peers.map(\.destination)) == [late])
    }
}
