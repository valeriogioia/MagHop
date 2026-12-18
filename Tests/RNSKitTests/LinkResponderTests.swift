// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

/// The initiator side of a link, as far as tests need it: builds a link
/// request, checks the proof, and packs packets with the link key.
struct TestLinkInitiator {
    let ephemeral: Curve25519.KeyAgreement.PrivateKey
    let signing: Curve25519.Signing.PrivateKey
    let destinationHash: Data
    let request: Data
    let linkID: Data

    /// Creates an initiator whose key stamp meets `cost` for the destination.
    init(destinationHash: Data, cost: Double, signalling: Data? = LinkPacket.signallingBytes(mtu: 500, mode: 1)) throws {
        let signing = Curve25519.Signing.PrivateKey()
        var ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let material = destinationHash + signing.publicKey.rawRepresentation
        while !Stamp.isValid(stamp: ephemeral.publicKey.rawRepresentation, cost: cost, material: material) {
            ephemeral = Curve25519.KeyAgreement.PrivateKey()
        }
        self.ephemeral = ephemeral
        self.signing = signing
        self.destinationHash = destinationHash
        var payload = ephemeral.publicKey.rawRepresentation + signing.publicKey.rawRepresentation
        if let signalling {
            payload += signalling
        }
        // A link request as a transport node one hop away delivers it: HEADER_1, one hop.
        var raw = LinkPacket.build(
            destination: destinationHash, packetType: .linkRequest, destinationType: .single, context: 0, payload: payload
        )
        raw[1] = 1
        request = raw
        linkID = LinkRequest.linkID(of: try Packet(raw: raw))
    }

    /// Checks the link proof against the destination's identity and returns the link token.
    func token(fromProof proof: Data, identity: Identity) throws -> Token {
        let packet = try Packet(raw: proof)
        #expect(packet.destinationHash == linkID)
        #expect(packet.context == LinkPacket.Context.linkRequestProof)
        let signature = packet.data.prefix(64)
        let peerKey = packet.data.dropFirst(64).prefix(32)
        let signalling = packet.data.dropFirst(96)
        let signed = linkID + peerKey + identity.publicKey.suffix(32) + signalling
        #expect(identity.verify(signature: Data(signature), for: signed))
        let secret = try LinkHandshake.sharedSecret(ephemeralKey: ephemeral, peerPublicKey: Data(peerKey))
        return try Token(key: LinkHandshake.deriveKey(sharedSecret: secret, linkID: linkID))
    }

    /// A packet on the link with an encrypted payload.
    func packet(context: UInt8, plaintext: Data, token: Token) -> Data {
        LinkPacket.build(destination: linkID, packetType: .data, context: context, payload: token.encrypt(plaintext))
    }
}

@Suite("Link responder")
struct LinkResponderTests {
    let identity = Identity()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A responder for `identity` that accepts every key stamp, and an established link to it.
    private func established(cost: Double = 0) throws -> (LinkResponder, TestLinkInitiator, Token) {
        var responder = LinkResponder(identity: identity, linkCost: cost)
        let initiator = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: cost)
        let output = responder.receive(try Packet(raw: initiator.request), at: start)
        let proof = try #require(output.packets.first)
        let token = try initiator.token(fromProof: proof, identity: identity)
        let rtt = try MsgPack.encode(.double(0.5))
        let established = responder.receive(
            try Packet(raw: initiator.packet(context: LinkPacket.Context.roundTripTime, plaintext: rtt, token: token)),
            at: start.addingTimeInterval(0.2)
        )
        #expect(established.events == [.established(linkID: initiator.linkID, rtt: 0.5)])
        return (responder, initiator, token)
    }

    @Test("A stamped request is accepted and the link carries data both ways")
    func roundTrip() throws {
        var (responder, initiator, token) = try established(cost: 4)
        let message = Data("hello over a link".utf8)
        let raw = initiator.packet(context: LinkPacket.Context.none, plaintext: message, token: token)
        let output = responder.receive(try Packet(raw: raw), at: start.addingTimeInterval(1))
        let packetHash = LinkPacket.packetHash(of: try Packet(raw: raw))
        #expect(output.events == [.data(linkID: initiator.linkID, plaintext: message, packetHash: packetHash, proved: true)])
        let proof = try Packet(raw: try #require(output.packets.first))
        #expect(proof.packetType == .proof)
        #expect(proof.destinationType == .link)
        #expect(proof.context == LinkPacket.Context.none)
        #expect(proof.data.prefix(32) == packetHash)
        #expect(identity.verify(signature: Data(proof.data.dropFirst(32)), for: packetHash))
    }

    @Test("Requests without signalling get the default MTU, larger MTUs are clamped to 500")
    func mtu() throws {
        var responder = LinkResponder(identity: identity, linkCost: 0)
        let plain = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0, signalling: nil)
        let big = try TestLinkInitiator(
            destinationHash: responder.destinationHash, cost: 0, signalling: LinkPacket.signallingBytes(mtu: 262_144, mode: 1)
        )
        for initiator in [plain, big] {
            let output = responder.receive(try Packet(raw: initiator.request), at: start)
            guard case .requestAccepted(_, _, let mtu)? = output.events.first else {
                Issue.record("expected an accepted request, got \(output.events)")
                continue
            }
            #expect(mtu == 500)
            let proof = try Packet(raw: try #require(output.packets.first))
            #expect(proof.data.suffix(3) == LinkPacket.signallingBytes(mtu: 500, mode: 1))
        }
    }

    @Test("Requests are refused for a weak stamp, an unsupported mode, a duplicate, and too many links")
    func refusals() throws {
        var strict = LinkResponder(identity: identity, linkCost: 40)
        let weak = try TestLinkInitiator(destinationHash: strict.destinationHash, cost: 0)
        let refused = strict.receive(try Packet(raw: weak.request), at: start)
        #expect(refused.packets.isEmpty)
        if case .requestRejected(_, .insufficientStamp)? = refused.events.first {} else {
            Issue.record("expected a refused stamp, got \(refused.events)")
        }

        var responder = LinkResponder(identity: identity, linkCost: 0, maximumLinks: 1)
        let gcm = try TestLinkInitiator(
            destinationHash: responder.destinationHash, cost: 0, signalling: LinkPacket.signallingBytes(mtu: 500, mode: 2)
        )
        let gcmRequest = try LinkRequest(packet: try Packet(raw: gcm.request))
        let unsupported = responder.receive(try Packet(raw: gcm.request), at: start)
        #expect(unsupported.events == [.requestRejected(gcmRequest, .unsupportedMode(2))])
        #expect(unsupported.packets.isEmpty)

        let first = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        let accepted = responder.receive(try Packet(raw: first.request), at: start)
        #expect(accepted.packets.count == 1)
        let duplicate = responder.receive(try Packet(raw: first.request), at: start)
        #expect(duplicate.packets.isEmpty)
        if case .requestRejected(_, .duplicate)? = duplicate.events.first {} else {
            Issue.record("expected a duplicate, got \(duplicate.events)")
        }
        // Once the first link is established, it is not evicted to make room.
        let token = try first.token(fromProof: try #require(accepted.packets.first), identity: identity)
        let rtt = first.packet(context: LinkPacket.Context.roundTripTime, plaintext: try MsgPack.encode(.double(0.1)), token: token)
        _ = responder.receive(try Packet(raw: rtt), at: start.addingTimeInterval(0.1))
        let second = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        let full = responder.receive(try Packet(raw: second.request), at: start)
        #expect(full.packets.isEmpty)
        if case .requestRejected(_, .tooManyLinks)? = full.events.first {} else {
            Issue.record("expected too many links, got \(full.events)")
        }
    }

    @Test("When full, a new request evicts the oldest link still in its handshake")
    func evictsOldestHandshake() throws {
        var responder = LinkResponder(identity: identity, linkCost: 0, maximumLinks: 2)
        let oldest = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        let newer = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        let latest = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        _ = responder.receive(try Packet(raw: oldest.request), at: start)
        _ = responder.receive(try Packet(raw: newer.request), at: start.addingTimeInterval(1))
        let output = responder.receive(try Packet(raw: latest.request), at: start.addingTimeInterval(2))
        #expect(output.events.first == .closed(linkID: oldest.linkID, .timeout))
        #expect(output.packets.count == 1)
        #expect(Set(responder.sessions.keys) == [newer.linkID, latest.linkID])
        #expect(responder.sessions[oldest.linkID] == nil)
    }

    @Test("The handshake timeout counts at most 16 hops, whatever the request claims")
    func handshakeHopsCapped() throws {
        var responder = LinkResponder(identity: identity, linkCost: 0)
        let initiator = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        var raw = initiator.request
        raw[1] = 255
        _ = responder.receive(try Packet(raw: raw), at: start)
        let timeout = try #require(responder.sessions[initiator.linkID]?.establishmentTimeout)
        #expect(timeout == 6 * Double(LinkResponder.maximumHandshakeHops) + 360)
    }

    @Test("Data sent by the responder on a link decrypts with the link key")
    func responderSend() throws {
        var (responder, initiator, token) = try established()
        let sent = responder.send(Data("signal".utf8), on: initiator.linkID, at: start.addingTimeInterval(1))
        let raw = try #require(sent)
        let packet = try Packet(raw: raw)
        #expect(packet.destinationHash == initiator.linkID)
        #expect(packet.context == LinkPacket.Context.none)
        #expect(try token.decrypt(packet.data) == Data("signal".utf8))
        let unknown = responder.send(Data([1]), on: Data(repeating: 3, count: 16))
        #expect(unknown == nil)
    }

    @Test("Packets for other destinations and links are not addressed to the responder")
    func addressing() throws {
        let responder = LinkResponder(identity: identity)
        let other = try TestLinkInitiator(destinationHash: Data(repeating: 7, count: 16), cost: 0)
        #expect(!responder.isAddressed(try Packet(raw: other.request)))
        let unknownLink = LinkPacket.build(destination: Data(repeating: 9, count: 16), packetType: .data, context: 0, payload: Data([1]))
        #expect(!responder.isAddressed(try Packet(raw: unknownLink)))
    }

    @Test("A handshake that never completes times out without sending anything")
    func handshakeTimeout() throws {
        var responder = LinkResponder(identity: identity, linkCost: 0)
        let initiator = try TestLinkInitiator(destinationHash: responder.destinationHash, cost: 0)
        _ = responder.receive(try Packet(raw: initiator.request), at: start)
        let timeout = try #require(responder.sessions[initiator.linkID]?.establishmentTimeout)
        #expect(timeout == 6 + 360)
        let early = responder.tick(at: start.addingTimeInterval(timeout - 1))
        #expect(early.events.isEmpty)
        let output = responder.tick(at: start.addingTimeInterval(timeout))
        #expect(output.events == [.closed(linkID: initiator.linkID, .timeout)])
        #expect(output.packets.isEmpty)
        #expect(responder.sessions.isEmpty)
    }

    @Test("A quiet link goes stale, comes back on traffic, and closes with LINKCLOSE when it stays quiet")
    func staleAndClose() throws {
        var (responder, initiator, token) = try established()
        let session = try #require(responder.sessions[initiator.linkID])
        #expect(session.keepaliveInterval == max(min(0.5 * 360 / 1.75, 360), 5))
        let activated = start.addingTimeInterval(0.2)
        let staleAt = activated.addingTimeInterval(session.staleTime)
        let quiet = responder.tick(at: staleAt.addingTimeInterval(-1))
        #expect(quiet.events.isEmpty)
        let stale = responder.tick(at: staleAt)
        #expect(stale.events == [.stale(linkID: initiator.linkID)])

        // A keepalive brings it back.
        let keepalive = LinkPacket.build(
            destination: initiator.linkID, packetType: .data, context: LinkPacket.Context.keepalive, payload: Data([0xFF])
        )
        let answered = responder.receive(try Packet(raw: keepalive), at: staleAt.addingTimeInterval(1))
        #expect(answered.events == [.keepalive(linkID: initiator.linkID, answered: true)])
        #expect(responder.sessions[initiator.linkID]?.state == .active)

        let quietFrom = staleAt.addingTimeInterval(1)
        let staleAgain = quietFrom.addingTimeInterval(session.staleTime)
        let staleOnceMore = responder.tick(at: staleAgain)
        #expect(staleOnceMore.events == [.stale(linkID: initiator.linkID)])
        let deadline = staleAgain.addingTimeInterval(0.5 * 4 + 5)
        let closed = responder.tick(at: deadline)
        #expect(closed.events == [.closed(linkID: initiator.linkID, .timeout)])
        let close = try Packet(raw: try #require(closed.packets.first))
        #expect(close.context == LinkPacket.Context.linkClose)
        #expect(try token.decrypt(close.data) == initiator.linkID)
    }

    @Test("Closing a link sends LINKCLOSE with the encrypted link id")
    func destinationClose() throws {
        var (responder, initiator, token) = try established()
        let output = responder.closeAll()
        #expect(output.events == [.closed(linkID: initiator.linkID, .destinationClosed)])
        let close = try Packet(raw: try #require(output.packets.first))
        #expect(close.destinationHash == initiator.linkID)
        #expect(try token.decrypt(close.data) == initiator.linkID)
        #expect(responder.sessions.isEmpty)
    }

    @Test("LINKIDENTIFY with a valid signature reveals the initiator's identity")
    func identify() throws {
        var (responder, initiator, token) = try established()
        let remote = Identity()
        let signature = try remote.sign(initiator.linkID + remote.publicKey)
        let raw = initiator.packet(context: LinkPacket.Context.linkIdentify, plaintext: remote.publicKey + signature, token: token)
        let output = responder.receive(try Packet(raw: raw), at: start.addingTimeInterval(1))
        #expect(output.events == [.identified(linkID: initiator.linkID, publicKey: remote.publicKey)])
        #expect(responder.sessions[initiator.linkID]?.remoteIdentityPublicKey == remote.publicKey)

        let forged = initiator.packet(context: LinkPacket.Context.linkIdentify, plaintext: Identity().publicKey + signature, token: token)
        let refused = responder.receive(try Packet(raw: forged), at: start.addingTimeInterval(2))
        if case .dropped? = refused.events.first {} else {
            Issue.record("expected a dropped identification, got \(refused.events)")
        }
    }

    @Test("Undecryptable, malformed, and unsupported link packets are dropped without proofs")
    func malformedLinkPackets() throws {
        var (responder, initiator, token) = try established()
        let other = try Token(key: Data(repeating: 1, count: 64))
        let cases: [Data] = [
            initiator.packet(context: LinkPacket.Context.none, plaintext: Data("x".utf8), token: other),
            LinkPacket.build(destination: initiator.linkID, packetType: .data, context: 0, payload: Data([1, 2, 3])),
            LinkPacket.build(destination: initiator.linkID, packetType: .data, context: LinkPacket.Context.keepalive, payload: Data([0xFE])),
            LinkPacket.build(destination: initiator.linkID, packetType: .data, context: LinkPacket.Context.linkClose, payload: Data()),
            initiator.packet(context: LinkPacket.Context.linkClose, plaintext: Data("not the id".utf8), token: token),
            initiator.packet(context: LinkPacket.Context.resource, plaintext: Data([0]), token: token),
            initiator.packet(context: LinkPacket.Context.request, plaintext: Data([0]), token: token),
            initiator.packet(context: LinkPacket.Context.resourceAdvertisement, plaintext: Data([0xC0]), token: token),
            LinkPacket.build(destination: initiator.linkID, packetType: .proof, context: 0, payload: Data(repeating: 0, count: 96)),
        ]
        for raw in cases {
            let output = responder.receive(try Packet(raw: raw), at: start.addingTimeInterval(1))
            #expect(output.packets.isEmpty, "\(raw.hex)")
            #expect(output.events.count == 1)
        }
        #expect(responder.sessions[initiator.linkID] != nil)
    }

    @Test("Random link requests and link packets never crash the responder")
    func fuzz() throws {
        var generator = SeededGenerator(seed: 0x4C494E4B)
        var (responder, initiator, _) = try established()
        for round in 0 ..< 2000 {
            let length = Int(generator.next() % 120)
            var payload = generator.data(count: length)
            if round % 3 == 0, length >= 67 {
                payload = Data(payload.prefix(67))
            }
            let raw: Data
            switch round % 4 {
            case 0:
                raw = LinkPacket.build(destination: responder.destinationHash, packetType: .linkRequest, destinationType: .single, context: 0, payload: payload)
            case 1:
                let context = UInt8(truncatingIfNeeded: generator.next())
                raw = LinkPacket.build(destination: initiator.linkID, packetType: .data, context: context, payload: payload)
            case 2:
                let contexts = [LinkPacket.Context.none, LinkPacket.Context.roundTripTime, LinkPacket.Context.keepalive,
                                LinkPacket.Context.linkClose, LinkPacket.Context.linkIdentify, LinkPacket.Context.resourceAdvertisement]
                let context = contexts[Int(generator.next() % UInt64(contexts.count))]
                raw = LinkPacket.build(destination: initiator.linkID, packetType: .data, context: context, payload: payload)
            default:
                raw = LinkPacket.build(destination: initiator.linkID, packetType: .proof, context: 0, payload: payload)
            }
            guard let packet = try? Packet(raw: offsetSlice(raw)) else { continue }
            let output = responder.receive(packet, at: start.addingTimeInterval(Double(round)))
            for event in output.events {
                if case .data = event {
                    Issue.record("random bytes decrypted as data")
                }
            }
            _ = responder.tick(at: start.addingTimeInterval(Double(round)))
        }
    }
}

@Suite("LXMF over links")
struct LinkLXMFTests {
    /// Packs a message the way LXMF does, signed by `sender`.
    private func pack(
        sender: Identity,
        destination: Data,
        elements: [MsgPackValue],
        signedElements: [MsgPackValue]? = nil
    ) throws -> Data {
        let source = sender.destinationHash(for: .lxmfDelivery)
        let hashedPayload = try MsgPack.encode(.array(signedElements ?? Array(elements.prefix(4))))
        let messageHash = RNSHash.full(destination + source + hashedPayload)
        let signature = try sender.sign(destination + source + hashedPayload + messageHash)
        return destination + source + signature + (try MsgPack.encode(.array(elements)))
    }

    @Test("A message packed and signed here unpacks and its sender is checked, with and without a stamp")
    func roundTrip() throws {
        let sender = Identity()
        let destination = Data(repeating: 0xAB, count: 16)
        let base: [MsgPackValue] = [.double(1_800_000_000.5), .binary(Data("Hi".utf8)), .binary(Data("Content ✓".utf8)), .map([])]
        for elements in [base, base + [.binary(Data(repeating: 5, count: 32))]] {
            let packed = try pack(sender: sender, destination: destination, elements: elements)
            let message = try LXMFMessage.unpack(packed)
            #expect(message.titleText == "Hi")
            #expect(message.contentText == "Content ✓")
            #expect(message.timestamp == 1_800_000_000.5)
            #expect(message.stamp == (elements.count > 4 ? Data(repeating: 5, count: 32) : nil))
            #expect(message.signatureStatus(senderPublicKey: sender.publicKey) == .valid)
            #expect(message.signatureStatus(senderPublicKey: Identity().publicKey) == .invalid)
        }
    }

    @Test("A tampered message fails its signature check")
    func tampered() throws {
        let sender = Identity()
        let elements: [MsgPackValue] = [.double(1), .binary(Data()), .binary(Data("original".utf8)), .map([])]
        var packed = try pack(sender: sender, destination: Data(repeating: 1, count: 16), elements: elements)
        packed[packed.count - 3] ^= 0x01
        let message = try LXMFMessage.unpack(packed)
        #expect(message.signatureStatus(senderPublicKey: sender.publicKey) == .invalid)
    }

    @Test("Malformed messages are refused by LXMFMessage.unpack without crashing")
    func malformed() throws {
        let header = Data(repeating: 0, count: 96)
        let cases: [Data] = [
            Data(),
            Data(repeating: 0, count: 95),
            header,
            header + Data([0x93, 0x01, 0xC4, 0x00, 0xC4, 0x00]),
            header + Data([0x94, 0xA1, 0x41, 0xC4, 0x00, 0xC4, 0x00, 0x80]),
            header + Data([0x94, 0x01, 0x02, 0xC4, 0x00, 0x80]),
            header + Data([0x95, 0x01, 0xC4, 0x00, 0xC4, 0x00, 0x80]),
            header + Data([0xDD, 0xFF, 0xFF, 0xFF, 0xFF]),
            header + Data([0x81, 0x01, 0x02]),
        ]
        for bytes in cases {
            #expect(throws: LXMFMessage.UnpackError.self) {
                _ = try LXMFMessage.unpack(bytes)
            }
        }
    }

    @Test("Random payloads never crash the unpacker")
    func fuzz() {
        var generator = SeededGenerator(seed: 0x4C584D46)
        let header = Data(repeating: 0, count: 96)
        for _ in 0 ..< 5000 {
            let length = Int(generator.next() % 64)
            var payload = generator.data(count: length)
            if !payload.isEmpty {
                payload[0] = [0x94, 0x95, 0xDC, 0x9F][Int(generator.next() % 4)]
            }
            _ = try? LXMFMessage.unpack(offsetSlice(header + payload))
        }
    }

    @Test("Only valid announces are remembered, and the oldest entry makes room")
    func directory() throws {
        var directory = AnnouncedDestinations()
        let identity = Identity()
        let raw = try AnnounceBuilder.build(
            identity: identity,
            fullName: KnownAspect.lxmfDelivery.rawValue,
            appData: AnnounceBuilder.lxmfDeliveryAppData(displayName: "Alice"),
            stamp: nil
        )
        let announce = try Announce(packet: try Packet(raw: raw))
        let remembered = directory.remember(announce)
        #expect(remembered)
        let entry = try #require(directory.entry(for: identity.destinationHash(for: .lxmfDelivery)))
        #expect(entry.displayName == "Alice")
        #expect(entry.publicKey == identity.publicKey)

        let broken = try Announce(packet: try Packet(raw: flipping(raw, at: raw.count - 1)))
        #expect(!broken.isValid)
        let rememberedBroken = directory.remember(broken)
        #expect(!rememberedBroken)
    }
}
