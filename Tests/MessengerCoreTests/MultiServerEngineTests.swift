// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// An engine connected to two fake nodes at once.
private struct TwoServers {
    let first: FakeNode
    let second: FakeNode
    let servers: [ServerEndpoint]
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts two fake nodes and an engine that uses both.
    static func start(configuration: EngineConfiguration = testConfiguration()) async throws -> TwoServers {
        let first = try FakeNode()
        let second = try FakeNode()
        let servers = [
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await first.start())),
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await second.start())),
        ]
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration
        )
        let events = EventLog(engine.events())
        await engine.start(servers: servers, displayName: "Two servers", knownPeers: [])
        return TwoServers(first: first, second: second, servers: servers, engine: engine, events: events)
    }

    /// Waits until both servers are connected.
    func waitConnected() async {
        #expect(await eventually { connected(servers[0].id) && connected(servers[1].id) })
        #expect(await eventually { first.connections >= 1 && second.connections >= 1 })
    }

    /// Whether the latest status of a server is connected.
    func connected(_ id: UUID) -> Bool {
        latestStatus(id) == .connected
    }

    /// The latest status reported for a server.
    func latestStatus(_ id: UUID) -> ConnectionStatus? {
        events.all.compactMap { event -> ConnectionStatus? in
            if case .serverStatus(let server, let status) = event, server == id { return status }
            return nil
        }.last
    }

    /// The servers on which an announce of `destination` was reported as heard.
    func heard(_ destination: Data) -> [UUID] {
        events.all.compactMap { event -> UUID? in
            if case .heard(let heard, let server, _) = event, heard == destination { return server }
            return nil
        }
    }

    /// Stops the engine and both nodes.
    func finish() async {
        await engine.stop()
        first.stop()
        second.stop()
    }
}

/// An announce as a transport node with `transportID` rebroadcasts it: HEADER_2, one hop.
private func relayed(_ announce: Data, via transportID: Data) -> Data {
    var raw = Data([announce[0] | 0x40 | 0x10, 1])
    raw.append(transportID)
    raw.append(announce.dropFirst(2))
    return raw
}

/// Transport ID of the second fake node.
private let secondTransportID = Data(repeating: 0xB2, count: 16)

/// Whether a parsed packet is a path request for `destination`.
private func isPathRequest(_ packet: Packet, for destination: Data) -> Bool {
    packet.destinationHash == PathRequest.controlDestinationHash && PathRequest(data: packet.data)?.destinationHash == destination
}

/// The statuses reported for one server, in order.
private func serverStatuses(_ events: EventLog, _ id: UUID) -> [ConnectionStatus] {
    events.all.compactMap { event -> ConnectionStatus? in
        if case .serverStatus(let server, let status) = event, server == id { return status }
        return nil
    }
}

@Suite("Messaging engine with several servers", .serialized)
struct MultiServerEngineTests {
    @Test("Connects to both servers, reports each, and sends both the same announce")
    func connectsAndAnnouncesOnBoth() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        #expect(harness.events.connection.last == .connected)
        #expect(await eventually { harness.first.parsed(.announce).count == 1 && harness.second.parsed(.announce).count == 1 })
        let one = try Announce(packet: try #require(harness.first.parsed(.announce).first?.packet))
        let two = try Announce(packet: try #require(harness.second.parsed(.announce).first?.packet))
        #expect(one.randomHash == two.randomHash, "one announce, not two")
        await harness.finish()
    }

    @Test("Announce now goes to every server, within the nodes' rate limit")
    func announceRateLimit() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        #expect(await eventually { harness.first.parsed(.announce).count == 1 && harness.second.parsed(.announce).count == 1 })
        // The engine keeps one record for every server (the servers may share a backbone, where
        // each node counts every announce): the first announce, then `grace` more within the
        // target interval, in total. When the two servers connected far enough apart to get
        // their first announces separately (a loaded machine makes that likely), the second one
        // already used one of the `grace`.
        let ownDestination = TestKeys.engine.destinationHash(for: .lxmfDelivery)
        let keys = harness.servers.map { EnginePacing.key(for: $0.endpoint) }
        // From the pacing the engine reported once both first announces were recorded.
        let firstViolations: @Sendable () -> Int? = {
            harness.events.all.compactMap { event -> Int? in
                guard case .pacing(let pacing) = event, keys.allSatisfy({ pacing.announces[$0] != nil }) else { return nil }
                return pacing.announceRates?.record(for: ownDestination, on: InterfaceRouter.sharedAnnounceInterface)?.violations
            }.first
        }
        #expect(await eventually { firstViolations() != nil })
        let separate = try #require(firstViolations())
        #expect(separate <= 1, "at most one extra announce for the second server")
        let allowed = 1 + AnnounceSchedule.referenceRateGrace - separate
        // Each request waits for the announce before it: requests made while one is still on
        // its way (which a loaded machine makes likely) are one announce.
        for count in 2 ... max(2, allowed) {
            await harness.engine.announce()
            #expect(await eventually { harness.first.parsed(.announce).count == count && harness.second.parsed(.announce).count == count })
        }
        // Beyond the limit, nothing more.
        for _ in 0 ..< 3 {
            await harness.engine.announce()
            try await Task.sleep(for: .milliseconds(30))
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.first.parsed(.announce).count == allowed)
        #expect(harness.second.parsed(.announce).count == allowed)
        await harness.finish()
    }

    @Test("An announce heard on both servers is one peer, heard on both")
    func duplicateAnnounce() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let announce = try PeerFactory.announce(name: "Twice")
        harness.first.send(relayed(announce, via: TestKeys.nodeTransportID))
        harness.second.send(relayed(announce, via: secondTransportID))
        #expect(await eventually { Set(harness.heard(PeerFactory.destination)).count == 2 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(harness.events.peers.count == 1)
        // The copy says nothing new: the contact counts from the first one on both.
        let times = harness.events.all.compactMap { if case .heard(PeerFactory.destination, _, let at) = $0 { at } else { nil } }
        #expect(Set(times) == [try #require(harness.events.peers.first).heardAt])
        await harness.finish()
    }

    @Test("A message goes only to the server that knows the path, with that server's next hop")
    func routesByPath() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        harness.second.send(relayed(try PeerFactory.announce(), via: secondTransportID))
        #expect(await eventually { !harness.events.peers.isEmpty })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Through the second server")
        #expect(await eventually { messagesToPeer(harness.second).count == 1 })
        let packet = try #require(messagesToPeer(harness.second).first)
        #expect(packet.headerType == .header2)
        #expect(packet.transportID == secondTransportID)
        try await Task.sleep(for: .milliseconds(200))
        #expect(messagesToPeer(harness.first).isEmpty)
        harness.second.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        await harness.finish()
    }

    @Test("An unknown recipient gets a path request on every server; the answer picks the server")
    func pathRequestOnAll() async throws {
        // The message waits for its path far longer than the test can take, however slowly
        // the stamps of the path requests are made on a loaded machine.
        var configuration = testConfiguration()
        configuration.pathTimeout = 60
        configuration.pathRequestRetryTimes = [60, 3 * 60]
        configuration.pathRequestBackoff = 4 * 60
        configuration.pathRequestGate = 60
        let harness = try await TwoServers.start(configuration: configuration)
        await harness.waitConnected()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Who has a path?")
        #expect(await eventually {
            harness.first.parsed(.data).contains { isPathRequest($0.packet, for: PeerFactory.destination) }
                && harness.second.parsed(.data).contains { isPathRequest($0.packet, for: PeerFactory.destination) }
        })
        harness.first.send(relayed(try PeerFactory.announce(), via: TestKeys.nodeTransportID))
        #expect(await eventually { messagesToPeer(harness.first).count == 1 })
        #expect(messagesToPeer(harness.second).isEmpty)
        #expect(messagesToPeer(harness.first).first?.transportID == TestKeys.nodeTransportID)
        await harness.finish()
    }

    @Test("A message heard through both servers is reported once and proved once, on the first")
    func duplicateMessage() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let message = try PeerFactory.message("Twice through the network")
        harness.first.send(message.packet)
        #expect(await eventually { harness.events.received.count == 1 })
        harness.second.send(message.packet)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.events.received.count == 1)
        #expect(harness.first.parsed(.proof).count == 1)
        #expect(harness.second.parsed(.proof).isEmpty)
        await harness.finish()
    }

    @Test("A link opened through one server stays on it")
    func linkBoundToServer() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let agent = try await InitiatorAgent(node: harness.second)
        #expect(await eventually(timeout: 15) { agent.isActive })
        #expect(!harness.second.parsed(.proof).isEmpty)
        #expect(harness.first.parsed(.proof).isEmpty)
        await harness.finish()
    }

    @Test("One server unreachable: connected overall, statuses differ, and the other is not held back")
    func oneUnreachable() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let closed = try FakeNode()
        let closedPort = try await closed.start()
        closed.stop()
        let up = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let down = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: closedPort))
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        await engine.start(servers: [down, up], displayName: "One down", knownPeers: [])
        #expect(await eventually { serverStatuses(events, up.id).last == .connected })
        #expect(await eventually {
            serverStatuses(events, down.id).filter { if case .waitingToReconnect = $0 { return true } else { return false } }.count >= 2
        })
        #expect(events.connection.last == .connected)
        #expect(node.connections == 1, "the failing server's retries do not touch the other")
        await engine.stop()
        node.stop()
    }

    @Test("Servers can be added and removed at runtime without touching the others")
    func updateServers() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let third = try FakeNode()
        let thirdServer = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await third.start()))

        await harness.engine.updateServers([harness.servers[0], thirdServer])
        #expect(await eventually { harness.connected(thirdServer.id) })
        #expect(await eventually { harness.latestStatus(harness.servers[1].id) == .disconnected })
        #expect(harness.first.connections == 1, "the first server kept its connection")
        #expect(harness.events.connection.last == .connected)
        #expect(await eventually { third.parsed(.announce).count == 1 })

        await harness.engine.stop()
        #expect(await eventually {
            harness.latestStatus(harness.servers[0].id) == .disconnected && harness.latestStatus(thirdServer.id) == .disconnected
        })
        harness.first.stop()
        harness.second.stop()
        third.stop()
    }

    @Test("A single server behaves as before: one status, the same as the combined one")
    func singleServer() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Single", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        let perServer = serverStatuses(events, LXMFMessengerEngine.singleServerID)
        #expect(perServer == [.connecting, .connected])
        #expect(events.connection == [.connecting, .connected])
        await engine.stop()
        node.stop()
    }
}

/// The hop count of the path the Delivery path screen shows, or nil without a path.
private func shownHops(_ harness: TwoServers) async -> Int? {
    if case .known(let hops) = await harness.engine.deliveryPath(to: PeerFactory.destination) { return hops }
    return nil
}

/// Waits until `condition`, an asynchronous one, holds.
private func eventuallyAsync(timeout: TimeInterval = 5, _ condition: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

/// `announce` as heard `hops` hops away through `transportID`.
private func relayed(_ announce: Data, via transportID: Data, hops: UInt8) -> Data {
    var raw = relayed(announce, via: transportID)
    raw[raw.startIndex + 1] = hops
    return raw
}

@Suite("Paths with several servers", .serialized)
struct MultiServerPathTests {
    @Test("A server that repeats the contact's last announce after a reconnection gives a path again")
    func sameAnnounceAfterReconnect() async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let announce = try PeerFactory.announce()
        harness.first.send(relayed(announce, via: TestKeys.nodeTransportID))
        #expect(await eventuallyAsync { await shownHops(harness) == 2 })
        let connections = harness.first.connections
        harness.first.dropClient()
        #expect(await eventually { harness.first.connections > connections && harness.connected(harness.servers[0].id) })
        #expect(await shownHops(harness) == nil)
        harness.first.send(relayed(announce, via: TestKeys.nodeTransportID))
        #expect(await eventuallyAsync { await shownHops(harness) == 2 })
        await harness.finish()
    }

    @Test("When the path's server goes away, the path through the other server is used", arguments: [UInt8(1), 4])
    func otherServerTakesOver(hopsOnFirst: UInt8) async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let announce = try PeerFactory.announce()
        harness.second.send(relayed(announce, via: secondTransportID, hops: 2))
        #expect(await eventuallyAsync { await shownHops(harness) == 3 })
        harness.first.send(relayed(announce, via: TestKeys.nodeTransportID, hops: hopsOnFirst))
        #expect(await eventually { Set(harness.heard(PeerFactory.destination)).count == 2 })
        await harness.engine.updateServers([harness.servers[0]])
        #expect(await eventuallyAsync { await shownHops(harness) == Int(hopsOnFirst) + 1 })
        await harness.finish()
    }

    @Test("While the path's server is offline, the same announce on the other server gives a path", arguments: [UInt8(1), 4])
    func sameAnnounceWhileOffline(hopsOnFirst: UInt8) async throws {
        let harness = try await TwoServers.start()
        await harness.waitConnected()
        let announce = try PeerFactory.announce()
        harness.second.send(relayed(announce, via: secondTransportID, hops: 2))
        #expect(await eventuallyAsync { await shownHops(harness) == 3 })
        harness.second.stop()
        #expect(await eventually { !harness.connected(harness.servers[1].id) })
        harness.first.send(relayed(announce, via: TestKeys.nodeTransportID, hops: hopsOnFirst))
        #expect(await eventuallyAsync { await shownHops(harness) == Int(hopsOnFirst) + 1 })
        await harness.finish()
    }
}
