// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A decoded MessagePack value.
///
/// Integers are normalized: every integer that fits in `Int64` is decoded as
/// `.int`, whatever its wire encoding. `.uint` is used only for values above
/// `Int64.max`.
public enum MsgPackValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case binary(Data)
    case array([MsgPackValue])
    case map([MsgPackPair])
    case ext(Int8, Data)
}

/// One key and value entry of a MessagePack map, in wire order.
public struct MsgPackPair: Sendable, Equatable {
    public let key: MsgPackValue
    public let value: MsgPackValue

    /// Creates a map entry.
    public init(key: MsgPackValue, value: MsgPackValue) {
        self.key = key
        self.value = value
    }
}

extension MsgPackValue {
    /// The elements when this value is an array.
    public var arrayValue: [MsgPackValue]? {
        if case .array(let items) = self { return items }
        return nil
    }

    /// The entries when this value is a map.
    public var mapValue: [MsgPackPair]? {
        if case .map(let pairs) = self { return pairs }
        return nil
    }

    /// The bytes when this value is a binary blob.
    public var binaryValue: Data? {
        if case .binary(let data) = self { return data }
        return nil
    }

    /// The text when this value is a string.
    public var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    /// The integer when this value is an integer that fits in `Int64`.
    public var intValue: Int64? {
        if case .int(let value) = self { return value }
        return nil
    }

    /// The number when this value is an integer or a floating point number.
    public var numberValue: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .uint(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }

    /// The raw bytes of a binary blob, or the UTF-8 bytes of a string.
    public var bytesValue: Data? {
        switch self {
        case .binary(let data): return data
        case .string(let text): return Data(text.utf8)
        default: return nil
        }
    }

    /// The first value stored in a map under the given integer key.
    public func mapValue(forIntKey key: Int64) -> MsgPackValue? {
        guard case .map(let pairs) = self else { return nil }
        return pairs.first { $0.key == .int(key) }?.value
    }
}

/// Minimal, defensive MessagePack decoder.
///
/// The input is treated as untrusted: every read is bounds-checked, nesting is
/// limited to `maxDepth`, and declared collection sizes are checked against the
/// bytes that are actually left before anything is allocated.
public enum MsgPack {
    public enum DecodeError: Error, Equatable {
        /// The data ends before the value is complete.
        case truncated
        /// Arrays and maps are nested deeper than `maxDepth`.
        case tooDeep
        /// A reserved type byte or a string that is not valid UTF-8.
        case invalid
    }

    /// Maximum nesting of arrays and maps.
    public static let maxDepth = 32

    /// Most elements reserved in advance for one array or map. A declared
    /// count is only checked against the bytes left, so without this cap every
    /// level of a nested value could reserve room for the whole input at once.
    static let maxReservedElements = 1024

    /// Decodes the first value found in `data`. Bytes after it are ignored.
    public static func decode(_ data: Data) throws -> MsgPackValue {
        var reader = Reader(bytes: [UInt8](data))
        return try reader.readValue(depth: 0)
    }

    /// Cursor over the input bytes.
    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        /// Number of bytes not consumed yet.
        var remaining: Int { bytes.count - offset }

        /// Reads one byte.
        mutating func readByte() throws -> UInt8 {
            guard offset < bytes.count else { throw DecodeError.truncated }
            defer { offset += 1 }
            return bytes[offset]
        }

        /// Reads a big-endian unsigned integer of `size` bytes (1 to 8).
        mutating func readUInt(size: Int) throws -> UInt64 {
            guard size <= remaining else { throw DecodeError.truncated }
            var value: UInt64 = 0
            for index in offset ..< offset + size {
                value = value << 8 | UInt64(bytes[index])
            }
            offset += size
            return value
        }

        /// Reads a length field of `size` bytes and checks it against the bytes left.
        mutating func readLength(size: Int) throws -> Int {
            let value = try readUInt(size: size)
            guard value <= UInt64(remaining) else { throw DecodeError.truncated }
            return Int(value)
        }

        /// Reads `count` raw bytes.
        mutating func readData(_ count: Int) throws -> Data {
            guard count >= 0, count <= remaining else { throw DecodeError.truncated }
            defer { offset += count }
            return Data(bytes[offset ..< offset + count])
        }

        /// Reads `count` bytes as a UTF-8 string.
        mutating func readString(_ count: Int) throws -> MsgPackValue {
            guard count >= 0, count <= remaining else { throw DecodeError.truncated }
            defer { offset += count }
            let raw = bytes[offset ..< offset + count]
            // Not `String(bytes:encoding:)`: Foundation drops a leading byte
            // order mark, which the reference keeps, so re-encoding would change
            // the bytes (and every hash over them). `String(decoding:as:)` keeps
            // every scalar but repairs invalid UTF-8, which the comparison detects.
            let text = String(decoding: raw, as: UTF8.self)
            guard text.utf8.elementsEqual(raw) else {
                throw DecodeError.invalid
            }
            return .string(text)
        }

        /// Reads `count` values as an array.
        mutating func readArray(_ count: Int, depth: Int) throws -> MsgPackValue {
            guard depth < MsgPack.maxDepth else { throw DecodeError.tooDeep }
            // Every element takes at least one byte.
            guard count >= 0, count <= remaining else { throw DecodeError.truncated }
            var items: [MsgPackValue] = []
            items.reserveCapacity(min(count, MsgPack.maxReservedElements))
            for _ in 0 ..< count {
                items.append(try readValue(depth: depth + 1))
            }
            return .array(items)
        }

        /// Reads `count` key and value pairs as a map.
        mutating func readMap(_ count: Int, depth: Int) throws -> MsgPackValue {
            guard depth < MsgPack.maxDepth else { throw DecodeError.tooDeep }
            // Every entry takes at least two bytes.
            guard count >= 0, count <= remaining / 2 else { throw DecodeError.truncated }
            var pairs: [MsgPackPair] = []
            pairs.reserveCapacity(min(count, MsgPack.maxReservedElements))
            for _ in 0 ..< count {
                let key = try readValue(depth: depth + 1)
                let value = try readValue(depth: depth + 1)
                pairs.append(MsgPackPair(key: key, value: value))
            }
            return .map(pairs)
        }

        /// Reads an extension value: a type byte followed by `count` data bytes.
        mutating func readExt(_ count: Int) throws -> MsgPackValue {
            let type = Int8(bitPattern: try readByte())
            return .ext(type, try readData(count))
        }

        /// Wraps an unsigned integer, normalizing it to `.int` when it fits.
        func unsigned(_ value: UInt64) -> MsgPackValue {
            value <= UInt64(Int64.max) ? .int(Int64(value)) : .uint(value)
        }

        /// Reads one complete value.
        mutating func readValue(depth: Int) throws -> MsgPackValue {
            let type = try readByte()
            switch type {
            case 0x00...0x7f:
                return .int(Int64(type))
            case 0x80...0x8f:
                return try readMap(Int(type & 0x0f), depth: depth)
            case 0x90...0x9f:
                return try readArray(Int(type & 0x0f), depth: depth)
            case 0xa0...0xbf:
                return try readString(Int(type & 0x1f))
            case 0xc0:
                return .null
            case 0xc2:
                return .bool(false)
            case 0xc3:
                return .bool(true)
            case 0xc4:
                return .binary(try readData(try readLength(size: 1)))
            case 0xc5:
                return .binary(try readData(try readLength(size: 2)))
            case 0xc6:
                return .binary(try readData(try readLength(size: 4)))
            case 0xc7:
                return try readExt(Int(try readUInt(size: 1)))
            case 0xc8:
                return try readExt(Int(try readUInt(size: 2)))
            case 0xc9:
                return try readExt(Int(try readUInt(size: 4)))
            case 0xca:
                return .double(Double(Float(bitPattern: UInt32(try readUInt(size: 4)))))
            case 0xcb:
                return .double(Double(bitPattern: try readUInt(size: 8)))
            case 0xcc:
                return unsigned(try readUInt(size: 1))
            case 0xcd:
                return unsigned(try readUInt(size: 2))
            case 0xce:
                return unsigned(try readUInt(size: 4))
            case 0xcf:
                return unsigned(try readUInt(size: 8))
            case 0xd0:
                return .int(Int64(Int8(truncatingIfNeeded: try readUInt(size: 1))))
            case 0xd1:
                return .int(Int64(Int16(truncatingIfNeeded: try readUInt(size: 2))))
            case 0xd2:
                return .int(Int64(Int32(truncatingIfNeeded: try readUInt(size: 4))))
            case 0xd3:
                return .int(Int64(bitPattern: try readUInt(size: 8)))
            case 0xd4:
                return try readExt(1)
            case 0xd5:
                return try readExt(2)
            case 0xd6:
                return try readExt(4)
            case 0xd7:
                return try readExt(8)
            case 0xd8:
                return try readExt(16)
            case 0xd9:
                return try readString(try readLength(size: 1))
            case 0xda:
                return try readString(try readLength(size: 2))
            case 0xdb:
                return try readString(try readLength(size: 4))
            case 0xdc:
                return try readArray(Int(try readUInt(size: 2)), depth: depth)
            case 0xdd:
                return try readArray(Int(try readUInt(size: 4)), depth: depth)
            case 0xde:
                return try readMap(Int(try readUInt(size: 2)), depth: depth)
            case 0xdf:
                return try readMap(Int(try readUInt(size: 4)), depth: depth)
            case 0xe0...0xff:
                return .int(Int64(Int8(bitPattern: type)))
            default:
                // 0xc1 is reserved and never used.
                throw DecodeError.invalid
            }
        }
    }
}

extension MsgPackValue {
    /// Most elements of an array or map shown by `compactDescription`.
    public static let compactElementLimit = 8
    /// Most characters of a string shown by `compactDescription`.
    public static let compactStringLimit = 40
    /// Deepest nesting shown by `compactDescription`.
    public static let compactDepthLimit = 4

    /// A short, readable rendering for logs, in a Python-like notation:
    /// `{12: [1798715625.39, <16 bytes>]}`. Binary values show only their
    /// length, doubles at most two decimals, and long strings, arrays, maps,
    /// and deep nesting are cut with `…`. Safe on any decoded value.
    public var compactDescription: String {
        compactDescription(depth: 0)
    }

    /// The compact rendering of this value at a nesting depth.
    private func compactDescription(depth: Int) -> String {
        switch self {
        case .null:
            return "nil"
        case .bool(let value):
            return value ? "true" : "false"
        case .int(let value):
            return String(value)
        case .uint(let value):
            return String(value)
        case .double(let value):
            return Self.compactNumber(value)
        case .string(let text):
            let cleaned = String(text.unicodeScalars.map { $0.properties.generalCategory == .control ? "?" : Character($0) })
            let cut = cleaned.count > Self.compactStringLimit ? String(cleaned.prefix(Self.compactStringLimit)) + "…" : cleaned
            return "\"\(cut)\""
        case .binary(let data):
            return "<\(data.count) bytes>"
        case .ext(let type, let data):
            return "<ext \(type), \(data.count) bytes>"
        case .array(let items):
            guard depth < Self.compactDepthLimit else { return "[…]" }
            var parts = items.prefix(Self.compactElementLimit).map { $0.compactDescription(depth: depth + 1) }
            if items.count > Self.compactElementLimit {
                parts.append("… \(items.count - Self.compactElementLimit) more")
            }
            return "[" + parts.joined(separator: ", ") + "]"
        case .map(let pairs):
            guard depth < Self.compactDepthLimit else { return "{…}" }
            var parts = pairs.prefix(Self.compactElementLimit).map {
                "\($0.key.compactDescription(depth: depth + 1)): \($0.value.compactDescription(depth: depth + 1))"
            }
            if pairs.count > Self.compactElementLimit {
                parts.append("… \(pairs.count - Self.compactElementLimit) more")
            }
            return "{" + parts.joined(separator: ", ") + "}"
        }
    }

    /// A double with at most two decimals and no trailing zeros, for example `1798715625.39` or `2.0`.
    private static func compactNumber(_ value: Double) -> String {
        guard value.isFinite else { return String(value) }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.append("0")
        }
        return text
    }
}
