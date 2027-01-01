// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// What a text does once our radio sent it as often as it may without an answer
/// (design/radio-send/README.md, Text with no saved server).
@Suite("Texts without an answer by radio", .serialized)
struct RadioTextWaitTests {
    typealias Harness = EngineRadioTests.Harness

    /// Starts an engine that knows the peer, with a text whose three copies are used up at the start.
    private static func startUsedUp(
        settings: RNodeSettings = EngineRadioTests.settings, window: TimeInterval = 7200
    ) async throws -> (harness: Harness, id: UUID) {
        let id = UUID()
        let store = RadioStore(record: .init(announcedAt: Date()))
        store.update { $0.copies = [id: .init(count: 3, at: Date())] }
        let contact = try PeerFactory.announce(emitted: Date().addingTimeInterval(-3600))
        let harness = try await Harness.start(knownPeers: [contact], store: store, settings: settings)
        let time = harness.clock.now()
        await harness.engine.core.send(
            id: id, to: PeerFactory.destination, content: "Hello", sentAt: time, retryUntil: time.addingTimeInterval(window)
        )
        await harness.pass(3)
        return (harness, id)
    }

    /// How often a message was reported as Sent.
    private static func sentCount(_ harness: Harness, _ id: UUID) -> Int {
        harness.events.outbound(id).count { if case .sent = $0 { true } else { false } }
    }

    /// After the last copy the text waits for its contact. Hearing it brings one more copy of the same
    /// message, reported as Sent again, and the end stays where it was.
    @Test func goesAgainWithinTheSameWindow() async throws {
        let harness = try await Harness.start()
        let core = harness.engine.core
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        let end = harness.clock.now().addingTimeInterval(400)
        await core.send(id: id, to: PeerFactory.destination, content: "Hello", sentAt: harness.clock.now(), retryUntil: end)
        await harness.pass(200)
        #expect(harness.texts == 3 && Self.sentCount(harness, id) == 1)
        #expect(await core.outbound[id]?.reportedAttempt == .waitingForContact)

        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(5)
        #expect(await eventually { harness.texts == 4 })
        #expect(await eventually { Self.sentCount(harness, id) == 2 })
        #expect(await core.outbound[id]?.deadline == end)
        // The recipient knows a message by its hash, and shows it once.
        let hashes = harness.events.all.compactMap { if case .outboundMessage(id, let hash, _) = $0 { hash } else { nil } }
        #expect(Set(hashes).count == 1)
        await harness.pass(120)
        #expect(await core.outbound[id]?.reportedAttempt == .waitingForContact)
        // Past its end an announce brings nothing, and it fails once.
        await harness.pass(80)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(20)
        #expect(harness.texts == 4)
        #expect(harness.events.outbound(id).filter { if case .failed = $0 { true } else { false } }.count == 1)
        #expect(await core.outbound[id] == nil)
        await harness.finish()
    }

    /// A contact that announces again and again draws five more copies in ten minutes, not one each time.
    @Test func limitsWhatAnnouncesBring() async throws {
        let (harness, id) = try await Self.startUsedUp()
        #expect(harness.texts == 0)
        for _ in 0 ..< 18 {
            harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
            await harness.pass(30)
        }
        #expect((3 ... 5).contains(harness.texts), "\(harness.texts) copies")
        #expect(await harness.engine.core.outbound[id] != nil)
        await harness.finish()
    }

    /// A message from the contact by radio shows that it is there, as an announce does.
    @Test func hearsAMessage() async throws {
        let (harness, id) = try await Self.startUsedUp()
        #expect(await harness.engine.core.outbound[id]?.reportedAttempt == .waitingForContact)
        harness.hear(try PeerFactory.message("Are you there?", timestamp: harness.clock.now().timeIntervalSince1970).packet)
        #expect(await eventually { harness.events.received.count == 1 })
        await harness.pass(5)
        #expect(await eventually { harness.texts == 1 })
        await harness.finish()
    }

    /// The count of the copies and the wait hold after a restart, and hearing the contact still brings one.
    @Test func waitsAfterARestart() async throws {
        let (harness, id) = try await Self.startUsedUp()
        await harness.pass(60)
        #expect(harness.texts == 0)
        #expect(await harness.engine.core.outbound[id]?.reportedAttempt == .waitingForContact)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(100)
        #expect(harness.texts == 1)
        await harness.finish()
    }

    /// A radio that only listens sends nothing when it hears the contact, and the text waits for a server.
    @Test func staysSilentWhenListening() async throws {
        var settings = EngineRadioTests.settings
        settings.frequency = 868_600_000
        let (harness, id) = try await Self.startUsedUp(settings: settings)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(30)
        #expect(harness.line.sent.isEmpty)
        #expect(await harness.engine.core.outbound[id]?.reportedAttempt == .waitingForServer)
        await harness.finish()
    }

    /// The airtime counts for the copy that the contact draws too: the text says that it waits for that.
    @Test func respectsTheAirtime() async throws {
        let (harness, id) = try await Self.startUsedUp()
        let core = harness.engine.core
        let time = harness.clock.now()
        await core.radio?.port.store.update { $0.budget.record(.text, airtime: 34.1, at: time) }
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(20)
        #expect(harness.texts == 0)
        guard case .waitingForAirtime? = await core.outbound[id]?.reportedAttempt else {
            Issue.record("It says \(String(describing: await core.outbound[id]?.reportedAttempt))")
            return await harness.finish()
        }
        await harness.finish()
    }

    /// A saved server that is lost: once the copies by radio are used up, the text waits for either way.
    @Test func waitsWithALostServer() async throws {
        let harness = try await Harness.start(server: true)
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        harness.node?.stop()
        await harness.pass(2)
        let id = UUID()
        await harness.send(id)
        await harness.pass(200)
        #expect(harness.texts == 3 && Self.sentCount(harness, id) == 1)
        #expect(await harness.engine.core.outbound[id]?.reportedAttempt == .waitingForContact)
        await harness.finish()
    }

    /// A text that a server sent waits for its confirmation, although the radio used up its copies beside
    /// the server, and after a restart too.
    @Test func leavesATextOfAServerAlone() async throws {
        let store = RadioStore(record: .init(announcedAt: Date()))
        let harness = try await Harness.start(server: true, store: store)
        let node = try #require(harness.node)
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        await harness.send(id)
        #expect(await eventually { Self.sentCount(harness, id) == 1 })
        harness.hear(try PeerFactory.announce(emitted: harness.clock.now()))
        await harness.pass(200)
        #expect(harness.texts == 3)
        #expect(store.record.copies?[id]?.isWithServers == true)
        node.stop()
        await harness.pass(20)
        #expect(!harness.events.all.contains { $0 == .outboundSchedule(id: id, .waitingForContact) })
        await harness.finish()

        let next = try await Harness.start(knownPeers: [PeerFactory.announce(emitted: Date())], store: store)
        await next.send(id)
        await next.pass(5)
        #expect(next.texts == 0)
        #expect(!next.events.all.contains { $0 == .outboundSchedule(id: id, .waitingForContact) })
        await next.finish()
    }

    /// The first server that is added takes the waiting text, and the radio sends it no more.
    @Test func goesThroughANewServer() async throws {
        let (harness, id) = try await Self.startUsedUp()
        let node = try FakeNode()
        let port = try await node.start()
        await harness.engine.updateServers([ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))])
        #expect(await eventually { harness.events.connectedCount >= 1 && node.connections >= 1 })
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
        await harness.pass(5)
        #expect(await eventually { Self.sentCount(harness, id) == 1 })
        #expect(await harness.engine.core.outbound[id]?.deadline == harness.start.addingTimeInterval(7200))
        #expect(harness.texts == 0)
        // It went out through the server, so it does not wait for the radio once that one is lost.
        let waits = harness.events.all.count { $0 == .outboundSchedule(id: id, .waitingForContact) }
        node.stop()
        await harness.pass(10)
        #expect(harness.events.all.count { $0 == .outboundSchedule(id: id, .waitingForContact) } == waits)
        await harness.finish()
    }
}
