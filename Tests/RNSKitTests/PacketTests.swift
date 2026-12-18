// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("Packet parsing")
struct PacketTests {
    @Test("Every announce vector parses with the header fields the reference reads")
    func announceVectorsParse() throws {
        let vectors = try Vectors.load()
        #expect(vectors.announces.count >= 15)
        for vector in vectors.announces {
            let packet = try Packet(raw: try bytes(vector.raw))
            try expectHeader(of: packet, matches: vector)
            #expect(packet.packetType == .announce, "packet type of \(vector.name)")
            #expect(packet.destinationType == .single, "destination type of \(vector.name)")
        }
    }

    @Test("Data packets parse with the header fields the reference reads")
    func packetVectorsParse() throws {
        let vectors = try Vectors.load()
        #expect(vectors.packets.count >= 4)
        for vector in vectors.packets {
            let packet = try Packet(raw: try bytes(vector.raw))
            try expectHeader(of: packet, matches: vector)
            #expect(packet.packetType == .data, "packet type of \(vector.name)")
        }
        let plain = try Packet(raw: try bytes(try #require(vectors.packets.first { $0.name == "plain_data" }).raw))
        #expect(plain.destinationType == .plain)
        #expect(plain.data == Data("plain payload".utf8))
    }

    @Test("A HEADER_2 announce rebuilt by a transport node parses with its transport id")
    func header2Announce() throws {
        let vectors = try Vectors.load()
        let original = try vectors.announce(named: "lxmf_delivery")
        let forwarded = try vectors.announce(named: "lxmf_delivery_header2")
        let packet = try Packet(raw: try bytes(forwarded.raw))
        #expect(packet.headerType == .header2)
        #expect(packet.transportType == .transport)
        #expect(packet.hops == 3)
        #expect(packet.transportID == (try bytes(try #require(forwarded.transportId))))
        #expect(packet.transportID?.count == 16)
        #expect(packet.destinationHash == (try bytes(original.destinationHash)))
        #expect(packet.contextFlag == original.contextFlag)
        #expect(packet.data == (try bytes(original.data)))
        #expect(packet.raw.count == (try bytes(original.raw)).count + 16)
    }

    @Test("A HEADER_2 data packet parses with its transport id")
    func header2Data() throws {
        let vectors = try Vectors.load()
        let original = try #require(vectors.packets.first { $0.name == "single_data" })
        let forwarded = try #require(vectors.packets.first { $0.name == "single_data_header2" })
        let packet = try Packet(raw: try bytes(forwarded.raw))
        #expect(packet.headerType == .header2)
        #expect(packet.transportType == .transport)
        #expect(packet.hops == 2)
        #expect(packet.transportID == (try bytes(try #require(forwarded.transportId))))
        #expect(packet.destinationHash == (try bytes(original.destinationHash)))
        #expect(packet.data == (try bytes(original.data)))
    }

    @Test("A HEADER_1 packet has no transport id")
    func header1HasNoTransportID() throws {
        let vectors = try Vectors.load()
        let packet = try Packet(raw: try bytes(try vectors.announce(named: "lxmf_delivery").raw))
        #expect(packet.headerType == .header1)
        #expect(packet.transportType == .broadcast)
        #expect(packet.transportID == nil)
        #expect(packet.hops == 0)
    }

    @Test("A slice with a non-zero first index parses like a fresh buffer")
    func sliceInput() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            let packet = try Packet(raw: offsetSlice(raw))
            #expect(packet == (try Packet(raw: raw)), "slice of \(vector.name)")
            try expectHeader(of: packet, matches: vector)
            // The stored fields must be safe to index from zero.
            #expect(packet.raw.startIndex == 0)
            #expect(packet.data.startIndex == 0)
            #expect(packet.destinationHash.startIndex == 0)
        }
    }

    @Test("Input shorter than the header throws tooShort")
    func tooShort() throws {
        // HEADER_1: flags, hops, 16-byte destination hash, context.
        for length in 0 ..< 19 {
            #expect(throws: Packet.ParseError.tooShort, "HEADER_1 with \(length) bytes") {
                _ = try Packet(raw: Data(repeating: 0x00, count: length))
            }
        }
        // HEADER_2: flags, hops, 16-byte transport id, 16-byte destination hash, context.
        for length in 2 ..< 35 {
            var raw = Data(repeating: 0x00, count: length)
            raw[0] = 0x40
            #expect(throws: Packet.ParseError.tooShort, "HEADER_2 with \(length) bytes") {
                _ = try Packet(raw: raw)
            }
        }
    }

    @Test("Every truncation of a real packet inside its header throws tooShort")
    func truncatedVectors() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            for length in 0 ..< vector.headerLength {
                #expect(throws: Packet.ParseError.tooShort, "\(vector.name) cut to \(length) bytes") {
                    _ = try Packet(raw: raw.prefix(length))
                }
            }
            // Longer prefixes are complete headers: they parse and keep what is there.
            for length in [vector.headerLength + 1, raw.count - 1] {
                let packet = try Packet(raw: raw.prefix(length))
                #expect(packet.data.count == length - vector.headerLength)
            }
        }
    }

    @Test("A first byte with bit 7 set throws ifacProtected")
    func ifacFlag() throws {
        let vectors = try Vectors.load()
        for vector in vectors.announces {
            var raw = try bytes(vector.raw)
            raw[0] |= 0x80
            #expect(throws: Packet.ParseError.ifacProtected, "\(vector.name) with the IFAC flag") {
                _ = try Packet(raw: raw)
            }
        }
        for flags in 0x80 ... 0xFF {
            var raw = Data(repeating: 0x11, count: 64)
            raw[0] = UInt8(flags)
            #expect(throws: Packet.ParseError.ifacProtected, "flags \(flags)") {
                _ = try Packet(raw: raw)
            }
        }
    }

    @Test("All flag combinations without the IFAC bit decode to the matching fields")
    func flagDecoding() throws {
        for flags in 0x00 ..< 0x80 {
            var raw = Data(repeating: 0x22, count: 80)
            raw[0] = UInt8(flags)
            raw[1] = 0x7F
            let packet = try Packet(raw: raw)
            #expect(packet.headerType == (flags & 0x40 != 0 ? .header2 : .header1))
            #expect(packet.contextFlag == (flags & 0x20 != 0))
            #expect(packet.transportType == (flags & 0x10 != 0 ? .transport : .broadcast))
            #expect(Int(packet.destinationType.rawValue) == (flags & 0x0C) >> 2)
            #expect(Int(packet.packetType.rawValue) == flags & 0x03)
            #expect(packet.hops == 127)
            let header = flags & 0x40 != 0 ? 35 : 19
            #expect(packet.transportID?.count == (flags & 0x40 != 0 ? 16 : nil))
            #expect(packet.destinationHash.count == 16)
            #expect(packet.data.count == 80 - header)
        }
    }

    @Test("Random garbage never crashes the parser")
    func randomGarbage() throws {
        var generator = SeededGenerator(seed: 0xC0FFEE)
        var parsed = 0
        for _ in 0 ..< 20000 {
            let length = Int.random(in: 0 ... 96, using: &generator)
            let raw = generator.data(count: length)
            do {
                let packet = try Packet(raw: raw)
                parsed += 1
                let header = packet.headerType == .header2 ? 35 : 19
                #expect(packet.raw == raw)
                #expect(packet.destinationHash.count == 16)
                #expect(packet.data.count == raw.count - header)
                #expect((packet.transportID != nil) == (packet.headerType == .header2))
                // Whatever parsed as a packet must also be safe to hand to the announce parser.
                _ = try? Announce(packet: packet)
            } catch {
                #expect(error == .tooShort || error == .ifacProtected)
            }
        }
        #expect(parsed > 0)
    }

    @Test("Corrupted and truncated real packets never crash the parser")
    func mutatedVectors() throws {
        let vectors = try Vectors.load()
        var generator = SeededGenerator(seed: 99)
        for vector in vectors.announces {
            let raw = try bytes(vector.raw)
            for _ in 0 ..< 300 {
                var mutated = [UInt8](raw)
                for _ in 0 ..< Int.random(in: 1 ... 4, using: &generator) {
                    mutated[Int.random(in: 0 ..< mutated.count, using: &generator)] = UInt8.random(in: 0 ... 255, using: &generator)
                }
                mutated.removeLast(Int.random(in: 0 ..< mutated.count, using: &generator))
                if let packet = try? Packet(raw: Data(mutated)), let announce = try? Announce(packet: packet) {
                    // Touch every derived property: none of them may trap on hostile input.
                    _ = announce.isValid
                    _ = announce.aspect
                    _ = announce.displayName
                    _ = announce.stampCost
                    _ = announce.emittedAt
                    _ = announce.identityHash
                }
            }
        }
    }
}
