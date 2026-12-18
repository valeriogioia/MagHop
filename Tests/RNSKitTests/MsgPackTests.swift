// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("MessagePack decoding")
struct MsgPackTests {
    /// Decodes `data` and returns the error it throws, or nil when it decodes.
    private func decodeError(_ data: Data) -> MsgPack.DecodeError? {
        do {
            _ = try MsgPack.decode(data)
            return nil
        } catch let error as MsgPack.DecodeError {
            return error
        } catch {
            Issue.record("unexpected error type: \(error)")
            return nil
        }
    }

    /// Encodes a 32-bit big-endian length.
    private func length32(_ value: Int) -> Data {
        Data([UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
    }

    @Test("Values packed by the reference encoder decode to the same values")
    func referenceVectors() throws {
        let vectors = try Vectors.load()
        #expect(vectors.msgpack.count >= 60)
        for vector in vectors.msgpack {
            let decoded = try MsgPack.decode(try bytes(vector.packed))
            #expect(decoded == vector.value.value, "value of \(vector.name)")
        }
    }

    @Test("A slice with a non-zero first index decodes like a fresh buffer")
    func sliceInput() throws {
        let vectors = try Vectors.load()
        for vector in vectors.msgpack {
            let decoded = try MsgPack.decode(offsetSlice(try bytes(vector.packed)))
            #expect(decoded == vector.value.value, "value of \(vector.name)")
        }
    }

    @Test("Every truncation of a value throws truncated")
    func truncatedInput() throws {
        let vectors = try Vectors.load()
        #expect(decodeError(Data()) == .truncated)
        for vector in vectors.msgpack {
            let packed = try bytes(vector.packed)
            for length in 0 ..< packed.count {
                #expect(decodeError(packed.prefix(length)) == .truncated, "\(vector.name) cut to \(length) bytes")
            }
        }
    }

    @Test("Bytes after the first value are ignored, as the reference decoder does")
    func trailingBytes() throws {
        let vectors = try Vectors.load()
        // The 18-byte stamp trailer of an announce follows the app data and starts with 0xC1.
        let trailer = Data([0xC1, 0x00]) + Data(repeating: 0x5A, count: 16)
        for vector in vectors.msgpack {
            let decoded = try MsgPack.decode(try bytes(vector.packed) + trailer)
            #expect(decoded == vector.value.value, "value of \(vector.name)")
        }
    }

    @Test("LXMF delivery app data decodes to its four elements")
    func deliveryAppData() throws {
        let vectors = try Vectors.load()
        let vector = try vectors.announce(named: "lxmf_delivery_fractional_stamp_cost")
        let decoded = try MsgPack.decode(try bytes(vector.appData))
        let fields = try #require(decoded.arrayValue)
        #expect(fields.count == 4)
        #expect(fields[0].binaryValue.flatMap { String(data: $0, encoding: .utf8) } == vector.displayName)
        #expect(fields[1] == .int(13))
        #expect(fields[2] == .array([.int(0)]))
        #expect(fields[3] == .double(12.5))

        let empty = try MsgPack.decode(try bytes(try vectors.announce(named: "lxmf_delivery_nil_name").appData))
        #expect(empty == .array([.null, .null, .array([.int(0)]), .null]))
    }

    @Test("LXMF propagation node app data decodes to its fields and metadata map")
    func propagationAppData() throws {
        let vectors = try Vectors.load()
        let vector = try vectors.announce(named: "lxmf_propagation")
        let fields = try #require(try MsgPack.decode(try bytes(vector.appData)).arrayValue)
        #expect(fields.count == 8)
        #expect(fields[0] == .bool(false))
        #expect(fields[1].intValue.map { abs($0 - Int64(vector.emitted)) < 600 } == true, "node timebase")
        #expect(fields[2] == .bool(true))
        #expect(fields[3].intValue != nil)
        #expect(fields[4].intValue != nil)
        #expect(fields[5].arrayValue?.count == 3)
        #expect(fields[7].arrayValue?.first?.numberValue == vector.propagationStampCost)
        // Metadata: 0x00 version, 0x01 name, 0xFE implementation name.
        #expect(fields[6].mapValue?.count == 3)
        #expect(fields[6].mapValue(forIntKey: 0xFE) == .string("lxmd"))
        #expect(fields[6].mapValue(forIntKey: 0x00) == .string(vectors.versions.lxmf))
        #expect(fields[6].mapValue(forIntKey: 0x01)?.binaryValue.flatMap { String(data: $0, encoding: .utf8) }
            == vector.displayName)
        #expect(fields[6].mapValue(forIntKey: 0x02) == nil)
    }

    @Test("Integers decode to the same value whatever their wire width")
    func integerNormalization() throws {
        let encodingsOfFive = ["05", "cc05", "cd0005", "ce00000005", "cf0000000000000005",
                               "d005", "d10005", "d200000005", "d30000000000000005"]
        for encoding in encodingsOfFive {
            #expect(try MsgPack.decode(try bytes(encoding)) == .int(5), "encoding \(encoding)")
        }
        let encodingsOfMinusFive = ["fb", "d0fb", "d1fffb", "d2fffffffb", "d3fffffffffffffffb"]
        for encoding in encodingsOfMinusFive {
            #expect(try MsgPack.decode(try bytes(encoding)) == .int(-5), "encoding \(encoding)")
        }
        #expect(try MsgPack.decode(try bytes("cf7fffffffffffffff")) == .int(Int64.max))
        #expect(try MsgPack.decode(try bytes("cf8000000000000000")) == .uint(1 << 63))
        #expect(try MsgPack.decode(try bytes("cfffffffffffffffff")) == .uint(UInt64.max))
        #expect(try MsgPack.decode(try bytes("d38000000000000000")) == .int(Int64.min))
        #expect(try MsgPack.decode(try bytes("e0")) == .int(-32))
        #expect(try MsgPack.decode(try bytes("7f")) == .int(127))
    }

    @Test("Floating point values decode from both precisions")
    func floatingPoint() throws {
        #expect(try MsgPack.decode(try bytes("ca3fc00000")) == .double(1.5))
        #expect(try MsgPack.decode(try bytes("cb3ff8000000000000")) == .double(1.5))
        #expect(try MsgPack.decode(try bytes("cb7ff0000000000000")) == .double(.infinity))
        let notANumber = try MsgPack.decode(try bytes("cb7ff8000000000000"))
        guard case .double(let value) = notANumber else {
            Issue.record("expected a double, got \(notANumber)")
            return
        }
        #expect(value.isNaN)
    }

    @Test("32-bit length forms decode")
    func longForms() throws {
        let count = 70000
        let binary = Data([0xC6]) + length32(count) + Data(repeating: 0xAB, count: count)
        #expect(try MsgPack.decode(binary) == .binary(Data(repeating: 0xAB, count: count)))

        let string = Data([0xDB]) + length32(count) + Data(repeating: 0x61, count: count)
        #expect(try MsgPack.decode(string) == .string(String(repeating: "a", count: count)))

        let array = Data([0xDD]) + length32(count) + Data(repeating: 0x07, count: count)
        #expect(try MsgPack.decode(array).arrayValue == Array(repeating: MsgPackValue.int(7), count: count))

        let map = Data([0xDF]) + length32(count) + Data(repeating: 0x01, count: count * 2)
        let pairs = try #require(try MsgPack.decode(map).mapValue)
        #expect(pairs.count == count)
        #expect(pairs.allSatisfy { $0.key == .int(1) && $0.value == .int(1) })

        let ext = Data([0xC9]) + length32(count) + Data([0x2A]) + Data(repeating: 0xCD, count: count)
        #expect(try MsgPack.decode(ext) == .ext(42, Data(repeating: 0xCD, count: count)))

        let array16 = Data([0xDC, 0x01, 0x00]) + Data(repeating: 0xC0, count: 256)
        #expect(try MsgPack.decode(array16).arrayValue?.count == 256)
        let map16 = Data([0xDE, 0x01, 0x00]) + Data(repeating: 0xC0, count: 512)
        #expect(try MsgPack.decode(map16).mapValue?.count == 256)
        let ext16 = Data([0xC8, 0x01, 0x00, 0xFF]) + Data(repeating: 0x00, count: 256)
        #expect(try MsgPack.decode(ext16) == .ext(-1, Data(repeating: 0x00, count: 256)))
    }

    @Test("Map entries keep their wire order and duplicate keys")
    func mapOrder() throws {
        // {2: "b", 1: "a", 2: "c"}
        let decoded = try MsgPack.decode(try bytes("8302a16201a16102a163"))
        #expect(decoded == .map([
            MsgPackPair(key: .int(2), value: .string("b")),
            MsgPackPair(key: .int(1), value: .string("a")),
            MsgPackPair(key: .int(2), value: .string("c")),
        ]))
        #expect(decoded.mapValue(forIntKey: 2) == .string("b"))
        #expect(decoded.mapValue(forIntKey: 3) == nil)
    }

    @Test("Declared lengths larger than the input throw truncated without allocating")
    func hugeDeclaredLengths() throws {
        let inputs = [
            "ddffffffff", "dfffffffff", "c6ffffffff", "dbffffffff", "c9ffffffff01",
            "dcffff", "deffff", "c5ffff", "daffff", "c8ffff01", "c4ff", "d9ff", "c7ff01",
            "ddffffffff00", "dfffffffff0000", "dd7fffffff", "df7fffffff",
            // Nested huge arrays: every level claims more elements than there are bytes.
            "ddffffffffddffffffffddffffffff",
        ]
        for input in inputs {
            #expect(decodeError(try bytes(input)) == .truncated, "input \(input)")
        }
        // A megabyte of "array of 65535" headers: each claims far more than what follows.
        var nested = Data()
        for _ in 0 ..< 20 {
            nested.append(contentsOf: [0xDC, 0xFF, 0xFF])
        }
        nested.append(Data(repeating: 0xC0, count: 100_000))
        #expect(decodeError(nested) != nil)
    }

    @Test("Reserved type byte and invalid UTF-8 throw invalid")
    func invalidInput() throws {
        #expect(decodeError(Data([0xC1])) == .invalid)
        #expect(decodeError(try bytes("91c1")) == .invalid)
        #expect(decodeError(try bytes("8100c1")) == .invalid)
        #expect(decodeError(try bytes("a1ff")) == .invalid)
        #expect(decodeError(try bytes("a2c328")) == .invalid)
        #expect(decodeError(try bytes("d902fffe")) == .invalid)
        // The same bytes are fine as binary.
        #expect(try MsgPack.decode(try bytes("c402fffe")) == .binary(Data([0xFF, 0xFE])))
    }

    @Test("Nesting up to maxDepth decodes, one level more throws tooDeep")
    func nestingLimit() throws {
        #expect(MsgPack.maxDepth >= 8)
        #expect(MsgPack.maxDepth <= 1024)

        var allowed = Data(repeating: 0x91, count: MsgPack.maxDepth)
        allowed.append(0xC0)
        var value = try MsgPack.decode(allowed)
        var depth = 0
        while let inner = value.arrayValue?.first {
            value = inner
            depth += 1
        }
        #expect(depth == MsgPack.maxDepth)
        #expect(value == .null)

        var tooDeep = Data(repeating: 0x91, count: MsgPack.maxDepth + 1)
        tooDeep.append(0xC0)
        #expect(decodeError(tooDeep) == .tooDeep)

        // The same limit applies to maps, through keys and through values.
        var mapValues = Data()
        for _ in 0 ..< MsgPack.maxDepth + 1 {
            mapValues.append(contentsOf: [0x81, 0x00])
        }
        mapValues.append(0xC0)
        #expect(decodeError(mapValues) == .tooDeep)

        var mapKeys = Data(repeating: 0x81, count: MsgPack.maxDepth + 1)
        mapKeys.append(contentsOf: Data(repeating: 0xC0, count: MsgPack.maxDepth + 2))
        #expect(decodeError(mapKeys) == .tooDeep)
    }

    @Test("Extremely deep nesting throws tooDeep instead of overflowing the stack")
    func deepNesting() throws {
        let levels = 200_000
        let headers: [[UInt8]] = [
            [0x91],
            [0x81, 0x00],
            [0x81],
            [0xDC, 0x00, 0x01],
            [0xDD, 0x00, 0x00, 0x00, 0x01],
            [0xDE, 0x00, 0x01, 0x00],
            [0xDF, 0x00, 0x00, 0x00, 0x01, 0xC0],
            [0x92, 0xC0],
        ]
        for header in headers {
            var bytes = [UInt8]()
            bytes.reserveCapacity(levels * header.count)
            for _ in 0 ..< levels {
                bytes.append(contentsOf: header)
            }
            #expect(decodeError(Data(bytes)) == .tooDeep, "nesting with header \(Data(header).hex)")
        }
    }

    @Test("Random garbage never crashes the decoder")
    func randomGarbage() throws {
        var generator = SeededGenerator(seed: 0xDEC0DE)
        var decoded = 0
        for _ in 0 ..< 50000 {
            let length = Int.random(in: 0 ... 48, using: &generator)
            var data = generator.data(count: length)
            // Bias the first byte towards container and length-prefixed types.
            if !data.isEmpty, Bool.random(using: &generator) {
                data[0] = [0x90, 0x9F, 0x80, 0x8F, 0xDC, 0xDD, 0xDE, 0xDF, 0xC4, 0xC5, 0xC6, 0xD9, 0xDA, 0xDB,
                           0xC7, 0xC8, 0xC9, 0xD8].randomElement(using: &generator)!
            }
            if decodeError(data) == nil {
                decoded += 1
            }
        }
        #expect(decoded > 0)
    }

    @Test("Corrupted reference values never crash the decoder")
    func mutatedVectors() throws {
        let vectors = try Vectors.load()
        var generator = SeededGenerator(seed: 1234)
        for vector in vectors.msgpack {
            let packed = [UInt8](try bytes(vector.packed))
            for _ in 0 ..< 200 {
                var mutated = packed
                let index = Int.random(in: 0 ..< mutated.count, using: &generator)
                mutated[index] = UInt8.random(in: 0 ... 255, using: &generator)
                _ = decodeError(Data(mutated))
            }
        }
    }

    @Test("Accessors return a value only for the matching type")
    func accessors() throws {
        let array = MsgPackValue.array([.int(1)])
        let map = MsgPackValue.map([MsgPackPair(key: .int(1), value: .string("one"))])
        #expect(array.arrayValue == [.int(1)])
        #expect(array.mapValue == nil)
        #expect(map.mapValue?.count == 1)
        #expect(map.arrayValue == nil)
        #expect(map.mapValue(forIntKey: 1) == .string("one"))
        #expect(array.mapValue(forIntKey: 1) == nil)
        #expect(MsgPackValue.binary(Data([1, 2])).binaryValue == Data([1, 2]))
        #expect(MsgPackValue.string("text").binaryValue == nil)
        #expect(MsgPackValue.string("text").stringValue == "text")
        #expect(MsgPackValue.binary(Data([0x41])).stringValue == nil)
        #expect(MsgPackValue.string("A").bytesValue == Data([0x41]))
        #expect(MsgPackValue.binary(Data([0x41])).bytesValue == Data([0x41]))
        #expect(MsgPackValue.null.bytesValue == nil)
        #expect(MsgPackValue.int(-3).intValue == -3)
        #expect(MsgPackValue.uint(UInt64.max).intValue == nil)
        #expect(MsgPackValue.double(1.5).intValue == nil)
        #expect(MsgPackValue.int(8).numberValue == 8.0)
        #expect(MsgPackValue.double(12.5).numberValue == 12.5)
        #expect(MsgPackValue.uint(1 << 63).numberValue == 9_223_372_036_854_775_808.0)
        #expect(MsgPackValue.bool(true).numberValue == nil)
        #expect(MsgPackValue.null.numberValue == nil)
    }
}
