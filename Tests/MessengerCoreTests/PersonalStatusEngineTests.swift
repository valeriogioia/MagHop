// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// An engine connected to a fake node that plays the peer, for personal statuses.
private struct StatusHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts a fake node and an engine connected to it, with the peer announced when asked.
    static func start(announce: Data? = nil) async throws -> StatusHarness {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration()
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Statuses", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        node.send(PeerFactory.relayed(try announce ?? PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
        return StatusHarness(node: node, engine: engine, events: events)
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }

    /// The LXMF messages the engine sent to the peer as single packets, opened by the peer.
    func messagesToPeer() throws -> [LXMFMessage.Unpacked] {
        try MessengerCoreTests.messagesToPeer(node).map { packet in
            let opened = try LXMFOpportunisticReceive.open(
                try Packet(raw: Data([packet.raw[0] & 0x0F, 1]) + packet.raw.dropFirst(18)), identity: TestKeys.peer
            ).get()
            return try LXMFMessage.unpack(opened.lxmfData)
        }
    }

    /// The `.statusMessage` events so far.
    var statusMessages: [IncomingStatusMessage] {
        events.all.compactMap {
            if case .statusMessage(let message) = $0 { return message }
            return nil
        }
    }
}

/// An opportunistic message from the peer to the engine with `fields`, as a node delivers it.
private func peerPacket(_ content: String, fields: [MsgPackPair]) throws -> Data {
    let engineIdentity = TestKeys.engine
    let recipient = LXMFRecipient(
        destinationHash: engineIdentity.destinationHash(for: .lxmfDelivery), publicKey: engineIdentity.publicKey,
        ratchet: nil, stampCost: nil, displayName: nil, pathHops: 1,
        receivedFrom: engineIdentity.destinationHash(for: .lxmfDelivery)
    )
    let message = LXMFMessage(
        destinationHash: recipient.destinationHash, sourceHash: PeerFactory.destination, content: content, fields: fields
    )
    var raw = try LXMFOpportunisticDelivery.build(message: message, signer: TestKeys.peer, recipient: recipient).packet
    raw[1] = 1
    return raw
}

@Suite("Personal statuses in the engine", .serialized)
struct PersonalStatusEngineTests {
    @Test("New messages carry the marker at the status version; older ones keep the photo version")
    func markerVersions() async throws {
        let harness = try await StatusHarness.start()
        let photoSince = Date().addingTimeInterval(-7200)
        let statusSince = Date().addingTimeInterval(-60)
        await harness.engine.setProfilePhotoMarker(since: photoSince)
        await harness.engine.setPersonalStatusMarker(since: statusSince)
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: "New")
        await harness.engine.send(
            id: UUID(), to: PeerFactory.destination, content: "Between", sentAt: statusSince.addingTimeInterval(-600)
        )
        // Two messages; on a loaded machine one may also be sent again once its short proof
        // timeout has passed, as the same message: count distinct messages, never trap.
        #expect(await eventually { (try? Set(harness.messagesToPeer().map(\.contentText)).count) == 2 })
        let byText = Dictionary(try harness.messagesToPeer().map { ($0.contentText, $0) }, uniquingKeysWith: { first, _ in first })
        let new = try #require(byText["New"])
        #expect(LXMFPersonalStatus.carriesMarker(new.fields) && LXMFProfilePhoto.carriesMarker(new.fields))
        let between = try #require(byText["Between"])
        #expect(!LXMFPersonalStatus.carriesMarker(between.fields) && LXMFProfilePhoto.carriesMarker(between.fields))
        await harness.finish()
    }

    @Test("Status messages are reported once, never as messages, and the marker is reported")
    func receives() async throws {
        let harness = try await StatusHarness.start()
        let status = try peerPacket("", fields: LXMFPersonalStatus.statusFields(revision: 5, text: "Hiking"))
        harness.node.send(status)
        harness.node.send(status)
        harness.node.send(try peerPacket("", fields: LXMFPersonalStatus.removalFields(revision: 6)))
        harness.node.send(try peerPacket("Marked", fields: LXMFPersonalStatus.markerFields()))
        #expect(await eventually { harness.statusMessages.count == 2 && harness.events.received.count == 1 })
        #expect(harness.statusMessages.map(\.payload) == [.status(revision: 5, text: "Hiking"), .removal(revision: 6)])
        let received = try #require(harness.events.received.first)
        #expect(received.content == "Marked" && received.supportsPersonalStatus && received.supportsProfilePhotos)
        // A malformed status payload is hidden too.
        let broken: [MsgPackPair] = [
            MsgPackPair(key: .int(0xFB), value: .string(LXMFPersonalStatus.customType)),
            MsgPackPair(key: .int(0xFC), value: .binary(Data([0x93, 0x04, 0x05, 0x07]))),
        ]
        harness.node.send(try peerPacket("Hidden", fields: broken))
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.events.received.count == 1)
        #expect(harness.statusMessages.count == 2)
        await harness.finish()
    }

    @Test("A status sent for the app is hidden, signed and unmarked")
    func sends() async throws {
        let harness = try await StatusHarness.start()
        await harness.engine.setPersonalStatusMarker(since: .distantPast)
        let issuedAt = Date(timeIntervalSince1970: 1_800_000_000)
        await harness.engine.sendStatusMessage(
            id: UUID(), to: PeerFactory.destination, payload: .status(revision: 77, text: "Busy"), issuedAt: issuedAt,
            retryUntil: Date().addingTimeInterval(60)
        )
        #expect(await eventually { (try? harness.messagesToPeer().isEmpty) == false })
        // One message (sent again once its short proof timeout has passed, on a loaded machine).
        #expect(Set(try harness.messagesToPeer().map(\.hash)).count == 1)
        let message = try #require(try harness.messagesToPeer().first)
        #expect(message.contentText.isEmpty && message.titleText.isEmpty)
        #expect(LXMFPersonalStatus.parse(fields: message.fields) == .status(revision: 77, text: "Busy"))
        #expect(!LXMFPersonalStatus.carriesMarker(message.fields))
        #expect(message.signatureStatus(senderPublicKey: TestKeys.engine.publicKey) == .valid)
        await harness.finish()
    }

    @Test("An announce with a public status extension reports it")
    func publicStatus() async throws {
        let name: [UInt8] = [0xc4, 0x04] + Array("Peer".utf8)
        let appData = Data([0x94] + name + [0x0d, 0x91, 0x00, 0x93, 0x01, 0x00, 0x81, 0xa1, 0x73, 0xa4] + Array("Away".utf8))
        let announce = try AnnounceBuilder.build(
            identity: TestKeys.peer, fullName: LXMFDeliveryAnnounce.fullName, appData: appData, stamp: TestKeys.peerStamp,
            linkCost: EngineConfiguration.lxmfDeliveryLinkCost
        )
        let harness = try await StatusHarness.start(announce: announce)
        #expect(harness.events.peers.first?.publicStatus == .text("Away"))
        #expect(harness.events.peers.first?.displayName == "Peer")
        await harness.finish()
    }
}
