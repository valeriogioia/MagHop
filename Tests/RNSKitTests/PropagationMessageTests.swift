// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import Testing
@testable import RNSKit

@Suite("LXMF propagated messages")
struct PropagationMessageTests {
    /// The message of a vector, packed here with the sender's key.
    private func pack(_ vector: PropagationFixture.MessageVector) throws -> (Identity, LXMFMessage.Packed) {
        let sender = try Identity(privateKey: try bytes(vector.senderPrivateKey))
        let message = LXMFMessage(
            destinationHash: try bytes(vector.destinationHash),
            sourceHash: try bytes(vector.sourceHash),
            timestamp: vector.timestamp,
            title: vector.title,
            content: vector.content
        )
        return (sender, try message.pack(signer: sender, stamp: try vector.messageStamp.map(bytes)))
    }

    @Test("Sealing with the reference randomness gives the reference lxmf_data and transient ID")
    func sealMatchesReference() throws {
        let fixture = try PropagationFixture.load()
        #expect(fixture.messages.count == 4)
        for vector in fixture.messages {
            // CryptoKit randomizes Ed25519 signatures: everything else of the packed message matches.
            let (sender, ours) = try pack(vector)
            let reference = try bytes(vector.packed)
            #expect(ours.hash == (try bytes(vector.messageHash)), "\(vector.name)")
            #expect(Data(ours.bytes.prefix(32)) == Data(reference.prefix(32)), "\(vector.name)")
            #expect(Data(ours.bytes.dropFirst(96)) == Data(reference.dropFirst(96)), "\(vector.name)")
            #expect(try LXMFMessage.unpack(ours.bytes).signatureValid(senderPublicKey: sender.publicKey), "\(vector.name)")

            // Seal the reference's packed message with the reference's randomness.
            let theirs = try LXMFMessage.unpack(reference)
            let packed = LXMFMessage.Packed(bytes: reference, hash: theirs.hash, signature: theirs.signature, stamp: theirs.stamp)
            let sealed = try LXMFPropagatedMessage.seal(
                packed,
                destinationHash: try bytes(vector.destinationHash),
                recipientPublicKey: try bytes(vector.recipientPublicKey),
                ratchet: try vector.ratchetPublicKey.map(bytes),
                ephemeralPrivateKey: try bytes(vector.ephemeralPrivateKey),
                iv: try bytes(vector.iv)
            )
            #expect(sealed.lxmfData == (try bytes(vector.lxmfData)), "\(vector.name)")
            #expect(sealed.transientID == (try bytes(vector.transientId)), "\(vector.name)")
            #expect(sealed.destinationHash == (try bytes(vector.destinationHash)), "\(vector.name)")
            #expect(sealed.ratchetID == (try vector.ratchetId.map(bytes)), "\(vector.name)")

            let deposit = try LXMFPropagationDeposit(
                message: sealed, stamp: try bytes(vector.propagationStamp), timestamp: vector.containerTimestamp
            )
            #expect(deposit.stampedData == (try bytes(vector.stamped)), "\(vector.name)")
            #expect(deposit.container == (try bytes(vector.container)), "\(vector.name)")
            #expect(deposit.stampValue == vector.propagationStampValue, "\(vector.name)")
            #expect(deposit.representation == (vector.representation == "packet" ? .packet : .resource), "\(vector.name)")
            #expect(deposit.transientID == sealed.transientID)
        }
    }

    @Test("A container of the reference reads back as the node reads it")
    func parseReferenceContainer() throws {
        let fixture = try PropagationFixture.load()
        for vector in fixture.messages {
            let parsed = try LXMFPropagationDeposit.parseContainer(try bytes(vector.container))
            #expect(parsed.timestamp == vector.containerTimestamp)
            #expect(parsed.messages == [try bytes(vector.stamped)])
        }
        #expect(throws: LXMFPropagationDeposit.ContainerError.malformed) { try LXMFPropagationDeposit.parseContainer(Data()) }
        #expect(throws: LXMFPropagationDeposit.ContainerError.malformed) {
            try LXMFPropagationDeposit.parseContainer(try MsgPack.encode(.array([.double(1), .binary(Data([1]))])))
        }
        #expect(throws: LXMFPropagationDeposit.ContainerError.malformed) {
            try LXMFPropagationDeposit.parseContainer(try MsgPack.encode(.array([.double(1), .array([]), .null])))
        }
        #expect(throws: LXMFPropagationDeposit.ContainerError.invalidMessage) {
            try LXMFPropagationDeposit.parseContainer(try MsgPack.encode(.array([.double(1), .array([.int(3)])])))
        }
        // The reference does not look at the time.
        let untimed = try LXMFPropagationDeposit.parseContainer(try MsgPack.encode(.array([.string("t"), .array([.binary(Data([7]))])])))
        #expect(untimed.timestamp == nil)
        #expect(untimed.messages == [Data([7])])
    }

    @Test("Downloaded reference messages open to the reference message")
    func openReferenceDownloads() throws {
        let fixture = try PropagationFixture.load()
        for vector in fixture.messages {
            let recipient = try Identity(privateKey: try bytes(vector.recipientPrivateKey))
            let ratchets = try vector.ratchetPrivateKey.map { [try bytes($0)] } ?? []
            let lxmfData = try bytes(vector.lxmfData)
            let received = try LXMFPropagationDownload.open(
                offsetSlice(lxmfData), identity: recipient, ratchetPrivateKeys: ratchets, enforceRatchets: !ratchets.isEmpty
            ).get()
            #expect(received.transientID == (try bytes(vector.transientId)), "\(vector.name)")
            #expect(received.deliveryData == (try bytes(vector.deliveryData)), "\(vector.name)")
            #expect(received.message.hash == (try bytes(vector.messageHash)), "\(vector.name)")
            #expect(received.message.sourceHash == (try bytes(vector.sourceHash)), "\(vector.name)")
            #expect(received.message.signatureValid(senderPublicKey: try bytes(vector.senderPublicKey)), "\(vector.name)")
            #expect(String(data: received.message.content, encoding: .utf8) == vector.content, "\(vector.name)")
            #expect(String(data: received.message.title, encoding: .utf8) == vector.title, "\(vector.name)")
            #expect(received.message.stamp == (try vector.messageStamp.map(bytes)), "\(vector.name)")
            if let cost = vector.messageStampCost, let stamp = received.message.stamp {
                #expect(LXMFMessage.stampValue(messageID: received.message.hash, stamp: stamp) >= cost)
                #expect(LXMFMessage.stampValue(messageID: received.message.hash, stamp: stamp) == vector.messageStampValue)
            }
        }
    }

    @Test("Downloads for others, with a wrong key, or malformed are refused")
    func openFailures() throws {
        let fixture = try PropagationFixture.load()
        let plain = try fixture.message(named: "identity_key")
        let toRatchet = try fixture.message(named: "to_ratchet")
        let recipient = try Identity(privateKey: try bytes(plain.recipientPrivateKey))
        let stranger = try Identity(privateKey: try bytes(plain.senderPrivateKey))
        let lxmfData = try bytes(plain.lxmfData)

        #expect(LXMFPropagationDownload.open(Data(lxmfData.prefix(111)), identity: recipient) == .failure(.tooShort))
        #expect(LXMFPropagationDownload.open(lxmfData, identity: stranger) == .failure(.otherDestination))
        // A corrupted token fails its HMAC.
        #expect(LXMFPropagationDownload.open(flipping(lxmfData, at: lxmfData.count - 1), identity: recipient) == .failure(.decryptionFailed))
        // The reference stamp left on the data breaks the token.
        #expect(LXMFPropagationDownload.open(try bytes(plain.stamped), identity: recipient) == .failure(.decryptionFailed))
        // A message for a ratchet does not open without the ratchet, nor with enforced ratchets and the identity key.
        let ratchetData = try bytes(toRatchet.lxmfData)
        #expect(LXMFPropagationDownload.open(ratchetData, identity: recipient) == .failure(.decryptionFailed))
        #expect(LXMFPropagationDownload.open(lxmfData, identity: recipient, enforceRatchets: true) == .failure(.decryptionFailed))

        // Garbage that decrypts but is not a message.
        let garbage = try IdentityEncryption.encrypt(Data(repeating: 0x55, count: 120), recipientPublicKey: recipient.publicKey)
        let wrapped = recipient.destinationHash(for: .lxmfDelivery) + garbage
        #expect(LXMFPropagationDownload.open(wrapped, identity: recipient) == .failure(.invalidMessage))
    }

    @Test("Random downloads never trap")
    func fuzzDownloads() throws {
        let fixture = try PropagationFixture.load()
        let vector = try fixture.message(named: "identity_key")
        let recipient = try Identity(privateKey: try bytes(vector.recipientPrivateKey))
        let destination = recipient.destinationHash(for: .lxmfDelivery)
        var generator = SeededGenerator(seed: 0x444F_574E)
        for _ in 0 ..< 500 {
            let body = generator.data(count: Int.random(in: 0 ... 400, using: &generator))
            _ = LXMFPropagationDownload.open(destination + body, identity: recipient)
            _ = try? LXMFPropagationDeposit.parseContainer(body)
        }
    }

    @Test("A sealed message refuses a packed message for another recipient")
    func sealWrongRecipient() throws {
        let fixture = try PropagationFixture.load()
        let vector = try fixture.message(named: "identity_key")
        let (_, packed) = try pack(vector)
        #expect(throws: LXMFPropagatedMessage.SealError.wrongRecipient) {
            try LXMFPropagatedMessage.seal(
                packed, destinationHash: Data(repeating: 0, count: 16),
                recipientPublicKey: try bytes(vector.recipientPublicKey), ratchet: nil
            )
        }
    }

    @Test("prepare packs, seals and stamps a deposit that a node and the recipient accept")
    func prepareRoundTrip() async throws {
        let sender = try Identity(privateKey: Data((0 ..< 64).map { UInt8($0) }))
        let recipientIdentity = try Identity(privateKey: Data((0 ..< 64).map { UInt8(255 - $0) }))
        let ratchetPrivate = Data(repeating: 0x21, count: 32)
        let ratchetPublic = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: ratchetPrivate).publicKey.rawRepresentation
        let recipient = LXMFRecipient(
            destinationHash: recipientIdentity.destinationHash(for: .lxmfDelivery),
            publicKey: recipientIdentity.publicKey, ratchet: ratchetPublic, stampCost: nil,
            displayName: nil, pathHops: 2, receivedFrom: Data(repeating: 1, count: 16)
        )
        let node = try LXMFPropagationNodeInfo(appData: try MsgPack.encode(.array([
            .bool(false), .int(1_796_900_000), .bool(true), .int(256), .int(10240),
            .array([.int(10), .int(2), .int(24)]),
            .map([MsgPackPair(key: .int(0xFE), value: .string("lxmd")), MsgPackPair(key: .int(0), value: .string("1.3.2"))]),
            .array([.double(9.5), .double(2), .double(23.2)]),
        ])))
        let message = LXMFMessage(
            destinationHash: recipient.destinationHash, sourceHash: sender.destinationHash(for: .lxmfDelivery),
            timestamp: 1_796_901_234.5, content: "Round trip through a propagation node"
        )
        let deposit = try await LXMFPropagationDeposit.prepare(
            message: message, signer: sender, recipient: recipient, node: node, timestamp: 1_796_901_240, workerCount: 2
        )
        #expect(deposit.stampValue >= 9.5)
        #expect(deposit.representation == .packet)
        #expect(deposit.message.ratchetID == IdentityEncryption.ratchetID(ratchetPublic))

        // The node's view.
        let parsed = try LXMFPropagationDeposit.parseContainer(deposit.container)
        let stamped = try #require(parsed.messages.first)
        let validated = try #require(LXMFPropagationStamp.validate(stampedData: stamped, minimumCost: node.minimumAcceptedStampCost))
        #expect(validated.transientID == deposit.transientID)

        // The recipient's view after a download.
        let received = try LXMFPropagationDownload.open(
            validated.lxmfData, identity: recipientIdentity, ratchetPrivateKeys: [ratchetPrivate]
        ).get()
        #expect(received.message.hash == (try message.hash()))
        #expect(received.message.signatureValid(senderPublicKey: sender.publicKey))

        // A minimum above the node's cost raises the stamp; one below it changes nothing.
        let raised = try await LXMFPropagationDeposit.prepare(
            message: message, signer: sender, recipient: recipient, node: node, minimumStampCost: 13, workerCount: 2
        )
        #expect(raised.stampValue >= 13)
        let lower = try await LXMFPropagationDeposit.prepare(
            message: message, signer: sender, recipient: recipient, node: node, minimumStampCost: 2, workerCount: 2
        )
        #expect(lower.stampValue >= 9.5)

        // A disabled node, and a node whose limit is too small, are refused before any work.
        let disabledNode = try LXMFPropagationNodeInfo(appData: try MsgPack.encode(.array([
            .bool(false), .int(1), .bool(false), .int(256), .int(10240), .array([.int(10), .int(2), .int(24)]),
            .map([MsgPackPair(key: .int(0xFE), value: .string("lxmd")), MsgPackPair(key: .int(0), value: .string("1"))]),
        ])))
        await #expect(throws: LXMFPropagationDeposit.PreparationError.nodeDisabled) {
            try await LXMFPropagationDeposit.prepare(message: message, signer: sender, recipient: recipient, node: disabledNode)
        }
        let tinyNode = try LXMFPropagationNodeInfo(appData: try MsgPack.encode(.array([
            .bool(false), .int(1), .bool(true), .int(0), .int(10240), .array([.int(10), .int(2), .int(24)]),
            .map([MsgPackPair(key: .int(0xFE), value: .string("lxmd")), MsgPackPair(key: .int(0), value: .string("1"))]),
        ])))
        await #expect(throws: LXMFPropagationDeposit.PreparationError.tooLargeForNode(deposit.stampedData.count)) {
            try await LXMFPropagationDeposit.prepare(message: message, signer: sender, recipient: recipient, node: tinyNode)
        }
        #expect(throws: LXMFPropagationDeposit.PreparationError.invalidStamp) {
            try LXMFPropagationDeposit(message: deposit.message, stamp: Data(repeating: 0, count: 31))
        }
    }
}
