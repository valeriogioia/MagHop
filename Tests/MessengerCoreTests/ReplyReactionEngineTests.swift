// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import os
import RNSKit
import Testing

/// Collects the engine's log lines.
final class ReferenceLogLines: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// The closure to give the engine.
    var handler: @Sendable (String) -> Void {
        { [lines] line in lines.withLock { $0.append(line) } }
    }

    /// The last lines, for a failure message.
    var tail: String {
        lines.withLock { $0.suffix(25).joined(separator: "\n") }
    }
}

/// An engine connected to a fake node that plays the peer, for replies and reactions.
struct ReferenceHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    let lines: ReferenceLogLines

    /// Starts a fake node and an engine connected to it, with the peer announced.
    static func start() async throws -> ReferenceHarness {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = ReferenceLogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(),
            logHandler: lines.handler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Replies", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
        return ReferenceHarness(node: node, engine: engine, events: events, lines: lines)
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

    /// The `.reaction` events so far.
    var reactions: [IncomingReaction] {
        events.all.compactMap {
            if case .reaction(let reaction) = $0 { return reaction }
            return nil
        }
    }
}

/// An opportunistic message from the peer to the engine with `fields`, as a node delivers it.
func referencePacket(_ content: String, fields: [MsgPackPair], timestamp: Double = Date().timeIntervalSince1970) throws -> Data {
    let engineIdentity = TestKeys.engine
    let recipient = LXMFRecipient(
        destinationHash: engineIdentity.destinationHash(for: .lxmfDelivery), publicKey: engineIdentity.publicKey,
        ratchet: nil, stampCost: nil, displayName: nil, pathHops: 1,
        receivedFrom: engineIdentity.destinationHash(for: .lxmfDelivery)
    )
    let message = LXMFMessage(
        destinationHash: recipient.destinationHash, sourceHash: PeerFactory.destination, timestamp: timestamp, content: content,
        fields: fields
    )
    var raw = try LXMFOpportunisticDelivery.build(message: message, signer: TestKeys.peer, recipient: recipient).packet
    raw[1] = 1
    return raw
}

@Suite("Replies and reactions in the engine", .serialized)
struct ReplyReactionEngineTests {
    static let original = Data((0..<32).map { UInt8($0) })

    @Test("A reply goes out with the reference, the excerpt and the markers, and keeps its hash on retry")
    func sendsReply() async throws {
        let harness = try await ReferenceHarness.start()
        await harness.engine.setRequestsDeliveryReceipts(true)
        let id = UUID()
        let reply = OutgoingReply(messageHash: Self.original, quote: "Are we still on?")
        let sentAt = Date()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "Yes!", attachments: LXMFAttachmentFields(), directOnly: false,
            reply: reply, sentAt: sentAt, retryUntil: nil, lastAttemptAt: nil
        )
        #expect(await eventually { (try? harness.messagesToPeer().isEmpty) == false },
                "statuses \(harness.events.outbound(id)), packets \(MessengerCoreTests.messagesToPeer(harness.node).count)\n\(harness.lines.tail)")
        let message = try #require(try harness.messagesToPeer().first)
        #expect(message.contentText == "Yes!")
        #expect(LXMFReply.parse(fields: message.fields) == .reference(.init(messageHash: Self.original, quote: "Are we still on?")))
        #expect(LXMFDeliveryReceipt.carriesMarker(message.fields))
        #expect(message.signatureStatus(senderPublicKey: TestKeys.engine.publicKey) == .valid)
        let built = harness.events.all.compactMap { event -> Data? in
            if case .outboundMessage(id, let hash, _) = event { return hash }
            return nil
        }
        #expect(built.first == message.hash)
        await harness.finish()
    }

    @Test("A received reply reports its reference; a malformed one stays readable")
    func receivesReply() async throws {
        let harness = try await ReferenceHarness.start()
        harness.node.send(try referencePacket("Sure", fields: try LXMFReply.fields(replyingTo: Self.original, quote: "Lunch?")))
        harness.node.send(try referencePacket("Odd", fields: [MsgPackPair(key: .int(0x30), value: .binary(Data(count: 7)))]))
        #expect(await eventually { harness.events.received.count == 2 })
        let byText = Dictionary(harness.events.received.map { ($0.content, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byText["Sure"]?.reply == .reference(messageHash: Self.original, quote: "Lunch?"))
        #expect(byText["Odd"]?.reply == .malformed)
        await harness.finish()
    }

    @Test("Reactions and removals are reported, never as messages; malformed ones are hidden")
    func receivesReactions() async throws {
        let harness = try await ReferenceHarness.start()
        let reaction = try referencePacket(
            "Reacted ❤️ to a message.", fields: try LXMFReaction.reactionFields(target: Self.original, emoji: "❤️"),
            timestamp: 1_800_000_000
        )
        harness.node.send(reaction)
        harness.node.send(reaction)
        harness.node.send(try referencePacket(
            "Removed a reaction.", fields: try LXMFReaction.removalFields(target: Self.original), timestamp: 1_800_000_010
        ))
        harness.node.send(try referencePacket("Plain", fields: []))
        #expect(await eventually { harness.reactions.count == 2 && harness.events.received.count == 1 })
        #expect(harness.reactions.map(\.emoji) == ["❤️", nil])
        #expect(harness.reactions.allSatisfy { $0.target == Self.original && $0.source == PeerFactory.destination })
        #expect(harness.reactions.first?.sentAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(harness.reactions.first?.signature == .valid)
        #expect(harness.events.received.first?.content == "Plain")
        let broken = [MsgPackPair(key: .int(0x40), value: .map([MsgPackPair(key: .int(0), value: .binary(Self.original))]))]
        harness.node.send(try referencePacket("Reacted ? to a message.", fields: broken))
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.events.received.count == 1 && harness.reactions.count == 2)
        await harness.finish()
    }

    @Test("A reaction message carries the fallback text and no marker")
    func sendsReaction() async throws {
        let harness = try await ReferenceHarness.start()
        await harness.engine.setRequestsDeliveryReceipts(true)
        let issuedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        await harness.engine.sendReaction(
            id: id, to: PeerFactory.destination, target: Self.original, change: .react(emoji: "👍", replacing: true),
            issuedAt: issuedAt, retryUntil: Date().addingTimeInterval(60)
        )
        #expect(await eventually { (try? harness.messagesToPeer().isEmpty) == false },
                "statuses \(harness.events.outbound(id)), packets \(MessengerCoreTests.messagesToPeer(harness.node).count)\n\(harness.lines.tail)")
        let message = try #require(try harness.messagesToPeer().first)
        #expect(message.contentText == "Changed reaction to 👍.")
        #expect(message.timestamp == issuedAt.timeIntervalSince1970)
        #expect(LXMFReaction.parse(fields: message.fields) == .reaction(target: Self.original, emoji: "👍"))
        #expect(!LXMFDeliveryReceipt.carriesMarker(message.fields) && !LXMFProfilePhoto.carriesMarker(message.fields))
        await harness.finish()
    }
}
