// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing
import os

/// An engine connected to a fake node, with its events collected.
private struct Harness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    let port: UInt16

    /// Starts a fake node and an engine that connects to it.
    static func start(
        configuration: EngineConfiguration = testConfiguration(),
        knownPeers: [Data] = [],
        displayName: String = "Engine test"
    ) async throws -> Harness {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: displayName, knownPeers: knownPeers)
        return Harness(node: node, engine: engine, events: events, port: port)
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }

    /// Waits until the engine is connected and the peer announce has been delivered to it.
    func connectAndAnnouncePeer() async throws {
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
    }
}

/// The `retryAt` times of the `.waitingToReconnect` states reported so far, in order.
private func retryTimes(_ events: EventLog) -> [Date] {
    events.connection.compactMap { state in
        if case .waitingToReconnect(let retryAt, _) = state { return retryAt }
        return nil
    }
}

/// Whether a parsed packet is a path request for `destination`.
private func isPathRequest(_ packet: Packet, for destination: Data) -> Bool {
    packet.destinationHash == PathRequest.controlDestinationHash && PathRequest(data: packet.data)?.destinationHash == destination
}

@Suite("Messaging engine", .serialized)
struct EngineTests {
    @Test("The own destination and the content limit")
    func basics() {
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp)
        #expect(engine.ownDestination == TestKeys.engine.destinationHash(for: .lxmfDelivery))
        // Longer messages go over a link or through a relay, up to the app's limit.
        #expect(engine.maximumContentLength == MessageLimits.maximumContentLength)
        // What fits one HEADER_2 packet with a message stamp: 254 bytes with LXMF 1.3.2 parameters.
        #expect(LXMFMessengerEngine.opportunisticContentLimit() == 254)
    }

    @Test("Reconnects with backoff after the node closes the connection")
    func reconnects() async throws {
        let harness = try await Harness.start()
        #expect(await eventually { harness.events.connectedCount == 1 })
        harness.node.dropClient()
        #expect(await eventually { harness.events.connectedCount == 2 })
        let states = harness.events.connection
        #expect(states.first == .connecting)
        let waiting = states.compactMap { state -> (Date, String)? in
            if case .waitingToReconnect(let retryAt, let reason) = state { return (retryAt, reason) }
            return nil
        }
        #expect(waiting.count == 1)
        if let (retryAt, _) = waiting.first {
            // 0.2 s plus or minus 20 % jitter.
            #expect(retryAt.timeIntervalSinceNow < 0.5)
        }
        // The engine can report the connection before the node's listener has taken it.
        #expect(await eventually { harness.node.connections == 2 })
        await harness.finish()
        #expect(await eventually { harness.events.connection.last == .disconnected })
    }

    @Test("Backoff doubles up to the maximum and resets")
    func backoffSequence() async throws {
        // The engine computes `retryAt` as `now() + delay`. With a clock that only moves when the
        // test moves it, every delay is read back exactly, whatever the load of the machine.
        let clock = ManualClock()
        var configuration = testConfiguration()
        configuration.reconnectInitialDelay = 0.1
        configuration.reconnectMaximumDelay = 0.4
        configuration.reconnectJitter = 0

        // Nothing listens on this port: every attempt fails at once.
        let closed = try FakeNode()
        let closedPort = try await closed.start()
        closed.stop()
        try await Task.sleep(for: .milliseconds(100))
        let failing = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
        let failingEvents = EventLog(failing.events())
        await failing.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: closedPort), displayName: "x", knownPeers: [])
        #expect(await eventually { retryTimes(failingEvents).count >= 5 })
        await failing.stop()
        // The delays double from the first one, then stay at the maximum.
        let failed = retryTimes(failingEvents).map { $0.timeIntervalSince(clock.now()) }
        #expect(failed.count >= 5)
        #expect(zip(failed, [0.1, 0.2, 0.4, 0.4, 0.4]).allSatisfy { abs($0 - $1) < 1e-6 }, "delays \(failed)")

        // Connections that end at once count as failures too; one that lasted
        // `stableConnectionDuration` starts again from the first delay.
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "x", knownPeers: [])
        var delays: [Double] = []
        for connection in 1 ... 3 {
            #expect(await eventually { events.connectedCount == connection && node.connections == connection })
            if connection == 3 {
                // In steps below 5 s: one jump would count as a suspension, which skips the delay.
                for _ in 0 ..< 10 {
                    await clock.step(by: configuration.stableConnectionDuration / 10)
                }
            }
            node.dropClient()
            #expect(await eventually { retryTimes(events).count == connection })
            // The clock stands still until the next advance: the delay is the distance to it.
            if let retryAt = retryTimes(events).last {
                delays.append(retryAt.timeIntervalSince(clock.now()))
            }
        }
        #expect(await eventually { events.connectedCount == 4 })
        await engine.stop()
        node.stop()
        #expect(delays.count == 3)
        #expect(zip(delays, [0.1, 0.2, 0.1]).allSatisfy { abs($0 - $1) < 1e-6 }, "delays \(delays)")
    }

    @Test("A node that goes silent after sending keepalives is reconnected")
    func silentNodeIsReconnected() async throws {
        var configuration = testConfiguration()
        configuration.silenceTimeout = 0.6
        let harness = try await Harness.start(configuration: configuration)
        #expect(await eventually { harness.events.connectedCount == 1 })
        // A node that never sent a keepalive is not judged by its silence (Python nodes send none).
        try await Task.sleep(for: .seconds(1))
        #expect(harness.events.connectedCount == 1)
        // RGNode-like: one keepalive, then nothing at all, the TCP connection still open.
        harness.node.sendKeepalive()
        #expect(await eventually { harness.events.connectedCount == 2 })
        let reasons = harness.events.connection.compactMap { state -> String? in
            if case .waitingToReconnect(_, let reason) = state { return reason }
            return nil
        }
        #expect(reasons.count == 1)
        #expect(reasons.first?.hasPrefix("No data from the node") == true)
        // The new connection announces again.
        #expect(await eventually {
            Set(harness.node.parsed(.announce).map(\.connection)).isSuperset(of: [1, 2])
        })
        await harness.finish()
    }

    @Test("Announces on every connect, with the stamp, the name, and link cost 3.25")
    func announcesOnConnect() async throws {
        let harness = try await Harness.start(displayName: "Engine ✓")
        #expect(await eventually { harness.node.parsed(.announce).count == 1 })
        let packet = try #require(harness.node.parsed(.announce).first?.packet)
        let announce = try Announce(packet: packet)
        #expect(announce.destinationHash == harness.engine.ownDestination)
        #expect(announce.isAcceptedByDefaultNode)
        #expect(announce.displayName == "Engine ✓")
        #expect(announce.aspect == .lxmfDelivery)
        #expect(announce.destinationStamp?.linkCost == 3.25)
        #expect(packet.hops == 0 && packet.headerType == .header1)

        // announce() sends another one at once, with a new random hash.
        await harness.engine.setDisplayName("Renamed")
        await harness.engine.announce()
        #expect(await eventually { harness.node.parsed(.announce).count == 2 })
        let second = try Announce(packet: try #require(harness.node.parsed(.announce).last?.packet))
        #expect(second.displayName == "Renamed")
        #expect(second.randomHash != announce.randomHash)

        // After a reconnect, a new announce.
        harness.node.dropClient()
        #expect(await eventually { harness.node.parsed(.announce).contains { $0.connection == 2 } })
        await harness.finish()
    }

    @Test("Generates the announce stamp when none is given")
    func generatesStamp() async throws {
        var configuration = testConfiguration()
        // 23.5 needs few hash attempts, so the test stays fast without optimizations; the stamp
        // is still checked against 23.5.
        configuration.announceStampValue = 23.5
        let engine = LXMFMessengerEngine(identity: Identity(), configuration: configuration)
        #expect(await engine.announceStamp() == nil)
        let node = try FakeNode()
        let port = try await node.start()
        // The search fills every core for 2^23.5 hashes on average, sometimes several times as
        // many, and a debug build is slow: up to minutes. Started from a utility task, the
        // stamp task inherits that priority, so the tests running in parallel, whose link
        // and proof timeouts are short, keep the thread pool. Nothing awaits the start task,
        // so its priority is never raised.
        Task.detached(priority: .utility) {
            await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "x", knownPeers: [])
        }
        // The search time is exponentially distributed: the deadline only catches a search
        // that never ends.
        let deadline = Date().addingTimeInterval(600)
        while await engine.announceStamp() == nil, Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let stamp = try #require(await engine.announceStamp())
        #expect(stamp.count == Stamp.length)
        #expect(await eventually { node.parsed(.announce).count == 1 })
        let announce = try Announce(packet: try #require(node.parsed(.announce).first?.packet))
        #expect(announce.isAcceptedByDefaultNode)
        await engine.stop()
        node.stop()
    }

    @Test("A seeded peer is reported; invalid and own announces are not")
    func seededPeers() async throws {
        let peer = try PeerFactory.announce(emitted: Date(timeIntervalSinceNow: -3600))
        var tampered = peer
        tampered[tampered.count - 30] ^= 0x01
        let harness = try await Harness.start(
            knownPeers: [Data([1, 2, 3]), tampered, try PeerFactory.ownAnnounce(), peer]
        )
        #expect(await eventually { harness.events.peers.count == 1 })
        try await Task.sleep(for: .milliseconds(200))
        let peers = harness.events.peers
        #expect(peers.count == 1)
        let first = try #require(peers.first)
        #expect(first.destination == PeerFactory.destination)
        #expect(first.displayName == "Peer")
        #expect(first.identityHash == TestKeys.peer.hash)
        #expect(first.rawPacket == peer)
        #expect(first.hops == 1)
        #expect(abs(first.heardAt.timeIntervalSinceNow + 3600) < 5)
        await harness.finish()
    }

    @Test("A received peer announce is reported; copies and our own announce are not")
    func receivedPeers() async throws {
        let harness = try await Harness.start()
        #expect(await eventually { harness.events.connectedCount == 1 })
        let announce = PeerFactory.relayed(try PeerFactory.announce(name: "Relayed"))
        harness.node.send(announce)
        harness.node.send(announce)
        harness.node.send(PeerFactory.relayed(try PeerFactory.ownAnnounce()))
        #expect(await eventually { harness.events.peers.count == 1 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.events.peers.count == 1)
        let peer = try #require(harness.events.peers.first)
        #expect(peer.displayName == "Relayed")
        #expect(peer.hops == 2)
        #expect(peer.rawPacket == announce)
        // A new announce of the same peer (another random hash) is reported again.
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(name: "Renamed", emitted: Date().addingTimeInterval(2))))
        #expect(await eventually { harness.events.peers.count == 2 })
        #expect(harness.events.peers.last?.displayName == "Renamed")
        await harness.finish()
    }

    @Test("A message to a known peer is a valid packet and is delivered on a valid proof")
    func sendDelivered() async throws {
        let harness = try await Harness.start()
        try await harness.connectAndAnnouncePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Hello from the engine ✓")
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        let packet = try #require(messagesToPeer(harness.node).first)
        // More than one hop away: HEADER_2 through the node that relayed the announce.
        #expect(packet.headerType == .header2)
        #expect(packet.transportID == TestKeys.nodeTransportID)
        let opened = try LXMFOpportunisticReceive.open(
            try Packet(raw: Data([packet.raw[0] & 0x0F, 1]) + packet.raw.dropFirst(18)), identity: TestKeys.peer
        ).get()
        #expect(opened.packetHash == packet.packetHash)
        let message = try LXMFMessage.unpack(opened.lxmfData)
        #expect(message.contentText == "Hello from the engine ✓")
        #expect(message.sourceHash == harness.engine.ownDestination)
        #expect(message.signatureStatus(senderPublicKey: TestKeys.engine.publicKey) == .valid)
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })

        // A proof signed by someone else is refused; the peer's proof delivers.
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: Identity())))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!harness.events.outbound(id).contains(where: isDelivered))
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        let states = harness.events.outbound(id)
        #expect(states.first == .queued)
        #expect(states.count == 3)
        await harness.finish()
    }

    @Test("A recipient that requires a message stamp gets one, also at the single-packet limit")
    func stampedMessage() async throws {
        let harness = try await Harness.start()
        #expect(await eventually { harness.events.connectedCount == 1 })
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(stampCost: 6)))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        let content = String(repeating: "s", count: LXMFMessengerEngine.opportunisticContentLimit())
        await harness.engine.send(id: id, to: PeerFactory.destination, content: content)
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        let packet = try #require(messagesToPeer(harness.node).first)
        #expect(packet.raw.count <= Packet.mtu)
        let opened = try LXMFOpportunisticReceive.open(
            try Packet(raw: Data([packet.raw[0] & 0x0F, 1]) + packet.raw.dropFirst(18)), identity: TestKeys.peer
        ).get()
        let message = try LXMFMessage.unpack(opened.lxmfData)
        let stamp = try #require(message.stamp)
        #expect(LXMFMessage.stampValue(messageID: message.hash, stamp: stamp) >= 6)
        #expect(message.contentText == content)
        await harness.finish()
    }

    @Test("Without a proof the message is sent three times; with no relay it is not delivered, and a late proof delivers it")
    func failsAfterRetries() async throws {
        let harness = try await Harness.start()
        try await harness.connectAndAnnouncePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Nobody answers")
        #expect(await eventually { harness.events.outbound(id).contains(.relayFailed(.noRelay)) })
        let packets = messagesToPeer(harness.node)
        #expect(packets.count == 3)
        // Each transmission is encrypted again: three packet hashes, one message.
        #expect(Set(packets.map(\.packetHash)).count == 3)
        let hashes = try packets.map { packet in
            let opened = try LXMFOpportunisticReceive.open(
                try Packet(raw: Data([packet.raw[0] & 0x0F, 1]) + packet.raw.dropFirst(18)), identity: TestKeys.peer
            ).get()
            return try LXMFMessage.unpack(opened.lxmfData).hash
        }
        #expect(Set(hashes).count == 1)
        let states = harness.events.outbound(id)
        #expect(states.filter(isSent).count == 1)
        #expect(states.last == .relayFailed(.noRelay))
        // A late proof of any transmission still means the recipient has it.
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: packets[0].packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(messagesToPeer(harness.node).count == 3)
        await harness.finish()
    }

    @Test("Too long and empty messages fail at once")
    func rejectsContent() async throws {
        let harness = try await Harness.start()
        let tooLong = UUID()
        let empty = UUID()
        // 16 002 bytes: one over the limit.
        await harness.engine.send(id: tooLong, to: PeerFactory.destination, content: String(repeating: "é", count: 8001))
        await harness.engine.send(id: empty, to: PeerFactory.destination, content: "")
        #expect(await eventually { harness.events.outbound(empty).count == 2 })
        let longStates = harness.events.outbound(tooLong)
        #expect(longStates.count == 2)
        #expect(longStates.first == .queued)
        #expect(longStates.last.map(isFailed) == true)
        #expect(harness.events.outbound(empty).last.map(isFailed) == true)
        // Exactly the limit is accepted.
        let fits = UUID()
        await harness.engine.send(id: fits, to: PeerFactory.destination, content: String(repeating: "a", count: harness.engine.maximumContentLength))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!harness.events.outbound(fits).contains(where: isFailed))
        await harness.finish()
        #expect(await eventually { harness.events.outbound(fits).last.map(isFailed) == true })
    }

    @Test("An unknown recipient gets one path request, then the message goes when it announces")
    func pathRequestThenSend() async throws {
        // The messages wait for their path far longer than the test can take, however slowly
        // the stamp of the path request is made on a loaded machine.
        var configuration = testConfiguration()
        configuration.pathTimeout = 60
        configuration.pathRequestRetryTimes = [60, 3 * 60]
        configuration.pathRequestBackoff = 4 * 60
        configuration.pathRequestGate = 60
        let harness = try await Harness.start(configuration: configuration)
        #expect(await eventually { harness.events.connectedCount == 1 })
        let first = UUID()
        let second = UUID()
        await harness.engine.send(id: first, to: PeerFactory.destination, content: "Are you there?")
        await harness.engine.send(id: second, to: PeerFactory.destination, content: "Second")
        #expect(await eventually { harness.node.parsed(.data).contains { isPathRequest($0.packet, for: PeerFactory.destination) } })
        try await Task.sleep(for: .milliseconds(300))
        let requests = harness.node.parsed(.data).filter { isPathRequest($0.packet, for: PeerFactory.destination) }
        #expect(requests.count == 1)
        let requestPacket = try #require(requests.first).packet
        let request = try #require(PathRequest(data: requestPacket.data))
        #expect(request.destinationHash == PeerFactory.destination)
        #expect(request.isAcceptedByDefaultNode)
        #expect(request.transportID?.count == 16)
        #expect(harness.events.outbound(first) == [.queued, .waitingForPath])
        #expect(messagesToPeer(harness.node).isEmpty)

        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { messagesToPeer(harness.node).count == 2 })
        #expect(await eventually { harness.events.outbound(first).contains(where: isSent) })
        await harness.finish()
    }

    @Test("An unknown recipient that never announces fails after the path timeout")
    func pathTimeout() async throws {
        let harness = try await Harness.start()
        #expect(await eventually { harness.events.connectedCount == 1 })
        let id = UUID()
        await harness.engine.send(id: id, to: Data(repeating: 0x11, count: 16), content: "Into the void")
        #expect(await eventually { harness.events.outbound(id).contains(where: isFailed) })
        #expect(harness.node.parsed(.data).filter { isPathRequest($0.packet, for: Data(repeating: 0x11, count: 16)) }.count == 1)
        await harness.finish()
    }

    @Test("A message still waiting for a path asks again on the next connection")
    func pathRequestAgainAfterReconnect() async throws {
        var configuration = testConfiguration()
        configuration.pathTimeout = 10
        configuration.pathRequestRetryTimes = [10, 3 * 10]
        configuration.pathRequestBackoff = 4 * 10
        configuration.pathRequestGate = 10
        let harness = try await Harness.start(configuration: configuration)
        #expect(await eventually { harness.events.connectedCount == 1 })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Waiting")
        let isRequest: @Sendable ((connection: Int, packet: Packet)) -> Bool = {
            isPathRequest($0.packet, for: PeerFactory.destination)
        }
        #expect(await eventually { harness.node.parsed(.data).filter(isRequest).count == 1 })
        harness.node.dropClient()
        #expect(await eventually { harness.node.parsed(.data).filter(isRequest).map(\.connection) == [1, 2] })
        // Reported once, still pending.
        #expect(harness.events.outbound(id) == [.queued, .waitingForPath])
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        await harness.finish()
    }

    @Test("A message queued while disconnected is sent after the connection")
    func queuedWhileDisconnected() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        let id = UUID()
        await engine.send(id: id, to: PeerFactory.destination, content: "Written offline")
        #expect(await eventually { events.outbound(id) == [.queued] })
        await engine.start(
            endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "x",
            knownPeers: [try PeerFactory.announce()]
        )
        #expect(await eventually { messagesToPeer(node).count >= 1 })
        // The seeded route is from before this connection: the engine also asks once for a fresh path.
        #expect(await eventually {
            node.parsed(.data).contains { isPathRequest($0.packet, for: PeerFactory.destination) }
        })
        let packet = try #require(messagesToPeer(node).first)
        node.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { events.outbound(id).contains(where: isDelivered) })
        await engine.stop()
        node.stop()
    }

    @Test("After a reconnect a stale route is refreshed and the message sent again on it")
    func staleRouteAfterReconnect() async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 5
        configuration.freshRouteGrace = 0.3
        let harness = try await Harness.start(configuration: configuration)
        try await harness.connectAndAnnouncePeer()
        harness.node.dropClient()
        #expect(await eventually { harness.events.connectedCount == 2 })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "After the reboot")
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        #expect(await eventually {
            harness.node.parsed(.data).contains { $0.connection == 2 && isPathRequest($0.packet, for: PeerFactory.destination) }
        })
        // The node learns the path again and answers with the peer's announce.
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: Date().addingTimeInterval(5))))
        // After the short grace, long before the 5 s proof timeout ends.
        #expect(await eventually(timeout: 3) { messagesToPeer(harness.node).count == 2 })
        let second = try #require(messagesToPeer(harness.node).last)
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: second.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        await harness.finish()
    }

    @Test("Unanswered transmissions on an old route wait once for the recipient's next announce")
    func staleRouteWaitsForAnnounce() async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 0.3
        configuration.staleRouteWait = 5
        let harness = try await Harness.start(configuration: configuration)
        try await harness.connectAndAnnouncePeer()
        harness.node.dropClient()
        #expect(await eventually { harness.events.connectedCount == 2 })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "The node forgot you")
        // Three transmissions on the old route, no proof: the message waits instead of failing.
        #expect(await eventually { harness.events.outbound(id).last == .waitingForPath })
        #expect(messagesToPeer(harness.node).count == 3)
        #expect(!harness.events.outbound(id).contains(where: isFailed))
        // The recipient announces again: a new transmission on the fresh route, proved.
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: Date().addingTimeInterval(5))))
        #expect(await eventually { messagesToPeer(harness.node).count == 4 })
        let fresh = try #require(messagesToPeer(harness.node).last)
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: fresh.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        await harness.finish()
    }

    @Test("Stop fails the messages in progress")
    func stopFailsPending() async throws {
        let harness = try await Harness.start()
        try await harness.connectAndAnnouncePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Pending")
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        await harness.engine.stop()
        #expect(await eventually { harness.events.outbound(id).last.map(isFailed) == true })
        #expect(await eventually { harness.events.connection.last == .disconnected })
        // Stopped means stopped: no reconnect.
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.node.connections == 1)
        harness.node.stop()
    }

    @Test("An opportunistic message is proved, reported once, and its signature resolved later")
    func receivesOpportunistic() async throws {
        let harness = try await Harness.start()
        #expect(await eventually { harness.events.connectedCount == 1 })
        let (packet, hash) = try PeerFactory.message("Hi engine", timestamp: 1_796_900_000.5)
        harness.node.send(packet)
        harness.node.send(packet)
        #expect(await eventually { harness.events.received.count == 1 })
        let message = try #require(harness.events.received.first)
        #expect(message.messageHash == hash)
        #expect(message.content == "Hi engine")
        #expect(message.title == "")
        #expect(message.source == PeerFactory.destination)
        #expect(message.sentAt == Date(timeIntervalSince1970: 1_796_900_000.5))
        #expect(message.signature == .unknownSender)

        // One proof, signed by us, in the implicit form; the duplicate packet is not proved again.
        let parsed = try Packet(raw: packet)
        #expect(await eventually { harness.node.parsed(.proof).count == 1 })
        try await Task.sleep(for: .milliseconds(200))
        let proofs = harness.node.parsed(.proof).map(\.packet)
        #expect(proofs.count == 1)
        let proof = try #require(proofs.first)
        #expect(PacketProof.validate(proof, packetHash: parsed.packetHash, signerPublicKey: TestKeys.engine.publicKey) == .validImplicit)
        #expect(proof.headerType == .header1 && proof.destinationType == .single)

        // The same message in another packet (re-encrypted) is proved but not reported again.
        let again = try PeerFactory.message("Hi engine", timestamp: 1_796_900_000.5)
        #expect(again.hash == hash)
        harness.node.send(again.packet)
        #expect(await eventually { harness.node.parsed(.proof).count == 2 })

        // The sender announces: the signature is checked now.
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually {
            harness.events.all.contains(.signatureUpdated(messageHash: hash, signature: .valid))
        })
        // With the sender known, a new message is valid at once.
        let known = try PeerFactory.message("Second")
        harness.node.send(known.packet)
        #expect(await eventually { harness.events.received.count == 2 })
        #expect(harness.events.received.last?.signature == .valid)
        #expect(harness.events.received.count == 2)
        await harness.finish()
    }

    @Test("Garbage from the node never crashes the engine")
    func survivesGarbage() async throws {
        let harness = try await Harness.start()
        #expect(await eventually { harness.events.connectedCount == 1 })
        var generator = SystemRandomNumberGenerator()
        let ownDestination = harness.engine.ownDestination
        for index in 0 ..< 300 {
            let length = Int.random(in: 0 ... 200, using: &generator)
            var bytes = Data((0 ..< length).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            if index % 3 == 0, bytes.count > 19 {
                // Addressed to us, so that it reaches the decryption and the link responder.
                bytes[0] = UInt8(index % 4) & 0x03
                bytes.replaceSubrange(2 ..< 18, with: ownDestination)
            }
            harness.node.send(bytes)
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.events.received.isEmpty)
        #expect(harness.events.connectedCount == 1)
        // Still working.
        harness.node.send(try PeerFactory.message("Still alive").packet)
        #expect(await eventually { harness.events.received.count == 1 })
        await harness.finish()
    }
}
