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
    static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    struct Harness {
        let engine: LXMFMessengerEngine
        let node: FakeNode?
        let events: EventLog
        let clock: ManualClock
        let line: FakeLine
        let start: Date

        /// Starts them. The radio announced us a moment ago, unless `isNew`.
        static func start(
            server: Bool = false, isNew: Bool = false, budget: RadioBudget = RadioBudget(), knownPeers: [Data] = [],
            store earlierStore: RadioStore? = nil, settings: RNodeSettings = EngineRadioTests.settings,
            _ change: (inout EngineConfiguration) -> Void = { _ in }
        ) async throws -> Harness {
            let start = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let clock = ManualClock(start: start)
            var configuration = testConfiguration()
            configuration.proofTimeout = 30
            change(&configuration)
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
            )
            let events = EventLog(engine.events())
            var node: FakeNode?
            if server {
                let fake = try FakeNode()
                let port = try await fake.start()
                await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Radio", knownPeers: knownPeers)
                #expect(await eventually { events.connectedCount >= 1 && fake.connections >= 1 })
                node = fake
            } else {
                await engine.core.start(servers: [], displayName: "Radio", knownPeers: knownPeers)
            }
            let line = FakeLine(clock: clock)
            let store = earlierStore ?? RadioStore(record: .init(budget: budget, announcedAt: isNew ? nil : clock.now()))
            _ = await engine.core.useRadio(line, store: store)
            line.say(.session(.ready(settings)))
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
        /// `isStopped` tells that the engine is stopped and reads the clock no more.
        func pass(_ seconds: Int, isStopped: Bool = false) async {
            for _ in 0 ..< seconds {
                await clock.step(isStopped: isStopped)
                try? await Task.sleep(for: .milliseconds(30))
            }
        }

        /// The radio disconnects, and another connection to it opens.
        func reconnect(after wait: Int = 0) async throws -> FakeLine {
            let store = try #require(await engine.core.radio?.port.store)
            line.say(.closed(.lost(nil)))
            #expect(await eventuallyAsync { await engine.core.radio == nil })
            await pass(wait)
            let next = FakeLine(clock: clock)
            _ = await engine.core.useRadio(next, store: store)
            next.say(.session(.ready(EngineRadioTests.settings)))
            #expect(await eventuallyAsync { await engine.core.isRadioReady })
            return next
        }

        /// Stops the engine and the node.
        func finish() async {
            await engine.core.stopRadio()
            await engine.stop()
            node?.stop()
        }
    }

    /// The proof of the first copy the radio took.
    static func proof(of text: Packet) throws -> Data {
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
        harness.hear(try Self.proof(of: try #require(harness.sent(.data, to: PeerFactory.destination).first)))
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
        let airtime = try #require(Self.settings.airtime(ofPacket: harness.sent(.proof).first?.raw.count ?? 0))
        #expect(harness.sent(.proof).count == Int(3.6 / airtime))
        await harness.send(UUID())
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// With a server that brings the confirmation, the radio carries nothing, although it heard the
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
        await harness.pass(5)
        let copy = try #require(node.parsed(.data).last { $0.packet.destinationHash == PeerFactory.destination }?.packet)
        node.send(try Self.proof(of: copy))
        await harness.pass(35)
        #expect(harness.line.sent.isEmpty)
        // Without a confirmation the radio helps out, three times at most.
        await harness.send(UUID())
        await harness.pass(8)
        #expect(harness.texts == 0)
        await harness.pass(6)
        #expect(await eventually { harness.texts == 1 })
        await harness.pass(200)
        #expect(harness.texts == 3)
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
            let packets = line.sent.compactMap { try? Packet(raw: $0) }
            let sent = packets.count { $0.packetType == .data && $0.destinationHash == PeerFactory.destination }
            copies += sent
            // After the third copy the path is dropped, and the contact looked for.
            #expect(packets.count == sent || (copies == 3 && packets.count == sent + 1))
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

    /// A file that nobody decided about stays off the radio although its recipient is in reach, and takes
    /// the server that finds the recipient.
    @Test func keepsAnUndecidedFileForTheServer() async throws {
        let harness = try await Harness.start(server: true)
        let node = try #require(harness.node)
        let announce = try PeerFactory.announce(emitted: harness.clock.now())
        harness.hear(announce)
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        let time = harness.clock.now()
        await harness.engine.core.send(
            id: id, to: PeerFactory.destination, content: "", sentAt: time, retryUntil: time.addingTimeInterval(7200),
            attachments: LXMFAttachmentFields(files: [.init(name: "a.txt", data: Data("Trail".utf8))])
        )
        await harness.pass(20)
        #expect(harness.texts == 0 && harness.events.outbound(id).allSatisfy { if case .sent = $0 { false } else { true } })
        node.send(PeerFactory.relayed(announce))
        await harness.pass(5)
        // A file takes a link, also a small one.
        #expect(await eventually {
            node.packets.compactMap { try? Packet(raw: $0.raw) }.contains { $0.packetType == .linkRequest && $0.destinationHash == PeerFactory.destination }
        })
        #expect(harness.texts == 0 && harness.sent(.linkRequest, to: PeerFactory.destination).isEmpty)
        await harness.finish()
    }

    /// With the radio alone a file that waits for a server stays off the air, also when its recipient is
    /// heard; the first server that is added later delivers it, once.
    @Test func sendsAWaitingFileThroughANewServer() async throws {
        let harness = try await Harness.start { $0.linkEstablishmentTimeout = 30 }
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        let time = harness.clock.now()
        await harness.engine.core.send(
            id: id, to: PeerFactory.destination, content: "", sentAt: time, retryUntil: time.addingTimeInterval(7200),
            attachments: LXMFAttachmentFields(files: [.init(name: "a.txt", data: Data("Trail".utf8))])
        )
        await harness.engine.setRadioChoice(nil, for: id)
        await harness.pass(20)
        #expect(harness.texts == 0 && harness.sent(.linkRequest).isEmpty)
        #expect(await harness.engine.core.outbound[id]?.deadline == time.addingTimeInterval(7200))

        let node = try FakeNode()
        let port = try await node.start()
        let peer = LinkAgent(node: node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        await harness.engine.updateServers([ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))])
        #expect(await eventually { harness.events.connectedCount >= 1 && node.connections >= 1 })
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
        await harness.pass(5)
        #expect(await eventually(timeout: 60) { harness.events.outbound(id).contains { if case .delivered = $0 { true } else { false } } })
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(40)
        #expect(peer.linkRequests == 1)
        #expect(harness.events.outbound(id).filter { if case .delivered = $0 { true } else { false } }.count == 1)
        #expect(harness.texts == 0 && harness.sent(.linkRequest).isEmpty)
        peer.stop()
        node.stop()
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

    // MARK: - Beside a relay

    /// A harness with a relay that stores everything, and a saved contact whom the server does not find.
    private static func startWithRelay() async throws -> (Harness, LinkAgent) {
        let contact = try PeerFactory.announce(emitted: Date().addingTimeInterval(-3600))
        let harness = try await Harness.start(server: true, knownPeers: [PeerFactory.relayed(contact)]) {
            $0.relayDelay = EngineConfiguration().relayDelay
        }
        let node = try #require(harness.node)
        let relay = LinkAgent(node: node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, mode: .answer)
        node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        return (harness, relay)
    }

    /// A contact in reach of the radio only: a relay stores the text after three seconds, and the radio
    /// looks for the contact all the same and brings it the text.
    @Test func helpsOutBesideARelay() async throws {
        let (harness, relay) = try await Self.startWithRelay()
        let id = UUID()
        await harness.send(id)
        await harness.pass(8)
        #expect(await eventually { harness.events.outbound(id).contains { if case .storedForDelivery = $0 { true } else { false } } })
        #expect(harness.searches == 0)
        await harness.pass(6)
        #expect(await eventually { harness.searches == 1 })
        #expect(harness.texts == 0)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(2)
        #expect(await eventually { harness.texts == 1 })
        harness.hear(try Self.proof(of: try #require(harness.sent(.data, to: PeerFactory.destination).first)))
        #expect(await eventually { harness.events.outbound(id).contains { if case .delivered = $0 { true } else { false } } })
        await harness.pass(200)
        #expect(harness.texts == 1)
        #expect(await harness.engine.core.storedTexts.isEmpty)
        relay.stop()
        await harness.finish()
    }

    /// A text that a relay stored ends for the radio too when the app says that it arrived.
    @Test func endsWithTheRelay() async throws {
        let (harness, relay) = try await Self.startWithRelay()
        let id = UUID()
        await harness.send(id)
        await harness.pass(14)
        #expect(await harness.engine.core.storedTexts[id] != nil)
        await harness.engine.stopSending(id: id)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(30)
        #expect(harness.texts == 0)
        relay.stop()
        await harness.finish()
    }

    // MARK: - Copies, paths and searches

    /// A text that used up its copies gets one more when its contact is heard, also while a server is
    /// connected that does not know the contact.
    @Test func sendsAgainBesideAServer() async throws {
        let harness = try await Harness.start(server: true)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        await harness.pass(200)
        #expect(harness.texts == 3)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(5)
        #expect(await eventually { harness.texts == 4 })
        await harness.pass(100)
        #expect(harness.texts == 4)
        await harness.finish()
    }

    /// The search goes on after the three copies, at its pace, for somebody whose key is known.
    @Test func searchesOnAfterTheCopies() async throws {
        let contact = try PeerFactory.announce(emitted: Date().addingTimeInterval(-3600))
        let harness = try await Harness.start(knownPeers: [contact])
        await harness.send(UUID())
        await harness.pass(290)
        #expect(harness.texts == 3)
        #expect(harness.searches == 2)
        await harness.pass(30)
        #expect(await eventually { harness.searches == 3 })
        #expect(harness.texts == 3)
        await harness.finish()
    }

    /// A path that carried three copies without an answer is dropped, the contact is looked for, and the
    /// next copy takes the new way.
    @Test func dropsADeadPath() async throws {
        let harness = try await Harness.start()
        harness.hear(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now().addingTimeInterval(-60))))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        await harness.pass(45)
        #expect(harness.searches == 0)
        await harness.pass(150)
        #expect(harness.texts == 3)
        #expect(harness.searches >= 1)
        #expect(harness.sent(.data, to: PeerFactory.destination).allSatisfy { $0.transportID == TestKeys.nodeTransportID })
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(5)
        #expect(await eventually { harness.texts == 4 })
        #expect(harness.sent(.data, to: PeerFactory.destination).last?.transportID == nil)
        await harness.finish()
    }

    /// Three copies are three copies, also when the app starts again.
    @Test func countsCopiesAcrossRestarts() async throws {
        let contact = try PeerFactory.announce(emitted: Date().addingTimeInterval(-3600))
        let store = RadioStore(record: .init(announcedAt: Date()))
        let id = UUID()
        var harness = try await Harness.start(knownPeers: [contact], store: store)
        let sentAt = harness.clock.now()
        await harness.send(id)
        await harness.pass(200)
        #expect(harness.texts == 3)
        await harness.finish()

        harness = try await Harness.start(knownPeers: [contact], store: store)
        await harness.engine.core.send(
            id: id, to: PeerFactory.destination, content: "Hello", sentAt: sentAt, retryUntil: sentAt.addingTimeInterval(7200)
        )
        await harness.pass(60)
        #expect(harness.texts == 0)
        // The contact is looked for, and gets one more when it is heard.
        #expect(harness.searches >= 1)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(100)
        #expect(harness.texts == 1)
        await harness.finish()
    }

    // MARK: - Bands

    /// In a part of the band for alarms the radio listens and sends nothing at all, and a message waits
    /// for a server.
    @Test func onlyListensAmongAlarms() async throws {
        var settings = Self.settings
        settings.frequency = 868_600_000
        let harness = try await Harness.start(isNew: true, settings: settings)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        harness.hear(try PeerFactory.message("By radio", timestamp: harness.clock.now().timeIntervalSince1970).packet)
        #expect(await eventually { harness.events.received.count == 1 })
        let id = UUID()
        await harness.send(id)
        await harness.engine.core.announceNow()
        await harness.pass(200)
        #expect(harness.line.sent.isEmpty)
        #expect(await harness.engine.core.outbound[id]?.reportedAttempt == .waitingForServer)
        await harness.finish()
    }

    /// The automatic traffic of a radio that only listens, also beside a server: no copy, no search, no
    /// answer to a path request, and nothing that waits for airtime.
    @Test(arguments: [true, false]) func answersNothingAmongAlarms(server: Bool) async throws {
        var settings = Self.settings
        settings.frequency = 868_650_000
        let harness = try await Harness.start(server: server, isNew: true, settings: settings)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.send(UUID())
        await harness.pass(20)
        // A contact that is heard again draws a copy from any other radio.
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        let ours = await harness.engine.core.ownDestination
        let tag = Data(repeating: 7, count: 16)
        let stamp = try await PathRequest.generateStamp(destinationHash: ours, tag: tag).stamp
        harness.hear(try #require(PathRequest.packet(destinationHash: ours, transportID: Data(repeating: 9, count: 16), tag: tag, stamp: stamp)))
        await harness.pass(30)
        let radio = try #require(await harness.engine.core.radio)
        #expect(harness.line.sent.isEmpty)
        #expect(radio.texts.isEmpty && radio.searches.isEmpty && radio.announcements.isEmpty && radio.waitingConfirmations.isEmpty)
        #expect(!radio.port.add(Data(count: 20), for: .confirmation(.stranger)))
        await harness.finish()
    }

    /// At 0.1 % of an hour with slow settings no announce and no confirmation ever fits. They are dropped at
    /// once and hold up nothing. A text that is too long waits for a server; a short one goes.
    @Test func dropsWhatNeverFits() async throws {
        let settings = RNodeSettings(frequency: 864_000_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 10, codingRate: 5)
        let harness = try await Harness.start(isNew: true, settings: settings)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        harness.hear(try PeerFactory.message("By radio", timestamp: harness.clock.now().timeIntervalSince1970).packet)
        #expect(await eventually { harness.events.received.count == 1 })
        await harness.pass(10)
        #expect(harness.line.sent.isEmpty)
        #expect(await harness.engine.core.radio?.isAnnounceTooLong == true)
        #expect(await harness.engine.core.radio?.announcements.isEmpty == true)
        #expect(await harness.engine.core.radio?.waitingConfirmations.isEmpty == true)
        let long = UUID()
        await harness.send(long, String(repeating: "a", count: 280))
        await harness.pass(5)
        #expect(harness.line.sent.isEmpty)
        #expect(await harness.engine.core.outbound[long]?.reportedAttempt == .waitingForServer)
        await harness.send(UUID(), "Hi")
        await harness.pass(5)
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    // MARK: - What counts as sent

    /// An announce that is lost with the connection before the radio took it is still due.
    @Test func announcesAgainWhenLost() async throws {
        let harness = try await Harness.start(isNew: true)
        harness.line.state.withLock { $0.error = .airtimeLimit }
        await harness.pass(10)
        #expect(await harness.engine.core.radio?.port.store.record.announcedAt == nil)
        let next = try await harness.reconnect()
        for _ in 0 ..< 10 where next.sent.isEmpty { await harness.pass(1) }
        #expect(await eventuallyAsync { await harness.engine.core.radio?.port.store.record.announcedAt != nil })
        // It is still on the air, and yet not due again.
        await harness.engine.core.tickRadio(at: harness.clock.now())
        #expect(await harness.engine.core.radio?.announcements.isEmpty == true)
        await harness.pass(10)
        #expect(await eventually { next.sent.count { (try? Packet(raw: $0))?.packetType == .announce } == 1 })
        #expect(await harness.engine.core.radio?.port.store.record.announcedAt != nil)
        await harness.pass(700)
        #expect(next.sent.count == 1)
        await harness.finish()
    }

    /// Confirmations that found no airtime do not count: a later copy of the message is confirmed.
    @Test func confirmsAfterAPause() async throws {
        let harness = try await Harness.start()
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let timestamp = harness.clock.now().timeIntervalSince1970
        harness.line.state.withLock { $0.error = .airtimeLimit }
        for _ in 0 ..< 3 {
            harness.hear(try PeerFactory.message("By radio", timestamp: timestamp).packet)
            await harness.pass(2)
        }
        await harness.pass(70)
        harness.line.state.withLock { $0.error = nil }
        #expect(harness.sent(.proof).isEmpty)
        harness.hear(try PeerFactory.message("By radio", timestamp: timestamp).packet)
        await harness.pass(5)
        #expect(await eventually { harness.sent(.proof).count == 1 })
        await harness.finish()
    }

    /// Saved contacts and people the user wrote to have a larger share of the airtime for confirmations
    /// than strangers, whatever is on screen. Whoever is blocked has none.
    @Test func confirmsMoreToContacts() async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        await harness.engine.setKnownContacts([PeerFactory.destination])
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        for number in 0 ..< 40 {
            harness.hear(try PeerFactory.message("Message \(number)", timestamp: harness.clock.now().timeIntervalSince1970).packet)
            await harness.pass(2)
        }
        let airtime = try #require(Self.settings.airtime(ofPacket: harness.sent(.proof).first?.raw.count ?? 0))
        #expect(harness.sent(.proof).count == Int(7.2 / airtime))
        await harness.engine.setKnownContacts([])
        #expect(await !core.isKnownContact(PeerFactory.destination))
        await harness.send(UUID())
        #expect(await core.isKnownContact(PeerFactory.destination))
        await core.setBlockedSources([PeerFactory.destination])
        #expect(await !core.isKnownContact(PeerFactory.destination))
        await harness.finish()
    }
}

/// Polls an asynchronous condition for up to five minutes, which only end a test that hangs: in a complete
/// run a turn on the main actor can take more than a minute.
func eventuallyAsync(_ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(300)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}
