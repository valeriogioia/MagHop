// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Contact cards in the engine", .serialized)
struct SharedContactEngineTests {
    static let eli = Data(hex: "21c45d3883d3cc96d2102278c1ffa8dc")!
    static let card = SharedContact(destination: eli, name: "Eli Brooks")

    /// The hashes reported for a message.
    func hashes(_ id: UUID, in harness: ReferenceHarness) -> [Data] {
        harness.events.all.compactMap { event in
            if case .outboundMessage(id, let hash, _) = event { return hash }
            return nil
        }
    }

    @Test("A card goes out as one packet with its text and one map for the card and the marker")
    func sendsCard() async throws {
        let harness = try await ReferenceHarness.start()
        await harness.engine.setRequestsDeliveryReceipts(true)
        await harness.engine.setPersonalStatusMarker(since: .distantPast)
        let id = UUID()
        let sentAt = Date()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: Self.card.fallbackText, contact: Self.card, sentAt: sentAt,
            retryUntil: nil, lastAttemptAt: nil
        )
        #expect(await eventually { (try? harness.messagesToPeer().isEmpty) == false },
                "statuses \(harness.events.outbound(id))\n\(harness.lines.tail)")
        let message = try #require(try harness.messagesToPeer().first)
        #expect(message.contentText == "Contact: Eli Brooks\nLXMF address: 21c45d3883d3cc96d2102278c1ffa8dc")
        #expect(LXMFContactCard.parse(fields: message.fields) == .card(.init(destination: Self.eli, name: "Eli Brooks")))
        #expect(LXMFDeliveryReceipt.carriesMarker(message.fields) && LXMFPersonalStatus.carriesMarker(message.fields))
        #expect(message.fields.mapValue?.count == 3)
        #expect(message.signatureStatus(senderPublicKey: TestKeys.engine.publicKey) == .valid)
        #expect(hashes(id, in: harness) == [message.hash])
        // The log names neither the person nor their address.
        #expect(harness.lines.tail.contains("a contact card"))
        #expect(!harness.lines.tail.contains("Eli") && !harness.lines.tail.contains(Self.eli.hex))
        await harness.finish()
    }

    @Test("Handed back after a stop, a card is the same LXMF message")
    func keepsHash() async throws {
        let harness = try await ReferenceHarness.start()
        await harness.engine.setPersonalStatusMarker(since: .distantPast)
        let id = UUID()
        let sentAt = Date()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: Self.card.fallbackText, contact: Self.card, sentAt: sentAt,
            retryUntil: nil, lastAttemptAt: nil
        )
        #expect(await eventually { !hashes(id, in: harness).isEmpty })
        await harness.engine.stop()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: Self.card.fallbackText, contact: Self.card, sentAt: sentAt,
            retryUntil: nil, lastAttemptAt: sentAt
        )
        #expect(await eventually { harness.events.outbound(id).filter { $0 == .queued }.count >= 2 })
        #expect(Set(hashes(id, in: harness)).count == 1)
        await harness.finish()
    }

    @Test("A card of the recipient, of ourselves or with a broken address is refused")
    func refusesCard() async throws {
        let harness = try await ReferenceHarness.start()
        for destination in [PeerFactory.destination, harness.engine.ownDestination, Data(count: 5)] {
            let card = SharedContact(destination: destination)
            let id = UUID()
            await harness.engine.send(
                id: id, to: PeerFactory.destination, content: card.fallbackText, contact: card, sentAt: Date(), retryUntil: nil,
                lastAttemptAt: nil
            )
            #expect(await eventually { harness.events.outbound(id).contains(where: isFailed) })
        }
        #expect(try harness.messagesToPeer().isEmpty)
        await harness.finish()
    }

    @Test("Received cards are reported; broken ones stay readable texts")
    func receivesCards() async throws {
        let harness = try await ReferenceHarness.start()
        let fields = try LXMFContactCard.fields(destination: Self.eli, name: "Eli Brooks")
        let broken = [MsgPackPair(key: .int(0xFD), value: .map([
            MsgPackPair(key: .string(LXMFContactCard.metaKey), value: .array([.binary(Data(count: 7))])),
        ]))]
        harness.node.send(try referencePacket(Self.card.fallbackText, fields: fields + LXMFDeliveryReceipt.markerFields()))
        harness.node.send(try referencePacket("Broken", fields: broken))
        harness.node.send(try referencePacket("", fields: try LXMFContactCard.fields(destination: Self.eli, name: nil)))
        harness.node.send(try referencePacket("With a file", fields: [
            MsgPackPair(key: .int(0x05), value: .array([.array([.string("a.txt"), .binary(Data("a".utf8))])])),
        ] + fields))
        #expect(await eventually { harness.events.received.count == 4 }, "\(harness.lines.tail)")
        let byText = Dictionary(harness.events.received.map { ($0.content, $0) }, uniquingKeysWith: { first, _ in first })
        let named = try #require(byText[Self.card.fallbackText])
        #expect(named.sharedContact == Self.card && named.requestsDeliveryReceipt && named.signature == .valid)
        #expect(byText["Broken"] != nil && byText["Broken"]?.sharedContact == nil)
        // A card without a text is never an empty message.
        #expect(byText["LXMF contact: \(Self.eli.hex)"]?.sharedContact == SharedContact(destination: Self.eli))
        #expect(byText["With a file"]?.attachments.files.count == 1 && byText["With a file"]?.sharedContact == nil)
        await harness.finish()
    }
}
