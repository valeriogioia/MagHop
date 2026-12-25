// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// An engine on a manual clock and a fake node, and the app that takes the engine's events.
@MainActor
private struct StoredAnnounceHarness {
    let clock: ManualClock
    let node: FakeNode
    let endpoint: NodeEndpoint
    let engine: LXMFMessengerEngine
    let events: EventLog
    let model: MessengerModel
    let server: UUID
    private let directory: TemporaryDirectory

    /// Starts and connects both. The app knows the peer from `known`, an announce it heard at `heardAt`.
    static func start(known: Data? = nil, heardAt: TimeInterval = 0) async throws -> StoredAnnounceHarness {
        var configuration = testConfiguration()
        // On the clock of the engine, which only the tests move: nothing repeats or gives up on its own.
        configuration.proofTimeout = 60
        configuration.pathTimeout = 60
        configuration.pathRequestRetryTimes = [60, 180]
        configuration.pathRequestGate = 45
        configuration.deliveryWindow = 3600
        let clock = ManualClock(start: Date())
        let node = try FakeNode()
        let endpoint = NodeEndpoint(host: "127.0.0.1", port: try await node.start())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        if let known {
            store.recordAnnouncement(try heard(known, at: clock.now().addingTimeInterval(heardAt)))
            // Somebody the user writes with: strangers are forgotten after a day.
            store.addOutbound(id: UUID(), to: PeerFactory.destination, text: "Hello", at: clock.now().addingTimeInterval(heardAt))
        }
        let model = MessengerModel(engine: MockMessengerEngine(identity: TestKeys.engine), store: store, now: clock.now)
        await engine.restoreLastHeard(store.lastHeardTimes)
        await engine.start(endpoint: endpoint, displayName: "Stored", knownPeers: store.knownAnnouncePackets)
        #expect(await eventually { events.connectedCount == 1 && node.connections == 1 })
        return StoredAnnounceHarness(
            clock: clock, node: node, endpoint: endpoint, engine: engine, events: events, model: model,
            server: LXMFMessengerEngine.singleServerID, directory: directory
        )
    }

    /// What the app keeps of the announce `raw` of the peer, heard at `date`.
    private static func heard(_ raw: Data, at date: Date) throws -> PeerAnnouncement {
        let announce = try Announce(packet: Packet(raw: raw))
        return PeerAnnouncement(
            destination: announce.destinationHash, displayName: announce.displayName, identityHash: announce.identityHash,
            heardAt: date, hops: 2, rawPacket: raw
        )
    }

    /// Stops the engine, lets `seconds` pass and starts it again on the same server.
    func reconnect(after seconds: TimeInterval) async {
        await engine.stop()
        clock.advance(by: seconds)
        await engine.start(endpoint: endpoint, displayName: "Stored", knownPeers: [])
        let (events, node) = (events, node)
        #expect(await eventually { events.connectedCount == 2 && node.connections == 2 })
    }

    /// Sends the peer a message and waits until the engine asks the server for the path.
    func sendMessage(_ id: UUID = UUID()) async {
        await engine.send(
            id: id, to: PeerFactory.destination, content: "Are you there?", sentAt: clock.now(),
            retryUntil: clock.now().addingTimeInterval(3600)
        )
        let node = node
        #expect(await eventually {
            node.parsed(.data).contains { PathRequest(data: $0.packet.data)?.destinationHash == PeerFactory.destination }
        })
    }

    /// Lets the server send `raw`, and waits until the engine reported it.
    func receive(_ raw: Data) async {
        let events = events
        let count = Self.heardTimes(events).count
        node.send(raw)
        #expect(await eventually { Self.heardTimes(events).count > count })
    }

    /// The times at which the engine says it heard the peer, in order.
    nonisolated static func heardTimes(_ events: EventLog) -> [Date] {
        events.all.compactMap { if case .heard(PeerFactory.destination, _, let at) = $0 { at } else { nil } }
    }

    /// Hands the app every event of the engine so far.
    func updateApp() {
        for event in events.all { model.handle(event) }
    }

    /// Whether the app lists the peer as active on the server.
    var isActive: Bool {
        model.activePeers(on: server, now: clock.now()).contains { $0.destination == PeerFactory.destination }
    }

    /// Whether the engine has a path to the peer it can use now.
    func hasPath() async -> Bool {
        if case .known = await engine.deliveryPathReport(to: PeerFactory.destination).path { true } else { false }
    }

    /// Stops both.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// The peer's announce as the server sends it on, made `offset` seconds from `clock`'s time.
private func announce(_ name: String = "Peer", made offset: TimeInterval, on clock: Date) throws -> Data {
    PeerFactory.relayed(try PeerFactory.announce(name: name, emitted: clock.addingTimeInterval(offset)))
}

/// `raw` as the answer to a path request.
private func asAnswer(_ raw: Data) -> Data {
    var answer = raw
    answer[34] = AnnounceBuilder.pathResponseContext
    return answer
}

private let hour: TimeInterval = 3600

@Suite("Stored announces are no sign of life", .serialized)
@MainActor
struct StoredAnnounceTests {
    @Test("The answer to the path request of a message makes nobody active, and gives the path", arguments: [-30.0, -20.0])
    func answerToMessage(madeHours: Double) async throws {
        // The app heard the contact 30 hours ago. The server kept that announce, or a later one.
        let time = Date()
        let known = try announce(made: -30 * hour, on: time)
        let harness = try await StoredAnnounceHarness.start(known: known, heardAt: -30 * hour)
        await harness.sendMessage()
        let kept = madeHours == -30 ? known : try announce(made: madeHours * hour, on: time)
        await harness.receive(asAnswer(kept))
        // The clock stands still: nothing that follows waited for a timeout.
        #expect(await harness.hasPath())
        harness.updateApp()
        #expect(!harness.isActive)
        let lastHeard = try #require(harness.model.lastHeard(PeerFactory.destination))
        #expect(abs(lastHeard.timeIntervalSince(harness.clock.now()) - madeHours * hour) < 60)
        #expect(harness.model.activity(of: PeerFactory.destination, now: harness.clock.now()) == (madeHours == -30 ? .daysAgo(1) : .heardRecently))
        await harness.finish()
    }

    @Test("The message of a contact never heard before leaves at once with a stored answer, which is no sign of life")
    func answerForUnknownContact() async throws {
        let harness = try await StoredAnnounceHarness.start()
        let id = UUID()
        await harness.sendMessage(id)
        #expect(messagesToPeer(harness.node).isEmpty)
        await harness.receive(asAnswer(try announce(made: -5 * hour, on: harness.clock.now())))
        let node = harness.node
        // The clock of the engine stands still, so the message waited for nothing but the answer.
        #expect(await eventually { messagesToPeer(node).count == 1 })
        #expect(await harness.hasPath())
        harness.updateApp()
        #expect(!harness.isActive)
        let lastHeard = try #require(harness.model.lastHeard(PeerFactory.destination))
        #expect(abs(harness.clock.now().timeIntervalSince(lastHeard) - 5 * hour) < 60)
        await harness.finish()
    }

    @Test("With a wrong clock the time the app knows stays, also after a relaunch, and the new name counts", arguments: [-3.0, 3.0])
    func wrongClock(offset: Double) async throws {
        // Heard 2 hours ago, whatever the contact's clock said.
        let time = Date()
        let known = try announce("Old name", made: (offset - 2) * hour, on: time)
        let harness = try await StoredAnnounceHarness.start(known: known, heardAt: -2 * hour)
        let lastHeard = try #require(harness.model.lastHeard(PeerFactory.destination))
        await harness.sendMessage()
        await harness.receive(asAnswer(known))
        await harness.receive(asAnswer(try announce("New name", made: (offset - 1) * hour, on: time)))
        harness.updateApp()
        #expect(!harness.isActive)
        #expect(StoredAnnounceHarness.heardTimes(harness.events) == [lastHeard, lastHeard])
        #expect(harness.model.lastHeard(PeerFactory.destination) == lastHeard)
        #expect(harness.model.peer(PeerFactory.destination).displayName == "New name")
        await harness.finish()
    }

    @Test("A fresh announce counts as heard now, whatever the contact's clock says", arguments: [-30.0, 0, 30])
    func freshAnnounce(offset: Double) async throws {
        let time = Date()
        let harness = try await StoredAnnounceHarness.start(
            known: try announce(made: (offset - 30) * hour, on: time), heardAt: -30 * hour
        )
        await harness.receive(try announce(made: offset * hour, on: time))
        harness.updateApp()
        #expect(harness.isActive)
        #expect(harness.model.lastHeard(PeerFactory.destination) == harness.clock.now())
        await harness.finish()
    }

    @Test("A copy of an announce we had keeps the time it was heard, but still gives the path")
    func copies() async throws {
        let harness = try await StoredAnnounceHarness.start()
        let first = try announce("First", made: 0, on: harness.clock.now())
        await harness.receive(first)
        let firstHeard = harness.clock.now()
        harness.clock.advance(by: 60)
        let second = try announce("Second", made: 0, on: harness.clock.now())
        await harness.receive(second)
        let secondHeard = harness.clock.now()
        // The connection ends, and the server sends what it kept again, the older one too.
        await harness.reconnect(after: 5 * hour)
        let events = harness.events
        await harness.receive(second)
        #expect(await harness.hasPath())
        await harness.receive(first)
        #expect(StoredAnnounceHarness.heardTimes(events) == [firstHeard, secondHeard, secondHeard, secondHeard])
        #expect(events.all.contains { if case .pathFound = $0 { true } else { false } })
        harness.updateApp()
        #expect(!harness.isActive)
        #expect(harness.model.lastHeard(PeerFactory.destination) == secondHeard)
        await harness.finish()
    }

    @Test("After a relaunch the server sends the announce the app kept again: no sign of life")
    func copyAfterRelaunch() async throws {
        let known = try announce(made: -30 * hour, on: Date())
        let harness = try await StoredAnnounceHarness.start(known: known, heardAt: -30 * hour)
        await harness.receive(known)
        #expect(await harness.hasPath())
        harness.updateApp()
        #expect(!harness.isActive)
        #expect(harness.model.lastHeard(PeerFactory.destination) == harness.clock.now().addingTimeInterval(-30 * hour))
        await harness.finish()
    }

    @Test("A full table drops the peer learned longest ago, not one whose old announce just came")
    func fullTable() throws {
        let time = Date(timeIntervalSince1970: 1_790_000_000)
        var table = PeerTable(capacity: 2)
        let asked = Fixture.destination(1)
        #expect(table.offer(entry(Fixture.destination(2), heard: time.addingTimeInterval(-60), learned: time.addingTimeInterval(-60))) == .updated)
        #expect(table.offer(entry(asked, heard: time.addingTimeInterval(-30 * hour), learned: time)) == .updated)
        #expect(table.offer(entry(Fixture.destination(3), heard: time, learned: time)) == .updated)
        #expect(Set(table.entries.keys) == [asked, Fixture.destination(3)])
    }

    @Test("The app hands the engine the times at which its contacts were last heard")
    func appGivesTimes() async throws {
        let directory = try TemporaryDirectory()
        let heardAt = Date(timeIntervalSince1970: 1_790_000_000)
        let store = try MessengerStore(directory: directory.url)
        store.recordAnnouncement(Fixture.announce(Fixture.destination(1), name: "A", heardAt: heardAt))
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
        let model = MessengerModel(engine: engine, store: store, now: { heardAt.addingTimeInterval(hour) })
        await model.launch()
        #expect(engine.restoredLastHeard == [Fixture.destination(1): heardAt])
    }

    /// A peer of the table.
    private func entry(_ destination: Data, heard: Date, learned: Date) -> PeerEntry {
        PeerEntry(
            announcement: Fixture.announce(destination, name: nil, heardAt: heard),
            recipient: LXMFRecipient(
                destinationHash: destination, publicKey: TestKeys.peer.publicKey, ratchet: nil, stampCost: nil,
                displayName: nil, pathHops: 1, receivedFrom: destination
            ),
            randomHash: destination.prefix(10), emittedAt: heard, learnedAt: learned, heardOnConnection: 1, linkCost: nil
        )
    }
}
