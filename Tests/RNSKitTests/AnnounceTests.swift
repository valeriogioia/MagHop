// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("Announce validation")
struct AnnounceTests {
    /// Parses the raw packet of a vector as an announce, judging its stamp at the
    /// cost the reference required when the vectors were generated.
    ///
    /// That is the default cost, unless the generator ran with `--destination-value`.
    private func parse(_ vector: Vectors.AnnounceVector) throws -> Announce {
        try Announce(
            packet: try Packet(raw: try bytes(vector.raw)),
            requiredStampCost: try Vectors.load().settings.destinationCost
        )
    }

    /// Parses raw bytes as an announce.
    private func parse(_ raw: Data) throws -> Announce {
        try Announce(packet: try Packet(raw: raw))
    }

    /// Builds an unsigned HEADER_1 announce around the given application data.
    ///
    /// The keys and the signature are filler, so the result never validates. It is
    /// used to check how application data is interpreted.
    private func craftedAnnounce(aspect: KnownAspect, appData: Data, ratchet: Bool = false) -> Data {
        var raw = Data([ratchet ? 0x21 : 0x01, 0x00])
        raw.append(Data(repeating: 0xD0, count: 16))
        raw.append(0x00)
        raw.append(Data(repeating: 0x11, count: 64))
        raw.append(aspect.nameHash)
        raw.append(Data(repeating: 0x22, count: 10))
        if ratchet {
            raw.append(Data(repeating: 0x33, count: 32))
        }
        raw.append(Data(repeating: 0x44, count: 64))
        raw.append(appData)
        return raw
    }

    @Test("Every reference announce validates and exposes the reference fields")
    func vectorsValidate() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let name = vector.name
            let announce = try parse(vector)
            #expect(vector.valid, "the reference accepted \(name)")
            #expect(announce.signatureValid, "signature of \(name)")
            #expect(announce.destinationHashValid, "destination hash check of \(name)")
            #expect(announce.isValid, "validity of \(name)")

            #expect(announce.destinationHash == (try bytes(vector.destinationHash)), "destination hash of \(name)")
            #expect(announce.publicKey == (try bytes(vector.publicKey)), "public key of \(name)")
            #expect(announce.nameHash == (try bytes(vector.nameHash)), "name hash of \(name)")
            #expect(announce.randomHash == (try bytes(vector.randomHash)), "random hash of \(name)")
            #expect(announce.signature == (try bytes(vector.signature)), "signature bytes of \(name)")
            #expect(announce.ratchet == (try vector.ratchet.map(bytes)), "ratchet of \(name)")
            #expect((announce.ratchet != nil) == vector.hasRatchet, "ratchet presence of \(name)")
            #expect((announce.ratchet != nil) == vector.contextFlag, "ratchet follows the context flag in \(name)")
            #expect(announce.hops == vector.hops, "hops of \(name)")
            #expect(announce.identityHash == (try bytes(vector.identityHash)), "identity hash of \(name)")
            #expect(announce.emittedAt == Date(timeIntervalSince1970: TimeInterval(vector.emitted)),
                    "emission time of \(name)")
            #expect(announce.aspect?.rawValue == vector.aspect, "aspect of \(name)")
            #expect(announce.rawPacket == (try bytes(vector.raw)), "raw packet of \(name)")
        }
    }

    @Test("The identity of the vectors hashes to the reference identity and destination hashes")
    func identityAndDestinationHashes() throws {
        let vectors = try Vectors.load()
        let publicKey = try bytes(vectors.identity.publicKey)
        let identityHash = RNSHash.truncated(publicKey)
        #expect(identityHash.hex == vectors.identity.identityHash)
        #expect(vectors.identity.destinationHashes.count == KnownAspect.allCases.count)
        for aspect in KnownAspect.allCases {
            let destinationHash = RNSHash.truncated(aspect.nameHash + identityHash)
            #expect(destinationHash.hex == vectors.identity.destinationHashes[aspect.rawValue],
                    "destination hash for \(aspect.rawValue)")
        }
        for vector in vectors.announces {
            #expect(vector.destinationHash == vectors.identity.destinationHashes[vector.aspect],
                    "\(vector.name) announces the identity of the vectors")
        }
    }

    @Test("Application data is exposed as signed, and without the stamp as the reference returns it")
    func applicationData() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let announce = try parse(vector)
            #expect(announce.appData == (try bytes(vector.appDataWire)), "wire app data of \(vector.name)")
            #expect(announce.appDataWithoutStamp == (try bytes(vector.appData)),
                    "app data without stamp of \(vector.name)")
        }
    }

    @Test("Destination stamps are recognized exactly where the reference finds them")
    func destinationStamps() throws {
        let vectors = try Vectors.load()
        #expect(vectors.settings.extPayloadLength == Announce.DestinationStamp.length)
        #expect(vectors.settings.extPayloadMarker == Int(Announce.DestinationStamp.marker))
        #expect(vectors.settings.stampLength == Announce.DestinationStamp.stampLength)
        #expect(vectors.announces.contains { $0.stamped })
        #expect(vectors.announces.contains { !$0.stamped })

        for vector in vectors.announces {
            let name = vector.name
            let announce = try parse(vector)
            guard vector.stamped else {
                #expect(announce.destinationStamp == nil, "\(name) carries no stamp")
                #expect(!vector.validWithStampsEnforced, "the reference defaults reject the unstamped \(name)")
                continue
            }
            let stamp = try #require(announce.destinationStamp, "stamp of \(name)")
            let value = try #require(vector.stampValue)
            #expect(stamp.stamp == (try bytes(try #require(vector.stamp))), "stamp bytes of \(name)")
            #expect(stamp.flags == 0, "stamp flags of \(name)")
            #expect(stamp.linkCost == vector.linkRequestCost, "link cost of \(name)")
            // The reference value is the leading zero count plus a fraction below one.
            #expect(stamp.leadingZeroBits == Int(value.rounded(.down)), "stamp value of \(name)")
            #expect(vector.validWithStampsEnforced, "the reference defaults accept the stamped \(name)")
            if vectors.settings.referenceDefaultStampSettings {
                #expect(value >= 23.5, "\(name) meets the default network cost")
            }
        }
    }

    @Test("Display names match what LXMF decodes")
    func displayNames() throws {
        let vectors = try Vectors.load()
        #expect(vectors.announces.contains { $0.displayName?.unicodeScalars.contains { !$0.isASCII } == true })
        for vector in vectors.announces {
            let announce = try parse(vector)
            // LXMF returns an empty string for an empty name. RNSKit reports it as no name.
            let expected = vector.displayName.flatMap { $0.isEmpty ? nil : $0 }
            #expect(announce.displayName == expected, "display name of \(vector.name)")
        }
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_empty_name")).displayName == nil)
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_nil_name")).displayName == nil)
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_no_app_data")).displayName == nil)
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_legacy_utf8")).displayName == "Legacy Nøde")
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_padded_name")).displayName == "Padded Name")
    }

    @Test("Stamp costs match what LXMF decodes")
    func stampCosts() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let announce = try parse(vector)
            #expect(announce.stampCostValue == vector.stampCost, "exact stamp cost of \(vector.name)")
            #expect(announce.stampCost == vector.stampCostInteger, "integer stamp cost of \(vector.name)")
            if vector.aspect != KnownAspect.lxmfDelivery.rawValue {
                #expect(announce.stampCost == nil, "\(vector.name) is not a delivery announce")
            }
        }
        let whole = try parse(try vectors.announce(named: "lxmf_delivery"))
        #expect(whole.stampCost == 8)
        #expect(whole.stampCostValue == 8.0)
        let fractional = try parse(try vectors.announce(named: "lxmf_delivery_fractional_stamp_cost"))
        #expect(fractional.stampCost == 13)
        #expect(fractional.stampCostValue == 12.5)
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_no_stamp_cost")).stampCost == nil)
        #expect(try parse(try vectors.announce(named: "lxmf_delivery_legacy_utf8")).stampCost == nil)
    }

    @Test("Header rewrites by transport nodes do not affect validity")
    func forwardedAnnounces() throws {
        let vectors = try Vectors.load()
        let original = try parse(try vectors.announce(named: "lxmf_delivery"))
        let forwardedVector = try vectors.announce(named: "lxmf_delivery_header2")
        let forwarded = try parse(forwardedVector)
        #expect(forwarded.isValid)
        #expect(forwarded.hops == 3)
        #expect(forwarded.destinationHash == original.destinationHash)
        #expect(forwarded.signature == original.signature)
        #expect(forwarded.appData == original.appData)
        #expect(forwarded.displayName == original.displayName)

        let hopped = try parse(try vectors.announce(named: "lxmf_delivery_hops_7"))
        #expect(hopped.isValid)
        #expect(hopped.hops == 7)

        // Neither the transport id nor the hop count is covered by the signature.
        let raw = try bytes(forwardedVector.raw)
        for offset in 1 ..< 18 {
            let announce = try parse(flipping(raw, at: offset, mask: 0x40))
            #expect(announce.isValid, "byte \(offset) of the header is not signed")
        }
    }

    @Test("A path response announce validates like any other")
    func pathResponse() throws {
        let vectors = try Vectors.load()
        let vector = try vectors.announce(named: "lxmf_delivery_path_response")
        let packet = try Packet(raw: try bytes(vector.raw))
        #expect(packet.context == 0x0B)
        #expect(try Announce(packet: packet).isValid)
    }

    @Test("Flipping one byte of the signature invalidates the announce")
    func tamperedSignature() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            for index in 0 ..< 64 {
                let announce = try parse(flipping(raw, at: vector.signatureOffset + index, mask: index % 2 == 0 ? 0x01 : 0x80))
                #expect(!announce.signatureValid, "\(vector.name), signature byte \(index)")
                #expect(!announce.isValid, "\(vector.name), signature byte \(index)")
                #expect(announce.destinationHashValid, "the destination hash of \(vector.name) is untouched")
            }
        }
    }

    @Test("Flipping one byte of the application data invalidates the announce")
    func tamperedAppData() throws {
        let vectors = try Vectors.load()
        var checked = 0
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            for offset in vector.appDataOffset ..< raw.count {
                let announce = try parse(flipping(raw, at: offset))
                #expect(!announce.signatureValid, "\(vector.name), app data byte \(offset - vector.appDataOffset)")
                #expect(!announce.isValid, "\(vector.name), app data byte \(offset - vector.appDataOffset)")
                // Hostile app data must not trap the accessors either.
                _ = announce.displayName
                _ = announce.stampCost
                checked += 1
            }
        }
        #expect(checked > 500)
    }

    @Test("Flipping one byte of the destination hash invalidates the announce")
    func tamperedDestinationHash() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            for index in 0 ..< 16 {
                let announce = try parse(flipping(raw, at: vector.destinationHashOffset + index, mask: 0x10))
                #expect(!announce.destinationHashValid, "\(vector.name), destination hash byte \(index)")
                // The destination hash is part of the signed data.
                #expect(!announce.signatureValid, "\(vector.name), destination hash byte \(index)")
                #expect(!announce.isValid, "\(vector.name), destination hash byte \(index)")
            }
        }
    }

    @Test("Flipping any single byte of the announce payload invalidates the announce")
    func tamperedPayload() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            for offset in vector.headerLength ..< raw.count {
                let announce = try parse(flipping(raw, at: offset, mask: 0x04))
                #expect(!announce.isValid, "\(vector.name), payload byte \(offset - vector.headerLength)")
            }
        }
    }

    @Test("Tampering with the keys or the name hash is reported by the right check")
    func tamperedKeysAndName() throws {
        let vectors = try Vectors.load()
        let vector = try vectors.announce(named: "lxmf_delivery")
        let raw = try bytes(vector.raw)
        let payload = vector.headerLength

        // Encryption key half of the public key: the identity changes, the signing key does not.
        let encryptionKey = try parse(flipping(raw, at: payload + 3))
        #expect(!encryptionKey.destinationHashValid)
        #expect(!encryptionKey.signatureValid)

        // Signing key half of the public key.
        let signingKey = try parse(flipping(raw, at: payload + 40))
        #expect(!signingKey.destinationHashValid)
        #expect(!signingKey.signatureValid)

        // Name hash: another destination of the same identity, and an unknown aspect.
        let nameHash = try parse(flipping(raw, at: payload + 64))
        #expect(!nameHash.destinationHashValid)
        #expect(!nameHash.signatureValid)
        #expect(nameHash.aspect == nil)
        #expect(nameHash.displayName == nil)
        #expect(nameHash.stampCost == nil)

        // Random hash and ratchet are signed, but do not take part in the destination hash.
        let randomHash = try parse(flipping(raw, at: payload + 74))
        #expect(randomHash.destinationHashValid)
        #expect(!randomHash.signatureValid)
        let ratchet = try parse(flipping(raw, at: payload + 84))
        #expect(ratchet.destinationHashValid)
        #expect(!ratchet.signatureValid)
    }

    @Test("An announce re-addressed to another aspect of the same identity is invalid")
    func swappedNameHash() throws {
        let vectors = try Vectors.load()
        let vector = try vectors.announce(named: "nomadnetwork_node_unstamped")
        var raw = try bytes(vector.raw)
        // Replace the name hash and the destination hash consistently: the hash check
        // passes, and only the signature can reveal the forgery.
        let forgedName = KnownAspect.lxmfDelivery.nameHash
        let forgedDestination = RNSHash.truncated(forgedName + (try bytes(vector.identityHash)))
        raw.replaceSubrange(2 ..< 18, with: forgedDestination)
        raw.replaceSubrange(vector.headerLength + 64 ..< vector.headerLength + 74, with: forgedName)
        let announce = try parse(raw)
        #expect(announce.aspect == .lxmfDelivery)
        #expect(announce.destinationHashValid)
        #expect(!announce.signatureValid)
        #expect(!announce.isValid)
    }

    @Test("A packet that is not an announce throws notAnAnnounce")
    func notAnAnnounce() throws {
        let vectors = try Vectors.load()
        for vector in vectors.packets {
            let packet = try Packet(raw: try bytes(vector.raw))
            #expect(throws: Announce.ParseError.notAnAnnounce, "\(vector.name)") {
                _ = try Announce(packet: packet)
            }
        }
        // A real announce payload under every other packet type.
        let raw = try bytes(try vectors.announce(named: "lxmf_delivery").raw)
        for packetType: UInt8 in [0, 2, 3] {
            var retyped = raw
            retyped[0] = (retyped[0] & 0xFC) | packetType
            let packet = try Packet(raw: retyped)
            #expect(throws: Announce.ParseError.notAnAnnounce, "packet type \(packetType)") {
                _ = try Announce(packet: packet)
            }
        }
    }

    @Test("A truncated announce payload throws tooShort, a truncated app data is invalid")
    func truncatedPayload() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            let payloadLength = raw.count - vector.headerLength
            #expect(payloadLength >= vector.fixedPayloadLength)
            for length in 0 ... payloadLength {
                let packet = try Packet(raw: raw.prefix(vector.headerLength + length))
                if length < vector.fixedPayloadLength {
                    #expect(throws: Announce.ParseError.tooShort, "\(vector.name) cut to \(length) payload bytes") {
                        _ = try Announce(packet: packet)
                    }
                } else {
                    let announce = try Announce(packet: packet)
                    #expect(announce.isValid == (length == payloadLength),
                            "\(vector.name) cut to \(length) payload bytes")
                    _ = announce.displayName
                    _ = announce.stampCost
                }
            }
        }
    }

    @Test("The context flag decides whether a ratchet is expected")
    func contextFlagAndRatchet() throws {
        let vectors = try Vectors.load()

        // Setting the flag on the shortest announce leaves no room for a ratchet.
        let shortest = try vectors.announce(named: "lxmf_delivery_no_app_data_unstamped")
        var flagged = try bytes(shortest.raw)
        #expect(flagged.count == shortest.headerLength + shortest.fixedPayloadLength)
        flagged[0] |= 0x20
        let flaggedPacket = try Packet(raw: flagged)
        #expect(throws: Announce.ParseError.tooShort) {
            _ = try Announce(packet: flaggedPacket)
        }

        // Clearing the flag on a ratchet announce shifts the signature: parsed, never valid.
        let withRatchet = try vectors.announce(named: "lxmf_delivery")
        var cleared = try bytes(withRatchet.raw)
        cleared[0] &= ~0x20
        let announce = try parse(cleared)
        #expect(announce.ratchet == nil)
        #expect(!announce.isValid)
        #expect(announce.destinationHashValid)
    }

    @Test("An emission time of zero is reported as unknown")
    func zeroEmissionTime() throws {
        let vectors = try Vectors.load()
        let vector = try vectors.announce(named: "lxmf_delivery")
        var raw = try bytes(vector.raw)
        let timeOffset = vector.headerLength + 64 + 10 + 5
        raw.replaceSubrange(timeOffset ..< timeOffset + 5, with: Data(repeating: 0, count: 5))
        let announce = try parse(raw)
        #expect(announce.emittedAt == nil)
        #expect(!announce.isValid)

        raw.replaceSubrange(timeOffset ..< timeOffset + 5, with: Data(repeating: 0xFF, count: 5))
        #expect(try parse(raw).emittedAt == Date(timeIntervalSince1970: 1_099_511_627_775))
    }

    @Test("Crafted LXMF application data is decoded like LXMF decodes it")
    func craftedDeliveryAppData() throws {
        // (application data, display name, stamp cost) following LXMF.display_name_from_app_data
        // and LXMF.stamp_cost_from_app_data.
        let cases: [(String, String?, Int?)] = [
            // [b"Name", 5]: the two-element format of LXMF 0.5.0.
            ("92c4044e616d6505", "Name", 5),
            // [b"Name"]
            ("91c4044e616d65", "Name", nil),
            // [b"N", 7, [0]]
            ("93c4014e079100", "N", 7),
            // [b"N", None, [0], None]
            ("94c4014ec09100c0", "N", nil),
            // [b"N", 9, [0], 8.5]: the exact cost in element 3 wins over element 1.
            ("94c4014e099100cb4021000000000000", "N", 9),
            // The same array with an array 16 header.
            ("dc0002c4044e616d6505", "Name", 5),
            // []
            ("90", nil, nil),
            // Legacy format: the name itself.
            ("4f6c64204e616d65", "Old Name", nil),
            // Legacy format with bytes that are not UTF-8.
            ("4f6cff", nil, nil),
            // An array header that promises more elements than there are.
            ("94c4014e", nil, nil),
            // A name that is not UTF-8.
            ("91c402fffe", nil, nil),
        ]
        for (appData, name, cost) in cases {
            let announce = try parse(craftedAnnounce(aspect: .lxmfDelivery, appData: try bytes(appData)))
            #expect(announce.displayName == name, "display name for app data \(appData)")
            #expect(announce.stampCost == cost, "stamp cost for app data \(appData)")
            #expect(!announce.isValid)
        }
        let exact = try parse(craftedAnnounce(aspect: .lxmfDelivery, appData: try bytes("94c4014e099100cb4021000000000000")))
        #expect(exact.stampCostValue == 8.5)
    }

    @Test("Display names from the network are sanitized and capped")
    func displayNameSanitization() throws {
        let hostile = "A\u{202E}B\nC\u{0007}D\u{2028}E"
        let hostileAnnounce = try parse(craftedAnnounce(aspect: .nomadNetworkNode, appData: Data(hostile.utf8)))
        #expect(hostileAnnounce.displayName == "ABCDE")

        let long = String(repeating: "x", count: 500)
        let longAnnounce = try parse(craftedAnnounce(aspect: .nomadNetworkNode, appData: Data(long.utf8)))
        #expect(longAnnounce.displayName == String(repeating: "x", count: Announce.maxDisplayNameLength))

        let blank = try parse(craftedAnnounce(aspect: .nomadNetworkNode, appData: Data(" \t\n ".utf8)))
        #expect(blank.displayName == nil)

        let telephony = try parse(craftedAnnounce(aspect: .lxstTelephony, appData: Data("Name".utf8)))
        #expect(telephony.displayName == nil)
    }

    @Test("A crafted stamp trailer is only recognized when it is well formed")
    func craftedStampTrailers() throws {
        let name = Data("Node".utf8)
        let stampBytes = Data(repeating: 0xAB, count: 14)
        // marker, flags, stamp, link cost fraction, link cost integer
        let wellFormed = Data([0xC1, 0x00]) + stampBytes + Data([0x40, 0x03])
        let crafted = craftedAnnounce(aspect: .nomadNetworkNode, appData: name + wellFormed)
        // The stamp is filler without any work in it. The reference removes a trailer
        // only when its stamp satisfies the required cost, so a cost of zero is needed here.
        let announce = try Announce(packet: try Packet(raw: crafted), requiredStampCost: 0)
        let stamp = try #require(announce.destinationStamp)
        #expect(stamp.stamp == stampBytes)
        #expect(stamp.linkCost == 3.25)
        #expect(announce.appDataWithoutStamp == name)
        #expect(announce.displayName == "Node")

        // At the default cost the trailer is still recognized, but it stays in the
        // application data, as in the reference, and the name is no longer valid UTF-8.
        let strict = try parse(crafted)
        #expect(strict.destinationStamp == stamp)
        #expect(strict.stampStatus == .insufficient(value: stamp.value))
        #expect(strict.appDataWithoutStamp == name + wellFormed)
        #expect(strict.displayName == nil)

        // Wrong marker, reserved bit set, or link cost above the cap of 100: plain app data.
        let malformed: [Data] = [
            Data([0xC0, 0x00]) + stampBytes + Data([0x40, 0x03]),
            Data([0xC1, 0x00]) + stampBytes + Data([0x40, 0x83]),
            Data([0xC1, 0x00]) + stampBytes + Data([0x01, 0x64]),
        ]
        for trailer in malformed {
            let plain = try parse(craftedAnnounce(aspect: .nomadNetworkNode, appData: name + trailer))
            #expect(plain.destinationStamp == nil, "trailer \(trailer.hex)")
            #expect(plain.appDataWithoutStamp == name + trailer, "trailer \(trailer.hex)")
        }

        // A link cost of exactly 100 is still within the cap.
        let atCap = Data([0xC1, 0x00]) + stampBytes + Data([0x00, 0x64])
        #expect(try parse(craftedAnnounce(aspect: .nomadNetworkNode, appData: atCap)).destinationStamp?.linkCost == 100)

        // Seventeen bytes are one short of a trailer.
        let short = Data(wellFormed.dropFirst())
        #expect(try parse(craftedAnnounce(aspect: .nomadNetworkNode, appData: short)).destinationStamp == nil)
    }
}
