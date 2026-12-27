// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Takes the notes out of compressed pictures (H.264 and HEVC).
///
/// Between the pictures the formats have room for messages (SEI). One kind holds whatever the
/// camera or the encoder wants: some cameras write the date, the location and their settings there.
/// Those are left out, and so are units of a kind that the formats leave to each maker. Messages
/// about the picture itself, captions and HDR values stay.
struct PictureNotes: Sendable {
    /// Whether the pictures are HEVC, otherwise H.264.
    let isHEVC: Bool
    /// How many bytes the length before each unit has.
    let lengthSize: Int

    /// A sample without its notes; nil when it is damaged.
    func sample(_ data: Data) -> Data? {
        var kept: [Data] = []
        var isChanged = false
        var offset = data.startIndex
        while offset < data.endIndex {
            guard data.endIndex - offset >= lengthSize else { return nil }
            let length = data[offset ..< offset + lengthSize].reduce(0) { $0 << 8 | Int($1) }
            let start = offset + lengthSize
            guard length <= data.endIndex - start else { return nil }
            let unit = data[start ..< start + length]
            offset = start + length
            let cleaned = self.unit(unit)
            if cleaned?.count != unit.count { isChanged = true }
            if let cleaned { kept.append(cleaned) }
        }
        guard isChanged else { return data }
        var result = Data(capacity: data.count)
        for unit in kept {
            for index in (0 ..< lengthSize).reversed() { result.append(UInt8(truncatingIfNeeded: unit.count >> (index * 8))) }
            result.append(unit)
        }
        return result
    }

    /// The setup of an HEVC decoder ("hvcC") without the notes in it; nil when it is damaged.
    func decoderSetup(_ bytes: [UInt8]) -> [UInt8]? {
        guard bytes.count >= 23 else { return nil }
        var arrays: [[UInt8]] = []
        var offset = 23
        /// The next 16-bit number.
        func number() -> Int? {
            guard offset + 2 <= bytes.count else { return nil }
            defer { offset += 2 }
            return Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
        }
        for _ in 0 ..< bytes[22] {
            guard offset < bytes.count else { return nil }
            let kind = bytes[offset]
            offset += 1
            guard let count = number() else { return nil }
            var units: [[UInt8]] = []
            for _ in 0 ..< count {
                guard let length = number(), offset + length <= bytes.count else { return nil }
                if let unit = unit(Data(bytes[offset ..< offset + length])) { units.append(Array(unit)) }
                offset += length
            }
            guard !units.isEmpty else { continue }
            arrays.append([kind, UInt8(units.count >> 8), UInt8(units.count & 0xFF)] + units.flatMap {
                [UInt8($0.count >> 8), UInt8($0.count & 0xFF)] + $0
            })
        }
        return Array(bytes[..<22]) + [UInt8(arrays.count)] + arrays.flatMap(\.self)
    }

    // MARK: - Units

    /// A unit without the notes in it; nil when nothing of it stays.
    private func unit(_ unit: Data) -> Data? {
        guard let first = unit.first else { return nil }
        let type = isHEVC ? Int(first >> 1 & 0x3F) : Int(first & 0x1F)
        if isHEVC {
            // From 48 on each maker is free; 62 and 63 are Dolby Vision.
            if type >= 48, type != 62, type != 63 { return nil }
            return type == 39 || type == 40 ? messages(unit, headerLength: 2) : unit
        }
        // The same for 0 and from 24 on, with 28, 30 and 31 for Dolby Vision.
        if type == 0 || (type >= 24 && ![28, 30, 31].contains(type)) { return nil }
        return type == 6 ? messages(unit, headerLength: 1) : unit
    }

    /// A unit of messages with those that may stay; nil without any, also for a damaged one.
    private func messages(_ unit: Data, headerLength: Int) -> Data? {
        guard unit.count > headerLength else { return nil }
        let bytes = Self.unescaped(unit.dropFirst(headerLength))
        // It ends with one bit and zeros.
        guard let end = bytes.lastIndex(where: { $0 != 0 }), bytes[end] == 0x80 else { return nil }
        var kept: [UInt8] = []
        var isChanged = false
        var offset = 0
        /// A number written as a run of 255s and a rest.
        func number() -> Int? {
            var value = 0
            while offset < end {
                let byte = Int(bytes[offset])
                offset += 1
                value += byte
                if byte < 255 { return value }
            }
            return nil
        }
        while offset < end {
            let start = offset
            guard let type = number(), let length = number(), length <= end - offset else { return nil }
            let payload = bytes[offset ..< offset + length]
            offset += length
            if Self.mayStay(type, payload) { kept += bytes[start ..< offset] } else { isChanged = true }
        }
        guard isChanged else { return unit }
        return kept.isEmpty ? nil : unit.prefix(headerLength) + Self.escaped(kept + [0x80])
    }

    /// Whether a message says something about the picture and nothing else.
    private static func mayStay(_ type: Int, _ payload: ArraySlice<UInt8>) -> Bool {
        // User data without a registered owner.
        if type == 5 { return false }
        guard type == 4 else { return true }
        // Registered user data: captions (ATSC), HDR10+, Dolby and HDR Vivid.
        let owners: [[UInt8]] = [[0xB5, 0x00, 0x31], [0xB5, 0x00, 0x3C], [0xB5, 0x00, 0x3B], [0x26, 0x00, 0x04]]
        return owners.contains { payload.starts(with: $0) }
    }

    /// The bytes without the 3 that follows two zeros.
    private static func unescaped(_ data: Data) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(data.count)
        var zeros = 0
        for byte in data {
            if zeros >= 2, byte == 3 {
                zeros = 0
                continue
            }
            zeros = byte == 0 ? zeros + 1 : 0
            result.append(byte)
        }
        return result
    }

    /// The bytes with a 3 where two zeros would otherwise begin a marker.
    private static func escaped(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        var zeros = 0
        for byte in bytes {
            if zeros >= 2, byte <= 3 {
                result.append(3)
                zeros = 0
            }
            zeros = byte == 0 ? zeros + 1 : 0
            result.append(byte)
        }
        return result
    }
}
