// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
@testable import RNSKit
import Testing

@Suite("Large incoming resources: stalls and false sizes")
struct LargeTransferTests {
    let start = Date(timeIntervalSince1970: 1_796_905_000)
    let recipient = try! Identity(privateKey: Data((0 ..< 64).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 9) }))

    /// A responder with room for one 3 MB resource.
    private func responder() -> LinkResponder {
        LinkResponder(
            identity: recipient, linkCost: 3.25, rejectResources: false, maximumResourceSize: 4_000_000, largeResourceBudget: 5_000_000
        )
    }

    /// Opens a link to `responder` whose initiator reports the round-trip time `rtt`.
    private func open(_ responder: LinkResponder, reporting rtt: TimeInterval) throws -> LinkPair {
        let signing = Curve25519.Signing.PrivateKey()
        let key = try LinkInitiator.searchStampedKey(
            material: responder.destinationHash + signing.publicKey.rawRepresentation, cost: 3.25
        )
        let initiator = try LinkInitiator(
            destinationHash: responder.destinationHash, destinationPublicKey: recipient.publicKey,
            encryptionKey: key, signingKey: signing, at: start
        )
        var pair = LinkPair(initiator: initiator, responder: responder, now: start)
        pair.toResponder.append(initiator.requestPacket)
        // The request and its proof; then the RTT packet leaves with the false value.
        pair.run(maximumPackets: 2)
        let cipher = try #require(pair.initiator.transfers?.cipher)
        pair.toResponder = [cipher.encryptedPacket(
            context: LinkPacket.Context.roundTripTime, plaintext: try MsgPack.encode(.double(rtt))
        )]
        pair.run()
        #expect(pair.responder.sessions.values.first?.rtt == rtt)
        return pair
    }

    /// Runs only the responder's timers `seconds` later and returns the transfers that failed.
    private func tickResponder(_ pair: inout LinkPair, by seconds: TimeInterval) -> [ResourceFailure] {
        pair.now = pair.now.addingTimeInterval(seconds)
        let output = pair.responder.tick(at: pair.now)
        pair.responderTransfers += output.transfers.map(\.event)
        pair.toInitiator += output.packets
        return output.transfers.compactMap { transfer in
            if case .resourceFailed(_, outgoing: false, let reason) = transfer.event { return reason }
            return nil
        }
    }

    @Test("A peer that reports a huge RTT and sends no parts loses its place after the stall timeout", .timeLimit(.minutes(2)))
    func hugeRTT() throws {
        var pair = try open(responder(), reporting: 86_400)
        pair.absorb(try pair.initiator.sendResource(resourceBytes("stall", count: 3_000_000), at: pair.now).output)
        pair.run(maximumPackets: 1)
        #expect(pair.responder.largeIncomingBytes == 3_000_000)
        #expect(tickResponder(&pair, by: 290).isEmpty)
        #expect(pair.responder.largeIncomingBytes == 3_000_000)
        #expect(tickResponder(&pair, by: 11) == [.timedOut])
        #expect(pair.responder.largeIncomingBytes == 0)
    }

    @Test("Packets that are not parts of the resource do not extend a stalled transfer", .timeLimit(.minutes(2)))
    func junkParts() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        pair.absorb(try pair.initiator.sendResource(resourceBytes("junk", count: 3_000_000), at: pair.now).output)
        pair.run(maximumPackets: 1)
        let cipher = try #require(pair.initiator.transfers?.cipher)
        var failures: [ResourceFailure] = []
        for _ in 0 ..< 320 where failures.isEmpty {
            let junk = cipher.plainPacket(context: LinkPacket.Context.resource, payload: Data(repeating: 0x5A, count: 464))
            _ = pair.responder.receive(try Packet(raw: junk), at: pair.now)
            failures += tickResponder(&pair, by: 1)
        }
        #expect(failures == [.timedOut])
        #expect(pair.now.timeIntervalSince(start) > 299)
        #expect(pair.responder.largeIncomingBytes == 0)
    }

    @Test("A slow transfer that keeps bringing new parts goes on long after the stall timeout", .timeLimit(.minutes(2)))
    func slowButHonest() throws {
        var pair = try open(responder(), reporting: 30)
        pair.absorb(try pair.initiator.sendResource(resourceBytes("slow", count: 3_000_000), at: pair.now).output)
        pair.run(maximumPackets: 1)
        // One part every 100 s, far slower than any radio link: half an hour in all.
        // The responder's first request was answered already: its parts are on their way.
        var parts = pair.toResponder
        pair.toResponder = []
        for _ in 0 ..< 18 {
            #expect(tickResponder(&pair, by: 100).isEmpty)
            if parts.isEmpty {
                for raw in pair.toInitiator {
                    parts += pair.initiator.receive(try Packet(raw: raw), at: pair.now).packets
                }
                pair.toInitiator = []
            }
            let output = pair.responder.receive(try Packet(raw: parts.removeFirst()), at: pair.now)
            pair.responderTransfers += output.transfers.map(\.event)
            pair.toInitiator += output.packets
        }
        let received = pair.responderTransfers.compactMap { event -> Int? in
            if case .resourceProgress(_, let received, _) = event { return received }
            return nil
        }
        #expect(received.count == 18)
        #expect(pair.responder.largeIncomingBytes == 3_000_000)
    }

    @Test("The wait for the next segment counts as a wait for a new part, whatever RTT was reported", .timeLimit(.minutes(3)))
    func stalledBetweenSegments() throws {
        var pair = try open(responder(), reporting: 86_400)
        var offers = 0
        pair.keep = { raw in
            guard let packet = try? Packet(raw: raw), packet.context == LinkPacket.Context.resourceAdvertisement else { return true }
            offers += 1
            return offers == 1
        }
        pair.absorb(try pair.initiator.sendResource(resourceBytes("segments", count: 3_000_000), at: pair.now).output)
        pair.run(maximumPackets: 100_000)
        #expect(offers == 2, "the first segment was proved and the second one offered")
        #expect(pair.responder.largeIncomingBytes == 3_000_000)
        #expect(tickResponder(&pair, by: 290).isEmpty)
        // The late offer is taken, but its first part must come within what is left of the wait.
        pair.keep = { _ in true }
        pair.absorb(pair.initiator.tick(at: pair.now))
        let offer = try #require(pair.toResponder.first {
            (try? Packet(raw: $0))?.context == LinkPacket.Context.resourceAdvertisement
        })
        _ = pair.responder.receive(try Packet(raw: offer), at: pair.now)
        #expect(tickResponder(&pair, by: 15) == [.timedOut])
        #expect(pair.responder.largeIncomingBytes == 0)
    }

    @Test("An offer whose transfer size does not fit its data size is refused")
    func falseTransferSize() throws {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        /// Offers `transferSize` bytes that claim to carry `dataSize` bytes.
        func offer(transferSize: Int, dataSize: Int) throws(ResourceFailure) {
            let hash = Data(repeating: 1, count: 32)
            let advertisement = ResourceAdvertisement(
                transferSize: transferSize, dataSize: dataSize, partCount: (transferSize + 463) / 464, hash: hash,
                randomHash: Data(repeating: 2, count: 4), originalHash: hash, requestID: nil,
                flags: ResourceAdvertisement.Flag.encrypted, hashmap: Data()
            )
            _ = try ResourceReceiver(advertisement: advertisement, cipher: cipher, linkRTT: 0.1, maximumSize: 25_000_000, at: start)
        }
        #expect(throws: ResourceFailure.tooLarge(3_100_000)) { try offer(transferSize: 3_100_000, dataSize: 1) }
        #expect(throws: ResourceFailure.tooLarge(1_000_100)) { try offer(transferSize: 1_000_100, dataSize: 1_000_000) }
        #expect(throws: Never.self) { try offer(transferSize: 1_000_068, dataSize: 1_000_000) }
    }

    @Test("Compressed data larger than announced is refused before it is expanded further")
    func falseCompressedSize() throws {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        let data = Data(repeating: 0x41, count: 900_000)
        // Python: bz2.compress(b"A" * 900000)
        let compressed = try bytes("425a6839314159265359e47e8c860006e48500a00002000008200030cc09aa6994a136a9284f177245385090e47e8c86")
        let randomHash = Data(repeating: 3, count: 4)
        let payload = cipher.encrypt(Data(repeating: 4, count: 4) + compressed)
        let hash = RNSHash.full(data + randomHash)
        /// Receives the 900 000 bytes, which travel in one part, announced as `dataSize` bytes.
        func receive(dataSize: Int) throws -> ResourceReceiver.Update {
            let advertisement = ResourceAdvertisement(
                transferSize: payload.count, dataSize: dataSize, partCount: 1, hash: hash, randomHash: randomHash,
                originalHash: hash, requestID: nil,
                flags: ResourceAdvertisement.Flag.encrypted | ResourceAdvertisement.Flag.compressed,
                hashmap: ResourceTransfer.mapHash(part: payload, randomHash: randomHash)
            )
            var receiver = try ResourceReceiver(
                advertisement: advertisement, cipher: cipher, linkRTT: 0.1, maximumSize: 25_000_000, at: start
            )
            _ = receiver.start(at: start)
            return receiver.receivePart(payload, packetLength: payload.count, at: start).update
        }
        guard case .complete(let resource) = try receive(dataSize: 900_000) else {
            Issue.record("the honest announcement was not accepted")
            return
        }
        #expect(resource.data == data)
        // Large enough for what travels, smaller than what it expands to.
        guard case .failed(.corrupt) = try receive(dataSize: 500) else {
            Issue.record("a false data size was accepted")
            return
        }
    }

    @Test("Honest resources of every padding, plain, compressed and with metadata, are accepted")
    func honestSizes() throws {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        let metadata: MsgPackValue = .map([MsgPackPair(key: .string("name"), value: .string("a.bin"))])
        for size in Array(1 ... 40) + [999_990, 1_000_000, ResourceTransfer.maximumEfficientSize - 100] {
            for data in [resourceBytes("honest", count: size), Data(repeating: 0x20, count: size)] {
                for extra in [nil, metadata] {
                    let sender = try ResourceSender(data: data, cipher: cipher, linkRTT: 0.1, metadata: extra)
                    #expect(throws: Never.self) {
                        try ResourceReceiver(
                            advertisement: sender.advertisement, cipher: cipher, linkRTT: 0.1, maximumSize: 25_000_000, at: start
                        )
                    }
                }
            }
        }
    }
}
