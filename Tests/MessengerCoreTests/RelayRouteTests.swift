// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import RNSKit
import Testing

/// A single TCP server with a fixed propagation node. The server records the transport
/// address before the last hop removes it. No traffic leaves the test host.
private struct RelaySession: Sendable {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    let server: ServerEndpoint
    /// The engine's clock; nil when the engine reads the system clock.
    let clock: ManualClock?
    let destination = RelayFactory.destination(RelayKeys.north)
    static let gateway = Data(repeating: 0x71, count: 16)

    /// Starts either test identity with the relay announce from a previous connection.
    ///
    /// - Parameters:
    ///   - clock: The engine's clock; the system clock when nil.
    ///   - configure: Changes applied after the session's own settings.
    static func start(
        _ saved: Data, receiving: Bool = false, wait: TimeInterval = 10, handshake: TimeInterval = 10,
        clock: ManualClock? = nil, configure: (inout EngineConfiguration) -> Void = { _ in }
    ) async throws -> Self {
        var config = testConfiguration()
        config.pathRequestGate = 45
        config.linkPathWait = wait
        config.linkEstablishmentTimeout = handshake
        config.proofTimeout = 0.1
        config.retryInterval = 120
        config.automaticSyncInterval = 60
        configure(&config)
        let node = try FakeNode()
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let engine = LXMFMessengerEngine(
            identity: receiving ? TestKeys.peer : TestKeys.engine,
            announceStamp: receiving ? TestKeys.peerStamp : TestKeys.engineStamp,
            configuration: config, now: { clock?.now() ?? Date() }
        )
        let session = Self(node: node, engine: engine, events: EventLog(engine.events()), server: server, clock: clock)
        let contact = try receiving ? PeerFactory.ownAnnounce() : PeerFactory.announce()
        await engine.setRelayChoice(.specific(session.destination), previous: nil)
        await engine.start(servers: [server], displayName: "Test", knownPeers: [saved, PeerFactory.relayed(contact)])
        return session
    }

    /// The relay link requests in wire order.
    var links: [Packet] {
        node.parsed(.linkRequest).map(\.packet).filter { $0.destinationHash == destination }
    }

    /// The number of path requests for the selected relay.
    var requests: Int {
        node.parsed(.data).filter {
            $0.packet.destinationHash == PathRequest.controlDestinationHash &&
                PathRequest(data: $0.packet.data)?.destinationHash == destination
        }.count
    }

    /// Whether an inbox check ended without reaching the relay.
    var failed: Bool {
        events.inboxSync.contains { if case .relayUnreachable = $0 { return true }; return false }
    }

    /// The opportunistic copies of messages sent straight to the peer.
    var copies: Int {
        node.parsed(.data).filter { $0.packet.destinationHash == PeerFactory.destination }.count
    }

    /// The copies of message `id` whose proof timeout runs: the engine reports the route once
    /// it set the deadline, after the write completed, which can be later than the node
    /// receiving the bytes.
    func copiesAwaitingProof(_ id: UUID) -> Int {
        events.all.filter { if case .outboundRoute(id, .opportunistic) = $0 { return true }; return false }.count
    }

    /// Sends a short message to an offline peer, with time for a relay retry.
    func send(_ text: String) async -> UUID {
        let id = UUID()
        let now = clock?.now() ?? Date()
        await engine.send(id: id, to: PeerFactory.destination, content: text, sentAt: now,
                          retryUntil: now.addingTimeInterval(180))
        return id
    }

    /// Stops the session and its TCP listener.
    func stop() async {
        await engine.stop()
        node.stop()
    }
}

/// A signed relay announce as heard through a server, before a switch.
private func savedRelay() throws -> Data {
    try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "Test", hops: 2)
}

/// The same signed announce as a path response via another transport.
private func pathResponse(_ saved: Data, via hop: Data = RelaySession.gateway, hops: UInt8 = 3) -> Data {
    var response = saved
    response[1] = hops
    response.replaceSubrange(2..<18, with: hop)
    response[34] = 0x0B
    return response
}

/// Plays the relay for a second identity. It answers authenticated /get requests with
/// the exact encrypted bytes from the sender. It accepts only the expected first hop.
private func inboxServer(
    _ node: FakeNode, via hop: Data, entry: LXMFPropagationStamp.Validation
) -> Task<Void, Never> {
    Task {
        var peer = LinkResponder(identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue,
                                 linkCost: 0, proveDataPackets: true, rejectResources: false)
        var cursor = 0
        while !Task.isCancelled {
            let packets = node.packets
            for received in packets.dropFirst(cursor) {
                guard let frame = try? Packet(raw: received.raw) else { continue }
                if frame.packetType == .linkRequest, frame.transportID != hop { continue }
                guard let packet = try? Packet(raw: LinkAgent.lastHop(received.raw)), peer.isAddressed(packet) else { continue }
                guard packet.packetType == .data, packet.context == LinkPacket.Context.request else {
                    peer.receive(packet).packets.forEach(node.send)
                    continue
                }
                guard let session = peer.sessions[packet.destinationHash],
                      session.remoteIdentityPublicKey == TestKeys.peer.publicKey,
                      let clear = session.decrypt(packet.data),
                      let args = (try? MsgPack.decode(clear))?.arrayValue, args.count == 3,
                      args[1].binaryValue == RNSHash.truncated(Data(LXMFPropagationSync.path.utf8)),
                      let call = try? LXMFPropagationSync.Request(value: args[2]) else { continue }
                let answer: [MsgPackValue]
                switch call {
                case .list:
                    answer = [.binary(entry.transientID)]
                case .download(let wants, _, _):
                    answer = wants.contains(entry.transientID) ? [.binary(entry.lxmfData)] : []
                case .purge:
                    answer = []
                }
                let id = Data(LinkPacket.packetHash(of: packet).prefix(RNSHash.truncatedLength))
                guard let payload = try? MsgPack.encode(.array([.binary(id), .array(answer)])) else { continue }
                node.send(LinkPacket.build(destination: session.linkID, packetType: .data,
                                           context: LinkPacket.Context.response, payload: session.encrypt(payload)))
            }
            cursor = packets.count
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

@Suite("Offline relay paths", .serialized)
struct RelayRouteTests {
    /// A deposits through a gateway. B fetches through the original server with a cached gateway route.
    @Test("Both identities discover their current route before the first link request")
    func roundTrip() async throws {
        let direct = try savedRelay()
        let gateway = pathResponse(direct)
        let sender = try await RelaySession.start(direct)
        let store = LinkAgent(node: sender.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { store.stop() }
        try #require(await eventually(timeout: 60) { sender.requests == 1 })
        let text = "Offline route check"
        let id = await sender.send(text)
        try #require(await eventually(timeout: 60) {
            sender.events.outbound(id).contains(.sendingToRelay(node: sender.destination))
        })
        #expect(sender.links.isEmpty)
        sender.node.send(gateway)
        try #require(await eventually(timeout: 60) { sender.events.outbound(id).contains(where: isStored) })
        #expect(sender.links.map(\.transportID) == [RelaySession.gateway])
        #expect(sender.requests == 1)
        let data = try #require(store.data.first ?? store.resources.first?.data)
        let stamped = try #require(LXMFPropagationDeposit.parseContainer(data).messages.first)
        let entry = try #require(LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: RelayKeys.stampCost))
        #expect(store.data.count + store.resources.count == 1)
        await sender.stop()

        let recipient = try await RelaySession.start(gateway, receiving: true)
        let server = inboxServer(recipient.node, via: TestKeys.nodeTransportID, entry: entry)
        defer { server.cancel() }
        try #require(await eventually(timeout: 60) { recipient.requests == 1 })
        #expect(recipient.links.isEmpty)
        recipient.node.send(pathResponse(direct, via: TestKeys.nodeTransportID, hops: 2))
        try #require(await eventually(timeout: 60) {
            recipient.events.inboxSync.contains { if case .finished(_, 1) = $0 { return true }; return false }
        })
        let message = try #require(recipient.events.received.first)
        #expect(recipient.events.received.count == 1)
        #expect(message.route == .propagated)
        #expect(message.signature == .valid)
        #expect(message.content == text)
        #expect(message.source == TestKeys.engine.destinationHash(for: .lxmfDelivery))
        #expect(recipient.links.map(\.transportID) == [TestKeys.nodeTransportID])
        #expect(!recipient.failed)
        await recipient.stop()
    }

    /// The same random hash may describe a different route. The replacement must survive a relaunch.
    @Test("A pending handshake follows the new hop once and the store saves that hop")
    func pendingLink() async throws {
        let saved = try savedRelay()
        let client = try await RelaySession.start(saved)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        client.node.send(saved)
        try #require(await eventually(timeout: 60) { client.links.count == 1 })
        let id = await client.send("Pending")
        try #require(await eventually(timeout: 60) {
            client.events.outbound(id).contains(.sendingToRelay(node: client.destination))
        })
        let store = LinkAgent(node: client.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { store.stop() }
        let response = pathResponse(saved)
        client.node.send(response)
        client.node.send(response)
        try #require(await eventually(timeout: 60) { client.events.outbound(id).contains(where: isStored) })
        #expect(client.links.map(\.transportID) == [TestKeys.nodeTransportID, RelaySession.gateway])
        #expect(!client.failed)
        #expect(store.data.count + store.resources.count == 1)
        #expect(client.events.relaysHeard.map(\.hops) == [3, 4])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = try MessengerStore(directory: directory)
        for relay in client.events.relaysHeard { cache.recordRelay(relay) }
        try cache.flush()
        let restored = try MessengerStore(directory: directory)
        #expect(restored.knownAnnouncePackets == [response])
        await client.stop()
    }

    /// A missing route backs off the relay once, without a stale link or another path request.
    /// The late path is a new route: it waives the back-off.
    ///
    /// The engine's clock moves only when the test moves it. The message must join the inbox
    /// check's path wait: on the system clock its proof timeouts raced that wait, and on a
    /// loaded machine the message reached the relay after the wait had already expired.
    @Test("Timeout never sends a stale link and a late path resumes both operations")
    func missingPath() async throws {
        let saved = try savedRelay()
        let clock = ManualClock()
        let client = try await RelaySession.start(saved, wait: 0.5, clock: clock)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        let id = await client.send("Late response")
        // Each copy waits out its proof timeout (0.1 s), then the message goes to the relay:
        // 0.3 s of the 0.5 s path wait. The clock moves only once the deadline is set.
        for copy in 1 ... EngineConfiguration().maximumTransmissions {
            try #require(await eventually(timeout: 60) { client.copiesAwaitingProof(id) == copy })
            clock.advance(by: 0.1)
        }
        try #require(await eventually(timeout: 60) {
            client.events.outbound(id).contains(.sendingToRelay(node: client.destination))
        })
        #expect(!client.failed)
        clock.advance(by: 0.5)
        try #require(await eventually(timeout: 60) {
            client.failed && client.events.outbound(id).contains(.retrying(.unreachable))
        })
        #expect(client.links.isEmpty)
        #expect(client.requests == 1)
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        let relay = LinkAgent(node: client.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { relay.stop() }
        client.node.send(pathResponse(saved))
        try #require(await eventually(timeout: 60) { client.events.outbound(id).contains(where: isStored) })
        #expect(client.events.inboxSync.filter { $0 == .checking }.count == 2)
        #expect(client.links.map(\.transportID) == [RelaySession.gateway])
        #expect(client.requests == 1)
        #expect(client.copies == EngineConfiguration().maximumTransmissions)
        await client.stop()
    }

    /// A message that reaches the relay just after the inbox check's path wait expired starts
    /// a wait of its own on the same path request (the gate holds a new one back). When that
    /// wait expires too, the relay has still ignored only one path request: one failure, so the
    /// back-off does not escalate twice as fast.
    @Test("One unanswered path request counts as one relay failure")
    func lateMessageJoinsTheExpiredPathRequest() async throws {
        let saved = try savedRelay()
        let clock = ManualClock()
        let client = try await RelaySession.start(saved, wait: 0.5, clock: clock)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        clock.advance(by: 0.5)
        try #require(await eventually(timeout: 60) { client.failed })
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        let id = await client.send("Too late for the inbox check")
        for copy in 1 ... EngineConfiguration().maximumTransmissions {
            try #require(await eventually(timeout: 60) { client.copiesAwaitingProof(id) == copy })
            clock.advance(by: 0.1)
        }
        try #require(await eventually(timeout: 60) {
            client.events.outbound(id).contains(.sendingToRelay(node: client.destination))
        })
        clock.advance(by: 0.5)
        try #require(await eventually(timeout: 60) {
            client.events.outbound(id).contains(.retrying(.unreachable))
        })
        #expect(client.requests == 1)
        #expect(client.links.isEmpty)
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        await client.stop()
    }

    /// A repeated response on the failed hop must preserve the backoff. A different hop can recover.
    @Test("Only a new route permits an early retry after a failed handshake")
    func failedHandshake() async throws {
        let saved = try savedRelay()
        let client = try await RelaySession.start(saved, handshake: 1)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        client.node.send(saved)
        try #require(await eventually(timeout: 60) { client.failed })
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        client.node.send(saved)
        let changed = pathResponse(saved)
        client.node.send(changed)
        try #require(await eventually(timeout: 60) { client.links.count == 2 })
        #expect(client.links.map(\.transportID) == [TestKeys.nodeTransportID, RelaySession.gateway])
        #expect(client.events.inboxSync.filter { $0 == .checking }.count == 2)
        await client.stop()
    }

    /// An active authenticated link can carry a deposit even if another announce arrives.
    @Test("An updated route leaves the active relay link intact")
    func establishedLink() async throws {
        let saved = try savedRelay()
        let client = try await RelaySession.start(saved)
        let relay = LinkAgent(node: client.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { relay.stop() }
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        client.node.send(saved)
        try #require(await eventually(timeout: 60) {
            relay.seen.events.contains { if case .identified = $0 { return true }; return false }
        })
        let changed = pathResponse(saved)
        client.node.send(changed)
        try #require(await eventually(timeout: 60) { client.events.relaysHeard.last?.rawPacket == changed })
        let id = await client.send("Active")
        try #require(await eventually(timeout: 60) { client.events.outbound(id).contains(where: isStored) })
        #expect(client.links.map(\.transportID) == [TestKeys.nodeTransportID])
        #expect(relay.data.count + relay.resources.count == 1)
        await client.stop()
    }

    /// The relay failure log counts handshakes, not the number of users of a link.
    @Test("The inbox and the outbox share a single failure and a single replacement link")
    func sharedHandshake() async throws {
        let saved = try savedRelay()
        let client = try await RelaySession.start(saved, handshake: 2)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        let id = await client.send("Shared")
        try #require(await eventually(timeout: 60) {
            client.events.outbound(id).contains(.sendingToRelay(node: client.destination))
        })
        client.node.send(saved)
        try #require(await eventually(timeout: 60) {
            client.failed && client.events.outbound(id).contains(.retrying(.unreachable))
        })
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        let relay = LinkAgent(node: client.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { relay.stop() }
        client.node.send(pathResponse(saved))
        try #require(await eventually(timeout: 60) { client.events.outbound(id).contains(where: isStored) })
        #expect(client.links.map(\.transportID) == [TestKeys.nodeTransportID, RelaySession.gateway])
        #expect(client.events.inboxSync.filter { $0 == .checking }.count == 2)
        #expect(relay.data.count + relay.resources.count == 1)
        await client.stop()
    }

    /// A new TCP endpoint can reuse a server ID while the previous handshake is pending.
    @Test("An address change with the same server ID requires a live response on the new socket")
    func changeServer() async throws {
        let saved = try savedRelay()
        let client = try await RelaySession.start(saved)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        client.node.send(saved)
        try #require(await eventually(timeout: 60) { client.links.count == 1 })
        let other = try FakeNode()
        let port = try await other.start()
        defer { other.stop() }
        await client.engine.updateServers([ServerEndpoint(id: client.server.id, endpoint: NodeEndpoint(host: "127.0.0.1", port: port))])
        try #require(await eventually(timeout: 60) {
            other.parsed(.data).contains { PathRequest(data: $0.packet.data)?.destinationHash == client.destination }
        })
        #expect(other.parsed(.linkRequest).isEmpty)
        other.send(pathResponse(saved))
        try #require(await eventually(timeout: 60) { !other.parsed(.linkRequest).isEmpty })
        #expect(other.parsed(.linkRequest).map { $0.packet.transportID } == [RelaySession.gateway])
        #expect(!client.failed)
        await client.stop()
    }

    /// A relay that never answers its path requests backs off like an unanswered handshake.
    @Test("Path requests toward a silent relay escalate with production gates")
    func silentRelayBackoff() async throws {
        let clock = ManualClock()
        let defaults = EngineConfiguration()
        let client = try await RelaySession.start(try savedRelay(), wait: defaults.linkPathWait, clock: clock) { config in
            config.pathTimeout = defaults.pathTimeout
            config.pathRequestRetryTimes = defaults.pathRequestRetryTimes
            config.pathRequestBackoff = defaults.pathRequestBackoff
            config.pathRequestSpacing = defaults.pathRequestSpacing
            config.automaticSyncInterval = defaults.automaticSyncInterval
            config.relaySelection = defaults.relaySelection
            config.tickInterval = 0.01
        }
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        // An hour on an awake device: the engine ticks between the steps, so none is a suspension.
        for _ in 0 ..< 1800 {
            await clock.step(by: 2)
        }
        try await Task.sleep(for: .milliseconds(300))
        // About 0, 5, 15 and 35 minutes; the next one is due after 75 minutes. Without the
        // back-off one went out after every path request gate (39 in this hour).
        #expect((3...5).contains(client.requests))
        #expect(client.links.isEmpty)
        let backoff = try #require(await client.engine.currentPacing().relayBackoffs.first)
        #expect(backoff.failures >= 3)
        await client.stop()
    }

    @Test("The path request for the relay of the inbox check does not wait for the connect delay")
    func requestLeavesFirst() async throws {
        let client = try await RelaySession.start(try savedRelay(), wait: 60) { config in
            config.pathRequestConnectDelay = 25
            config.pathRequestSpacing = 0.5
        }
        #expect(await eventually(timeout: 20) { client.requests == 1 })
        await client.stop()
    }

    /// The path wait starts when the paced request leaves, not when the link asks for it.
    @Test("A response within the wait after the connect delay reports no unreachable relay")
    func connectDelay() async throws {
        let saved = try savedRelay()
        let client = try await RelaySession.start(saved, wait: EngineConfiguration().linkPathWait) { config in
            config.pathRequestConnectDelay = EngineConfiguration().pathRequestConnectDelay
        }
        let relay = LinkAgent(node: client.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { relay.stop() }
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        try await Task.sleep(for: .milliseconds(2500))
        client.node.send(pathResponse(saved))
        try #require(await eventually(timeout: 60) { client.links.count == 1 })
        #expect(!client.failed)
        #expect(client.links.map(\.transportID) == [RelaySession.gateway])
        #expect(client.events.inboxSync.filter { $0 == .checking }.count == 1)
        await client.stop()
    }

    // MARK: - A second try on a path asked for after the failure

    /// Starts a session whose first relay link expired after its path request left the gate, so
    /// that the engine could ask for the path again.
    ///
    /// - Parameter prepare: What the test does before the relay's path arrives.
    private func unansweredLink(
        _ saved: Data, clock: ManualClock, prepare: (RelaySession) async -> Void = { _ in }
    ) async throws -> RelaySession {
        let client = try await RelaySession.start(saved, handshake: 50, clock: clock)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        await prepare(client)
        client.node.send(saved)
        try #require(await eventually(timeout: 60) { client.links.count == 1 })
        #expect(await clock.advance(upTo: 60) { client.failed && client.requests == 2 })
        #expect(client.links.count == 1)
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        return client
    }

    /// The server had lost the relay and finds it again while it answers our path request: the
    /// route is the one we held.
    @Test("The answer to the path request after a failed handshake allows one more link on the same route")
    func answeredPathRequest() async throws {
        let saved = try savedRelay()
        let clock = ManualClock()
        var sent: UUID?
        let client = try await unansweredLink(saved, clock: clock) { client in
            let id = await client.send("After the relay restarted")
            // Its copies get no proof: it shares the link of the check.
            #expect(await clock.advance(upTo: 8) {
                client.events.outbound(id).contains(.sendingToRelay(node: client.destination))
            })
            sent = id
        }
        let id = try #require(sent)
        #expect(await eventually(timeout: 15) { client.events.outbound(id).contains(.retrying(.unreachable)) })
        // A broadcast repeated on that route is no answer.
        client.node.send(saved)
        await clock.pass(3)
        #expect(client.links.count == 1)
        let relay = LinkAgent(node: client.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        defer { relay.stop() }
        client.node.send(pathResponse(saved, via: TestKeys.nodeTransportID, hops: 2))
        try #require(await eventually(timeout: 60) { client.events.outbound(id).contains(where: isStored) })
        #expect(client.links.map(\.transportID) == [TestKeys.nodeTransportID, TestKeys.nodeTransportID])
        #expect(client.requests == 2)
        #expect(client.events.inboxSync.filter { $0 == .checking }.count == 2)
        #expect(await client.engine.currentPacing().relayBackoffs.isEmpty)
        await client.stop()
    }

    /// A server answers from its cache although the relay is away.
    @Test("A second link that fails too is no second failure, and nothing more goes out before the back-off ends")
    func secondLinkFails() async throws {
        let saved = try savedRelay()
        let clock = ManualClock()
        let client = try await unansweredLink(saved, clock: clock)
        let answer = pathResponse(saved, via: TestKeys.nodeTransportID, hops: 2)
        client.node.send(answer)
        try #require(await eventually(timeout: 60) { client.links.count == 2 })
        client.node.send(answer)
        #expect(await clock.advance(upTo: 60) {
            client.events.inboxSync.filter { if case .relayUnreachable = $0 { true } else { false } }.count == 2
        })
        let failed = clock.now()
        client.node.send(answer)
        await clock.pass(5)
        let backoff = try #require(await client.engine.currentPacing().relayBackoffs.first)
        #expect(backoff.failures == 1)
        #expect(abs(backoff.lastFailure.timeIntervalSince(failed)) < 5)
        for _ in 0 ..< 60 { await clock.step(by: 4) }
        #expect(client.links.count == 2)
        #expect(client.requests == 2)
        // After the back-off of the first failure the relay is tried again, and fails again.
        #expect(await clock.advance(upTo: 120) { client.links.count == 3 })
        #expect(await clock.advance(upTo: 60) { client.requests == 3 })
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 2)
        await client.stop()
    }

    @Test("Without an answer to the path request the relay backs off as before")
    func unansweredPathRequest() async throws {
        let clock = ManualClock()
        let client = try await unansweredLink(try savedRelay(), clock: clock)
        for _ in 0 ..< 60 { await clock.step(by: 4) }
        #expect(client.links.count == 1)
        #expect(client.requests == 2)
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        await client.stop()
    }

    @Test("Within the path request gate nothing is asked, and no answer allows another link")
    func gatedPathRequest() async throws {
        let saved = try savedRelay()
        let clock = ManualClock()
        let client = try await RelaySession.start(saved, handshake: 10, clock: clock)
        try #require(await eventually(timeout: 60) { client.requests == 1 })
        client.node.send(saved)
        try #require(await eventually(timeout: 60) { client.links.count == 1 })
        #expect(await clock.advance(upTo: 20) { client.failed })
        client.node.send(pathResponse(saved, via: TestKeys.nodeTransportID, hops: 2))
        await clock.pass(5)
        #expect(client.requests == 1)
        #expect(client.links.count == 1)
        #expect(await client.engine.currentPacing().relayBackoffs.first?.failures == 1)
        await client.stop()
    }
}
