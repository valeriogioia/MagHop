// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// The vectors of `tools/gen_tunnel_vectors.py` (RNS 1.6.2).
private struct TunnelVectors: Decodable {
    struct Synthesis: Decodable {
        let name: String
        let transportPrivateKey: String
        let transportIdentityHash: String
        let interfaceName: String
        let interfaceHash: String
        let randomHash: String
        let `extension`: String
        let payload: String
        let packet: String
        let destinationHash: String
        let tunnelId: String
        let accepted: Bool
        let implementation: String?
        let version: [Int]?
        let transport: Bool?
        let destinationCost: Double?
        let pathRequestCost: Double?
    }

    struct Case<Output: Decodable>: Decodable {
        let input: String
        let output: Output
    }

    let controlDestination: String
    let syntheses: [Synthesis]
    let names: [Case<String>]
    let versionsParsed: [Case<[Int]?>]

    /// Reads the vectors from the test bundle.
    static func load() throws -> TunnelVectors {
        let url = try #require(Bundle.module.url(forResource: "tunnel_vectors", withExtension: "json", subdirectory: "Fixtures"))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(TunnelVectors.self, from: Data(contentsOf: url))
    }

    /// The synthesis vector with the given name.
    func synthesis(_ name: String) throws -> Synthesis {
        try #require(syntheses.first { $0.name == name })
    }
}

/// Decodes lowercase hex.
private func tunnelHex(_ text: String) -> Data {
    var data = Data()
    var index = text.startIndex
    while index < text.endIndex {
        let next = text.index(index, offsetBy: 2)
        data.append(UInt8(text[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

struct TunnelSynthesisTests {
    @Test("The control destination is rnstransport.tunnel.synthesize")
    func controlDestination() throws {
        let vectors = try TunnelVectors.load()
        #expect(TunnelSynthesis.controlDestinationHash == tunnelHex(vectors.controlDestination))
    }

    @Test("The RNSKit extension is byte for byte what the reference packs")
    func extensionMatchesReference() throws {
        let vector = try TunnelVectors.load().synthesis("rnskit_client")
        let ext = try TunnelSynthesis.extensionPayload(transport: false, destinationCost: 0, pathRequestCost: 0)
        #expect(ext == tunnelHex(vector.extension))
        #expect(RNSKitInfo.implementationName == vector.implementation)
        #expect(TunnelSynthesis.versionNumbers(RNSKitInfo.version) == vector.version)
    }

    @Test("A synthesis signed by RNSKit has the reference's layout, signed data and tunnel id")
    func buildMatchesReferenceLayout() throws {
        let vector = try TunnelVectors.load().synthesis("rnskit_client")
        let identity = try Identity(privateKey: tunnelHex(vector.transportPrivateKey))
        let synthesis = try TunnelSynthesis(
            identity: identity, interfaceHash: TunnelSynthesis.interfaceHash(host: "127.0.0.1", port: 4242),
            extensionPayload: tunnelHex(vector.extension), randomHash: tunnelHex(vector.randomHash)
        )
        #expect(synthesis.interfaceHash == tunnelHex(vector.interfaceHash))
        #expect(synthesis.tunnelID == tunnelHex(vector.tunnelId))
        #expect(synthesis.transportIdentityHash == tunnelHex(vector.transportIdentityHash))
        // Ed25519 in CryptoKit is randomized, so only the parts around the signature can match.
        let reference = tunnelHex(vector.payload)
        #expect(synthesis.payload.count == reference.count)
        #expect(synthesis.payload.prefix(112) == reference.prefix(112))
        #expect(synthesis.payload.suffix(synthesis.extensionPayload.count) == reference.suffix(synthesis.extensionPayload.count))
        #expect(synthesis.signatureIsValid)
        // The reference's signature verifies over our signed data, so both sign the same bytes.
        let parsed = try TunnelSynthesis(parsing: reference)
        #expect(parsed.signedData == synthesis.signedData)
        #expect(parsed.signatureIsValid)
        // The packet: DATA, HEADER_1, broadcast, PLAIN, context NONE.
        let packet = try Packet(raw: try synthesis.packet())
        let referencePacket = try Packet(raw: tunnelHex(vector.packet))
        #expect(packet.raw.prefix(19) == referencePacket.raw.prefix(19))
        #expect(packet.destinationType == .plain && packet.packetType == .data && packet.headerType == .header1)
    }

    @Test("A reference server's synthesis is verified and decoded like the reference does")
    func parsesReferenceServer() throws {
        let vector = try TunnelVectors.load().synthesis("reference_server")
        #expect(vector.accepted)
        let packet = try Packet(raw: tunnelHex(vector.packet))
        #expect(packet.destinationHash == TunnelSynthesis.controlDestinationHash)
        let synthesis = try TunnelSynthesis(parsing: packet.data)
        let info = try synthesis.verifiedInfo()
        #expect(info.implementation == vector.implementation)
        #expect(info.versionNumbers == vector.version)
        #expect(info.version == "1.6.2")
        #expect(info.transport == vector.transport)
        #expect(info.destinationCost == vector.destinationCost)
        #expect(info.pathRequestCost == vector.pathRequestCost)
        #expect(synthesis.tunnelID == tunnelHex(vector.tunnelId))
    }

    @Test("Tampered, short, long and extension-less syntheses are rejected without crashing")
    func rejectsMalformed() throws {
        let vector = try TunnelVectors.load().synthesis("reference_server")
        let payload = tunnelHex(vector.payload)
        var tampered = payload
        tampered[tampered.count - 1] ^= 0x01
        #expect(throws: TunnelSynthesis.ParseError.badSignature) { try TunnelSynthesis(parsing: tampered).verifiedInfo() }
        #expect(throws: TunnelSynthesis.ParseError.badLength(175)) { try TunnelSynthesis(parsing: payload.prefix(175)) }
        #expect(throws: TunnelSynthesis.ParseError.badLength(465)) { try TunnelSynthesis(parsing: Data(count: 465)) }
        let bare = try TunnelSynthesis(parsing: payload.prefix(TunnelSynthesis.fixedLength))
        #expect(bare.extensionPayload.isEmpty)
        #expect(throws: TunnelSynthesis.ParseError.self) { try bare.verifiedInfo() }

        let identity = Identity()
        let hash = TunnelSynthesis.interfaceHash(host: "h", port: 1)
        let wrongTypes = try MsgPack.encode(.map([
            MsgPackPair(key: .int(0xFD), value: .string("RNS")),
            MsgPackPair(key: .int(0xFC), value: .string("1.6.2")),
            MsgPackPair(key: .int(0x01), value: .bool(true)),
            MsgPackPair(key: .int(0xFB), value: .int(23)),
            MsgPackPair(key: .int(0xFA), value: .double(15.8)),
        ]))
        let signed = try TunnelSynthesis(identity: identity, interfaceHash: hash, extensionPayload: wrongTypes)
        #expect(throws: TunnelSynthesis.ParseError.badExtension("destination cost")) {
            try TunnelSynthesis(parsing: signed.payload).verifiedInfo()
        }
        let junk = try TunnelSynthesis(identity: identity, interfaceHash: hash, extensionPayload: Data([0xC1, 0xFF, 0x00]))
        #expect(throws: TunnelSynthesis.ParseError.self) { try TunnelSynthesis(parsing: junk.payload).verifiedInfo() }
    }

    @Test("Names and versions are cleaned like RNS.Discovery does")
    func namesAndVersions() throws {
        let vectors = try TunnelVectors.load()
        for item in vectors.names {
            #expect(TunnelSynthesis.sanitizedName(item.input) == item.output, "\(item.input)")
        }
        for item in vectors.versionsParsed {
            #expect(TunnelSynthesis.versionNumbers(item.input) == item.output, "\(item.input)")
        }
    }
}
