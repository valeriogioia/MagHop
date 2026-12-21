// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// An engine connected to a fake node that plays the peer, for profile photos.
private struct ProfileHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts a fake node and an engine connected to it, with the peer announced.
    static func start(announcePeer: Bool = true) async throws -> ProfileHarness {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration()
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Profiles", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        if announcePeer {
            node.send(PeerFactory.relayed(try PeerFactory.announce()))
            #expect(await eventually { !events.peers.isEmpty })
        }
        return ProfileHarness(node: node, engine: engine, events: events)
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

    /// The `.profileMessage` events so far.
    var profileMessages: [IncomingProfileMessage] {
        events.all.compactMap {
            if case .profileMessage(let message) = $0 { return message }
            return nil
        }
    }

    /// The `.outboundMessage` events so far, by id.
    var builtHashes: [UUID: Data] {
        Dictionary(events.all.compactMap {
            if case .outboundMessage(let id, let hash, _) = $0 { return (id, hash) }
            return nil
        }, uniquingKeysWith: { $1 })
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

@Suite("Profile photos in the engine", .serialized)
struct ProfilePhotoEngineTests {
    @Test("Messages written since the marker date carry the marker, next to the receipt marker, with the reported hash")
    func markerOnNewMessages() async throws {
        let harness = try await ProfileHarness.start()
        let since = Date().addingTimeInterval(-60)
        await harness.engine.setProfilePhotoMarker(since: since)
        await harness.engine.setRequestsDeliveryReceipts(true)
        let marked = UUID()
        await harness.engine.send(id: marked, to: PeerFactory.destination, content: "Marked")
        let older = UUID()
        await harness.engine.send(
            id: older, to: PeerFactory.destination, content: "Written before", sentAt: since.addingTimeInterval(-3600)
        )
        await harness.engine.setProfilePhotoMarker(since: nil)
        let plain = UUID()
        await harness.engine.send(id: plain, to: PeerFactory.destination, content: "Plain")
        // Three messages; on a loaded machine one may also be sent again once its short proof
        // timeout has passed, as the same message.
        #expect(await eventually { (try? Set(harness.messagesToPeer().map(\.contentText)).count) == 3 })
        let byText = Dictionary(try harness.messagesToPeer().map { ($0.contentText, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byText.count == 3)
        let first = try #require(byText["Marked"])
        #expect(LXMFProfilePhoto.carriesMarker(first.fields))
        #expect(LXMFDeliveryReceipt.carriesMarker(first.fields))
        #expect(harness.builtHashes[marked] == first.hash)
        #expect(!LXMFProfilePhoto.carriesMarker(try #require(byText["Written before"]).fields))
        #expect(!LXMFProfilePhoto.carriesMarker(try #require(byText["Plain"]).fields))
        await harness.finish()
    }

    @Test("A received message reports whether its sender supports profile photos")
    func receivedMarker() async throws {
        let harness = try await ProfileHarness.start()
        harness.node.send(try peerPacket("Marked", fields: LXMFProfilePhoto.markerFields()))
        harness.node.send(try peerPacket("Plain", fields: []))
        // A loaded machine may deliver or report a message twice: count distinct messages, and
        // never trap on a duplicate.
        #expect(await eventually { Set(harness.events.received.map(\.content)).count == 2 })
        let byText = Dictionary(harness.events.received.map { ($0.content, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byText["Marked"]?.supportsProfilePhotos == true)
        #expect(byText["Plain"]?.supportsProfilePhotos == false)
        await harness.finish()
    }

    @Test("Valid profile messages are reported once and never as messages; early ones wait for the key, malformed ones are dropped")
    func receivesProfileMessages() async throws {
        let harness = try await ProfileHarness.start(announcePeer: false)
        // The sender is not known yet: the message cannot be verified and waits for the key.
        harness.node.send(try peerPacket("", fields: LXMFProfilePhoto.invalidationFields(revision: 4)))
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.profileMessages.isEmpty)

        // The announce brings the key: the waiting message is verified and reported.
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        #expect(await eventually { harness.profileMessages.map(\.payload) == [.invalidation(revision: 4)] })
        let image = Data(repeating: 0xAB, count: 120)
        let photo = try peerPacket("", fields: LXMFProfilePhoto.photoFields(revision: 9, image: image))
        harness.node.send(photo)
        harness.node.send(photo)
        harness.node.send(try peerPacket("", fields: LXMFProfilePhoto.requestFields(heldRevision: 0)))
        #expect(await eventually { harness.profileMessages.count == 3 })
        #expect(harness.profileMessages.map(\.payload) == [
            .invalidation(revision: 4), .photo(revision: 9, image: image), .request(heldRevision: 0),
        ])
        #expect(harness.profileMessages.allSatisfy { $0.source == PeerFactory.destination && $0.route == .opportunistic })

        // Malformed or unknown payloads of our type are hidden too, even with text.
        let broken: [MsgPackPair] = [
            MsgPackPair(key: .int(0xFB), value: .string(LXMFProfilePhoto.customType)),
            MsgPackPair(key: .int(0xFC), value: .binary(Data([0x92, 0x01, 0xc4]))),
        ]
        harness.node.send(try peerPacket("Hidden", fields: broken))
        harness.node.send(try peerPacket("Visible", fields: []))
        #expect(await eventually { harness.events.received.count == 1 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(harness.events.received.map(\.content) == ["Visible"])
        #expect(harness.profileMessages.count == 3)
        await harness.finish()
    }

    @Test("A profile message sent for the app is hidden, signed, unmarked, and never built as a message")
    func sendsProfileMessage() async throws {
        let harness = try await ProfileHarness.start()
        await harness.engine.setProfilePhotoMarker(since: .distantPast)
        await harness.engine.setRequestsDeliveryReceipts(true)
        let id = UUID()
        let issuedAt = Date(timeIntervalSince1970: 1_800_000_000)
        await harness.engine.sendProfileMessage(
            id: id, to: PeerFactory.destination, payload: .invalidation(revision: 77), issuedAt: issuedAt,
            retryUntil: Date().addingTimeInterval(60)
        )
        #expect(await eventually { (try? harness.messagesToPeer().count) == 1 })
        let message = try #require(try harness.messagesToPeer().first)
        #expect(message.contentText.isEmpty && message.titleText.isEmpty)
        #expect(message.timestamp == issuedAt.timeIntervalSince1970)
        #expect(LXMFProfilePhoto.parse(fields: message.fields) == .invalidation(revision: 77))
        #expect(!LXMFProfilePhoto.carriesMarker(message.fields))
        #expect(!LXMFDeliveryReceipt.carriesMarker(message.fields))
        #expect(message.signatureStatus(senderPublicKey: TestKeys.engine.publicKey) == .valid)
        #expect(harness.builtHashes.isEmpty)

        // Payloads out of bounds fail at once.
        let invalid = UUID()
        await harness.engine.sendProfileMessage(
            id: invalid, to: PeerFactory.destination, payload: .photo(revision: 0, image: Data()), issuedAt: issuedAt,
            retryUntil: Date()
        )
        #expect(await eventually {
            harness.events.outbound(invalid).contains { if case .failed = $0 { return true } else { return false } }
        })
        await harness.finish()
    }
}
