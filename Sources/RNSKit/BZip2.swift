// MagHop modifications - Copyright (c) 2026 Valerio Gioia
// MagHop modifications are licensed under GPL-3.0-or-later. The bzip2 terms also apply.
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// BZip2.swift - bzip2 stream decoder for RNSKit.
//
// The construction of the canonical Huffman decoding tables
// (`HuffmanTable.init`) is derived from `BZ2_hbCreateDecodeTables` in
// huffman.c of bzip2 1.0.8, and the decoder follows the stream format of
// bzip2's decompress.c. This file is an altered version of that work.
//
// bzip2 and libbzip2 are copyright (C) 1996-2019 Julian R Seward. All rights
// reserved. They are distributed under a BSD-style licence; its full text is
// reproduced in the NOTICE file at the root of this repository.

import Foundation

/// A bzip2 decompressor, for the resources that the reference compresses with
/// Python's `bz2` module (`RNS.Resource` with `auto_compress`).
///
/// Foundation has no bzip2, so this is a small decoder written from the
/// format of bzip2 1.0 (`decompress.c`). It decodes one stream, as
/// `bz2.BZ2Decompressor` does, and ignores bytes after the end of the stream.
///
/// The input is untrusted. Every length and table is checked before it is
/// used, the output is capped by the caller, and every block is checked
/// against its CRC. Blocks are at most 900 000 bytes before the final run
/// length decoding, so the working memory stays below 4 MB whatever the input.
public enum BZip2 {
    public enum Error: Swift.Error, Equatable {
        /// The data does not start with the "BZh" signature and a block size digit.
        case notBZip2
        /// The data ends before the end-of-stream marker.
        case truncated
        /// A structure of the stream is not valid. Carries a readable reason.
        case invalid(String)
        /// A block, or the whole stream, does not match its CRC.
        case checksumMismatch
        /// The block uses the obsolete randomised mode, which no compressor
        /// since bzip2 0.9.5 produces.
        case randomisedBlock
        /// The output would be longer than the allowed maximum.
        case outputTooLarge
    }

    /// Magic number that starts a block (the BCD digits of pi).
    static let blockMagic: UInt64 = 0x3141_5926_5359
    /// Magic number that ends the stream (the BCD digits of the square root of pi).
    static let endMagic: UInt64 = 0x1772_4538_5090
    /// Longest Huffman code (`BZ_MAX_CODE_LEN`).
    static let maximumCodeLength = 20
    /// Largest alphabet: 256 byte values, RUNA, and the end of block (`BZ_MAX_ALPHA_SIZE`).
    static let maximumAlphabetSize = 258
    /// Most selectors a decoder keeps (`BZ_MAX_SELECTORS`).
    static let maximumSelectors = 18002
    /// Symbols coded with the same table (`BZ_G_SIZE`).
    static let groupSize = 50

    /// Decompresses one bzip2 stream.
    ///
    /// - Parameters:
    ///   - data: The compressed bytes.
    ///   - maximumOutput: Longest output allowed, in bytes.
    /// - Returns: The decompressed bytes.
    /// - Throws: `BZip2.Error` when the stream is not valid, does not end, or
    ///   would decompress to more than `maximumOutput` bytes.
    public static func decompress(_ data: Data, maximumOutput: Int) throws(Error) -> Data {
        let input = [UInt8](data)
        return try input.withUnsafeBufferPointer { buffer throws(Error) -> Data in
            var reader = BitReader(bytes: buffer)
            return try decodeStream(&reader, maximumOutput: max(0, maximumOutput))
        }
    }

    // MARK: - Stream

    /// Decodes the stream header, every block, and the stream trailer.
    private static func decodeStream(_ reader: inout BitReader, maximumOutput: Int) throws(Error) -> Data {
        guard reader.bytes.count >= 4 else { throw .notBZip2 }
        let b = try reader.read(8), z = try reader.read(8), h = try reader.read(8), level = try reader.read(8)
        guard b == 0x42, z == 0x5A, h == 0x68, (0x31 ... 0x39).contains(level) else { throw .notBZip2 }
        let blockSize = Int(level - 0x30) * 100_000

        var output = [UInt8]()
        var combinedCRC: UInt32 = 0
        var block = BlockBuffers(blockSize: blockSize)
        while true {
            let magic = try reader.read48()
            if magic == endMagic {
                let streamCRC = UInt32(try reader.read(32))
                guard streamCRC == combinedCRC else { throw .checksumMismatch }
                return Data(output)
            }
            guard magic == blockMagic else { throw .invalid("bad block magic") }
            let blockCRC = UInt32(try reader.read(32))
            let computed = try decodeBlock(&reader, buffers: &block, into: &output, maximumOutput: maximumOutput)
            guard computed == blockCRC else { throw .checksumMismatch }
            combinedCRC = (combinedCRC << 1 | combinedCRC >> 31) ^ blockCRC
        }
    }

    /// Working arrays of one block, allocated once per stream.
    private struct BlockBuffers {
        /// The block before the inverse Burrows-Wheeler transform, then its links.
        var tt: [UInt32]
        /// Largest number of bytes in a block.
        let capacity: Int

        /// Allocates the arrays for blocks of `blockSize` bytes.
        init(blockSize: Int) {
            capacity = blockSize
            tt = [UInt32](repeating: 0, count: blockSize)
        }
    }

    /// A canonical Huffman decoding table, derived from bzip2's `BZ2_hbCreateDecodeTables`
    /// (see the notice at the top of this file).
    private struct HuffmanTable {
        var limit = [Int32](repeating: 0, count: maximumCodeLength + 3)
        var base = [Int32](repeating: 0, count: maximumCodeLength + 3)
        var perm = [Int32](repeating: 0, count: maximumAlphabetSize)
        var minimumLength = 0
        var maximumLength = 0

        /// Builds the table from the code length of every symbol.
        init(lengths: [Int], alphabetSize: Int) {
            minimumLength = 32
            maximumLength = 0
            for index in 0 ..< alphabetSize {
                maximumLength = max(maximumLength, lengths[index])
                minimumLength = min(minimumLength, lengths[index])
            }
            var position = 0
            for length in minimumLength ... maximumLength {
                for symbol in 0 ..< alphabetSize where lengths[symbol] == length {
                    perm[position] = Int32(symbol)
                    position += 1
                }
            }
            for symbol in 0 ..< alphabetSize {
                base[lengths[symbol] + 1] += 1
            }
            for index in 1 ..< base.count {
                base[index] += base[index - 1]
            }
            var vector: Int32 = 0
            for length in minimumLength ... maximumLength {
                vector += base[length + 1] - base[length]
                limit[length] = vector - 1
                vector <<= 1
            }
            if minimumLength < maximumLength {
                for length in minimumLength + 1 ... maximumLength {
                    base[length] = ((limit[length - 1] + 1) << 1) - base[length]
                }
            }
        }

        /// Reads one symbol.
        func decode(_ reader: inout BitReader) throws(Error) -> Int {
            var length = minimumLength
            var code = Int32(try reader.read(length))
            while true {
                guard length <= BZip2.maximumCodeLength else { throw .invalid("Huffman code too long") }
                if code <= limit[length] { break }
                length += 1
                code = code << 1 | Int32(try reader.read(1))
            }
            let index = code - base[length]
            guard index >= 0, index < Int32(BZip2.maximumAlphabetSize) else { throw .invalid("Huffman code out of range") }
            return Int(perm[Int(index)])
        }
    }

    // MARK: - Block

    /// Decodes one block, appends its bytes to `output`, and returns the CRC of those bytes.
    private static func decodeBlock(
        _ reader: inout BitReader,
        buffers: inout BlockBuffers,
        into output: inout [UInt8],
        maximumOutput: Int
    ) throws(Error) -> UInt32 {
        guard try reader.read(1) == 0 else { throw .randomisedBlock }
        let origin = Int(try reader.read(24))

        // Symbols used in the block.
        var symbolMap = [UInt8]()
        let ranges = try reader.read(16)
        for range in 0 ..< 16 where ranges & (0x8000 >> range) != 0 {
            let used = try reader.read(16)
            for offset in 0 ..< 16 where used & (0x8000 >> offset) != 0 {
                symbolMap.append(UInt8(range * 16 + offset))
            }
        }
        guard !symbolMap.isEmpty else { throw .invalid("no symbols in use") }
        let alphabetSize = symbolMap.count + 2

        // Selectors.
        let groupCount = Int(try reader.read(3))
        guard (2 ... 6).contains(groupCount) else { throw .invalid("bad number of Huffman tables") }
        let selectorCount = Int(try reader.read(15))
        guard selectorCount >= 1 else { throw .invalid("no selectors") }
        var positions = [UInt8](0 ..< UInt8(groupCount))
        var selectors = [UInt8]()
        selectors.reserveCapacity(min(selectorCount, maximumSelectors))
        for _ in 0 ..< selectorCount {
            var rank = 0
            while try reader.read(1) == 1 {
                rank += 1
                guard rank < groupCount else { throw .invalid("bad selector") }
            }
            // Undo the move-to-front coding of the selectors.
            let value = positions[rank]
            var index = rank
            while index > 0 {
                positions[index] = positions[index - 1]
                index -= 1
            }
            positions[0] = value
            if selectors.count < maximumSelectors {
                selectors.append(value)
            }
        }

        // Huffman tables.
        var tables = [HuffmanTable]()
        for _ in 0 ..< groupCount {
            var lengths = [Int](repeating: 0, count: alphabetSize)
            var current = Int(try reader.read(5))
            for symbol in 0 ..< alphabetSize {
                while true {
                    guard (1 ... maximumCodeLength).contains(current) else { throw .invalid("bad code length") }
                    if try reader.read(1) == 0 { break }
                    current += try reader.read(1) == 0 ? 1 : -1
                }
                lengths[symbol] = current
            }
            tables.append(HuffmanTable(lengths: lengths, alphabetSize: alphabetSize))
        }

        // Huffman, run length (RUNA and RUNB), and move-to-front decoding.
        let endOfBlock = symbolMap.count + 1
        let capacity = buffers.capacity
        var counts = [Int](repeating: 0, count: 256)
        var frontList = [UInt8](0 ..< UInt8(truncatingIfNeeded: symbolMap.count))
        if symbolMap.count == 256 { frontList = [UInt8](0 ... 255) }
        var count = 0
        var groupIndex = -1
        var groupRemaining = 0

        /// Reads the next symbol with the table its group selects.
        func nextSymbol(_ reader: inout BitReader) throws(Error) -> Int {
            if groupRemaining == 0 {
                groupIndex += 1
                guard groupIndex < selectors.count else { throw .invalid("ran out of selectors") }
                groupRemaining = groupSize
            }
            groupRemaining -= 1
            return try tables[Int(selectors[groupIndex])].decode(&reader)
        }

        var symbol = try nextSymbol(&reader)
        while symbol != endOfBlock {
            if symbol <= 1 {
                // A run of the byte at the front of the list, length in bijective base 2.
                var run = 0
                var weight = 1
                repeat {
                    guard weight < 2 * 1024 * 1024 else { throw .invalid("run too long") }
                    run += (symbol + 1) * weight
                    weight <<= 1
                    symbol = try nextSymbol(&reader)
                } while symbol <= 1
                let byte = symbolMap[Int(frontList[0])]
                guard run <= capacity - count else { throw .invalid("block too long") }
                counts[Int(byte)] += run
                buffers.tt.withUnsafeMutableBufferPointer { tt in
                    for index in count ..< count + run {
                        tt[index] = UInt32(byte)
                    }
                }
                count += run
            } else {
                guard count < capacity else { throw .invalid("block too long") }
                let position = symbol - 1
                guard position < frontList.count else { throw .invalid("bad move-to-front index") }
                let value = frontList[position]
                var index = position
                while index > 0 {
                    frontList[index] = frontList[index - 1]
                    index -= 1
                }
                frontList[0] = value
                let byte = symbolMap[Int(value)]
                counts[Int(byte)] += 1
                buffers.tt[count] = UInt32(byte)
                count += 1
                symbol = try nextSymbol(&reader)
            }
        }
        guard origin < count else { throw .invalid("origin pointer out of range") }

        // Inverse Burrows-Wheeler transform.
        var starts = [Int](repeating: 0, count: 256)
        var total = 0
        for byte in 0 ..< 256 {
            starts[byte] = total
            total += counts[byte]
        }
        var crc: UInt32 = 0xFFFF_FFFF
        var produced = output.count
        try buffers.tt.withUnsafeMutableBufferPointer { tt throws(Error) in
            for index in 0 ..< count {
                let byte = Int(tt[index] & 0xFF)
                tt[starts[byte]] |= UInt32(index) << 8
                starts[byte] += 1
            }
            // Undo the initial run length coding: four equal bytes are followed by a repeat count.
            var position = Int(tt[origin] >> 8)
            var last = -1
            var run = 0
            for _ in 0 ..< count {
                let entry = tt[position]
                let byte = UInt8(truncatingIfNeeded: entry)
                position = Int(entry >> 8)
                if run == 4 {
                    let repeats = Int(byte)
                    guard repeats <= maximumOutput - produced else { throw .outputTooLarge }
                    let value = UInt8(truncatingIfNeeded: last)
                    for _ in 0 ..< repeats {
                        output.append(value)
                        crc = crc << 8 ^ crcTable[Int(crc >> 24 ^ UInt32(value))]
                    }
                    produced += repeats
                    run = 0
                    continue
                }
                if Int(byte) == last {
                    run += 1
                } else {
                    last = Int(byte)
                    run = 1
                }
                guard produced < maximumOutput else { throw .outputTooLarge }
                output.append(byte)
                crc = crc << 8 ^ crcTable[Int(crc >> 24 ^ UInt32(byte))]
                produced += 1
            }
        }
        return ~crc
    }

    /// The CRC-32 table of bzip2: polynomial 0x04C11DB7, most significant bit first.
    static let crcTable: [UInt32] = (0 ..< 256).map { index in
        var value = UInt32(index) << 24
        for _ in 0 ..< 8 {
            value = value & 0x8000_0000 != 0 ? value << 1 ^ 0x04C1_1DB7 : value << 1
        }
        return value
    }

    /// Reads bits, most significant first, from a byte buffer.
    private struct BitReader {
        let bytes: UnsafeBufferPointer<UInt8>
        var offset = 0
        var buffer: UInt64 = 0
        var available = 0

        /// Reads `count` bits (0 to 32) as an unsigned integer.
        mutating func read(_ count: Int) throws(Error) -> UInt32 {
            guard count > 0 else { return 0 }
            while available < count {
                guard offset < bytes.count else { throw .truncated }
                buffer = buffer << 8 | UInt64(bytes[offset])
                offset += 1
                available += 8
            }
            available -= count
            let value = UInt32(truncatingIfNeeded: buffer >> UInt64(available)) & UInt32(truncatingIfNeeded: (UInt64(1) << UInt64(count)) - 1)
            buffer &= (UInt64(1) << UInt64(available)) - 1
            return value
        }

        /// Reads a 48-bit magic number.
        mutating func read48() throws(Error) -> UInt64 {
            let high = UInt64(try read(24))
            let low = UInt64(try read(24))
            return high << 24 | low
        }
    }
}
