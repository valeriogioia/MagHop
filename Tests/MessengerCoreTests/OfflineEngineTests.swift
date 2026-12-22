// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// An engine connected to a fake node that also plays propagation nodes and link destinations.
private struct OfflineHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts a fake node and an engine with short link and relay timings; with a `clock`, the
    /// engine reads its time from it.
    static func start(
        clock: ManualClock? = nil, configure: (inout EngineConfiguration) -> Void = { _ in }
    ) async throws -> OfflineHarness {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = 0.8
        configuration.depositProofTimeout = 1
        configuration.relayDiscoveryWait = 0.5
        configuration.preparingReportDelay = 0.2
        configure(&configuration)
        let node = try FakeNode()
        let port = try await node.start()
        let logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { line in print("LOG \(line)") }
        } else {
            logHandler = nil
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
            now: { clock?.now() ?? Date() }, logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Offline test", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        return OfflineHarness(node: node, engine: engine, events: events)
    }

    /// Delivers the peer's announce to the engine.
    func announcePeer() async throws {
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
    }

    /// Delivers a relay's announce to the engine.
    func announceRelay(_ identity: Identity, stamp: Data, name: String, hops: UInt8 = 1) async throws {
        let before = events.relaysHeard.count
        node.send(try RelayFactory.announce(identity, stamp: stamp, name: name, hops: hops))
        #expect(await eventually { events.relaysHeard.count > before })
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// The LXMF message inside a deposit container, opened as the recipient (the peer) would.
private func openDeposit(_ container: Data) throws -> LXMFMessage.Unpacked {
    let parsed = try LXMFPropagationDeposit.parseContainer(container)
    let stamped = try #require(parsed.messages.first)
    #expect(parsed.messages.count == 1)
    let lxmfData = Data(stamped.dropLast(LXMFPropagationStamp.length))
    return try LXMFPropagationDownload.open(lxmfData, identity: TestKeys.peer).get().message
}

/// Text of `count` UTF-8 bytes.
private func longText(_ count: Int) -> String {
    let line = "Field notes from the ridge, kept for whoever comes next. "
    return String(String(repeating: line, count: count / line.utf8.count + 1).prefix(count))
}

@Suite("Offline delivery engine", .serialized)
struct OfflineEngineTests {
    @Test("A propagation node announce is reported and selected; a free one is ignored")
    func relayHeard() async throws {
        let harness = try await OfflineHarness.start()
        #expect(await eventually { harness.events.relaySelections.contains(where: { $0 == nil }) })
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let heard = try #require(harness.events.relaysHeard.first)
        #expect(heard.destination == RelayFactory.destination(RelayKeys.north))
        #expect(heard.name == "North Ridge")
        #expect(heard.stampCost == RelayKeys.stampCost)
        #expect(await eventually {
            harness.events.relaySelections.last == RelaySelection(
                destination: RelayFactory.destination(RelayKeys.north), name: "North Ridge", hops: 2,
                transferLimit: 256, syncLimit: 10240
            )
        })
        // An announce without a destination stamp is not accepted.
        let free = try AnnounceBuilder.build(
            identity: RelayKeys.south, fullName: KnownAspect.lxmfPropagation.rawValue,
            appData: try RelayFactory.appData(name: "Free"), stamp: nil
        )
        harness.node.send(PeerFactory.relayed(free))
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.events.relaysHeard.count == 1)
        await harness.finish()
    }

    @Test("A long message goes over a link to the recipient as a resource and is delivered")
    func directResource() async throws {
        // The link is expected to open at the first request: a timeout far above the handshake
        // on a loaded machine, which costs nothing when it opens at once.
        let harness = try await OfflineHarness.start { $0.linkEstablishmentTimeout = 30 }
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        try await harness.announcePeer()
        let id = UUID()
        let content = longText(5000)
        await harness.engine.send(id: id, to: PeerFactory.destination, content: content)
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        let resource = try #require(peer.resources.first)
        let message = try LXMFMessage.unpack(resource.data)
        #expect(message.contentText == content)
        #expect(message.sourceHash == TestKeys.engine.destinationHash(for: .lxmfDelivery))
        #expect(messagesToPeer(harness.node).isEmpty)
        #expect(peer.linkRequests == 1)
        let states = harness.events.outbound(id)
        #expect(states.first == .queued)
        #expect(states.filter(isSent).count == 1)

        // Stopping closes the link politely.
        await harness.engine.stop()
        #expect(await eventually {
            peer.seen.events.contains { if case .closed(_, .initiatorClosed) = $0 { return true } else { return false } }
        })
        harness.node.stop()
    }

    @Test("A direct link to a contact is reported open once, the message route is recorded, and the close is reported once")
    func directLinkReported() async throws {
        // The link is expected to open at the first request: a timeout far above the handshake
        // on a loaded machine, which costs nothing when it opens at once.
        let harness = try await OfflineHarness.start {
            $0.linkIdleTimeout = 1
            $0.linkEstablishmentTimeout = 30
        }
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        try await harness.announcePeer()
        // A cached path from the announce, read without any traffic.
        let cached = await harness.engine.deliveryPath(to: PeerFactory.destination)
        if case .known(let hops) = cached {
            #expect(hops != nil)
        } else {
            Issue.record("expected a known path, got \(cached)")
        }
        #expect(await harness.engine.deliveryPath(to: Data(repeating: 0x42, count: 16)) == .noPath)
        #expect(await harness.engine.deliveryPath(to: Data([1, 2])) == .unavailable)
        let linkEvents: @Sendable () -> [Bool] = {
            harness.events.all.compactMap { event in
                if case .directLink(let destination, let isOpen) = event, destination == PeerFactory.destination { return isOpen }
                return nil
            }
        }
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: longText(1200))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(linkEvents() == [true])
        #expect(await harness.engine.openDirectLinks() == [PeerFactory.destination])
        // While the link is open, the delivery path names it, with the cached path's hops.
        if case .known(let hops) = cached {
            #expect(await harness.engine.deliveryPath(to: PeerFactory.destination) == .directLink(hops: hops))
        }
        #expect(await harness.engine.deliveryPathReport(to: PeerFactory.destination).linkHops != nil)
        #expect(harness.events.all.contains(.outboundRoute(id: id, route: .direct)))
        #expect(peer.linkRequests == 1)
        // The idle close is reported once.
        #expect(await eventually { linkEvents() == [true, false] })
        #expect(await harness.engine.openDirectLinks().isEmpty)
        #expect(await harness.engine.deliveryPath(to: PeerFactory.destination) == cached)
        #expect(await harness.engine.deliveryPathReport(to: PeerFactory.destination).linkHops == nil)
        await harness.finish()
        #expect(linkEvents() == [true, false])
    }

    @Test("A link nobody uses is closed with LINKCLOSE after the idle timeout")
    func idleLinkClosed() async throws {
        let harness = try await OfflineHarness.start { $0.linkIdleTimeout = 1 }
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        try await harness.announcePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: longText(1200))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(await eventually {
            peer.seen.events.contains { if case .closed(_, .initiatorClosed) = $0 { return true } else { return false } }
        })
        await harness.finish()
    }

    @Test("A long message for an offline recipient is stored on the relay, once, as an application resource")
    func depositResource() async throws {
        let harness = try await OfflineHarness.start()
        let silentPeer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, mode: .silent)
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let node = RelayFactory.destination(RelayKeys.north)
        let id = UUID()
        let content = longText(3000)
        let sentAt = Date(timeIntervalSince1970: 1_800_000_000)
        await harness.engine.send(id: id, to: PeerFactory.destination, content: content, sentAt: sentAt)
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).contains(where: isStored) })
        #expect(silentPeer.linkRequests == 2)
        let states = harness.events.outbound(id)
        #expect(states.contains(.sendingToRelay(node: node)))
        if case .storedForDelivery(_, let storedOn)? = states.last {
            #expect(storedOn == node)
        } else {
            Issue.record("expected stored, got \(states)")
        }
        let resource = try #require(relay.resources.first)
        let offer = try #require(relay.offers.first)
        #expect(offer.flags & ResourceAdvertisement.Flag.application != 0)
        let message = try openDeposit(resource.data)
        #expect(message.contentText == content)
        #expect(message.timestamp == sentAt.timeIntervalSince1970)

        // The engine keeps the id of a stored message, not its content nor its sealed copy.
        let kept = try #require(await harness.engine.core.retired[id])
        #expect(kept.storedOn == node)
        #expect(kept.deposits.isEmpty)
        #expect(kept.message.content.isEmpty && kept.message.fields.isEmpty)

        // A retry of a stored message reports it stored again and sends nothing.
        let requests = relay.linkRequests
        await harness.engine.send(id: id, to: PeerFactory.destination, content: content, sentAt: sentAt)
        #expect(await eventually { harness.events.outbound(id).filter(isStored).count == 2 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(relay.resources.count == 1)
        #expect(relay.linkRequests == requests)
        await harness.finish()
    }

    @Test("A deposit is stamped for the minimum cost when the relay asks for less")
    func depositMinimumStamp() async throws {
        // The app stamps for 20, which relays at LXMF's default cost (22.5, flexibility 3) accept.
        #expect(EngineConfiguration().minimumRelayStampCost == 20)
        let harness = try await OfflineHarness.start { $0.minimumRelayStampCost = 13 }
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Leaving the key in the lockbox")
        #expect(await eventually { harness.events.outbound(id).contains(where: isStored) })
        let container = try #require(relay.data.first)
        let stamped = try #require(LXMFPropagationDeposit.parseContainer(container).messages.first)
        #expect(LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: 13) != nil)
        await harness.finish()
    }

    @Test("A short message without a delivery proof is deposited as one packet; a late proof still delivers it")
    func depositPacket() async throws {
        let harness = try await OfflineHarness.start()
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Leaving the key in the lockbox")
        #expect(await eventually { harness.events.outbound(id).contains(where: isStored) })
        let packets = messagesToPeer(harness.node)
        #expect(packets.count == 3)
        let container = try #require(relay.data.first)
        let message = try openDeposit(container)
        #expect(message.contentText == "Leaving the key in the lockbox")
        #expect(relay.resources.isEmpty)
        // The recipient got one of the direct copies after all.
        harness.node.send(try #require(PacketProof.packet(provingPacketHash: packets[1].packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.finish()
    }

    @Test("A relay that drops the link before confirming leaves the message unconfirmed, and a retry stores it")
    func unconfirmed() async throws {
        let harness = try await OfflineHarness.start()
        let relay = LinkAgent(
            node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, proveData: false
        ) { linkID, _, responder in
            responder.close(linkID: linkID).packets
        }
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let node = RelayFactory.destination(RelayKeys.north)
        let id = UUID()
        let sentAt = Date()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Is anyone there?", sentAt: sentAt)
        #expect(await eventually { harness.events.outbound(id).last == .storageUnconfirmed(node: node) })
        #expect(relay.data.count == 1)
        relay.stop()

        // Try again: the same sealed message goes to the node, which now confirms it.
        let confirming = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Is anyone there?", sentAt: sentAt)
        #expect(await eventually { harness.events.outbound(id).contains(where: isStored) })
        #expect(confirming.data.first == relay.data.first)
        await harness.finish()
    }

    @Test("A relay that declines the deposit ends the message as declined")
    func declined() async throws {
        let harness = try await OfflineHarness.start()
        let rejection = try MsgPack.encode(.array([.int(Int64(LXMFPropagationSync.ErrorCode.invalidStamp.rawValue))]))
        let relay = LinkAgent(
            node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, proveData: false
        ) { linkID, _, responder in
            [responder.send(rejection, on: linkID)].compactMap { $0 } + responder.close(linkID: linkID).packets
        }
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Will you keep this?")
        #expect(await eventually { harness.events.outbound(id).last == .relayFailed(.declined) })
        #expect(relay.data.count == 1)
        await harness.finish()
    }

    @Test("An unreachable relay is skipped for the next one")
    func failover() async throws {
        let harness = try await OfflineHarness.start()
        let near = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, mode: .silent)
        let far = LinkAgent(node: harness.node, identity: RelayKeys.south, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 4)
        #expect(await eventually { harness.events.relaySelections.last??.destination == near.destinationHash })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Through whichever relay answers")
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).contains(where: isStored) })
        if case .storedForDelivery(_, let node)? = harness.events.outbound(id).last {
            #expect(node == far.destinationHash)
        }
        #expect(near.linkRequests == 1)
        #expect(far.data.count == 1)
        // The failed node backs off, so the selection moves to the one that works.
        #expect(harness.events.relaySelections.last??.destination == far.destinationHash)
        await harness.finish()
    }

    @Test("Without any relay, an undeliverable message is not delivered, and no relay is reported for the inbox")
    func noRelay() async throws {
        let harness = try await OfflineHarness.start()
        #expect(await eventually { harness.events.inboxSync.contains(.failed(.noRelay)) })
        let silentPeer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, mode: .silent)
        try await harness.announcePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: longText(1000))
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .relayFailed(.noRelay) })
        #expect(silentPeer.linkRequests == 2)
        await harness.finish()
    }

    @Test("A long message sent to us over a link as a resource is received")
    func inboundResource() async throws {
        let harness = try await OfflineHarness.start()
        try await harness.announcePeer()
        let agent = try await InitiatorAgent(node: harness.node)
        #expect(await eventually { agent.isActive })
        try agent.identify()
        let content = longText(6000)
        let message = LXMFMessage(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery), sourceHash: PeerFactory.destination, content: content
        )
        let packed = try message.pack(signer: TestKeys.peer)
        try agent.sendResource(packed.bytes)
        #expect(await eventually { !harness.events.received.isEmpty })
        let received = try #require(harness.events.received.first)
        #expect(received.content == content)
        #expect(received.route == .direct)
        #expect(received.signature == .valid)
        #expect(received.messageHash == packed.hash)
        #expect(await eventually {
            agent.events.contains { if case .transfer(.resourceSent) = $0 { return true } else { return false } }
        })
        await harness.finish()
    }
}

/// Whether a packet the engine sent is a path request for `destination`.
private func isPathRequest(_ entry: (connection: Int, packet: Packet), for destination: Data) -> Bool {
    entry.packet.destinationHash == PathRequest.controlDestinationHash
        && PathRequest(data: entry.packet.data)?.destinationHash == destination
}

/// The engine's link requests to a destination.
private func linkRequests(_ node: FakeNode, to destination: Data) -> Int {
    node.parsed(.linkRequest).filter { $0.packet.destinationHash == destination }.count
}

@Suite("Retry window and relay recovery", .serialized)
struct RetryWindowTests {
    @Test("An unknown recipient is asked for again and again; the message waits, then fails when its window ends")
    func pathRequestsUntilDeadline() async throws {
        // The engine's clock moves only when the test moves it: each request waits for its
        // time on it, and the window ends only when the test says, however long the stamps of
        // the requests take on a loaded machine.
        let clock = ManualClock(start: Date())
        let harness = try await OfflineHarness.start(clock: clock) { configuration in
            configuration.pathTimeout = 0.3
            configuration.pathRequestRetryTimes = [0.3, 3 * 0.3]
            configuration.pathRequestBackoff = 4 * 0.3
            configuration.pathRequestGate = 0.3
            configuration.maximumRetryInterval = 0.6
        }
        let unknown = Data(repeating: 0x11, count: 16)
        let id = UUID()
        await harness.engine.send(
            id: id, to: unknown, content: "Into the void", sentAt: clock.now(), retryUntil: clock.now().addingTimeInterval(3)
        )
        let requests: @Sendable () -> Int = { harness.node.parsed(.data).filter { isPathRequest($0, for: unknown) }.count }
        // Once a request has left, past the next retry time (the gaps are 0.3, 0.6, then 0.6 s).
        for expected in 1 ... 3 {
            #expect(await eventually { requests() >= expected })
            clock.advance(by: 0.7)
        }
        // Still waiting, never failed, while the window is open (2.1 s of 3 s).
        #expect(harness.events.outbound(id) == [.queued, .waitingForPath])
        clock.advance(by: 1)
        #expect(await eventually { harness.events.outbound(id).contains(where: isFailed) })
        #expect(harness.events.outbound(id).last == .failed(reason: "No path to the recipient in time"))
        let attempts = harness.events.all.filter { if case .outboundAttempt(let eventID, _) = $0 { eventID == id } else { false } }
        #expect(attempts.count >= 3)
        await harness.finish()
    }

    @Test("A path response carrying the recipient's announce resumes a waiting message at once")
    func pathResponseResumes() async throws {
        let harness = try await OfflineHarness.start { configuration in
            configuration.pathTimeout = 30
            configuration.pathRequestRetryTimes = [30, 3 * 30]
            configuration.pathRequestBackoff = 4 * 30
            configuration.pathRequestGate = 30
        }
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Hello after a while", sentAt: Date(),
                                  retryUntil: Date().addingTimeInterval(60))
        #expect(await eventually { harness.node.parsed(.data).contains { isPathRequest($0, for: PeerFactory.destination) } })
        // The answer to a path request: the announce with the PATH_RESPONSE context.
        var response = PeerFactory.relayed(try PeerFactory.announce())
        response[34] = 0x0B
        #expect(try Packet(raw: response).context == 0x0B)
        harness.node.send(response)
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        await harness.finish()
    }

    @Test("Stop sending ends the attempts at once and reports nothing")
    func stopSending() async throws {
        let harness = try await OfflineHarness.start { configuration in
            configuration.pathTimeout = 0.3
            configuration.pathRequestRetryTimes = [0.3, 3 * 0.3]
            configuration.pathRequestBackoff = 4 * 0.3
            configuration.pathRequestGate = 0.3
            configuration.maximumRetryInterval = 0.6
        }
        let unknown = Data(repeating: 0x12, count: 16)
        let id = UUID()
        await harness.engine.send(id: id, to: unknown, content: "Never mind", sentAt: Date(), retryUntil: Date().addingTimeInterval(60))
        #expect(await eventually { harness.node.parsed(.data).contains { isPathRequest($0, for: unknown) } })
        await harness.engine.stopSending(id: id)
        let requests = harness.node.parsed(.data).filter { isPathRequest($0, for: unknown) }.count
        try await Task.sleep(for: .seconds(1.5))
        // Requests started before the stop may still leave (their stamps take a while on a busy
        // machine); nothing started after it. The engine reports every start as an attempt,
        // and none for a stopped message.
        let attempts: @Sendable () -> Int = { harness.events.all.filter { if case .outboundAttempt(let eventID, _) = $0 { eventID == id } else { false } }.count }
        #expect(await eventually { harness.node.parsed(.data).filter { isPathRequest($0, for: unknown) }.count <= attempts() })
        #expect(harness.events.outbound(id) == [.queued, .waitingForPath])

        // Try again restarts the attempts with the same message.
        await harness.engine.send(id: id, to: unknown, content: "Never mind", sentAt: Date(), retryUntil: Date().addingTimeInterval(60))
        #expect(await eventually { harness.node.parsed(.data).filter { isPathRequest($0, for: unknown) }.count > requests })
        await harness.finish()
    }

    @Test("Inside the window, no relay means retrying; a relay that appears takes the message")
    func retryingUntilRelayAppears() async throws {
        let harness = try await OfflineHarness.start { configuration in
            configuration.retryInterval = 30
        }
        let silentPeer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, mode: .silent)
        try await harness.announcePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: longText(1000), sentAt: Date(),
                                  retryUntil: Date().addingTimeInterval(120))
        #expect(await eventually(timeout: 30) { harness.events.outbound(id).last == .retrying(.noRelay) })
        #expect(!harness.events.outbound(id).contains(where: isFailed))
        #expect(silentPeer.linkRequests == 2)
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        // Generous: on a loaded machine the first deposit can miss its short link timeout, and
        // the message then takes the relay at its next attempt, 30 s later.
        #expect(await eventually(timeout: 90) { harness.events.outbound(id).contains(where: isStored) })
        #expect(relay.resources.count == 1)
        await harness.finish()
    }

    @Test("An inbox check tries the next relay, then reports the relays unreachable with a retry time, never no relay")
    func inboxRelaysUnreachable() async throws {
        let harness = try await OfflineHarness.start()
        let north = RelayFactory.destination(RelayKeys.north)
        let south = RelayFactory.destination(RelayKeys.south)
        // Before any node is heard, the first check finds none.
        #expect(await eventually { harness.events.inboxSync.contains(.failed(.noRelay)) })
        let noRelayReports = harness.events.inboxSync.filter { $0 == .failed(.noRelay) }.count
        // Nobody answers for either node: their link requests go unanswered. The first node
        // heard starts a check by itself.
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 3)
        #expect(await eventually(timeout: 15) {
            harness.events.inboxSync.contains { if case .relayUnreachable = $0 { true } else { false } }
        })
        #expect(linkRequests(harness.node, to: north) >= 1)
        guard case .relayUnreachable(let retryAt)? = harness.events.inboxSync.last else {
            Issue.record("expected relayUnreachable, got \(harness.events.inboxSync)")
            await harness.finish()
            return
        }
        #expect(retryAt > Date())
        #expect(harness.events.inboxSync.filter { $0 == .failed(.noRelay) }.count == noRelayReports)

        // Both nodes back off now, yet a check the user asks for tries them again at once.
        let before = linkRequests(harness.node, to: north)
        let checks = harness.events.inboxSync.filter { $0 == .checking }.count
        await harness.engine.checkForMessages()
        #expect(await eventually { harness.events.inboxSync.filter { $0 == .checking }.count == checks + 1 })
        #expect(await eventually { linkRequests(harness.node, to: north) > before })
        // When the first node does not answer, the same check moves on to the next one.
        #expect(await eventually(timeout: 15) { linkRequests(harness.node, to: south) >= 1 })
        #expect(await eventually(timeout: 15) {
            harness.events.inboxSync.filter { if case .relayUnreachable = $0 { true } else { false } }.count >= 2
        })
        #expect(harness.events.inboxSync.filter { $0 == .failed(.noRelay) }.count == noRelayReports)
        await harness.finish()
    }

    @Test("A paced check, as on every return to the foreground, leaves relays that are backing off alone")
    func pacedInboxCheck() async throws {
        let harness = try await OfflineHarness.start()
        let north = RelayFactory.destination(RelayKeys.north)
        let south = RelayFactory.destination(RelayKeys.south)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 3)
        #expect(await eventually(timeout: 15) {
            harness.events.inboxSync.contains { if case .relayUnreachable = $0 { true } else { false } }
        })
        let requests = linkRequests(harness.node, to: north) + linkRequests(harness.node, to: south)
        let checks = harness.events.inboxSync.filter { $0 == .checking }.count
        // Twenty returns to the foreground: no link request, no check.
        for _ in 0 ..< 20 {
            await harness.engine.checkForMessagesIfDue()
        }
        try await Task.sleep(for: .seconds(1))
        #expect(linkRequests(harness.node, to: north) + linkRequests(harness.node, to: south) == requests)
        #expect(harness.events.inboxSync.filter { $0 == .checking }.count == checks)
        await harness.finish()
    }

    @Test("A periodic inbox check runs after the interval in the foreground, never in the background")
    func periodicInboxCheck() async throws {
        let harness = try await OfflineHarness.start { configuration in
            configuration.inboxCheckInterval = 1
            configuration.automaticSyncInterval = 0.5
        }
        // No node is known: each check ends with `.noRelay`, without a back-off.
        #expect(await eventually { harness.events.inboxSync.contains(.failed(.noRelay)) })
        #expect(await eventually {
            harness.events.inboxSync.filter { $0 == .failed(.noRelay) }.count >= 2
        })
        // In the background no periodic check runs.
        await harness.engine.setPublicHubAccess(.closed)
        try await Task.sleep(for: .milliseconds(300))
        let background = harness.events.inboxSync.count
        try await Task.sleep(for: .seconds(2.5))
        #expect(harness.events.inboxSync.count == background)
        await harness.finish()
    }
}

@Suite("Delivery path report and manual lookup")
struct DeliveryPathEngineTests {
    /// The path requests the node received for `destination`.
    private func pathRequests(_ node: FakeNode, for destination: Data) -> Int {
        node.parsed(.data).filter {
            $0.packet.destinationHash == PathRequest.controlDestinationHash && $0.packet.data.prefix(16) == destination
        }.count
    }

    @Test("The report reads the path entry: next hop, server, learned time; never the announce alone")
    func report() async throws {
        let harness = try await OfflineHarness.start()
        #expect(await harness.engine.deliveryPathReport(to: PeerFactory.destination).path == .noPath)
        #expect(await harness.engine.deliveryPathReport(to: Data([1, 2])) == .unavailable)
        try await harness.announcePeer()
        let report = await harness.engine.deliveryPathReport(to: PeerFactory.destination)
        guard case .known(let path) = report.path else {
            Issue.record("expected a known path, got \(report.path)")
            await harness.finish()
            return
        }
        // The relayed announce has one hop; the path counts the destination: 2 hops, through
        // the node's transport id, which the server never proved to be its own.
        #expect(path.hops == 2)
        #expect(path.nextHop == TestKeys.nodeTransportID)
        #expect(!path.serverIsNextHop)
        #expect(path.server != nil)
        #expect(path.timestampKind == .learned)
        #expect(path.expires > path.timestamp)
        #expect(report.linkRoundTrip == nil)
        #expect(await harness.engine.deliveryPath(to: PeerFactory.destination) == .known(hops: 2))
        await harness.finish()
    }

    @Test("A manual lookup sends one path request, a second within the gate waits for it, blocked contacts send none")
    func lookup() async throws {
        let harness = try await OfflineHarness.start { $0.pathRequestGate = 30 }
        let other = Data(repeating: 0x42, count: 16)
        let first = await harness.engine.lookUpPath(for: other)
        guard case .sent(let at, let eligible) = first else {
            Issue.record("expected a sent lookup, got \(first)")
            await harness.finish()
            return
        }
        #expect(abs(eligible.timeIntervalSince(at) - 30) < 0.001)
        #expect(await harness.engine.lookUpPath(for: other) == .pending(since: at, eligibleAt: eligible))
        #expect(await eventually { pathRequests(harness.node, for: other) >= 1 })
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(pathRequests(harness.node, for: other) == 1)

        let blocked = Data(repeating: 0x43, count: 16)
        await harness.engine.setBlockedDestinations([blocked])
        #expect(await harness.engine.lookUpPath(for: blocked) == .unavailable)
        #expect(await harness.engine.lookUpPath(for: Data([1])) == .unavailable)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(pathRequests(harness.node, for: blocked) == 0)
        await harness.finish()
    }
}
