// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Path requests the node received for `destination`, with the connection they came on.
private func pathRequests(_ node: FakeNode, for destination: Data) -> [Int] {
    node.parsed(.data).filter {
        $0.packet.destinationHash == PathRequest.controlDestinationHash
            && PathRequest(data: $0.packet.data)?.destinationHash == destination
    }.map(\.connection)
}

/// Data packets the node received for the test peer.
private func packetsToPeer(_ node: FakeNode) -> [Packet] {
    node.parsed(.data).map(\.packet).filter { $0.destinationHash == PeerFactory.destination }
}

/// An engine on a new fake node, with the test peer known.
private struct PacingHarness {
    let node: FakeNode
    let server: ServerEndpoint
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts a fake node and an engine connected to it.
    static func start(configuration: EngineConfiguration, node existing: FakeNode? = nil, port existingPort: UInt16? = nil) async throws -> PacingHarness {
        let node = try existing ?? FakeNode()
        let port: UInt16
        if let existingPort {
            port = existingPort
        } else {
            port = try await node.start()
        }
        let server = ServerEndpoint(id: LXMFMessengerEngine.singleServerID, endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        let events = EventLog(engine.events())
        return PacingHarness(node: node, server: server, engine: engine, events: events)
    }

    /// Starts the engine with the test peer known.
    func connect() async throws {
        await engine.start(servers: [server], displayName: "Pacing", knownPeers: [try PeerFactory.announce()])
    }
}

@Suite("Pacing across stops and launches", .serialized)
struct PacingPersistenceTests {
    @Test("Stopping and resuming keeps waiting messages waiting: no path request or transmission per resume")
    func suspendResumeKeepsPacing() async throws {
        // Timeouts far longer than the test, however slowly a loaded machine runs the cycles:
        // any repeat must come from a resume, not from a timeout that ran out.
        var configuration = testConfiguration()
        configuration.deliveryWindow = 3600
        configuration.pathTimeout = 600
        configuration.pathRequestRetryTimes = [600, 3 * 600]
        configuration.pathRequestBackoff = 4 * 600
        configuration.pathRequestGate = 600
        configuration.proofTimeout = 600
        let harness = try await PacingHarness.start(configuration: configuration)
        try await harness.connect()
        #expect(await eventually { harness.node.connections == 1 })
        let unknown = Data(repeating: 0x4C, count: 16)
        let waiting = UUID()
        let direct = UUID()
        let sentAt = Date()
        await harness.engine.send(id: waiting, to: unknown, content: "Ciao", sentAt: sentAt, retryUntil: nil)
        await harness.engine.send(id: direct, to: PeerFactory.destination, content: "Hello", sentAt: sentAt, retryUntil: nil)
        #expect(await eventually { pathRequests(harness.node, for: unknown) == [1] && packetsToPeer(harness.node).count == 1 })

        // Five suspend and resume cycles, as the app does in the background and back.
        for cycle in 2 ... 6 {
            await harness.engine.stop()
            try await harness.connect()
            await harness.engine.resume(id: waiting, to: unknown, content: "Ciao", sentAt: sentAt, retryUntil: nil, lastAttemptAt: nil)
            await harness.engine.resume(
                id: direct, to: PeerFactory.destination, content: "Hello", sentAt: sentAt, retryUntil: nil, lastAttemptAt: nil
            )
            #expect(await eventually { harness.node.connections == cycle })
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(pathRequests(harness.node, for: unknown) == [1], "the path request is not repeated per resume")
        #expect(packetsToPeer(harness.node).count == 1, "the message is not transmitted again per resume")
        #expect(harness.events.outbound(waiting).last == .waitingForPath)

        // The proof of the first transmission still delivers the resumed message.
        let packet = try #require(packetsToPeer(harness.node).first)
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(direct).contains { if case .delivered = $0 { true } else { false } } })
        await harness.engine.stop()
        harness.node.stop()
    }

    @Test("A message resumed after a relaunch waits for its retry delay after its last attempt")
    func relaunchWaitsForRetryDelay() async throws {
        var configuration = testConfiguration()
        configuration.deliveryWindow = 3600
        configuration.retryInterval = 1.5
        let harness = try await PacingHarness.start(configuration: configuration)
        try await harness.connect()
        #expect(await eventually { harness.node.connections == 1 })
        let unknown = Data(repeating: 0x4D, count: 16)
        let id = UUID()
        let attempted = Date()
        await harness.engine.resume(
            id: id, to: unknown, content: "Ciao", sentAt: attempted.addingTimeInterval(-1), retryUntil: nil, lastAttemptAt: attempted
        )
        #expect(await eventually { pathRequests(harness.node, for: unknown).count == 1 })
        // No path request right after the relaunch: the first one leaves a retry interval after
        // the last attempt (read from when the node received it, which no load can bring forward).
        let requested = try #require(harness.node.timedPackets(.data).first {
            $0.packet.destinationHash == PathRequest.controlDestinationHash
                && PathRequest(data: $0.packet.data)?.destinationHash == unknown
        }?.time)
        #expect(requested.timeIntervalSince(attempted) >= 1.3)

        // Never attempted: it starts at once.
        let fresh = UUID()
        let other = Data(repeating: 0x4E, count: 16)
        await harness.engine.resume(id: fresh, to: other, content: "Hi", sentAt: Date(), retryUntil: nil, lastAttemptAt: nil)
        #expect(await eventually { pathRequests(harness.node, for: other).count == 1 })
        await harness.engine.stop()
        harness.node.stop()
    }

    @Test("A relaunch within the announce gap announces when the gap ends; other identities are ignored")
    func relaunchKeepsAnnounceGap() async throws {
        var configuration = testConfiguration()
        configuration.reconnectAnnounceGap = 2
        let first = try await PacingHarness.start(configuration: configuration)
        try await first.connect()
        #expect(await eventually { first.node.parsed(.announce).count == 1 })
        #expect(await eventually { first.events.all.contains { if case .pacing(let p) = $0 { p.lastAnnounce != nil } else { false } } })
        let saved = await first.engine.currentPacing()
        let key = EnginePacing.key(for: first.server.endpoint)
        #expect(saved.identity == first.engine.ownDestination)
        #expect(saved.announces[key] != nil)
        await first.engine.stop()

        // The app is opened again: a new engine with the saved state.
        let port = first.server.endpoint.port
        let second = try await PacingHarness.start(configuration: configuration, node: first.node, port: port)
        await second.engine.restorePacing(EnginePacing(identity: Data(repeating: 1, count: 16), announces: [key: .distantFuture]))
        #expect(await second.engine.currentPacing().announces.isEmpty)
        await second.engine.restorePacing(saved)
        try await second.connect()
        #expect(await eventually { first.node.connections == 2 })
        #expect(await eventually { first.node.parsed(.announce).count == 2 })
        // No announce within the gap after a relaunch: the second one leaves the gap after the
        // saved announce (read from when the node received it, which no load can bring forward).
        let lastAnnounce = try #require(saved.announces[key])
        let announced = try #require(first.node.timedPackets(.announce).last?.time)
        #expect(announced.timeIntervalSince(lastAnnounce) >= 2, "no announce within the gap after a relaunch")
        await second.engine.stop()
        first.node.stop()
    }

    @Test("The reconnect gap follows the announce interval unless set")
    func reconnectGapFollowsInterval() {
        var configuration = EngineConfiguration()
        #expect(configuration.reconnectAnnounceGap == nil)
        #expect(configuration.effectiveReconnectAnnounceGap == AnnounceSchedule.defaultInterval)
        #expect(configuration.effectiveReconnectAnnounceGap == 900)
        configuration.announceInterval = 1800
        #expect(configuration.effectiveReconnectAnnounceGap == 1800, "a user-set interval moves the gap too")
        configuration.announceInterval = 0
        #expect(configuration.effectiveReconnectAnnounceGap == AnnounceSchedule.minimumInterval, "no periodic announces still paces relaunches")
        configuration.reconnectAnnounceGap = 0
        #expect(configuration.effectiveReconnectAnnounceGap == 0, "zero announces after every connect")
        configuration.reconnectAnnounceGap = 120
        configuration.announceInterval = 1800
        #expect(configuration.effectiveReconnectAnnounceGap == 120)
    }

    @Test("A relaunch with the default gap waits the announce interval; a new server announces at once")
    func relaunchWaitsAnnounceInterval() async throws {
        var configuration = testConfiguration()
        configuration.reconnectAnnounceGap = nil
        configuration.announceInterval = 2.5
        let first = try await PacingHarness.start(configuration: configuration)
        try await first.connect()
        // Never announced on this server: the first announce comes after `announceDelay`.
        #expect(await eventually { first.node.parsed(.announce).count == 1 })
        #expect(await eventually { first.events.all.contains { if case .pacing(let p) = $0 { p.lastAnnounce != nil } else { false } } })
        let saved = await first.engine.currentPacing()
        let key = EnginePacing.key(for: first.server.endpoint)
        let lastAnnounce = try #require(saved.announces[key])
        await first.engine.stop()

        let second = try await PacingHarness.start(configuration: configuration, node: first.node, port: first.server.endpoint.port)
        await second.engine.restorePacing(saved)
        try await second.connect()
        #expect(await eventually { first.node.connections == 2 })
        #expect(await eventually { first.node.parsed(.announce).count >= 2 })
        let announced = try #require(first.node.timedPackets(.announce).dropFirst().first?.time)
        #expect(announced.timeIntervalSince(lastAnnounce) >= 2.5, "the relaunch waits the full announce interval")
        await second.engine.stop()
        first.node.stop()
    }

    @Test("The announce times per server survive a save and a reopen of the store")
    func announceTimesRoundTripThroughStore() throws {
        let directory = try TemporaryDirectory()
        let announcedAt = Date(timeIntervalSince1970: 1_800_000_000.25)
        let key = EnginePacing.key(for: NodeEndpoint(host: "rns.example", port: 4242))
        let pacing = EnginePacing(identity: Data(repeating: 0x3C, count: 16), announces: [key: announcedAt])
        let store = try MessengerStore(directory: directory.url)
        store.updateEnginePacing(pacing)
        try store.flush()
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.enginePacing == pacing)
        #expect(reopened.enginePacing?.announces[key] == announcedAt)
    }

    @Test("A server that connects shortly after another gets the same announce")
    func lateServerGetsSameAnnounce() async throws {
        let first = try FakeNode()
        let second = try FakeNode()
        let one = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await first.start()))
        let two = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await second.start()))
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        await engine.start(servers: [one], displayName: "Late", knownPeers: [])
        #expect(await eventually { first.parsed(.announce).count == 1 })
        // The second server comes half a second later, in another tick.
        try await Task.sleep(for: .milliseconds(500))
        await engine.updateServers([one, two])
        #expect(await eventually { second.parsed(.announce).count == 1 })
        let a = try Announce(packet: try #require(first.parsed(.announce).first?.packet))
        let b = try Announce(packet: try #require(second.parsed(.announce).first?.packet))
        #expect(a.randomHash == b.randomHash, "one announce, not two")
        // Announce now is a new announce on both, never the same packet twice on one server.
        await engine.announce()
        #expect(await eventually { first.parsed(.announce).count == 2 && second.parsed(.announce).count == 2 })
        let again = try Announce(packet: try #require(first.parsed(.announce).last?.packet))
        #expect(again.randomHash != a.randomHash)
        _ = events
        await engine.stop()
        first.stop()
        second.stop()
    }

    @Test("Relay back-offs and the last automatic check come back after a relaunch")
    func relayBackoffsRestored() async throws {
        let harness = try await PacingHarness.start(configuration: testConfiguration())
        let node = Data(repeating: 0x7A, count: 16)
        let failedAt = Date(timeIntervalSinceNow: -30)
        let checkedAt = Date(timeIntervalSinceNow: -10)
        let saved = EnginePacing(
            identity: harness.engine.ownDestination,
            relayBackoffs: [EnginePacing.RelayBackoff(node: node, failures: 3, lastFailure: failedAt)],
            lastAutomaticInboxCheck: checkedAt
        )
        await harness.engine.restorePacing(saved)
        let restored = await harness.engine.currentPacing()
        #expect(restored.relayBackoffs.count == 1)
        #expect(restored.relayBackoffs.first?.failures == 3)
        #expect(restored.relayBackoffs.first.map { abs($0.lastFailure.timeIntervalSince(failedAt)) < 0.001 } == true)
        #expect(restored.lastAutomaticInboxCheck.map { abs($0.timeIntervalSince(checkedAt)) < 0.001 } == true)
        // An older saved failure does not replace a newer one.
        await harness.engine.restorePacing(EnginePacing(
            identity: harness.engine.ownDestination,
            relayBackoffs: [EnginePacing.RelayBackoff(node: node, failures: 1, lastFailure: failedAt.addingTimeInterval(-60))]
        ))
        #expect(await harness.engine.currentPacing().relayBackoffs.first?.failures == 3)
        harness.node.stop()
    }
}
