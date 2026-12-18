// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

extension MsgPack {
    public enum EncodeError: Error, Equatable {
        /// A string, binary, array, map, or extension has more than 2^32 - 1 elements.
        case tooLarge
    }

    /// Encodes a value the way the MessagePack encoder of the reference does
    /// (`RNS.vendor.umsgpack.packb`): every value takes its shortest form, and
    /// floating point numbers are always written with double precision.
    public static func encode(_ value: MsgPackValue) throws(EncodeError) -> Data {
        var out = Data()
        try append(value, to: &out)
        return out
    }

    /// Appends the encoding of one value.
    private static func append(_ value: MsgPackValue, to out: inout Data) throws(EncodeError) {
        switch value {
        case .null:
            out.append(0xc0)
        case .bool(let flag):
            out.append(flag ? 0xc3 : 0xc2)
        case .int(let number):
            if number >= 0 {
                appendUnsigned(UInt64(number), to: &out)
            } else if number >= -32 {
                out.append(UInt8(bitPattern: Int8(number)))
            } else if number >= Int64(Int8.min) {
                out.append(0xd0)
                appendBigEndian(UInt64(bitPattern: number), size: 1, to: &out)
            } else if number >= Int64(Int16.min) {
                out.append(0xd1)
                appendBigEndian(UInt64(bitPattern: number), size: 2, to: &out)
            } else if number >= Int64(Int32.min) {
                out.append(0xd2)
                appendBigEndian(UInt64(bitPattern: number), size: 4, to: &out)
            } else {
                out.append(0xd3)
                appendBigEndian(UInt64(bitPattern: number), size: 8, to: &out)
            }
        case .uint(let number):
            appendUnsigned(number, to: &out)
        case .double(let number):
            out.append(0xcb)
            appendBigEndian(number.bitPattern, size: 8, to: &out)
        case .string(let text):
            let bytes = Data(text.utf8)
            if bytes.count < 32 {
                out.append(0xa0 | UInt8(bytes.count))
            } else {
                try appendLength(bytes.count, types: (0xd9, 0xda, 0xdb), to: &out)
            }
            out.append(bytes)
        case .binary(let bytes):
            try appendLength(bytes.count, types: (0xc4, 0xc5, 0xc6), to: &out)
            out.append(bytes)
        case .array(let items):
            if items.count < 16 {
                out.append(0x90 | UInt8(items.count))
            } else {
                try appendLength(items.count, types: (nil, 0xdc, 0xdd), to: &out)
            }
            for item in items {
                try append(item, to: &out)
            }
        case .map(let pairs):
            if pairs.count < 16 {
                out.append(0x80 | UInt8(pairs.count))
            } else {
                try appendLength(pairs.count, types: (nil, 0xde, 0xdf), to: &out)
            }
            for pair in pairs {
                try append(pair.key, to: &out)
                try append(pair.value, to: &out)
            }
        case .ext(let type, let bytes):
            switch bytes.count {
            case 1: out.append(0xd4)
            case 2: out.append(0xd5)
            case 4: out.append(0xd6)
            case 8: out.append(0xd7)
            case 16: out.append(0xd8)
            default: try appendLength(bytes.count, types: (0xc7, 0xc8, 0xc9), to: &out)
            }
            out.append(UInt8(bitPattern: type))
            out.append(bytes)
        }
    }

    /// Appends a non-negative integer in its shortest form.
    private static func appendUnsigned(_ number: UInt64, to out: inout Data) {
        if number < 0x80 {
            out.append(UInt8(number))
        } else if number <= 0xff {
            out.append(0xcc)
            appendBigEndian(number, size: 1, to: &out)
        } else if number <= 0xffff {
            out.append(0xcd)
            appendBigEndian(number, size: 2, to: &out)
        } else if number <= 0xffff_ffff {
            out.append(0xce)
            appendBigEndian(number, size: 4, to: &out)
        } else {
            out.append(0xcf)
            appendBigEndian(number, size: 8, to: &out)
        }
    }

    /// Appends a type byte followed by a length of 1, 2, or 4 bytes, whichever
    /// is the shortest that holds `count`. A nil type means that the format has
    /// no form with a length of that size.
    private static func appendLength(
        _ count: Int,
        types: (UInt8?, UInt8, UInt8),
        to out: inout Data
    ) throws(EncodeError) {
        if let type = types.0, count <= 0xff {
            out.append(type)
            appendBigEndian(UInt64(count), size: 1, to: &out)
        } else if count <= 0xffff {
            out.append(types.1)
            appendBigEndian(UInt64(count), size: 2, to: &out)
        } else if count <= 0xffff_ffff {
            out.append(types.2)
            appendBigEndian(UInt64(count), size: 4, to: &out)
        } else {
            throw .tooLarge
        }
    }

    /// Appends the lowest `size` bytes of `value`, most significant first.
    private static func appendBigEndian(_ value: UInt64, size: Int, to out: inout Data) {
        for index in stride(from: size - 1, through: 0, by: -1) {
            out.append(UInt8(truncatingIfNeeded: value >> UInt64(index * 8)))
        }
    }
}
