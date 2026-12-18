// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

/// Hex string of a fixture field, decoded, or empty data when it is missing.
private func fixtureBytes(_ object: [String: Any]?, _ key: String) -> Data {
    guard let text = object?[key] as? String, let data = Data(hex: text) else { return Data() }
    return data
}

/// Every value of `key` in an array of fixture objects, decoded.
private func fixtureColumn(_ array: Any?, _ key: String) -> [Data] {
    guard let items = array as? [[String: Any]] else { return [] }
    return items.map { fixtureBytes($0, key) }.filter { !$0.isEmpty }
}

/// The input cut or padded with zeros to an IV and at least one whole AES
/// block, so that a token built from it gets past the length checks.
private func blockAligned(_ data: Data) -> Data {
    let blocks = max(1, (data.count - 16 + 15) / 16)
    let length = 16 + blocks * 16
    return Data(data.prefix(length)) + Data(count: max(0, length - data.count))
}

/// Fails the test when one input took longer than `FuzzSettings.maxSecondsPerInput`,
/// or when no input reached the deepest parser of the target (`reached`), which
/// would mean the mutations no longer get past the outer checks.
private func checkTime(_ target: String, _ slowest: (input: Data, seconds: Double), reached: Int) {
    print("fuzz \(target): \(FuzzSettings.iterations) inputs, \(reached) reached the inner parser, slowest \(slowest.seconds) s")
    #expect(reached > 0, "\(target): no input reached the inner parser")
    #expect(
        slowest.seconds < FuzzSettings.maxSecondsPerInput,
        "\(target): an input took \(slowest.seconds) s: \(slowest.input.prefix(256).hex)"
    )
}

/// Randomized robustness tests of every parser of bytes received from the
/// network. Each input must be returned or refused with an error: no trap, no
/// out-of-bounds read, and bounded time. See `FuzzSettings` for the
/// environment variables that make the run longer or reproduce a failure.
@Suite("Hardening: randomized parser inputs")
struct HardeningFuzzTests {
    /// The keys of the fixtures that let inputs get past the cryptography.
    private struct Keys {
        let recipient: Identity
        let ratchetPrivateKey: Data
        let linkIdentity: Identity
        let tokenKeys: [Data]
        let senderPublicKeys: [Data]

        init() throws {
            let lxmf = FuzzCorpus.json("lxmf_vectors")
            let opportunistic = (FuzzCorpus.json("opportunistic_vectors")["opportunistic"] as? [[String: Any]])?.first
            let link = FuzzCorpus.json("link_vectors")["link"] as? [String: Any]
            recipient = try Identity(privateKey: fixtureBytes(opportunistic, "recipient_private_key"))
            ratchetPrivateKey = fixtureBytes(opportunistic, "ratchet_private_key")
            linkIdentity = try Identity(privateKey: fixtureBytes(link, "recipient_private_key"))
            tokenKeys = fixtureColumn(lxmf["tokens"], "key")
            senderPublicKeys = fixtureColumn(lxmf["lxmf_messages"], "sender_public_key")
        }
    }

    /// Runs every check that a received announce goes through.
    @discardableResult
    private static func exerciseAnnounce(_ packet: Packet, cost: Double) -> Bool {
        guard let announce = try? Announce(packet: packet, requiredStampCost: cost) else { return false }
        _ = announce.isValid
        _ = announce.isAccepted
        _ = announce.isAcceptedByDefaultNode
        _ = announce.stampValue
        _ = announce.stampSatisfies(cost: cost)
        _ = announce.identityHash
        _ = announce.emittedAt
        _ = announce.aspect
        _ = announce.appDataWithoutStamp
        _ = announce.displayName
        _ = announce.stampCost
        _ = announce.stampCostValue
        _ = try? LXMFRecipient(announcePacket: packet)
        var directory = AnnouncedDestinations()
        directory.remember(announce)
        return true
    }

    /// Runs every reader of a parsed packet.
    @discardableResult
    private static func exercisePacket(_ packet: Packet, keys: Keys, cost: Double) -> Bool {
        _ = packet.packetHash
        _ = packet.truncatedPacketHash
        _ = LinkPacket.packetHash(of: packet)
        let announced = exerciseAnnounce(packet, cost: cost)
        if let request = try? LinkRequest(packet: packet) {
            _ = request.requestedMTU
            _ = request.mode
            _ = request.stampValue
            _ = request.stampSatisfies(cost: cost)
        }
        _ = PacketProof.validate(packet, packetHash: RNSHash.full(packet.raw), signerPublicKey: keys.recipient.publicKey)
        _ = LXMFOpportunisticReceive.open(packet, identity: keys.recipient, ratchetPrivateKeys: [keys.ratchetPrivateKey])
        var responder = LinkResponder(identity: keys.linkIdentity, linkCost: 0)
        _ = responder.receive(packet, at: Date(timeIntervalSince1970: 1_800_000_000))
        return announced
    }

    @Test("Packet and announce parsing survive mutated packets")
    func packets() throws {
        let keys = try Keys()
        let costs: [Double] = [0, 8, 14, 100, -1, .nan, .infinity, -.infinity, 1e300]
        var reached = 0
        let slowest = runFuzz("packets", corpus: FuzzCorpus.all, extraSeed: 1) { input, mutator in
            var candidates = [input, offsetSlice(input)]
            // The same bytes as each packet type, so that every type-specific parser sees them.
            if !input.isEmpty {
                for type in UInt8(0) ... 3 {
                    var forced = input
                    forced[forced.startIndex] = forced[forced.startIndex] & 0x7C | type
                    candidates.append(forced)
                }
            }
            let cost = costs[mutator.int(0 ... costs.count - 1)]
            for candidate in candidates {
                guard let packet = try? Packet(raw: candidate) else { continue }
                if Self.exercisePacket(packet, keys: keys, cost: cost) { reached += 1 }
            }
        }
        checkTime("packets", slowest, reached: reached)
    }

    @Test("Announces with a valid signature and mutated application data")
    func signedAnnounces() throws {
        let vectors = FuzzCorpus.json("vectors")
        var appData = fixtureColumn(vectors["lxmf_app_data"], "app_data")
        appData += fixtureColumn(vectors["announces"], "app_data_wire")
        appData += fixtureColumn(vectors["msgpack"], "packed")
        let identity = Identity()
        let aspects = KnownAspect.allCases.map(\.rawValue) + ["example.app"]
        let costs: [Double] = [0, 8, 14]
        var reached = 0
        let slowest = try runFuzz("signed-announces", corpus: appData, extraSeed: 2) { input, mutator in
            let fullName = aspects[mutator.int(0 ... aspects.count - 1)]
            let stamp = mutator.chance(50) ? mutator.generator.data(count: Stamp.length) : nil
            let linkCost = Double(mutator.int(0 ... 40))
            guard let raw = try? AnnounceBuilder.build(
                identity: identity, fullName: fullName, appData: input, stamp: stamp, linkCost: linkCost,
                emitted: Date(timeIntervalSince1970: Double(mutator.int(0 ... 2_000_000_000)))
            ) else { return }
            let packet = try Packet(raw: raw)
            let cost = costs[mutator.int(0 ... costs.count - 1)]
            let announce = try Announce(packet: packet, requiredStampCost: cost)
            #expect(announce.isValid)
            Self.exerciseAnnounce(packet, cost: cost)
            if announce.displayName != nil || announce.stampCostValue != nil { reached += 1 }
        }
        checkTime("signed-announces", slowest, reached: reached)
    }

    @Test("MessagePack decoding survives mutated values and re-encodes what it decodes")
    func msgpack() {
        var corpus = fixtureColumn(FuzzCorpus.json("vectors")["msgpack"], "packed")
        corpus += FuzzCorpus.all
        var reached = 0
        let slowest = runFuzz("msgpack", corpus: corpus, extraSeed: 3) { input, _ in
            let direct = try? MsgPack.decode(input)
            let sliced = try? MsgPack.decode(offsetSlice(input))
            #expect(direct == sliced || direct.map(Self.containsNaN) == true, "slice decoding differs: \(input.prefix(64).hex)")
            guard let value = direct else { return }
            reached += 1
            _ = value.compactDescription
            _ = value.mapValue(forIntKey: 1)
            // Anything decoded can be encoded again, and that encoding is stable.
            let encoded = try? MsgPack.encode(value)
            #expect(encoded != nil, "cannot re-encode \(input.prefix(64).hex)")
            if let encoded {
                let again = try? MsgPack.decode(encoded)
                #expect(again.flatMap { try? MsgPack.encode($0) } == encoded, "unstable round trip: \(input.prefix(64).hex)")
            }
        }
        checkTime("msgpack", slowest, reached: reached)
    }

    /// True when a value holds a NaN somewhere, which compares unequal to itself.
    private static func containsNaN(_ value: MsgPackValue) -> Bool {
        switch value {
        case .double(let number): return number.isNaN
        case .array(let items): return items.contains(where: containsNaN)
        case .map(let pairs): return pairs.contains { containsNaN($0.key) || containsNaN($0.value) }
        default: return false
        }
    }

    @Test("LXMF unpacking survives mutated messages")
    func lxmfMessages() throws {
        let keys = try Keys()
        let lxmf = FuzzCorpus.json("lxmf_vectors")
        let link = FuzzCorpus.json("link_vectors")["link"] as? [String: Any]
        var packed = fixtureColumn(lxmf["lxmf_messages"], "packed")
        packed += fixtureColumn(link?["messages"], "lxmf")
        let headers = packed.map { Data($0.prefix(96)) }
        let payloads = packed.map { Data($0.dropFirst(96)) } + fixtureColumn(FuzzCorpus.json("vectors")["msgpack"], "packed")
        let ourHash = Data(packed.first?.prefix(16) ?? Data(count: 16))
        var receiver = LinkLXMFReceiver(destinationHash: ourHash)
        var reached = 0
        var payloadMutator = FuzzMutator(seed: FuzzSettings.seed ^ 0x1A2B, corpus: payloads)
        let slowest = runFuzz("lxmf", corpus: packed, extraSeed: 4, makeInput: { mutator in
            // Half the inputs keep a well-formed header and mutate only the MessagePack payload.
            guard mutator.chance(50), !headers.isEmpty else { return mutator.next() }
            return headers[mutator.int(0 ... headers.count - 1)] + payloadMutator.next()
        }) { input, mutator in
            for candidate in [input, offsetSlice(input)] {
                guard let message = try? LXMFMessage.unpack(candidate) else { continue }
                reached += 1
                _ = message.titleText
                _ = message.contentText
                let key = keys.senderPublicKeys.isEmpty ? Data(count: 64) : keys.senderPublicKeys[mutator.int(0 ... keys.senderPublicKeys.count - 1)]
                _ = message.signatureValid(senderPublicKey: key)
                _ = message.signatureStatus(senderPublicKey: key)
                _ = message.signatureStatus(senderPublicKey: mutator.generator.data(count: mutator.int(0 ... 70)))
            }
            _ = receiver.receive(plaintext: input, linkID: Data(count: 16), linkIdentityPublicKey: keys.recipient.publicKey)
        }
        checkTime("lxmf", slowest, reached: reached)
    }

    @Test("Tokens refuse mutated input, including input with a valid HMAC")
    func tokens() throws {
        let keys = try Keys()
        let tokenKeys = keys.tokenKeys + [Data(repeating: 0x42, count: 32)]
        let tokens = try tokenKeys.map { try Token(key: $0) }
        let corpus = fixtureColumn(FuzzCorpus.json("lxmf_vectors")["tokens"], "token") + FuzzCorpus.all
        var reached = 0
        let slowest = runFuzz("tokens", corpus: corpus, extraSeed: 5) { input, mutator in
            let index = mutator.int(0 ... tokens.count - 1)
            _ = try? tokens[index].decrypt(input)
            _ = try? tokens[index].decrypt(offsetSlice(input))
            // The same bytes with a correct HMAC reach the decryption and the padding check.
            let signingKey = SymmetricKey(data: tokenKeys[index].prefix(tokenKeys[index].count / 2))
            let signed = mutator.chance(80) ? blockAligned(input) : input
            let authenticated = signed + Data(HMAC<SHA256>.authenticationCode(for: signed, using: signingKey))
            if (try? tokens[index].decrypt(authenticated)) != nil { reached += 1 }
            _ = try? tokens[index].decrypt(offsetSlice(authenticated))
        }
        checkTime("tokens", slowest, reached: reached)
    }

    @Test("Identity decryption refuses mutated tokens, including ones with a valid HMAC")
    func identityDecryption() throws {
        let keys = try Keys()
        let corpus = fixtureColumn(FuzzCorpus.json("lxmf_vectors")["identity_encryption"], "token") + FuzzCorpus.all
        var reached = 0
        let recipientKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: keys.recipient.privateKey.prefix(32))
        let slowest = runFuzz("identity-decryption", corpus: corpus, extraSeed: 6) { input, _ in
            _ = IdentityEncryption.decrypt(input, identity: keys.recipient, ratchetPrivateKeys: [keys.ratchetPrivateKey])
            _ = IdentityEncryption.decrypt(offsetSlice(input), identity: keys.recipient, enforceRatchets: true)
            // Re-authenticate the body with the key the ephemeral key in front agrees on.
            guard input.count > 32,
                  let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: input.prefix(32)),
                  let secret = try? recipientKey.sharedSecretFromKeyAgreement(with: peer) else { return }
            let derived = secret.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: keys.recipient.hash, sharedInfo: Data(), outputByteCount: 64
            )
            let signingKey = derived.withUnsafeBytes { SymmetricKey(data: Data($0).prefix(32)) }
            let body = blockAligned(Data(input.dropFirst(32)))
            let token = Data(input.prefix(32)) + body + Data(HMAC<SHA256>.authenticationCode(for: body, using: signingKey))
            if IdentityEncryption.decrypt(token, identity: keys.recipient) != nil { reached += 1 }
        }
        checkTime("identity-decryption", slowest, reached: reached)
    }

    @Test("Opportunistic delivery opens mutated but correctly encrypted messages without trapping")
    func opportunistic() throws {
        let keys = try Keys()
        let plaintexts = fixtureColumn(FuzzCorpus.json("opportunistic_vectors")["opportunistic"], "plaintext")
        let destination = keys.recipient.destinationHash(for: .lxmfDelivery)
        var reached = 0
        let slowest = try runFuzz("opportunistic", corpus: plaintexts, extraSeed: 7) { input, mutator in
            let token = try IdentityEncryption.encrypt(input, recipientPublicKey: keys.recipient.publicKey)
            guard let raw = try? Packet.data(destinationHash: destination, payload: token) else { return }
            let packet = try Packet(raw: raw)
            guard case .success(let opened) = LXMFOpportunisticReceive.open(packet, identity: keys.recipient) else {
                Issue.record("a correctly encrypted packet did not open")
                return
            }
            #expect(opened.plaintext == input)
            if (try? LXMFMessage.unpack(opened.lxmfData)) != nil { reached += 1 }
            _ = PacketProof.packet(provingPacketHash: opened.packetHash, identity: keys.recipient, implicit: mutator.chance(50))
        }
        checkTime("opportunistic", slowest, reached: reached)
    }

    @Test("Path requests survive mutated payloads")
    func pathRequests() {
        let corpus = fixtureColumn(FuzzCorpus.json("vectors")["path_requests"], "data")
        var reached = 0
        let slowest = runFuzz("path-requests", corpus: corpus, extraSeed: 8, makeInput: { mutator in
            // Most inputs keep one of the accepted lengths, so that the fields are read.
            guard mutator.chance(70) else { return mutator.next() }
            let lengths = [PathRequest.stampedLength, PathRequest.unstampedLength, PathRequest.legacyLength]
            var bytes = [UInt8](mutator.next())
            let length = lengths[mutator.int(0 ... 2)]
            bytes = Array(bytes.prefix(length)) + [UInt8](repeating: 0xC1, count: max(0, length - bytes.count))
            return Data(bytes)
        }) { input, _ in
            for candidate in [input, offsetSlice(input)] {
                guard let request = PathRequest(data: candidate) else { continue }
                reached += 1
                _ = request.stampValue
                _ = request.stampSatisfies()
                _ = request.isAcceptedByDefaultNode
                _ = request.stampMaterial
            }
        }
        checkTime("path-requests", slowest, reached: reached)
    }

    @Test("HDLC deframing survives arbitrary byte streams in arbitrary chunks")
    func hdlc() {
        var deframer = HDLC.Deframer()
        var reached = 0
        let corpus = fixtureColumn(FuzzCorpus.json("vectors")["hdlc"], "framed") + FuzzCorpus.all
        let slowest = runFuzz("hdlc", corpus: corpus, extraSeed: 9) { input, mutator in
            // A persistent deframer: state carries over from one input to the next, as on a connection.
            var offset = input.startIndex
            while offset < input.endIndex {
                let length = min(mutator.int(1 ... 64), input.endIndex - offset)
                for frame in deframer.feed(input[offset ..< offset + length]) {
                    #expect(!frame.isEmpty && frame.count <= HDLC.Deframer.maxFrameLength)
                    _ = try? Packet(raw: frame)
                    reached += 1
                }
                offset += length
            }
            // Whatever the payload, framing then deframing gives it back.
            if !input.isEmpty {
                var fresh = HDLC.Deframer()
                #expect(fresh.feed(HDLC.frame(input)) == [input])
            }
        }
        checkTime("hdlc", slowest, reached: reached)
    }

    @Test("Stamp values and targets accept arbitrary digests and costs")
    func stamps() {
        var reached = 0
        let slowest = runFuzz("stamps", corpus: FuzzCorpus.all, extraSeed: 10) { input, mutator in
            let cost = Double(bitPattern: mutator.generator.next())
            let digest = Data(input.prefix(32))
            if Stamp.valueFixedPoint(digest: digest) != nil { reached += 1 }
            _ = Stamp.value(digest: offsetSlice(digest))
            _ = Stamp.Target(cost: cost).accepts(digest: digest)
            _ = Stamp.Target(fixedPointCost: Int(truncatingIfNeeded: mutator.generator.next())).accepts(digest: digest)
            _ = Stamp.quantize(cost)
            _ = Stamp.isValid(stamp: input, cost: cost, material: digest)
        }
        checkTime("stamps", slowest, reached: reached)
    }

    @Test("A link survives mutated, correctly encrypted packets")
    func linkPackets() throws {
        let keys = try Keys()
        let link = FuzzCorpus.json("link_vectors")["link"] as? [String: Any]
        let plaintexts = fixtureColumn(link?["packets"], "plaintext") + fixtureColumn(link?["messages"], "lxmf")
            + FuzzCorpus.all.filter { $0.count < 400 }
        let contexts: [UInt8] = [0x00, 0x01, 0x02, 0x03, 0x05, 0x06, 0x07, 0x09, 0x0A, 0x0E, 0xFA, 0xFB, 0xFC, 0xFD, 0xFE, 0xFF]
        var session = try FuzzLinkSession(identity: keys.linkIdentity)
        var receiver = LinkLXMFReceiver(destinationHash: session.responder.destinationHash)
        var reached = 0
        let slowest = try runFuzz("link", corpus: plaintexts, extraSeed: 11) { input, mutator in
            if session.responder.sessions[session.linkID] == nil {
                session = try FuzzLinkSession(identity: keys.linkIdentity)
            }
            let context = contexts[mutator.int(0 ... contexts.count - 1)]
            let packetType: Packet.PacketType = mutator.chance(85) ? .data : .proof
            let payload = context == 0xFA && mutator.chance(50) ? input : session.token.encrypt(input)
            let raw = LinkPacket.build(destination: session.linkID, packetType: packetType, context: context, payload: payload)
            guard let packet = try? Packet(raw: raw) else { return }
            let output = session.responder.receive(packet, at: session.now)
            session.now += Double(mutator.int(0 ... 30))
            for event in output.events {
                if case .data(let linkID, let plaintext, _, _) = event {
                    reached += 1
                    _ = receiver.receive(plaintext: plaintext, linkID: linkID)
                }
            }
            _ = LinkResourceAdvertisement(plaintext: input)
            _ = session.responder.tick(at: session.now)
        }
        checkTime("link", slowest, reached: reached)
    }
}

/// An established link to a `LinkResponder`, built without any helper of
/// the link test files so that the fuzz tests do not depend on them.
private struct FuzzLinkSession {
    var responder: LinkResponder
    let linkID: Data
    let token: Token
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Opens a link to a responder for `identity` that accepts any key stamp.
    init(identity: Identity) throws {
        responder = LinkResponder(identity: identity, linkCost: 0)
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let signing = Curve25519.Signing.PrivateKey()
        let payload = ephemeral.publicKey.rawRepresentation + signing.publicKey.rawRepresentation
            + LinkPacket.signallingBytes(mtu: 500, mode: 1)
        let request = try Packet(raw: LinkPacket.build(
            destination: responder.destinationHash, packetType: .linkRequest, destinationType: .single, context: 0, payload: payload
        ))
        linkID = LinkRequest.linkID(of: request)
        let output = responder.receive(request, at: now)
        let proof = try Packet(raw: try #require(output.packets.first))
        let peerKey = Data(proof.data.dropFirst(64).prefix(32))
        let secret = try LinkHandshake.sharedSecret(ephemeralKey: ephemeral, peerPublicKey: peerKey)
        token = try Token(key: LinkHandshake.deriveKey(sharedSecret: secret, linkID: linkID))
        let rtt = token.encrypt(try MsgPack.encode(.double(0.05)))
        _ = responder.receive(
            try Packet(raw: LinkPacket.build(destination: linkID, packetType: .data, context: LinkPacket.Context.roundTripTime, payload: rtt)),
            at: now
        )
    }
}
