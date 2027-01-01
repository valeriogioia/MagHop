// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Whether a contact is there, and when a text is tried again by radio.
@Suite("Presence and retries by radio", .serialized)
struct RadioPresenceTests {
    private typealias Harness = EngineRadioTests.Harness

    /// An announce of the peer, made `age` seconds ago by its own clock.
    private static func announce(_ harness: Harness, age: TimeInterval, isAnswer: Bool = false) throws -> Data {
        try LXMFDeliveryAnnounce.prepare(
            identity: TestKeys.peer, displayName: "Peer", stamp: TestKeys.peerStamp, linkCost: EngineConfiguration.lxmfDeliveryLinkCost,
            emitted: harness.clock.now().addingTimeInterval(-age), pathResponse: isAnswer
        ).packet
    }

    /// When the peer was heard by radio, by the events so far.
    private static func heard(_ harness: Harness) -> [Date] {
        harness.events.all.compactMap { if case .heard(PeerFactory.destination, RadioModel.route, let at) = $0 { at } else { nil } }
    }

    // MARK: - The age of an announce

    /// The answer that a node kept for an hour gives a path, and the first copy goes. Later it brings no
    /// further copy; what the contact says now does.
    @Test func believesNoStoredAnnounce() async throws {
        let harness = try await Harness.start()
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { harness.searches == 1 })
        let made = harness.clock.now().addingTimeInterval(-3600)
        harness.hear(PeerFactory.relayed(try Self.announce(harness, age: 3600, isAnswer: true)))
        await harness.pass(2)
        #expect(await eventually { harness.texts == 1 })
        #expect(Self.heard(harness) == [made] && harness.events.peers.map(\.heardAt) == [made])
        #expect(harness.events.all.contains { if case .pathFound(PeerFactory.destination, _) = $0 { true } else { false } })
        await harness.pass(200)
        #expect(harness.texts == 3)
        harness.hear(PeerFactory.relayed(try Self.announce(harness, age: 3000, isAnswer: true)))
        await harness.pass(60)
        #expect(harness.texts == 3)
        #expect(await harness.engine.core.outbound[id]?.reportedAttempt == .waitingForContact)
        // An answer that the contact made itself, a moment ago.
        harness.hear(try Self.announce(harness, age: 20, isAnswer: true))
        await harness.pass(5)
        #expect(await eventually { harness.texts == 4 })
        #expect(Self.heard(harness).last.map { harness.clock.now().timeIntervalSince($0) <= 10 } == true)
        await harness.finish()
    }

    /// A stored announce does not let go of a reaction from before a restart either.
    @Test func holdsAReactionForAStoredAnnounce() async throws {
        let harness = try await Harness.start()
        await harness.engine.core.sendReaction(
            id: UUID(), to: PeerFactory.destination, target: Data(repeating: 8, count: 32), change: .remove,
            issuedAt: harness.start.addingTimeInterval(-60), retryUntil: harness.start.addingTimeInterval(7200)
        )
        harness.hear(PeerFactory.relayed(try Self.announce(harness, age: 3600, isAnswer: true)))
        await harness.pass(20)
        #expect(!harness.events.peers.isEmpty && harness.texts == 0)
        harness.hear(try Self.announce(harness, age: 0))
        await harness.pass(2)
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// Copies of one announce, passed on by several nodes, bring one more copy and not one each.
    @Test func countsAnAnnounceOnce() async throws {
        let harness = try await Harness.start()
        harness.hear(try Self.announce(harness, age: 3600))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        await harness.pass(200)
        #expect(harness.texts == 3)
        let announce = try Self.announce(harness, age: 0)
        harness.hear(announce)
        await harness.pass(60)
        #expect(harness.texts == 4)
        harness.hear(PeerFactory.relayed(announce))
        await harness.pass(60)
        #expect(harness.texts == 4)
        await harness.finish()
    }

    /// A contact whose clock is an hour slow counts as there from its second announce on, one whose clock
    /// is fast at once. An answer from the future is not believed, unless the clock is known to be fast.
    @Test(arguments: [3600.0, -3600]) func correctsWrongClocks(lag: TimeInterval) async throws {
        let harness = try await Harness.start()
        /// Whether the latest announce counted as made now.
        func isThere(_ packet: Data) async -> Bool {
            let count = Self.heard(harness).count
            harness.hear(packet)
            #expect(await eventually { Self.heard(harness).count == count + 1 })
            return Self.heard(harness).last == harness.clock.now()
        }
        if lag < 0 {
            // For somebody never heard before there is no better time than the arrival.
            _ = await isThere(try Self.announce(harness, age: lag, isAnswer: true))
            await harness.pass(2)
            #expect(await !isThere(try Self.announce(harness, age: lag, isAnswer: true)))
            await harness.pass(2)
        }
        #expect(await isThere(try Self.announce(harness, age: lag)) == (lag < 0))
        await harness.pass(400)
        #expect(await isThere(try Self.announce(harness, age: lag + 2)))
        await harness.pass(400)
        #expect(await isThere(try Self.announce(harness, age: lag + 10, isAnswer: true)))
        await harness.pass(400)
        // Kept by a node for half an hour.
        #expect(await !isThere(try Self.announce(harness, age: lag + 1800, isAnswer: true)))
        await harness.finish()
    }

    /// An announce by radio leaves the route that the servers know alone.
    @Test func keepsTheRouteOfTheServers() async throws {
        let harness = try await Harness.start(server: true)
        let node = try #require(harness.node)
        node.send(PeerFactory.relayed(try Self.announce(harness, age: 60)))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let before = try #require(await harness.engine.core.peers.entry(for: PeerFactory.destination))
        harness.hear(try Self.announce(harness, age: 0))
        #expect(await eventually { harness.events.peers.count == 2 })
        let after = try #require(await harness.engine.core.peers.entry(for: PeerFactory.destination))
        #expect(after.randomHash != before.randomHash)
        #expect(after.recipient.pathHops == before.recipient.pathHops && after.recipient.receivedFrom == TestKeys.nodeTransportID)
        #expect(after.heardOnConnection == before.heardOnConnection)
        await harness.finish()
    }

    /// Our next announce anywhere is later than the latest one that only the radio carried, unless that
    /// one came from a clock that was wrong.
    @Test(arguments: [3600.0, 200_000]) func announcesAfterTheRadio(ahead: TimeInterval) async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        let latest = harness.clock.now().addingTimeInterval(ahead)
        await harness.engine.core.radio?.port.store.update { $0.latestEmission = latest }
        let isBelieved = ahead < 86_400
        #expect(await core.radioOutrunsAnnounce == isBelieved)
        let time = harness.clock.now()
        #expect(await core.nextAnnounceEmission(at: time) == (isBelieved ? latest.addingTimeInterval(1) : time))
        await harness.finish()
    }

    /// A new name goes out by radio, at the pace of announces that the user asks for.
    @Test func tellsANewName() async throws {
        let harness = try await Harness.start()
        await harness.engine.setDisplayName("Maya")
        await harness.engine.announce()
        await harness.pass(5)
        #expect(harness.sent(.announce).isEmpty)
        for _ in 0 ..< 155 { await harness.clock.step(by: 4) }
        await harness.pass(10)
        #expect(await eventually { harness.sent(.announce).count == 1 })
        #expect(try Announce(packet: try #require(harness.sent(.announce).first)).displayName == "Maya")
        await harness.finish()
    }

    // MARK: - Try again

    /// What the app sends again by itself brings no further copies; Try again brings a new set, and says
    /// that it waits for the contact once they are used up too.
    @Test func triesAgainForTheUser() async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        harness.hear(try Self.announce(harness, age: 0))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        let sentAt = harness.clock.now()
        /// Sends the text again, as the app does.
        func send() async {
            await core.send(id: id, to: PeerFactory.destination, content: "Hello", sentAt: sentAt, retryUntil: sentAt.addingTimeInterval(7200))
        }
        await send()
        await harness.pass(200)
        #expect(harness.texts == 3)
        #expect(await core.outbound[id]?.reportedAttempt == .waitingForContact)
        await core.stopSending(id: id)
        await send()
        await harness.pass(60)
        #expect(harness.texts == 3)
        await core.stopSending(id: id)
        await harness.engine.renewRadioAttempts(of: id, to: PeerFactory.destination)
        await send()
        #expect(await eventually { harness.texts == 4 })
        #expect(await eventuallyAsync { await core.radio?.port.store.record.copies?[id]?.count == 1 })
        await harness.pass(200)
        #expect(harness.texts == 6)
        #expect(await core.outbound[id]?.reportedAttempt == .waitingForContact)
        await harness.finish()
    }

    /// Try again with no airtime left waits, and says for what.
    @Test func triesAgainWithinTheAirtime() async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        harness.hear(try Self.announce(harness, age: 0))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        let time = harness.clock.now()
        await core.radio?.port.store.update { record in
            record.budget.record(.text, airtime: 34.1, at: time)
            record.copies = [id: .init(count: 3, at: time)]
        }
        await harness.engine.renewRadioAttempts(of: id, to: PeerFactory.destination)
        await harness.send(id)
        await harness.pass(20)
        #expect(harness.texts == 0)
        guard case .waitingForAirtime(.some)? = await core.outbound[id]?.reportedAttempt else {
            Issue.record("It says \(String(describing: await core.outbound[id]?.reportedAttempt))")
            return await harness.finish()
        }
        await harness.finish()
    }

    /// Try again looks for somebody unknown again, not more than once a minute.
    @Test func searchesAgainForTheUser() async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        let id = UUID()
        await harness.send(id)
        await harness.pass(70)
        #expect(harness.searches == 2)
        for _ in 0 ..< 3 {
            await core.stopSending(id: id)
            await harness.engine.renewRadioAttempts(of: id, to: PeerFactory.destination)
            await harness.send(id)
            await harness.pass(5)
        }
        #expect(harness.searches == 2)
        await harness.pass(50)
        #expect(await eventually { harness.searches == 3 })
        await harness.finish()
    }

    /// A reaction from before a restart goes at once when the user sends it again.
    @Test func sendsAReactionAgain() async throws {
        let harness = try await Harness.start()
        harness.hear(try Self.announce(harness, age: 0))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        await harness.engine.renewRadioAttempts(of: id, to: PeerFactory.destination)
        await harness.engine.core.sendReaction(
            id: id, to: PeerFactory.destination, target: Data(repeating: 8, count: 32), change: .remove,
            issuedAt: harness.start.addingTimeInterval(-60), retryUntil: harness.start.addingTimeInterval(7200)
        )
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    // MARK: - Waits

    /// A copy waits for its confirmation as long as before, also when the radio was away meanwhile.
    @Test func keepsTheWaitAcrossADrop() async throws {
        let harness = try await Harness.start()
        harness.hear(try Self.announce(harness, age: 0))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        #expect(await eventually { harness.texts == 1 })
        await harness.pass(2)
        let next = try await harness.reconnect(after: 1)
        /// The copies the new connection carried.
        func copies() -> Int { next.sent.count { (try? Packet(raw: $0))?.destinationHash == PeerFactory.destination } }
        // Without a server for ten seconds, and still not at the end of the wait.
        await harness.pass(11)
        #expect(copies() == 0)
        await harness.pass(20)
        #expect(copies() == 1)
        await harness.finish()
    }
}
