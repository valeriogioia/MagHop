// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// The vectors written by `tools/gen_rnode_vectors.py` from the Python reference.
struct RNodeVectors: Decodable {
    /// Settings, the commands the reference writes for them, and the bitrate it calculates.
    struct Settings: Decodable {
        let frequency: UInt32
        let bandwidth: UInt32
        let txPower: UInt8
        let spreadingFactor: UInt8
        let codingRate: UInt8
        let shortAirtimeLimit: UInt16
        let longAirtimeLimit: UInt16
        let commands: String
        let bitrate: Double

        /// The settings as RNSKit has them.
        var value: RNodeSettings {
            RNodeSettings(
                frequency: frequency, bandwidth: bandwidth, txPower: txPower, spreadingFactor: spreadingFactor,
                codingRate: codingRate, shortAirtimeLimit: shortAirtimeLimit, longAirtimeLimit: longAirtimeLimit
            )
        }
    }

    /// A packet and the frame the reference writes for it.
    struct Packet: Decodable {
        let name: String
        let payload: String
        let framed: String
    }

    let settings: [Settings]
    let packets: [Packet]
    let leaving: String

    /// Reads the fixture.
    static func load() throws -> RNodeVectors {
        guard let url = Bundle.module.url(forResource: "rnode_vectors", withExtension: "json", subdirectory: "Fixtures") else {
            throw FixtureError.missingResource("Fixtures/rnode_vectors.json")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(RNodeVectors.self, from: Data(contentsOf: url))
    }
}

@Suite("KISS framing")
struct KISSTests {
    /// Feeds chunks to a new deframer and returns every frame.
    private func deframe(_ chunks: [Data]) -> [KISS.Frame] {
        var deframer = KISS.Deframer()
        return chunks.flatMap { deframer.feed($0) }
    }

    @Test("A packet is framed as the reference does, and comes back whole")
    func packetsMatchReference() throws {
        for vector in try RNodeVectors.load().packets {
            let payload = try bytes(vector.payload)
            let framed = KISS.frame(command: 0, value: payload)
            #expect(framed.hex == vector.framed, "\(vector.name)")
            #expect(KISS.frame(command: 0, value: offsetSlice(payload)) == framed, "slice of \(vector.name)")
            #expect(deframe([framed]) == [KISS.Frame(command: 0, value: payload)], "\(vector.name)")
        }
    }

    @Test("Every byte and every length comes back whole, also from a slice")
    func roundTrip() {
        for length in [1, 2, 254, 255, 500, 508] {
            for first: UInt8 in [0, 0xBF, 0xC0, 0xDB, 0xDC] {
                let value = Data((0 ..< length).map { first &+ UInt8(truncatingIfNeeded: $0) })
                let framed = KISS.frame(command: 0, value: offsetSlice(value))
                #expect(framed.dropFirst().dropLast().allSatisfy { $0 != 0xC0 })
                #expect(deframe([framed]) == [KISS.Frame(command: 0, value: value)])
            }
        }
        #expect(KISS.frame(command: 0, value: Data([0xC0, 1, 0xDB])).hex == "c000dbdc01dbddc0")
    }

    @Test("The size of the chunks does not matter")
    func chunks() {
        let stream = KISS.frame(command: 0, value: Data([0xC0, 1, 0xDB])) + KISS.frame(command: 0x23, value: Data([7]))
            + KISS.frame(command: 0, value: Data([2]))
        let whole = deframe([stream])
        #expect(whole.count == 3)
        for size in 1 ... stream.count {
            let chunks = stride(from: 0, to: stream.count, by: size).map { stream[$0 ..< min($0 + size, stream.count)] }
            #expect(deframe(chunks) == whole, "chunks of \(size)")
        }
    }

    @Test("Two settings may share a frame end, and noise after a packet is ignored")
    func sharedFrameEnds() {
        #expect(deframe([Data([0xC0, 0x04, 8, 0xC0, 0x05, 5, 0xC0])]) == [
            KISS.Frame(command: 4, value: Data([8])), KISS.Frame(command: 5, value: Data([5])),
        ])
        #expect(deframe([Data([1, 2, 0xC0, 0x00, 9, 0xC0, 0x04, 8, 0xC0, 0x05, 5, 0xC0])]) == [
            KISS.Frame(command: 0, value: Data([9])), KISS.Frame(command: 5, value: Data([5])),
        ])
    }

    @Test("Frames that are too long or badly escaped are dropped, and the next one is read")
    func badFrames() {
        let good = KISS.frame(command: 0, value: Data([1]))
        let expected = [KISS.Frame(command: 0, value: Data([1]))]
        let longest = Data(repeating: 1, count: KISS.Deframer.maximumValueLength)
        #expect(deframe([KISS.frame(command: 0, value: longest)]).first?.value.count == 508)
        for bad in [
            KISS.frame(command: 0, value: longest + [1]), Data([0xC0, 0, 5, 0xDB, 5, 6, 0xC0]),
            Data([0xC0, 0, 5, 0xDB, 0xC0]), Data([0xC0, 0xC0, 0xC0]),
        ] {
            #expect(deframe([bad, good]) == expected || deframe([bad, Data([0xC0]), good]) == expected, "\(bad.hex)")
        }
    }
}
