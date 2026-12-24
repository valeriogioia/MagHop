// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// An engine connected to a fake node that plays link destinations, for messages with
/// attachments.
private struct AttachmentHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts a fake node and an engine with short link and relay timings.
    static func start(configure: (inout EngineConfiguration) -> Void = { _ in }) async throws -> AttachmentHarness {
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
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Attachment test", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        return AttachmentHarness(node: node, engine: engine, events: events)
    }

    /// Lets the node present itself to the engine as a server of `implementation`.
    func presentServer(_ implementation: String, _ version: String) async throws {
        node.send(try PeerFactory.serverPresentation(implementation: implementation, version: version))
        let core = engine.core
        for _ in 0 ..< 500 {
            if await !core.tunnelServerInfo.isEmpty { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the engine did not take the server's presentation")
    }

    /// Delivers the peer's announce to the engine.
    func announcePeer() async throws {
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
    }

    /// Sends the peer a file of large parts, directly only.
    func sendFile() async {
        await engine.send(
            id: UUID(), to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(200_000, seed: 11))]),
            directOnly: true, sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

private extension EngineCore {
    /// Whether large packets are on their way on any connection, with no sign of their arrival.
    var awaitsLargePackets: Bool {
        connections.contains { awaitsLargePackets(onConnection: $0.value.number, of: $0.key) }
    }

    /// Ends every connection for `reason`, as the connection loop does when the server did not close it.
    func loseConnection(_ reason: String) {
        for (id, connection) in connections {
            didDisconnect(server: id, number: connection.number, reason: reason)
        }
    }

    /// Takes the network of the device away, while the connections still look open.
    func loseNetwork() {
        networkSignature = "unsatisfied"
    }

    /// Ends every connection for `reason` after the device lost `missing`: the network, or the local
    /// address of the connection, before the engine closed it for that. In one step, since the tick of
    /// the engine looks at the addresses again.
    func loseConnection(_ reason: String, missing: MissingPart?) {
        switch missing {
        case .network: loseNetwork()
        case .address: for connection in connections.values { addressWatch.missingSince[connection.number] = now() }
        case nil: break
        }
        loseConnection(reason)
    }
}

extension EventLog {
    /// The transfer reports of one outbound message.
    func transfers(_ id: UUID) -> [OutboundTransferState] {
        all.compactMap { if case .outboundTransfer(let eventID, let state) = $0, eventID == id { return state } else { return nil } }
    }

    /// The incoming transfer reports.
    var inboundTransfers: [InboundTransfer] {
        all.compactMap { if case .inboundTransfer(let transfer) = $0 { return transfer } else { return nil } }
    }
}

/// What a device lost when a connection ended.
enum MissingPart: Sendable {
    case network, address
}

/// Bytes that do not compress.
private func noise(_ count: Int, seed: UInt64) -> Data {
    var generator = SeededGenerator(seed: seed)
    return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
}

@Suite("Attachments in the engine", .serialized)
struct AttachmentEngineTests {
    @Test("A photo and a file go as one message over a link, with progress, and are delivered")
    func directAttachments() async throws {
        // The link is expected to open: a timeout far above the handshake on a loaded machine,
        // which costs nothing when it opens at once.
        let harness = try await AttachmentHarness.start { $0.linkEstablishmentTimeout = 30 }
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        try await harness.announcePeer()
        let fields = LXMFAttachmentFields(
            image: .init(format: "jpg", data: noise(40_000, seed: 1)),
            files: [.init(name: "Trail notes.txt", data: Data("Follow the north shore.".utf8))]
        )
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "The cabin and the route.", attachments: fields, directOnly: false,
            sentAt: Date(), retryUntil: nil
        )
        #expect(await eventually(timeout: 60) { harness.events.outbound(id).contains(where: isDelivered) })
        let resource = try #require(peer.resources.first)
        let message = try LXMFMessage.unpack(resource.data)
        #expect(message.contentText == "The cabin and the route.")
        #expect(LXMFMessage.attachments(of: message).fields == fields)
        #expect(message.signatureValid(senderPublicKey: TestKeys.engine.publicKey))
        let progress = harness.events.transfers(id).compactMap { if case .progress(let value) = $0 { return value } else { return nil } }
        #expect(!progress.isEmpty)
        #expect(progress.allSatisfy { $0.total == resource.data.count })
        #expect(zip(progress, progress.dropFirst()).allSatisfy { $0.completed <= $1.completed })
        // Sent comes once, only after every part went out: no partial progress follows it.
        let all = harness.events.all
        let sentIndices = all.indices.filter {
            if case .outbound(let eventID, .sent) = all[$0], eventID == id { return true } else { return false }
        }
        #expect(sentIndices.count == 1)
        let sentIndex = try #require(sentIndices.first)
        let partialAfterSent = all[sentIndex...].contains {
            if case .outboundTransfer(let eventID, .progress(let value)) = $0, eventID == id { return value.completed < value.total }
            return false
        }
        #expect(!partialAfterSent)
        if let last = progress.last, let lastIndex = all.lastIndex(where: {
            if case .outboundTransfer(let eventID, .progress) = $0, eventID == id { return true } else { return false }
        }), lastIndex < sentIndex {
            // A bar reported before Sent ends full.
            #expect(last.completed == last.total)
        }
        await harness.finish()
    }

    @Test("A link asks any server for the largest MTU, and uses exactly what the proof confirms", arguments: [
        ("RNS", "1.6.2", LinkRequest.maximumMTU), ("microReticulum", "1.6.2", 1064), ("RNS", "1.5.0", 1064),
        ("", "", LinkRequest.maximumMTU), ("", "", LinkRequest.defaultMTU),
    ])
    func largestAgreedMTU(implementation: String, version: String, carried: Int) async throws {
        let harness = try await AttachmentHarness.start { $0.linkEstablishmentTimeout = 30 }
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            maximumMTU: carried, largestPacket: carried
        )
        // The last cases are a server that never presents itself.
        if !implementation.isEmpty { try await harness.presentServer(implementation, version) }
        try await harness.announcePeer()
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(60_000, seed: 8))]),
            directOnly: true, sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 60) { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(peer.linkRequests == 1)
        let request = try #require(harness.node.parsed(.linkRequest).first?.packet)
        #expect(try LinkRequest(packet: request).requestedMTU == LinkRequest.maximumMTU)
        // The parts fill the packets the link agreed on.
        let longest = harness.node.packets.map(\.raw.count).max() ?? 0
        #expect(longest <= carried && longest > carried - 40)
        // A peer gets what it asks for, or what the nodes on the way left of it.
        for asked in [LinkRequest.maximumMTU, carried] {
            let initiator = try await InitiatorAgent(node: harness.node, mtu: asked)
            #expect(await eventually(timeout: 30) { initiator.isActive })
            #expect(initiator.mtu == asked)
            initiator.stop()
        }
        await harness.finish()
    }

    @Test("When large packets never arrive, the message goes again in small ones at once, with no failed attempt",
          arguments: [nil, .drop, .cut, .close] as [LinkAgent.Oversize?])
    func largePacketsLost(oversize: LinkAgent.Oversize?) async throws {
        let harness = try await AttachmentHarness.start {
            $0.linkEstablishmentTimeout = 30
            $0.largePacketTimeout = oversize == .close ? 60 : 1
        }
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            maximumMTU: LinkRequest.maximumMTU, largestPacket: oversize == nil ? .max : LinkRequest.defaultMTU, oversize: oversize ?? .drop
        )
        try await harness.announcePeer()
        let fields = LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(200_000, seed: 7))])
        let sentAt = Date()
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "", attachments: fields, directOnly: true,
            sentAt: sentAt, retryUntil: sentAt.addingTimeInterval(120)
        )
        if oversize == .close {
            // The path was heard on the connection that ended.
            #expect(await eventually(timeout: 30) { harness.node.connections == 2 && harness.events.connectedCount >= 2 })
            harness.node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: Date().addingTimeInterval(1))))
        }
        #expect(await eventually(timeout: 60) { harness.events.outbound(id).contains(where: isDelivered) })
        let message = try LXMFMessage.unpack(try #require(peer.resources.first).data)
        #expect(LXMFMessage.attachments(of: message).fields == fields)
        #expect(peer.resources.count == 1)
        // One link when large packets arrive, a second one with small packets when they do not.
        #expect(peer.linkRequests == (oversize == nil ? 1 : 2))
        #expect(harness.node.connections == (oversize == .close ? 2 : 1))
        #expect(!harness.events.outbound(id).contains { if case .retrying = $0 { true } else { false } })
        let core = harness.engine.core
        #expect(await (core.defaultMTUDestinations[PeerFactory.destination] != nil) == (oversize != nil))
        // A closed connection tells at once that the server is the cause; a loss alone does not.
        let saved = await harness.engine.currentPacing().smallPacketServers
        #expect(saved.count == (oversize == .close ? 1 : 0))
        if oversize == .close {
            let initiator = try await InitiatorAgent(node: harness.node, mtu: LinkRequest.maximumMTU)
            #expect(await eventually(timeout: 30) { initiator.isActive })
            #expect(initiator.mtu == LinkRequest.defaultMTU)
            initiator.stop()
        }
        await harness.finish()
    }

    @Test("A connection that ends on the first large packets blames them only when the other side ended it", arguments: [
        ("Operation timed out", nil, false, false), ("The network connection was lost", nil, false, false),
        // The server closed while we still wrote. Without a network, or without the local address of
        // the connection, it may not have been the server.
        ("Broken pipe", nil, true, true), ("Broken pipe", .network, true, false), ("Broken pipe", .address, true, false),
    ] as [(String, MissingPart?, Bool, Bool)])
    func endOfConnection(reason: String, missing: MissingPart?, blamesPackets: Bool, blamesServer: Bool) async throws {
        let harness = try await AttachmentHarness.start {
            $0.linkEstablishmentTimeout = 30
            $0.largePacketTimeout = 60
        }
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            maximumMTU: LinkRequest.maximumMTU, largestPacket: LinkRequest.defaultMTU
        )
        try await harness.announcePeer()
        await harness.sendFile()
        let core = harness.engine.core
        for _ in 0 ..< 500 where await !core.awaitsLargePackets { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await core.awaitsLargePackets)
        let server = try #require(await core.connections.keys.first)
        await core.loseConnection(reason, missing: missing)
        #expect(await (core.defaultMTUDestinations[PeerFactory.destination] != nil) == blamesPackets)
        #expect(await core.savedSmallPacketServers().count == (blamesServer ? 1 : 0))
        // The next contact behind that server does not pay for the same packets again.
        let next = await core.linkMTU(to: Data(repeating: 0x5A, count: 16), through: server)
        #expect(next == (blamesServer ? LinkRequest.defaultMTU : LinkRequest.maximumMTU))
        peer.stop()
        await harness.finish()
    }

    @Test("Large packets lost without a network cost the contact a minute of small ones, and the server nothing")
    func lossWithoutNetwork() async throws {
        let harness = try await AttachmentHarness.start {
            $0.linkEstablishmentTimeout = 30
            $0.largePacketTimeout = 1
        }
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            maximumMTU: LinkRequest.maximumMTU, largestPacket: LinkRequest.defaultMTU
        )
        try await harness.announcePeer()
        let core = harness.engine.core
        await core.loseNetwork()
        await harness.sendFile()
        #expect(await eventually(timeout: 60) { peer.resources.count == 1 })
        let until = try #require(await core.defaultMTUDestinations[PeerFactory.destination])
        #expect(until <= Date().addingTimeInterval(60))
        #expect(await core.largePackets.losses.isEmpty)
        await harness.finish()
    }

    @Test("On a slow connection the bar of large parts moves with what leaves, and Sent waits for the last part")
    func progressOfWaitingParts() async throws {
        let harness = try await AttachmentHarness.start { $0.linkEstablishmentTimeout = 30 }
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            maximumMTU: LinkRequest.maximumMTU
        )
        try await harness.presentServer("RNS", "1.6.2")
        try await harness.announcePeer()
        // About 20 kB/s, so that the four parts the peer asks for at once leave one by one.
        try await harness.engine.core.slowDownLargeParts()
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(60_000, seed: 9))]),
            directOnly: true, sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 60) { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(peer.resources.count == 1)
        let completed = harness.events.transfers(id).compactMap { state -> Int? in
            if case .progress(let value) = state { value.completed } else { nil }
        }
        // Without the parts that wait, the bar would go from 0 to its end in one step.
        #expect(Set(completed).count >= 4, "\(completed)")
        #expect(completed == completed.sorted())
        #expect(completed.last.map { $0 >= 60_000 } == true)
        await harness.finish()
    }

    @Test("Stop sending ends the upload of a file, and the next message goes on over the same link", arguments: [false, true])
    func stopSendingEndsTheUpload(throughRelay: Bool) async throws {
        let harness = try await AttachmentHarness.start {
            $0.linkEstablishmentTimeout = 2
            $0.directLinkAttempts = 1
            // The receiver pauses below, which must not look like lost large packets.
            $0.largePacketTimeout = 60
        }
        // A recipient that does not answer sends both messages to the relay.
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            mode: throughRelay ? .silent : .answer, maximumMTU: LinkRequest.maximumMTU
        )
        let relay = LinkAgent(
            node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue,
            maximumMTU: LinkRequest.maximumMTU
        )
        try await harness.presentServer("RNS", "1.6.2")
        try await harness.announcePeer()
        if throughRelay {
            harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", transferLimit: 1000))
            #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        }
        /// Sends a file of `size` bytes to the peer.
        func sendFile(_ id: UUID, size: Int) async {
            await harness.engine.send(
                id: id, to: PeerFactory.destination, content: "",
                attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(size, seed: 10))]),
                directOnly: !throughRelay, sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
            )
        }
        let (stopped, next) = (UUID(), UUID())
        let receiver = throughRelay ? relay : peer
        receiver.pauseAtNextPart()
        await sendFile(stopped, size: 900_000)
        #expect(await eventually(timeout: 30) { receiver.isPaused })
        // The next file waits behind the first one, on the same link.
        await sendFile(next, size: 20_000)
        #expect(await harness.engine.core.waitsOnLink(next))
        #expect(receiver.resources.isEmpty)
        let links = receiver.linkRequests
        await harness.engine.stopSending(id: stopped)
        receiver.resume()

        // A link sends one file at a time: the next one leaves only once the first is gone.
        #expect(await eventually(timeout: 10) {
            harness.events.outbound(next).contains { throughRelay ? isStored($0) : isDelivered($0) }
        })
        #expect(receiver.resources.count == 1)
        #expect(receiver.resources.first.map { $0.data.count < 30_000 } == true)
        // The receiver was told, so it keeps nothing of the first file.
        #expect(receiver.seen.transfers.contains {
            if case .resourceFailed(_, false, .cancelledBySender) = $0.event { true } else { false }
        })
        #expect(receiver.linkRequests == links, "the link stays open")
        // Nothing of the stopped message is reported as an outcome.
        #expect(!harness.events.outbound(stopped).contains { isStored($0) || isDelivered($0) || $0 == .storageUnconfirmed(node: relay.destinationHash) })
        #expect(!harness.events.transfers(next).contains(.interrupted))
        await harness.finish()
    }

    @Test("A message sent directly only never goes to a relay, and waits for a link inside its window")
    func directOnlySkipsRelay() async throws {
        let harness = try await AttachmentHarness.start { $0.retryInterval = 30 }
        let silentPeer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, mode: .silent)
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "", attachments: LXMFAttachmentFields(files: [.init(name: "a.bin", data: noise(5_000, seed: 2))]),
            directOnly: true, sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .retrying(.recipientUnreachable) })
        #expect(silentPeer.linkRequests == 2)
        try await Task.sleep(for: .milliseconds(500))
        // The relay may be asked for our inbox, but it never receives a deposit.
        #expect(relay.resources.isEmpty)
        #expect(!harness.events.outbound(id).contains { if case .sendingToRelay = $0 { return true } else { return false } })
        await harness.finish()
    }

    @Test("A message with attachments sent to us is received with them, and its transfer is reported with the sender")
    func inboundAttachments() async throws {
        let harness = try await AttachmentHarness.start()
        try await harness.announcePeer()
        let agent = try await InitiatorAgent(node: harness.node)
        #expect(await eventually { agent.isActive })
        try agent.identify()
        let fields = LXMFAttachmentFields(
            files: [.init(name: "North ridge.gpx", data: noise(30_000, seed: 3))],
            audio: .init(mode: LXMFAudioMode.opusOgg, data: Data([1, 2, 3]))
        )
        let message = LXMFMessage(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery), sourceHash: PeerFactory.destination,
            content: "", attachments: fields
        )
        let packed = try message.pack(signer: TestKeys.peer)
        try await Task.sleep(for: .milliseconds(200))
        try agent.sendResource(packed.bytes)
        #expect(await eventually(timeout: 15) { !harness.events.received.isEmpty })
        let received = try #require(harness.events.received.first)
        #expect(received.content.isEmpty)
        #expect(received.attachments == fields)
        #expect(received.signature == .valid)
        let transfers = harness.events.inboundTransfers
        #expect(transfers.first.map { if case .receiving = $0.state { return true } else { return false } } == true)
        #expect(transfers.contains { $0.state == .completed && $0.sender == PeerFactory.destination })
        await harness.finish()
    }

    @Test("A file whose sender stops it leaves nothing to show, while one cut off stays as interrupted", arguments: [false, true])
    func inboundCancelled(bySender: Bool) async throws {
        let harness = try await AttachmentHarness.start()
        try await harness.announcePeer()
        let agent = try await InitiatorAgent(node: harness.node)
        #expect(await eventually { agent.isActive })
        try agent.identify()
        try await Task.sleep(for: .milliseconds(200))
        // Of several segments, and far from complete when it stops.
        let hash = try agent.sendResource(Data(repeating: 5, count: 9_000_000))
        #expect(await eventually(timeout: 10) { !harness.events.inboundTransfers.isEmpty })
        #expect(harness.events.inboundTransfers.first?.sender == PeerFactory.destination)
        if bySender { agent.cancelResource(hash) } else { agent.close() }
        #expect(await eventually(timeout: 10) {
            harness.events.inboundTransfers.last?.state == (bySender ? .cancelled : .interrupted)
        })
        #expect(harness.events.inboundTransfers.last?.id == harness.events.inboundTransfers.first?.id)
        #expect(harness.events.received.isEmpty)
        await harness.finish()
    }

    @Test("A resource above the local limit is refused, and the refusal names the sender and the limit")
    func inboundTooLarge() async throws {
        let harness = try await AttachmentHarness.start { $0.maximumIncomingResourceSize = 20_000 }
        try await harness.announcePeer()
        let agent = try await InitiatorAgent(node: harness.node)
        #expect(await eventually { agent.isActive })
        try agent.identify()
        try await Task.sleep(for: .milliseconds(200))
        try agent.sendResource(noise(60_000, seed: 4))
        #expect(await eventually(timeout: 10) {
            harness.events.inboundTransfers.contains {
                if case .refused(let size, 20_000) = $0.state { return size >= 60_000 && $0.sender == PeerFactory.destination }
                return false
            }
        })
        #expect(harness.events.received.isEmpty)
        await harness.finish()
    }
}

extension EngineCore {
    /// Waits until a message was handed to a link that is still sending an earlier one.
    fileprivate func waitsOnLink(_ id: UUID) async -> Bool {
        for _ in 0 ..< 1_500 {
            if let message = outbound[id] {
                let transfer: (Data?, Data?) = if case .directSending(let linkID) = message.phase {
                    (message.directTransfer?.transferID, linkID)
                } else {
                    (message.depositTransfer, message.depositLink)
                }
                if let hash = transfer.0, let resources = transfer.1.flatMap({ links[$0]?.initiator.transfers?.outgoingResources }) {
                    return resources.count == 2 && resources.last == hash
                }
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Makes the send queue of the only connection measure a slow round of large parts.
    fileprivate func slowDownLargeParts() async throws {
        let queue = try #require(connections.values.first?.queue)
        let link = Data(repeating: 0x5A, count: 16)
        let part = LinkPacket.build(
            destination: link, packetType: .data, context: LinkPacket.Context.resource, payload: Data(repeating: 1, count: 5_000)
        )
        queue.add(OutgoingPacket(raw: part, purpose: .link("RESOURCE PART")))
        try await Task.sleep(for: .milliseconds(250))
        queue.noteAnswer(on: link, rtt: 0)
    }
}
