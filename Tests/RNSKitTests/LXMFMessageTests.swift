// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

@Suite("Encryption to an identity")
struct IdentityEncryptionTests {
    @Test("Tokens are byte for byte those of the reference and decrypt with the right key only")
    func referenceTokens() throws {
        let vectors = try LXMFFixture.load().identityEncryption
        #expect(vectors.count == 3)
        for vector in vectors {
            let recipient = try Identity(privateKey: try bytes(vector.recipientPrivateKey))
            #expect(recipient.publicKey == (try bytes(vector.recipientPublicKey)))
            #expect(recipient.hash == (try bytes(vector.recipientHash)))
            let ratchet = try vector.ratchetPublicKey.map(bytes)
            let plaintext = try bytes(vector.plaintext)
            let expected = try bytes(vector.token)
            let token = try IdentityEncryption.encrypt(
                plaintext, recipientPublicKey: recipient.publicKey, ratchet: ratchet,
                ephemeralPrivateKey: try bytes(vector.ephemeralPrivateKey), iv: try bytes(vector.iv)
            )
            #expect(token == expected, "token \(vector.name)")

            let ratchetKeys = try vector.ratchetPrivateKey.map { [try bytes($0)] } ?? []
            #expect(IdentityEncryption.decrypt(expected, identity: recipient, ratchetPrivateKeys: ratchetKeys) == plaintext)
            if let ratchet {
                #expect(IdentityEncryption.ratchetID(ratchet) == (try bytes(try #require(vector.ratchetId))))
                #expect(IdentityEncryption.decrypt(expected, identity: recipient, ratchetPrivateKeys: ratchetKeys, enforceRatchets: true) == plaintext)
                // The identity key alone does not open a token made for the ratchet.
                #expect(IdentityEncryption.decrypt(expected, identity: recipient) == nil)
            } else {
                #expect(IdentityEncryption.decrypt(expected, identity: recipient, enforceRatchets: true) == nil)
            }
            #expect(IdentityEncryption.decrypt(expected, identity: Identity(), ratchetPrivateKeys: ratchetKeys) == nil)
        }
    }

    @Test("Random encryption round-trips, and bad keys or tokens are refused without trapping")
    func roundTripAndRefusals() throws {
        let recipient = Identity()
        let ratchetKey = Curve25519.KeyAgreement.PrivateKey()
        let plaintext = Data("ratcheted ✓".utf8)
        let token = try IdentityEncryption.encrypt(plaintext, recipientPublicKey: recipient.publicKey, ratchet: ratchetKey.publicKey.rawRepresentation)
        #expect(IdentityEncryption.decrypt(token, identity: recipient, ratchetPrivateKeys: [Data(count: 32), ratchetKey.rawRepresentation]) == plaintext)
        #expect(IdentityEncryption.decrypt(offsetSlice(token), identity: recipient, ratchetPrivateKeys: [ratchetKey.rawRepresentation]) == plaintext)

        #expect(throws: IdentityEncryption.Error.invalidPublicKey) {
            try IdentityEncryption.encrypt(plaintext, recipientPublicKey: Data(count: 63))
        }
        #expect(throws: IdentityEncryption.Error.invalidRatchet) {
            try IdentityEncryption.encrypt(plaintext, recipientPublicKey: recipient.publicKey, ratchet: Data(count: 31))
        }
        for length in [0, 1, 31, 32, 33, 80, 95, 96, 97] {
            #expect(IdentityEncryption.decrypt(Data(repeating: 0x09, count: length), identity: recipient) == nil)
        }
        for offset in stride(from: 0, to: token.count, by: 7) {
            #expect(IdentityEncryption.decrypt(flipping(token, at: offset), identity: recipient, ratchetPrivateKeys: [ratchetKey.rawRepresentation]) == nil)
        }
    }
}

@Suite("LXMF messages")
struct LXMFMessageTests {
    /// The message of a vector, rebuilt from its parts.
    private func message(from vector: LXMFFixture.MessageVector) throws -> LXMFMessage {
        LXMFMessage(
            destinationHash: try bytes(vector.destinationHash),
            sourceHash: try bytes(vector.sourceHash),
            timestamp: vector.timestamp,
            title: vector.title,
            content: vector.content
        )
    }

    @Test("Messages pack like the reference, except for the randomised Ed25519 signature")
    func referenceMessages() throws {
        let vectors = try LXMFFixture.load().lxmfMessages
        #expect(vectors.count == 4)
        for vector in vectors {
            let sender = try Identity(privateKey: try bytes(vector.senderPrivateKey))
            #expect(sender.destinationHash(for: .lxmfDelivery) == (try bytes(vector.sourceHash)))
            let message = try message(from: vector)
            #expect(try message.hashedPart() == (try bytes(vector.hashedPart)), "hashed part of \(vector.name)")
            #expect(try message.hash() == (try bytes(vector.messageHash)), "hash of \(vector.name)")

            let stamp = try vector.stamp.map(bytes)
            let packed = try message.pack(signer: sender, stamp: stamp)
            let reference = try bytes(vector.packed)
            #expect(packed.hash == (try bytes(vector.messageHash)))
            #expect(packed.bytes.count == reference.count)
            #expect(packed.bytes.prefix(32) == reference.prefix(32))
            #expect(packed.bytes.dropFirst(96) == reference.dropFirst(96), "payload of \(vector.name)")
            #expect(packed.opportunisticPayload.dropFirst(80) == (try bytes(vector.opportunisticPayload)).dropFirst(80))

            // Both signatures verify, and the reference message reads back.
            let ours = try LXMFMessage.unpack(packed.bytes)
            #expect(ours.signatureValid(senderPublicKey: sender.publicKey))
            let theirs = try LXMFMessage.unpack(reference)
            #expect(theirs.signature == (try bytes(vector.signature)))
            #expect(theirs.signatureValid(senderPublicKey: try bytes(vector.senderPublicKey)))
            #expect(!theirs.signatureValid(senderPublicKey: try bytes(vector.recipientPublicKey)))
            #expect(theirs.hash == packed.hash)
            #expect(String(data: theirs.content, encoding: .utf8) == vector.content)
            #expect(String(data: theirs.title, encoding: .utf8) == vector.title)
            #expect(theirs.timestamp == vector.timestamp)
            #expect(theirs.stamp == stamp)
            #expect(theirs.fields == .map([]))

            if let stamp, let cost = vector.stampCost {
                let value = LXMFMessage.stampValue(messageID: packed.hash, stamp: stamp)
                #expect(value == vector.stampValue)
                #expect(value >= cost)
            }
        }
    }

    @Test("The message the tool sends fits one opportunistic packet")
    func italianMessageFits() throws {
        let vector = try LXMFFixture.load().message(named: "italian_no_title")
        try message(from: vector).checkOpportunisticSize()
        let long = LXMFMessage(destinationHash: Data(count: 16), sourceHash: Data(count: 16), content: String(repeating: "x", count: 400))
        #expect(throws: LXMFMessage.PackError.self) { try long.checkOpportunisticSize() }
    }

    @Test("Packing refuses a foreign signer, bad hashes, and bad stamps")
    func packRefusals() throws {
        let sender = Identity()
        let source = sender.destinationHash(for: .lxmfDelivery)
        let message = LXMFMessage(destinationHash: Data(count: 16), sourceHash: source, content: "x")
        #expect(throws: LXMFMessage.PackError.wrongSigner) { try message.pack(signer: Identity()) }
        #expect(throws: LXMFMessage.PackError.invalidStamp) { try message.pack(signer: sender, stamp: Data(count: 14)) }
        let badHash = LXMFMessage(destinationHash: Data(count: 15), sourceHash: source, content: "x")
        #expect(throws: LXMFMessage.PackError.invalidHash) { try badHash.pack(signer: sender) }
        let badTime = LXMFMessage(destinationHash: Data(count: 16), sourceHash: source, timestamp: .nan, content: "x")
        #expect(throws: LXMFMessage.PackError.invalidTimestamp) { try badTime.pack(signer: sender) }
    }

    @Test("Unpacking untrusted bytes never traps")
    func unpackGarbage() throws {
        var generator = SeededGenerator(seed: 11)
        for _ in 0 ..< 300 {
            let length = Int.random(in: 0 ... 200, using: &generator)
            let data = Data((0 ..< length).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            _ = try? LXMFMessage.unpack(data)
        }
        let reference = try bytes(try LXMFFixture.load().message(named: "stamped").packed)
        for length in 0 ..< reference.count {
            _ = try? LXMFMessage.unpack(reference.prefix(length))
        }
        #expect(throws: LXMFMessage.UnpackError.tooShort) { try LXMFMessage.unpack(reference.prefix(96)) }
    }

    @Test("Message stamps are generated over the message ID like LXStamper does")
    func generatedStamp() async throws {
        let messageID = RNSHash.full(Data("message".utf8))
        let result = try await LXMFMessage.generateStamp(messageID: messageID, cost: 6)
        #expect(result.stamp.count == LXMFMessage.stampLength)
        #expect(LXMFMessage.stampValue(messageID: messageID, stamp: result.stamp) == result.value)
        #expect(result.value >= 6)
    }
}

@Suite("Outbound packets and delivery proofs")
struct PacketProofTests {
    @Test("Packet hashes, header forms, and proofs match the reference")
    func referenceProofs() throws {
        let vector = try LXMFFixture.load().packetProof
        let header1 = try Packet(raw: try bytes(vector.header1))
        let header2 = try Packet(raw: try bytes(vector.header2))
        let packetHash = try bytes(vector.packetHash)
        #expect(header1.packetHash == packetHash)
        #expect(header2.packetHash == packetHash)
        #expect(header1.truncatedPacketHash == (try bytes(vector.truncatedPacketHash)))
        #expect(header2.transportID == (try bytes(vector.transportId)))

        let destination = try bytes(vector.destinationHash)
        let encrypted = header1.data
        #expect(try Packet.data(destinationHash: destination, payload: encrypted) == (try bytes(vector.header1)))
        #expect(try Packet.data(destinationHash: destination, payload: encrypted, nextHop: try bytes(vector.transportId)) == (try bytes(vector.header2)))

        let signer = try bytes(vector.recipientPublicKey)
        let implicit = try Packet(raw: try bytes(vector.implicitProof))
        let explicit = try Packet(raw: try bytes(vector.explicitProof))
        #expect(PacketProof.validate(implicit, packetHash: packetHash, signerPublicKey: signer) == .validImplicit)
        #expect(PacketProof.validate(explicit, packetHash: packetHash, signerPublicKey: signer) == .validExplicit)
        #expect(PacketProof.validate(implicit, packetHash: packetHash, signerPublicKey: Identity().publicKey) == .invalidSignature)
        #expect(PacketProof.validate(implicit, packetHash: RNSHash.full(packetHash), signerPublicKey: signer) == .notForThisPacket)
        #expect(PacketProof.validate(header1, packetHash: packetHash, signerPublicKey: signer) == .notForThisPacket)
        let tampered = try Packet(raw: flipping(try bytes(vector.implicitProof), at: 40))
        #expect(PacketProof.validate(tampered, packetHash: packetHash, signerPublicKey: signer) == .invalidSignature)
        let short = try Packet(raw: try bytes(vector.implicitProof).dropLast())
        #expect(PacketProof.validate(short, packetHash: packetHash, signerPublicKey: signer) == .malformed)
    }

    @Test("Packet building refuses bad hashes and oversized packets")
    func buildRefusals() {
        #expect(throws: Packet.BuildError.invalidHash) { try Packet.data(destinationHash: Data(count: 15), payload: Data()) }
        #expect(throws: Packet.BuildError.invalidHash) { try Packet.data(destinationHash: Data(count: 16), payload: Data(), nextHop: Data(count: 17)) }
        #expect(throws: Packet.BuildError.tooLarge(501)) { try Packet.data(destinationHash: Data(count: 16), payload: Data(count: 482)) }
    }
}

@Suite("Opportunistic LXMF delivery")
struct LXMFOpportunisticTests {
    @Test("A message to a ratcheted recipient two hops away decrypts and verifies on the other side")
    func endToEnd() throws {
        let sender = Identity()
        let recipientIdentity = Identity()
        let ratchetKey = Curve25519.KeyAgreement.PrivateKey()
        let transportID = Data(repeating: 0xAB, count: 16)
        let recipient = LXMFRecipient(
            destinationHash: recipientIdentity.destinationHash(for: .lxmfDelivery),
            publicKey: recipientIdentity.publicKey,
            ratchet: ratchetKey.publicKey.rawRepresentation,
            stampCost: nil,
            displayName: "Recipient",
            pathHops: 2,
            receivedFrom: transportID
        )
        #expect(recipient.nextHop == transportID)
        let text = "Ciao Valerio! Questo è il primo messaggio inviato da RNSKit, il client Reticulum in Swift."
        let message = LXMFMessage(destinationHash: recipient.destinationHash, sourceHash: sender.destinationHash(for: .lxmfDelivery), content: text)
        let delivery = try LXMFOpportunisticDelivery.build(message: message, signer: sender, recipient: recipient)

        let packet = try Packet(raw: delivery.packet)
        #expect(packet.headerType == .header2)
        #expect(packet.transportType == .transport)
        #expect(packet.transportID == transportID)
        #expect(packet.hops == 0)
        #expect(packet.packetType == .data)
        #expect(packet.destinationType == .single)
        #expect(packet.context == 0)
        #expect(packet.destinationHash == recipient.destinationHash)
        #expect(packet.packetHash == delivery.packetHash)
        #expect(delivery.ratchetID == IdentityEncryption.ratchetID(ratchetKey.publicKey.rawRepresentation))

        let plaintext = try #require(IdentityEncryption.decrypt(
            packet.data, identity: recipientIdentity, ratchetPrivateKeys: [ratchetKey.rawRepresentation], enforceRatchets: true
        ))
        #expect(plaintext == delivery.packed.opportunisticPayload)
        let unpacked = try LXMFMessage.unpack(recipient.destinationHash + plaintext)
        #expect(unpacked.signatureValid(senderPublicKey: sender.publicKey))
        #expect(unpacked.sourceHash == sender.destinationHash(for: .lxmfDelivery))
        #expect(String(data: unpacked.content, encoding: .utf8) == text)
        #expect(unpacked.title.isEmpty)
        #expect(unpacked.hash == delivery.packed.hash)

        // The proof the recipient would send back.
        let signature = try recipientIdentity.sign(delivery.packetHash)
        var proof = Data([0x03, 0x00])
        proof.append(delivery.packetHash.prefix(16))
        proof.append(0x00)
        proof.append(signature)
        #expect(PacketProof.validate(try Packet(raw: proof), packetHash: delivery.packetHash, signerPublicKey: recipient.publicKey) == .validImplicit)
    }

    @Test("The recipient is read from its announce, and the next hop follows the hop count")
    func recipientFromAnnounce() throws {
        let identity = Identity()
        let stamp = Data(count: Stamp.length)
        let appData = AnnounceBuilder.lxmfDeliveryAppData(displayName: "Peer", stampCost: 8)
        let raw = try AnnounceBuilder.build(identity: identity, fullName: "lxmf.delivery", appData: appData, stamp: stamp)

        let direct = try LXMFRecipient(announcePacket: try Packet(raw: raw))
        #expect(direct.pathHops == 1)
        #expect(direct.nextHop == nil)
        #expect(direct.ratchet == nil)
        #expect(direct.stampCost == 8)
        #expect(direct.displayName == "Peer")
        #expect(direct.publicKey == identity.publicKey)

        // As a transport node rebroadcasts it: HEADER_2, its transport ID, hop count 1.
        let transportID = Data(repeating: 0x5A, count: 16)
        var forwarded = Data([0x40 | 0x10 | (raw[0] & 0x0F), 0x01])
        forwarded.append(transportID)
        forwarded.append(raw.dropFirst(2))
        let viaNode = try LXMFRecipient(announcePacket: try Packet(raw: forwarded))
        #expect(viaNode.pathHops == 2)
        #expect(viaNode.nextHop == transportID)

        #expect(throws: LXMFRecipient.Error.invalidAnnounce) {
            try LXMFRecipient(announcePacket: try Packet(raw: flipping(raw, at: 30)))
        }
        let other = try AnnounceBuilder.build(identity: identity, fullName: "nomadnetwork.node", stamp: stamp)
        #expect(throws: LXMFRecipient.Error.notAnLXMFDeliveryAnnounce) {
            try LXMFRecipient(announcePacket: try Packet(raw: other))
        }
    }
}
