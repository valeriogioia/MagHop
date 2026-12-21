// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import os
import RNSKit
import Testing

/// Collects the engine's log lines, without the clock time in front.
private final class ReceiptLogLines: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// The closure to give the engine.
    var handler: @Sendable (String) -> Void {
        { [lines] line in
            let text = line.split(separator: " ", maxSplits: 1).last.map(String.init) ?? line
            lines.withLock { $0.append(text) }
        }
    }

    /// Every line so far.
    var all: [String] {
        lines.withLock { $0 }
    }
}

/// An engine connected to a fake node that plays the peer, for delivery receipts.
private struct ReceiptHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    let lines: ReceiptLogLines
    let port: UInt16

    /// Starts a fake node and an engine connected to it, with the peer announced.
    static func start(announcePeer: Bool = true) async throws -> ReceiptHarness {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = ReceiptLogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(),
            logHandler: lines.handler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Receipts", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        if announcePeer {
            node.send(PeerFactory.relayed(try PeerFactory.announce()))
            #expect(await eventually { !events.peers.isEmpty })
        }
        return ReceiptHarness(node: node, engine: engine, events: events, lines: lines, port: port)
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

    /// The `.outboundMessage` events so far.
    var builtMessages: [(id: UUID, hash: Data, requestsReceipt: Bool)] {
        events.all.compactMap {
            if case .outboundMessage(let id, let hash, let requests) = $0 { return (id, hash, requests) }
            return nil
        }
    }

    /// The `.deliveryReceipt` events so far.
    var receipts: [IncomingDeliveryReceipt] {
        events.all.compactMap {
            if case .deliveryReceipt(let receipt) = $0 { return receipt }
            return nil
        }
    }
}

/// An opportunistic message from the peer to the engine with `fields`, as a node delivers it.
private func peerMessage(_ content: String, fields: [MsgPackPair]) throws -> (packet: Data, hash: Data) {
    let engineIdentity = TestKeys.engine
    let recipient = LXMFRecipient(
        destinationHash: engineIdentity.destinationHash(for: .lxmfDelivery), publicKey: engineIdentity.publicKey,
        ratchet: nil, stampCost: nil, displayName: nil, pathHops: 1,
        receivedFrom: engineIdentity.destinationHash(for: .lxmfDelivery)
    )
    let message = LXMFMessage(
        destinationHash: recipient.destinationHash, sourceHash: PeerFactory.destination, content: content, fields: fields
    )
    let built = try LXMFOpportunisticDelivery.build(message: message, signer: TestKeys.peer, recipient: recipient)
    var raw = built.packet
    raw[1] = 1
    return (raw, built.packed.hash)
}

@Suite("Delivery receipts in the engine", .serialized)
struct DeliveryReceiptEngineTests {
    @Test("New messages carry the marker only while the setting is on, and their hash is reported")
    func markerFollowsSetting() async throws {
        let harness = try await ReceiptHarness.start()
        let plain = UUID()
        await harness.engine.send(id: plain, to: PeerFactory.destination, content: "No marker by default")
        await harness.engine.setRequestsDeliveryReceipts(true)
        let marked = UUID()
        await harness.engine.send(id: marked, to: PeerFactory.destination, content: "With marker")
        await harness.engine.setRequestsDeliveryReceipts(false)
        let off = UUID()
        await harness.engine.send(id: off, to: PeerFactory.destination, content: "Off again")
        // Three messages; on a loaded machine one may also be sent again once its short proof
        // timeout has passed, as the same message: count distinct messages, never trap.
        #expect(await eventually { (try? Set(harness.messagesToPeer().map(\.contentText)).count) == 3 })
        let sent = try harness.messagesToPeer()
        let byText = Dictionary(sent.map { ($0.contentText, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(LXMFDeliveryReceipt.carriesMarker(try #require(byText["With marker"]).fields))
        #expect(!LXMFDeliveryReceipt.carriesMarker(try #require(byText["No marker by default"]).fields))
        #expect(!LXMFDeliveryReceipt.carriesMarker(try #require(byText["Off again"]).fields))

        let built = harness.builtMessages
        #expect(built.map(\.id) == [plain, marked, off])
        #expect(built.map(\.requestsReceipt) == [false, true, false])
        #expect(built[1].hash == byText["With marker"]?.hash)
        #expect(built[0].hash == byText["No marker by default"]?.hash)
        await harness.finish()
    }

    @Test("Sizes count the receipt marker byte for byte, and the engine's size check includes it")
    func sizeCountsMarker() async throws {
        let attachments = LXMFAttachmentFields(files: [.init(name: "notes.txt", data: Data(repeating: 0x41, count: 3000))])
        let content = "Notes for tomorrow"
        let plain = LXMFMessage(
            destinationHash: PeerFactory.destination, sourceHash: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            content: content, attachments: attachments
        )
        let marked = plain.addingFields(LXMFDeliveryReceipt.markerFields())
        let plainSize = MessageSizing.packedLength(content: content, attachments: attachments)
        let markedSize = MessageSizing.packedLength(content: content, attachments: attachments, carriesReceiptMarker: true)
        #expect(plainSize == (try plain.pack(signer: TestKeys.engine)).bytes.count)
        #expect(markedSize == (try marked.pack(signer: TestKeys.engine)).bytes.count)
        #expect(markedSize > plainSize && markedSize - plainSize <= 26)
        var draft = AttachmentDraft()
        let added = draft.addFile(name: "notes.txt", data: Data(repeating: 0x41, count: 3000))
        #expect(added)
        #expect(draft.total(caption: content) == plainSize)
        #expect(draft.total(caption: content, carriesReceiptMarker: true) == markedSize)

        // An engine whose limit is the size without the marker refuses the marked message only.
        let node = try FakeNode()
        let port = try await node.start()
        var configuration = testConfiguration()
        configuration.maximumOutgoingMessageSize = plainSize
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Receipts", knownPeers: [])
        /// Whether the message was refused as too large.
        @Sendable func refused(_ id: UUID) -> Bool {
            events.all.contains {
                if case .outbound(id, .failed(let reason)) = $0 { return reason == OutboundStatus.tooLargeReason }
                return false
            }
        }
        await engine.setRequestsDeliveryReceipts(true)
        let withMarker = UUID()
        await engine.send(
            id: withMarker, to: PeerFactory.destination, content: content, attachments: attachments, directOnly: true,
            sentAt: Date(), retryUntil: nil
        )
        #expect(await eventually { refused(withMarker) })
        await engine.setRequestsDeliveryReceipts(false)
        let withoutMarker = UUID()
        await engine.send(
            id: withoutMarker, to: PeerFactory.destination, content: content, attachments: attachments, directOnly: true,
            sentAt: Date(), retryUntil: nil
        )
        try await Task.sleep(for: .milliseconds(300))
        #expect(!refused(withoutMarker))
        // A retry keeps its recorded choice, whatever the setting says now.
        let retried = UUID()
        await engine.setRequestsDeliveryReceipt(true, forMessage: retried)
        await engine.send(
            id: retried, to: PeerFactory.destination, content: content, attachments: attachments, directOnly: true,
            sentAt: Date(), retryUntil: nil
        )
        #expect(await eventually { refused(retried) })
        await engine.stop()
        node.stop()
    }

    @Test("Retrying or resuming a message with the marker reuses it instead of building a new one")
    func retryKeepsMarkedMessage() async throws {
        let harness = try await ReceiptHarness.start(announcePeer: false)
        await harness.engine.setRequestsDeliveryReceipts(true)
        let attachments = LXMFAttachmentFields(files: [.init(name: "notes.txt", data: Data("notes".utf8))])
        let sentAt = Date()
        for withAttachments in [true, false] {
            let id = UUID()
            let files = withAttachments ? attachments : LXMFAttachmentFields()
            await harness.engine.send(
                id: id, to: PeerFactory.destination, content: "Marked", attachments: files, directOnly: false,
                sentAt: sentAt, retryUntil: Date().addingTimeInterval(600)
            )
            #expect(await eventually { harness.builtMessages.contains { $0.id == id } })
            let built = harness.builtMessages.filter { $0.id == id }
            #expect(built.count == 1 && built[0].requestsReceipt)
            // Stopped, then Try again: the app hands back the message's own choice first.
            await harness.engine.stopSending(id: id)
            await harness.engine.setRequestsDeliveryReceipt(true, forMessage: id)
            await harness.engine.send(
                id: id, to: PeerFactory.destination, content: "Marked", attachments: files, directOnly: false,
                sentAt: sentAt, retryUntil: Date().addingTimeInterval(600)
            )
            #expect(await eventually { harness.lines.all.contains("MESSAGE \(id) retried (directly)")
                || harness.lines.all.contains("MESSAGE \(id) retried (through a relay)") }, "attachments \(withAttachments)")
            #expect(harness.builtMessages.filter { $0.id == id }.count == 1, "not built again")
        }
        // Set aside by stop(), then resumed after the next start: the same message goes on.
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "Resumed", attachments: attachments, directOnly: false,
            sentAt: sentAt, retryUntil: Date().addingTimeInterval(600)
        )
        #expect(await eventually { harness.builtMessages.contains { $0.id == id } })
        await harness.engine.stop()
        await harness.engine.setRequestsDeliveryReceipt(true, forMessage: id)
        await harness.engine.start(
            endpoint: NodeEndpoint(host: "127.0.0.1", port: harness.port), displayName: "Receipts", knownPeers: []
        )
        await harness.engine.resume(
            id: id, to: PeerFactory.destination, content: "Resumed", attachments: attachments, directOnly: false,
            sentAt: sentAt, retryUntil: Date().addingTimeInterval(600), lastAttemptAt: nil
        )
        #expect(await eventually { harness.lines.all.contains { $0.hasPrefix("MESSAGE \(id) resumed") } })
        #expect(harness.builtMessages.filter { $0.id == id }.count == 1, "not built again")
        await harness.finish()
    }

    @Test("A message's own marker choice overrides the setting once, keeping its hash")
    func overrideKeepsHash() async throws {
        let harness = try await ReceiptHarness.start()
        await harness.engine.setRequestsDeliveryReceipts(false)
        let id = UUID()
        await harness.engine.setRequestsDeliveryReceipt(true, forMessage: id)
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Resumed with its marker")
        #expect(await eventually { harness.builtMessages.count == 1 })
        #expect(harness.builtMessages.first?.requestsReceipt == true)
        // The choice is used once: the next new message follows the setting.
        let next = UUID()
        await harness.engine.send(id: next, to: PeerFactory.destination, content: "New")
        #expect(await eventually { harness.builtMessages.count == 2 })
        #expect(harness.builtMessages.last?.requestsReceipt == false)
        await harness.finish()
    }

    @Test("A received message reports whether it carries the marker")
    func receivedMarker() async throws {
        let harness = try await ReceiptHarness.start()
        harness.node.send(try peerMessage("Marked", fields: LXMFDeliveryReceipt.markerFields()).packet)
        harness.node.send(try peerMessage("Plain", fields: []).packet)
        // A loaded machine may deliver or report a message twice: count distinct messages, and
        // never trap on a duplicate.
        #expect(await eventually { Set(harness.events.received.map(\.content)).count == 2 })
        let byText = Dictionary(harness.events.received.map { ($0.content, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byText["Marked"]?.requestsDeliveryReceipt == true)
        #expect(byText["Marked"]?.signature == .valid)
        #expect(byText["Plain"]?.requestsDeliveryReceipt == false)
        await harness.finish()
    }

    @Test("A valid receipt is reported once and never as a message; one from an unknown sender waits for its key")
    func receivesReceipts() async throws {
        let harness = try await ReceiptHarness.start(announcePeer: false)
        let named = Data(repeating: 0x42, count: 32)
        // The sender is not known yet: the receipt cannot be verified and waits for the key.
        let earlyHashes = [Data(repeating: 1, count: 32)]
        let early = try peerMessage("", fields: LXMFDeliveryReceipt.receiptFields(messageHashes: earlyHashes))
        harness.node.send(early.packet)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.receipts.isEmpty)

        // The announce brings the key: the waiting receipt is verified and reported.
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        #expect(await eventually { harness.receipts.count == 1 })
        #expect(harness.receipts.first?.messageHashes == earlyHashes)
        let receipt = try peerMessage("", fields: LXMFDeliveryReceipt.receiptFields(messageHashes: [named]))
        harness.node.send(receipt.packet)
        harness.node.send(receipt.packet)
        #expect(await eventually { harness.receipts.count == 2 })
        let reported = try #require(harness.receipts.last)
        #expect(reported.source == PeerFactory.destination)
        #expect(reported.messageHashes == [named])
        #expect(reported.route == .opportunistic)

        // Malformed data of our type, without text, shows nothing; with text, the text is a message.
        let broken: [MsgPackPair] = [
            MsgPackPair(key: .int(0xFB), value: .string(LXMFDeliveryReceipt.customType)),
            MsgPackPair(key: .int(0xFC), value: .binary(Data([0x92, 0x01, 0xc4]))),
        ]
        harness.node.send(try peerMessage("", fields: broken).packet)
        harness.node.send(try peerMessage("Text survives", fields: broken).packet)
        #expect(await eventually { harness.events.received.count == 1 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(harness.events.received.map(\.content) == ["Text survives"])
        #expect(harness.receipts.count == 2)
        // The duplicate packet was proved but not reported again; no receipt is a message.
        #expect(!harness.events.received.contains { $0.content.isEmpty })
        await harness.finish()
    }

    @Test("A receipt sent for the app names the hashes, without content or marker, and is never built as a message")
    func sendsReceipt() async throws {
        let harness = try await ReceiptHarness.start()
        await harness.engine.setRequestsDeliveryReceipts(true)
        let id = UUID()
        let hashes = [Data(repeating: 7, count: 32), Data(repeating: 8, count: 32)]
        let issuedAt = Date(timeIntervalSince1970: 1_800_000_000)
        await harness.engine.sendDeliveryReceipt(
            id: id, to: PeerFactory.destination, messageHashes: hashes, issuedAt: issuedAt, retryUntil: Date().addingTimeInterval(60)
        )
        #expect(await eventually { (try? harness.messagesToPeer().count) == 1 })
        let message = try #require(try harness.messagesToPeer().first)
        #expect(message.contentText.isEmpty && message.titleText.isEmpty)
        #expect(message.timestamp == issuedAt.timeIntervalSince1970)
        #expect(LXMFDeliveryReceipt.parse(fields: message.fields) == .receipt(.init(messageHashes: hashes)))
        #expect(message.signatureStatus(senderPublicKey: TestKeys.engine.publicKey) == .valid)
        #expect(harness.builtMessages.isEmpty)
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        // The log tells the transmission as a receipt, not as an ordinary message.
        let transmission = try #require(harness.lines.all.first { $0.hasPrefix("RECEIPT >  \(id)") })
        #expect(!harness.lines.all.contains { $0.hasPrefix("MESSAGE >  \(id)") })
        let classified = try #require(ActivityClassifier.classify(transmission))
        #expect(classified.category == .messages)
        #expect(classified.summary == "Delivery receipt sent to {peer}")
        #expect(classified.destination == PeerFactory.destination)
        #expect(classified.messageID == id)

        // Invalid receipts fail at once.
        let invalid = UUID()
        await harness.engine.sendDeliveryReceipt(
            id: invalid, to: PeerFactory.destination, messageHashes: [], issuedAt: issuedAt, retryUntil: Date()
        )
        #expect(await eventually { harness.events.outbound(invalid).contains(where: isFailed) })
        await harness.finish()
    }
}
