// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

/// An initiator and a responder wired back to back, with a clock that moves
/// a little for every packet, and an optional filter that loses packets.
struct LinkPair {
    var initiator: LinkInitiator
    var responder: LinkResponder
    var now: Date
    /// Events of the initiator, in order.
    var initiatorEvents: [LinkInitiator.Event] = []
    /// Events of the responder, in order.
    var responderEvents: [LinkResponder.Event] = []
    /// Transfer events of the responder, in order.
    var responderTransfers: [LinkTransfers.Event] = []
    /// Packets travelling from the initiator to the responder.
    var toResponder: [Data] = []
    /// Packets travelling from the responder to the initiator.
    var toInitiator: [Data] = []
    /// Returns false for packets to lose.
    var keep: (Data) -> Bool = { _ in true }

    /// Opens a link between a new initiator and `responder`.
    static func open(
        responder: LinkResponder,
        recipient: Identity,
        linkCost: Double = 3.25,
        configuration: LinkTransfers.Configuration = LinkTransfers.Configuration(),
        mtu: Int = LinkRequest.defaultMTU,
        alteringRequest: (Data) -> Data = { $0 },
        at start: Date
    ) throws -> LinkPair {
        let signing = Curve25519.Signing.PrivateKey()
        let material = responder.destinationHash + signing.publicKey.rawRepresentation
        let key = try LinkInitiator.searchStampedKey(material: material, cost: linkCost)
        let initiator = try LinkInitiator(
            destinationHash: responder.destinationHash,
            destinationPublicKey: recipient.publicKey,
            encryptionKey: key,
            signingKey: signing,
            mtu: mtu,
            configuration: configuration,
            at: start
        )
        var pair = LinkPair(initiator: initiator, responder: responder, now: start)
        pair.toResponder.append(alteringRequest(initiator.requestPacket))
        pair.run()
        return pair
    }

    /// Takes the output of the initiator.
    mutating func absorb(_ output: LinkInitiator.Output) {
        initiatorEvents += output.events
        toResponder += output.packets
    }

    /// Delivers packets both ways until nothing is in flight.
    mutating func run(maximumPackets: Int = 20_000) {
        var delivered = 0
        while delivered < maximumPackets, !(toResponder.isEmpty && toInitiator.isEmpty) {
            if !toResponder.isEmpty {
                let raw = toResponder.removeFirst()
                now = now.addingTimeInterval(0.002)
                delivered += 1
                if keep(raw), let packet = try? Packet(raw: raw) {
                    let output = responder.receive(packet, at: now)
                    responderEvents += output.events
                    responderTransfers += output.transfers.map(\.event)
                    toInitiator += output.packets
                }
            }
            if !toInitiator.isEmpty {
                let raw = toInitiator.removeFirst()
                now = now.addingTimeInterval(0.002)
                delivered += 1
                if keep(raw), let packet = try? Packet(raw: raw) {
                    absorb(initiator.receive(packet, at: now))
                }
            }
        }
    }

    /// Moves the clock and runs the timers of both ends, then delivers what they sent.
    mutating func tick(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        absorb(initiator.tick(at: now))
        let output = responder.tick(at: now)
        responderEvents += output.events
        responderTransfers += output.transfers.map(\.event)
        toInitiator += output.packets
        run()
    }

    /// The resources the responder received.
    var receivedByResponder: [ReceivedResource] {
        responderTransfers.compactMap { event in
            if case .resourceReceived(let resource) = event { return resource }
            return nil
        }
    }

    /// The transfer events of the initiator.
    var initiatorTransfers: [LinkTransfers.Event] {
        initiatorEvents.compactMap { event in
            if case .transfer(let inner) = event { return inner }
            return nil
        }
    }
}

@Suite("Links between our initiator and our responder")
struct LinkTransferLoopbackTests {
    let start = Date(timeIntervalSince1970: 1_796_901_000)
    let recipient = try! Identity(privateKey: Data((0 ..< 64).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) }))

    /// A responder that receives resources.
    func responder(rejectResources: Bool = false, maximumResourceSize: Int = 1_000_000) -> LinkResponder {
        LinkResponder(identity: recipient, linkCost: 3.25, rejectResources: rejectResources, maximumResourceSize: maximumResourceSize)
    }

    @Test("The handshake completes and data packets are proved")
    func handshakeAndData() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        #expect(pair.initiator.state == .active)
        guard case .established? = pair.initiatorEvents.first else {
            Issue.record("expected an established link, got \(pair.initiatorEvents)")
            return
        }
        #expect(pair.responderEvents.contains { if case .established = $0 { true } else { false } })

        let sent = try pair.initiator.send(Data("ciao".utf8), at: pair.now)
        pair.absorb(sent.output)
        pair.run()
        #expect(pair.responderEvents.contains { event in
            if case .data(_, let plaintext, _, true) = event { return plaintext == Data("ciao".utf8) }
            return false
        })
        #expect(pair.initiatorTransfers.contains(.packetDelivered(packetHash: sent.packetHash)))

        // The identity reaches the responder.
        let sender = Identity()
        pair.absorb(try pair.initiator.identify(as: sender, at: pair.now))
        pair.run()
        #expect(pair.responder.sessions[pair.initiator.linkID]?.remoteIdentityPublicKey == sender.publicKey)
    }

    @Test("Resources of 5 kB and 200 kB reach the responder", arguments: [5_000, 200_000])
    func resources(size: Int) throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        var generator = SeededGenerator(seed: UInt64(size))
        let data = generator.data(count: size)
        let sent = try pair.initiator.sendResource(data, metadata: .map([MsgPackPair(key: .string("name"), value: .string("blob"))]), at: pair.now)
        pair.absorb(sent.output)
        pair.run()
        #expect(pair.receivedByResponder.count == 1)
        #expect(pair.receivedByResponder.first?.data == data)
        #expect(pair.receivedByResponder.first?.hash == sent.hash)
        #expect(pair.initiatorTransfers.contains(.resourceSent(hash: sent.hash)))
        #expect(pair.initiator.transfers?.outgoingResources.isEmpty == true)
        #expect(pair.responder.sessions[pair.initiator.linkID]?.transfers.incomingResources.isEmpty == true)
    }

    @Test("Lost parts and lost requests are recovered by the timers")
    func lossyTransfer() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        var generator = SeededGenerator(seed: 99)
        let data = generator.data(count: 60_000)
        var lossGenerator = SeededGenerator(seed: 7)
        pair.keep = { _ in lossGenerator.next() % 5 != 0 }
        let sent = try pair.initiator.sendResource(data, at: pair.now)
        pair.absorb(sent.output)
        pair.run()
        for _ in 0 ..< 600 where pair.receivedByResponder.isEmpty {
            pair.tick(by: 0.5)
        }
        pair.keep = { _ in true }
        for _ in 0 ..< 60 where !pair.initiatorTransfers.contains(.resourceSent(hash: sent.hash)) {
            pair.tick(by: 1)
        }
        #expect(pair.receivedByResponder.first?.data == data)
        #expect(pair.initiatorTransfers.contains(.resourceSent(hash: sent.hash)))
    }

    @Test("Resources queue one at a time")
    func queue() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let first = try pair.initiator.sendResource(Data(repeating: 1, count: 3000), at: pair.now)
        let second = try pair.initiator.sendResource(Data(repeating: 2, count: 3000), at: pair.now)
        #expect(first.output.packets.count == 1)
        #expect(second.output.packets.isEmpty)
        pair.absorb(first.output)
        pair.absorb(second.output)
        pair.run()
        #expect(pair.receivedByResponder.map(\.hash) == [first.hash, second.hash])
    }

    @Test("A responder that rejects resources makes an LXMF DIRECT resource rejected")
    func rejected() throws {
        var pair = try LinkPair.open(responder: responder(rejectResources: true), recipient: recipient, at: start)
        let sender = Identity()
        let message = LXMFMessage(
            destinationHash: pair.responder.destinationHash,
            sourceHash: sender.destinationHash(for: .lxmfDelivery),
            content: String(repeating: "long ", count: 200)
        )
        let packed = try message.pack(signer: sender)
        var initiator = pair.initiator
        let sent = try LXMFDirectTransfer.send(packed, on: &initiator, at: pair.now)
        pair.initiator = initiator
        #expect(sent.transfer.representation == .resource)
        pair.absorb(sent.output)
        pair.run()
        let outcomes = pair.initiatorEvents.compactMap { sent.transfer.outcome(of: $0) }
        #expect(outcomes == [.rejected])
        #expect(pair.responderEvents.contains { if case .resourceAdvertised(_, _, rejected: true) = $0 { true } else { false } })
    }

    @Test("Long and short LXMF messages are delivered directly and read by the receiver")
    func lxmfDirect() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let sender = Identity()
        let senderHash = sender.destinationHash(for: .lxmfDelivery)
        var receiver = LinkLXMFReceiver(destinationHash: pair.responder.destinationHash)
        for content in ["short", String(repeating: "A long message over a link. ", count: 400)] {
            let packed = try LXMFMessage(destinationHash: pair.responder.destinationHash, sourceHash: senderHash, content: content).pack(signer: sender)
            var initiator = pair.initiator
            let sent = try LXMFDirectTransfer.send(packed, on: &initiator, at: pair.now)
            pair.initiator = initiator
            #expect(sent.transfer.representation == (content.count < 300 ? .packet : .resource))
            pair.absorb(sent.output)
            pair.run()
            let outcomes = pair.initiatorEvents.compactMap { sent.transfer.outcome(of: $0) }
            #expect(outcomes == [.delivered])
            pair.initiatorEvents = []

            let plaintext: Data
            if sent.transfer.representation == .packet {
                plaintext = try #require(pair.responderEvents.compactMap { event -> Data? in
                    if case .data(_, let plaintext, _, _) = event { return plaintext }
                    return nil
                }.last)
                let delivery = try receiver.receive(plaintext: plaintext, linkID: pair.initiator.linkID, linkIdentityPublicKey: sender.publicKey).get()
                #expect(delivery.message.hash == packed.hash)
            } else {
                let resource = try #require(pair.receivedByResponder.last)
                let result = receiver.receive(resource: resource, linkID: pair.initiator.linkID, linkIdentityPublicKey: sender.publicKey)
                let delivery = try #require(result).get()
                #expect(delivery.message.hash == packed.hash)
                #expect(delivery.isForUs)
                #expect(delivery.signature == .valid)
            }
        }
    }

    @Test("A resource whose data does not match its hash is corrupt and closes the link")
    func corruptResource() throws {
        let linkID = Data(repeating: 0x11, count: 16)
        let cipher = try LinkCipher(linkID: linkID, derivedKey: Data(repeating: 9, count: 64))
        var transfers = LinkTransfers(
            cipher: cipher, mtu: 500, rtt: 0.1,
            signingKey: Data(repeating: 1, count: 32), peerSigningKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        )
        var sender = try ResourceSender(data: Data(repeating: 5, count: 2000), cipher: cipher, linkRTT: 0.1)
        _ = sender.advertise(at: start)
        let real = sender.advertisement
        let forgedHash = Data(repeating: 0xAB, count: 32)
        let forged = ResourceAdvertisement(
            transferSize: real.transferSize, dataSize: real.dataSize, partCount: real.partCount,
            hash: forgedHash, randomHash: real.randomHash, originalHash: forgedHash,
            requestID: nil, flags: real.flags, hashmap: real.hashmap
        )
        let offer = try transfers.take(cipher.encryptedPacket(context: LinkPacket.Context.resourceAdvertisement, plaintext: forged.pack()), at: start)
        #expect(offer.packets.count == 1)
        // Answer the requests as the sender of the real resource would, until the receiver is done.
        var requests = offer.packets
        var last = LinkTransfers.Output()
        var answered = 0
        while let raw = requests.first, answered < 20 {
            requests.removeFirst()
            answered += 1
            var request = try #require(cipher.decrypt(try Packet(raw: raw).data))
            let offset = request.first == ResourceTransfer.hashmapExhausted ? 1 + ResourceTransfer.mapHashLength : 1
            request.replaceSubrange(request.startIndex + offset ..< request.startIndex + offset + 32, with: sender.hash)
            let hash = Data(repeating: UInt8(answered), count: 32)
            for part in sender.handleRequest(plaintext: request, packetHash: hash, at: start) {
                last = try transfers.take(part, at: start)
                requests += last.packets.filter { (try? Packet(raw: $0))?.context == LinkPacket.Context.resourceRequest }
            }
        }
        #expect(last.closeLink)
        guard case .resourceFailed(forgedHash, outgoing: false, .corrupt)? = last.events.first else {
            Issue.record("expected a corrupt resource, got \(last.events)")
            return
        }
        #expect(transfers.incomingResources.isEmpty)
    }

    @Test("A resource larger than the responder's limit is refused")
    func tooLarge() throws {
        var pair = try LinkPair.open(responder: responder(maximumResourceSize: 10_000), recipient: recipient, at: start)
        let sent = try pair.initiator.sendResource(Data(repeating: 3, count: 20_000), at: pair.now)
        pair.absorb(sent.output)
        pair.run()
        #expect(pair.initiatorTransfers.contains(.resourceFailed(hash: sent.hash, outgoing: true, .rejected)))
        #expect(pair.receivedByResponder.isEmpty)
    }

    @Test("Closing the link fails the transfers in progress")
    func closeFailsTransfers() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let sent = try pair.initiator.sendResource(Data(repeating: 4, count: 50_000), at: pair.now)
        pair.absorb(sent.output)
        // Deliver only the advertisement and the first request.
        pair.run(maximumPackets: 2)
        let request = try pair.initiator.request(path: "/x", at: pair.now)
        let closed = pair.initiator.close(at: pair.now)
        #expect(closed.events.contains(.transfer(.resourceFailed(hash: sent.hash, outgoing: true, .linkClosed))))
        #expect(closed.events.contains(.transfer(.requestFailed(requestID: request.requestID, .linkClosed))))
        #expect(closed.events.last == .closed(.initiatorClosed))
        pair.toResponder = []
        pair.toInitiator = []
        pair.absorb(closed)
        pair.run()
        #expect(pair.responderEvents.contains { if case .closed(_, .initiatorClosed) = $0 { true } else { false } })
        #expect(pair.responder.sessions.isEmpty)
    }

    @Test("Random resource packets never crash either end")
    func fuzz() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let linkID = pair.initiator.linkID
        var generator = SeededGenerator(seed: 0x5245_534F)
        let contexts: [UInt8] = [
            LinkPacket.Context.resource, LinkPacket.Context.resourceAdvertisement, LinkPacket.Context.resourceRequest,
            LinkPacket.Context.resourceHashmapUpdate, LinkPacket.Context.resourceProof, LinkPacket.Context.resourceInitiatorCancel,
            LinkPacket.Context.resourceReceiverCancel, LinkPacket.Context.cacheRequest, LinkPacket.Context.request,
            LinkPacket.Context.response, LinkPacket.Context.none,
        ]
        // Start a transfer each way so the random packets meet live state.
        let sent = try pair.initiator.sendResource(generator.data(count: 30_000), at: pair.now)
        pair.absorb(sent.output)
        pair.run(maximumPackets: 3)
        for round in 0 ..< 3000 {
            let context = contexts[Int(generator.next() % UInt64(contexts.count))]
            let payload = generator.data(count: Int(generator.next() % 480))
            let type: Packet.PacketType = round % 5 == 0 ? .proof : .data
            let raw = LinkPacket.build(destination: linkID, packetType: type, context: context, payload: payload)
            guard let packet = try? Packet(raw: raw) else { continue }
            if round % 2 == 0 {
                _ = pair.initiator.receive(packet, at: pair.now)
            } else {
                _ = pair.responder.receive(packet, at: pair.now)
            }
        }
        _ = pair.initiator.tick(at: pair.now.addingTimeInterval(1))
        _ = pair.responder.tick(at: pair.now.addingTimeInterval(1))
    }

    @Test("Malformed advertisements are refused")
    func malformedAdvertisements() throws {
        let valid: [MsgPackPair] = [
            MsgPackPair(key: .string("t"), value: .uint(1000)),
            MsgPackPair(key: .string("d"), value: .uint(900)),
            MsgPackPair(key: .string("n"), value: .uint(3)),
            MsgPackPair(key: .string("h"), value: .binary(Data(repeating: 1, count: 32))),
            MsgPackPair(key: .string("r"), value: .binary(Data(repeating: 2, count: 4))),
            MsgPackPair(key: .string("o"), value: .binary(Data(repeating: 1, count: 32))),
            MsgPackPair(key: .string("i"), value: .uint(1)),
            MsgPackPair(key: .string("l"), value: .uint(1)),
            MsgPackPair(key: .string("q"), value: .null),
            MsgPackPair(key: .string("f"), value: .uint(1)),
            MsgPackPair(key: .string("m"), value: .binary(Data(repeating: 3, count: 12))),
        ]
        #expect(throws: Never.self) { _ = try ResourceAdvertisement(plaintext: MsgPack.encode(.map(valid))) }
        let broken: [(String, MsgPackValue)] = [
            ("t", .uint(UInt64(ResourceTransfer.maximumEfficientSize) * 4)),
            ("h", .binary(Data(repeating: 1, count: 31))),
            ("r", .binary(Data())),
            ("m", .binary(Data(repeating: 3, count: 13))),
            ("n", .string("three")),
            ("q", .binary(Data(repeating: 1, count: 40))),
            ("t", .int(-1)),
        ]
        for (key, value) in broken {
            let pairs = valid.map { $0.key == .string(key) ? MsgPackPair(key: $0.key, value: value) : $0 }
            #expect(throws: ResourceFailure.self, "\(key)") { _ = try ResourceAdvertisement(plaintext: MsgPack.encode(.map(pairs))) }
        }
        for missing in ["t", "h", "m"] {
            let pairs = valid.filter { $0.key != .string(missing) }
            #expect(throws: ResourceFailure.self, "\(missing)") { _ = try ResourceAdvertisement(plaintext: MsgPack.encode(.map(pairs))) }
        }
        #expect(throws: ResourceFailure.self) { _ = try ResourceAdvertisement(plaintext: Data([0xC1])) }
        #expect(throws: ResourceFailure.self) { _ = try ResourceAdvertisement(plaintext: MsgPack.encode(.array([]))) }
    }
}
