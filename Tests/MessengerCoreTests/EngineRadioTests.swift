// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The engine with a pretended radio on a manual clock, with no server unless one is asked for.
/// Every packet the radio takes is counted by kind.
@Suite("The engine with our radio", .serialized)
struct EngineRadioTests {
    /// SF8 at 125 kHz in a band of 1 %.
    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    private struct Harness {
        let engine: LXMFMessengerEngine
        let node: FakeNode?
        let events: EventLog
        let clock: ManualClock
        let line: FakeLine
        let start: Date

        /// Starts them. The radio announced us a moment ago, unless `isNew`.
        static func start(server: Bool = false, isNew: Bool = false, budget: RadioBudget = RadioBudget()) async throws -> Harness {
            let start = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let clock = ManualClock(start: start)
            var configuration = testConfiguration()
            configuration.proofTimeout = 30
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
            )
            let events = EventLog(engine.events())
            var node: FakeNode?
            if server {
                let fake = try FakeNode()
                let port = try await fake.start()
                await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Radio", knownPeers: [])
                #expect(await eventually { events.connectedCount >= 1 && fake.connections >= 1 })
                node = fake
            } else {
                await engine.core.start(servers: [], displayName: "Radio", knownPeers: [])
            }
            let line = FakeLine(clock: clock)
            let store = RadioStore(record: .init(budget: budget, announcedAt: isNew ? nil : clock.now()))
            _ = await engine.core.useRadio(line, store: store)
            line.say(.session(.ready(EngineRadioTests.settings)))
            #expect(await eventuallyAsync { await engine.core.isRadioReady })
            return Harness(engine: engine, node: node, events: events, clock: clock, line: line, start: start)
        }

        /// Sends a text that may be tried for two hours.
        func send(_ id: UUID, _ content: String = "Hello") async {
            let time = clock.now()
            await engine.send(id: id, to: PeerFactory.destination, content: content, sentAt: time, retryUntil: time.addingTimeInterval(7200))
        }

        /// The radio hears a packet.
        func hear(_ packet: Data) { line.say(.session(.packet(packet, .init(rssi: -90, snr: 6)))) }

        /// The packets the radio took that are of a type, and for a destination.
        func sent(_ type: Packet.PacketType, to destination: Data? = nil) -> [Packet] {
            line.sent.compactMap { try? Packet(raw: $0) }.filter { $0.packetType == type && (destination == nil || $0.destinationHash == destination) }
        }

        /// The copies of texts to the peer.
        var texts: Int { sent(.data, to: PeerFactory.destination).count }
        /// The path requests.
        var searches: Int { sent(.data, to: PathRequest.controlDestinationHash).count }

        /// Moves the clock, a second at a time.
        func pass(_ seconds: Int) async {
            for _ in 0 ..< seconds {
                await clock.step()
                try? await Task.sleep(for: .milliseconds(30))
            }
        }

        /// Stops the engine and the node.
        func finish() async {
            await engine.core.stopRadio()
            await engine.stop()
            node?.stop()
        }
    }

    /// The proof of the first copy the radio took.
    private static func proof(of text: Packet) throws -> Data {
        try #require(PacketProof.packet(provingPacketHash: LinkPacket.packetHash(of: text), identity: TestKeys.peer))
    }

    /// Without a server a text goes by radio, once, and its confirmation ends it.
    @Test func deliversWithoutAServer() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { harness.texts == 1 })
        #expect(await eventually { harness.events.outbound(id).contains { if case .sent = $0 { true } else { false } } })
        await harness.pass(5)
        #expect(harness.texts == 1)
        harness.hear(try Self.proof(of: harness.sent(.data, to: PeerFactory.destination)[0]))
        #expect(await eventually { harness.events.outbound(id).last == .delivered(at: harness.clock.now()) })
        await harness.pass(60)
        #expect(harness.texts == 1)
        #expect(harness.searches == 0)
        await harness.finish()
    }

    /// Without an answer three copies go, each later than the one before, then none until the
    /// contact is heard, which brings one more.
    @Test func stopsAfterThreeCopies() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        #expect(await eventually { harness.texts == 1 })
        await harness.pass(14)
        #expect(harness.texts == 1)
        await harness.pass(10)
        #expect(harness.texts == 2)
        await harness.pass(20)
        #expect(harness.texts == 2)
        await harness.pass(280)
        #expect(harness.texts == 3)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { harness.texts == 4 })
        await harness.pass(120)
        #expect(harness.texts == 4)
        await harness.finish()
    }

    /// Somebody unknown is looked for at once and after one minute, not again within the next four,
    /// and the text goes when the answer comes.
    @Test func looksForTheRecipient() async throws {
        let harness = try await Harness.start()
        await harness.send(UUID())
        #expect(await eventually { harness.searches == 1 })
        await harness.pass(50)
        #expect(harness.searches == 1)
        await harness.pass(20)
        #expect(await eventually { harness.searches == 2 })
        await harness.pass(120)
        #expect(harness.searches == 2)
        #expect(harness.texts == 0)
        harness.hear(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
        #expect(await eventually { harness.texts == 1 })
        // The way goes through the node that passed the announce on.
        #expect(harness.sent(.data, to: PeerFactory.destination)[0].transportID == TestKeys.nodeTransportID)
        await harness.finish()
    }

    /// An idle hour with the radio carries nothing at all; a new radio announces us once.
    @Test func staysSilent() async throws {
        let harness = try await Harness.start(isNew: true)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(10)
        #expect(await eventually { harness.sent(.announce).count == 1 })
        for _ in 0 ..< 900 { await harness.clock.step(by: 4) }
        #expect(harness.line.sent.count == 1)
        await harness.finish()
    }

    /// A message heard by radio is delivered and confirmed, each new packet of it at most twice.
    @Test func confirmsTwiceAtMost() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let timestamp = harness.clock.now().timeIntervalSince1970
        for _ in 0 ..< 4 {
            harness.hear(try PeerFactory.message("By radio", timestamp: timestamp).packet)
            await harness.pass(3)
        }
        #expect(harness.events.received.count == 1)
        #expect(harness.sent(.proof).count == 2)
        await harness.finish()
    }

    /// A stranger who writes without end gets few confirmations, and a text still finds room.
    @Test func keepsRoomFromStrangers() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        for number in 0 ..< 40 {
            harness.hear(try PeerFactory.message("Message \(number)", timestamp: harness.clock.now().timeIntervalSince1970).packet)
            await harness.pass(2)
        }
        #expect(harness.events.received.count == 40)
        let airtime = try #require(Self.settings.airtime(ofPacket: harness.sent(.proof)[0].raw.count))
        #expect(harness.sent(.proof).count == Int(3.6 / airtime))
        await harness.send(UUID())
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// With a server that knows the recipient, the radio carries nothing, although it heard the
    /// recipient itself.
    @Test func prefersTheServer() async throws {
        let harness = try await Harness.start(server: true)
        let node = try #require(harness.node)
        let announce = try PeerFactory.announce(emitted: harness.clock.now())
        node.send(PeerFactory.relayed(announce))
        #expect(await eventually { !harness.events.peers.isEmpty })
        harness.hear(announce)
        await harness.pass(2)
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { harness.events.outbound(id).contains { if case .sent = $0 { true } else { false } } })
        await harness.pass(40)
        #expect(harness.line.sent.isEmpty)
        await harness.finish()
    }

    /// With a server that does not know the recipient, the radio that does carries the text.
    @Test func usesTheRadioWhenOnlyItKnows() async throws {
        let harness = try await Harness.start(server: true)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// A server that does not find the recipient within ten seconds gets help from the radio, and the
    /// answer brings the text there.
    @Test func searchesBesideTheServer() async throws {
        let harness = try await Harness.start(server: true)
        await harness.send(UUID())
        await harness.pass(8)
        #expect(harness.searches == 0)
        await harness.pass(6)
        #expect(await eventually { harness.searches == 1 })
        await harness.pass(20)
        #expect(harness.searches == 1)
        #expect(harness.texts == 0)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// With the hour used up a text stays in the queue of the radio and goes when there is room.
    @Test func waitsForAirtime() async throws {
        var budget = RadioBudget()
        budget.record(.text, airtime: 34.1, at: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let harness = try await Harness.start(budget: budget)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        await harness.pass(60)
        #expect(harness.texts == 0)
        let states = harness.events.all.compactMap { if case .outboundSchedule(_, let state) = $0 { state } else { nil } }
        guard case .waitingForAirtime(let until?)? = states.last ?? nil else {
            Issue.record("The text does not say that it waits for airtime: \(states)")
            return await harness.finish()
        }
        #expect(abs(until.timeIntervalSince(harness.start) - 3600) <= 1)
        #expect(await harness.engine.core.radio?.port.store.record.budget.used(at: harness.clock.now()) == 34.1)
        await harness.finish()
    }

    /// A receipt and a reaction go once, whatever happens after; a profile message waits for a server.
    @Test func sendsReactionsAndReceiptsOnce() async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        let time = harness.clock.now()
        let end = time.addingTimeInterval(7200)
        let ids = (0 ..< 3).map { _ in UUID() }
        // Nobody is looked for because of them.
        await core.sendDeliveryReceipt(
            id: ids[0], to: PeerFactory.destination, messageHashes: [Data(repeating: 7, count: 32)], issuedAt: time, retryUntil: end
        )
        await harness.pass(5)
        #expect(harness.line.sent.isEmpty)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await core.sendReaction(
            id: ids[1], to: PeerFactory.destination, target: Data(repeating: 8, count: 32), change: .react(emoji: "👍", replacing: false),
            issuedAt: time, retryUntil: end
        )
        await core.sendHiddenMessage(
            id: ids[2], to: PeerFactory.destination, fields: LXMFProfilePhoto.markerFields(), prefix: "PROFILE", logName: "test",
            issuedAt: time, retryUntil: end
        )
        await harness.pass(5)
        #expect(await eventually { harness.texts == 2 })
        await harness.pass(120)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(60)
        #expect(harness.texts == 2)
        #expect(harness.searches == 0)
        #expect(await core.outbound.count == 3)
        await harness.finish()
    }

    /// A reaction from before a restart waits until its recipient is heard.
    @Test func holdsAnEarlierReaction() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.engine.core.sendReaction(
            id: UUID(), to: PeerFactory.destination, target: Data(repeating: 8, count: 32), change: .remove,
            issuedAt: harness.start.addingTimeInterval(-60), retryUntil: harness.start.addingTimeInterval(7200)
        )
        await harness.pass(20)
        #expect(harness.texts == 0)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(2)
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// A radio that comes and goes does not bring three new copies each time.
    @Test func countsCopiesAcrossConnections() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        #expect(await eventually { harness.texts == 1 })
        var copies = 1
        for _ in 0 ..< 4 {
            harness.line.say(.closed(.lost(nil)))
            #expect(await eventuallyAsync { await harness.engine.core.radio == nil })
            let line = FakeLine(clock: harness.clock)
            _ = await harness.engine.core.useRadio(line, store: RadioStore(record: .init(announcedAt: harness.clock.now())))
            line.say(.session(.ready(Self.settings)))
            #expect(await eventuallyAsync { await harness.engine.core.isRadioReady })
            await harness.pass(20)
            // The path is still known, so nothing but copies goes.
            copies += line.sent.count
            await harness.engine.core.stopRadio()
        }
        #expect(copies == 3)
        await harness.finish()
    }

    /// When the only server goes, a text goes by radio after ten seconds, not at once.
    @Test func takesOverFromALostServer() async throws {
        let harness = try await Harness.start(server: true)
        let node = try #require(harness.node)
        let announce = try PeerFactory.announce(emitted: harness.clock.now())
        node.send(PeerFactory.relayed(announce))
        harness.hear(announce)
        #expect(await eventually { !harness.events.peers.isEmpty })
        node.stop()
        #expect(await eventuallyAsync { await !harness.engine.core.canWrite })
        let id = UUID()
        await harness.send(id)
        await harness.pass(5)
        #expect(harness.texts == 0)
        await harness.pass(10)
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// A text that waits for airtime goes through a server that comes to know the recipient, and
    /// then not by radio too.
    @Test func leavesTheRadioForAServer() async throws {
        var budget = RadioBudget()
        budget.record(.text, airtime: 34.1, at: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let harness = try await Harness.start(server: true, budget: budget)
        let node = try #require(harness.node)
        let announce = try PeerFactory.announce(emitted: harness.clock.now())
        harness.hear(announce)
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        await harness.send(id)
        await harness.pass(3)
        #expect(await harness.engine.core.radio?.texts[id]?.waiting != nil)
        node.send(PeerFactory.relayed(announce))
        await harness.pass(5)
        #expect(await eventually { harness.events.outbound(id).contains { if case .sent = $0 { true } else { false } } })
        #expect(await harness.engine.core.radio?.texts[id]?.waiting == nil)
        #expect(harness.line.sent.isEmpty)
        await harness.finish()
    }

    /// A text handed back after a restart waits as it would on a server, or until its recipient is
    /// heard: starting the app again and again must not fill the air.
    @Test func keepsTheWaitAfterARestart() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let time = harness.clock.now()
        await harness.engine.core.send(
            id: UUID(), to: PeerFactory.destination, content: "Earlier", sentAt: time.addingTimeInterval(-1800),
            retryUntil: time.addingTimeInterval(7200), pacedFrom: time.addingTimeInterval(-5)
        )
        await harness.pass(20)
        #expect(harness.texts == 0)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(2)
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// When the radio goes, its text waits for the servers again and nothing is lost.
    @Test func survivesTheLossOfTheRadio() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { harness.texts == 1 })
        harness.line.say(.closed(.lost(nil)))
        #expect(await eventuallyAsync { await harness.engine.core.radio == nil })
        #expect(await harness.engine.core.outbound[id]?.phase == .queued)
        await harness.finish()
    }
}

/// Polls an asynchronous condition for up to 20 seconds.
private func eventuallyAsync(_ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}
