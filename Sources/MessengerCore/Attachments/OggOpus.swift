// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Opus audio in an Ogg container (RFC 7845), the format of `LXMFAudioMode.opusOgg` voice
/// notes that other LXMF clients record and play by default. The writer muxes Opus packets from the system
/// encoder; the reader checks received notes before they are offered for playback and gives
/// their packets back to the system decoder. Received bytes are untrusted: every length is
/// checked, and every page's CRC.
public struct OggOpusStream: Equatable, Sendable {
    /// Why bytes are not a usable Ogg Opus stream.
    public enum ReadError: Error, Equatable, Sendable {
        /// A page header is malformed or truncated.
        case malformedPage
        /// A page's checksum does not match.
        case badChecksum
        /// The first packet is not a valid OpusHead.
        case notOpus
        /// The stream has more packets than `maximumPackets`.
        case tooManyPackets
    }

    /// Sample rate of Opus granule positions.
    public static let granuleRate = 48_000.0
    /// Most audio packets read from one stream (about 30 minutes of 20 ms frames).
    public static let maximumPackets = 90_000

    /// Channels (1 for voice notes).
    public var channels: Int
    /// Samples at 48 kHz to drop at the start (`pre-skip`).
    public var preSkip: Int
    /// The sample rate of the original input, informative only.
    public var inputSampleRate: Int
    /// The audio packets, in order, without the two header packets.
    public var packets: [Data]
    /// The granule position of the last page: the end of the audio in 48 kHz samples,
    /// pre-skip included.
    public var finalGranule: Int64

    /// Creates a stream.
    public init(channels: Int, preSkip: Int, inputSampleRate: Int, packets: [Data], finalGranule: Int64) {
        self.channels = channels
        self.preSkip = preSkip
        self.inputSampleRate = inputSampleRate
        self.packets = packets
        self.finalGranule = finalGranule
    }

    /// Duration of the audio in seconds.
    public var duration: Double {
        max(0, Double(finalGranule - Int64(preSkip)) / Self.granuleRate)
    }

    // MARK: Writing

    /// Muxes Opus packets into an Ogg stream: an OpusHead page, an OpusTags page, and audio
    /// pages of about a second each, the last one marked as the end of the stream.
    ///
    /// - Parameters:
    ///   - packets: The encoded packets, each with its duration in 48 kHz samples.
    ///   - channels: The channel count.
    ///   - preSkip: The encoder's pre-skip in 48 kHz samples.
    ///   - inputSampleRate: The sample rate of the recorded input.
    ///   - serial: The stream serial number.
    public static func write(
        packets: [(data: Data, samples: Int)], channels: Int = 1, preSkip: Int = 312, inputSampleRate: Int = 48_000,
        serial: UInt32 = 0x5254_4E53
    ) -> Data {
        var head = Data("OpusHead".utf8)
        head.append(1)
        head.append(UInt8(clamping: channels))
        head.appendLittleEndian(UInt16(clamping: preSkip))
        head.appendLittleEndian(UInt32(clamping: inputSampleRate))
        head.appendLittleEndian(UInt16(0))
        head.append(0)
        var tags = Data("OpusTags".utf8)
        let vendor = Data("Reticulum".utf8)
        tags.appendLittleEndian(UInt32(vendor.count))
        tags.append(vendor)
        tags.appendLittleEndian(UInt32(0))

        var out = Data()
        var sequence: UInt32 = 0
        out.append(page(packets: [head], granule: 0, serial: serial, sequence: sequence, flags: 0x02))
        sequence += 1
        out.append(page(packets: [tags], granule: 0, serial: serial, sequence: sequence, flags: packets.isEmpty ? 0x04 : 0))
        sequence += 1
        var granule = Int64(preSkip)
        var pending: [Data] = []
        var lacing = 0
        var pendingSamples = 0
        for (index, packet) in packets.enumerated() {
            let segments = packet.data.count / 255 + 1
            if !pending.isEmpty, lacing + segments > 255 || pendingSamples >= 48_000 {
                out.append(page(packets: pending, granule: granule, serial: serial, sequence: sequence, flags: 0))
                sequence += 1
                pending = []
                lacing = 0
                pendingSamples = 0
            }
            pending.append(packet.data)
            lacing += segments
            pendingSamples += packet.samples
            granule += Int64(packet.samples)
            if index == packets.count - 1 {
                out.append(page(packets: pending, granule: granule, serial: serial, sequence: sequence, flags: 0x04))
            }
        }
        return out
    }

    /// One Ogg page holding whole packets whose lacing fits 255 segments.
    private static func page(packets: [Data], granule: Int64, serial: UInt32, sequence: UInt32, flags: UInt8) -> Data {
        var lacing: [UInt8] = []
        for packet in packets {
            var remaining = packet.count
            while remaining >= 255 {
                lacing.append(255)
                remaining -= 255
            }
            lacing.append(UInt8(remaining))
        }
        var page = Data("OggS".utf8)
        page.append(0)
        page.append(flags)
        page.appendLittleEndian(UInt64(bitPattern: granule))
        page.appendLittleEndian(serial)
        page.appendLittleEndian(sequence)
        page.appendLittleEndian(UInt32(0))
        page.append(UInt8(lacing.count))
        page.append(contentsOf: lacing)
        for packet in packets {
            page.append(packet)
        }
        let crc = crc32(page)
        page.replaceSubrange(22 ..< 26, with: withUnsafeBytes(of: crc.littleEndian) { Data($0) })
        return page
    }

    // MARK: Reading

    /// Reads an Ogg Opus stream. The first logical stream is read; pages of other streams are
    /// skipped.
    public static func read(_ data: Data) throws(ReadError) -> OggOpusStream {
        let bytes = [UInt8](data)
        var offset = 0
        var packets: [Data] = []
        var partial = Data()
        var serial: UInt32?
        var finalGranule: Int64 = 0
        var head: Data?
        var headerPackets = 0
        while offset < bytes.count {
            guard bytes.count - offset >= 27, bytes[offset] == 0x4F, bytes[offset + 1] == 0x67, bytes[offset + 2] == 0x67,
                  bytes[offset + 3] == 0x53, bytes[offset + 4] == 0 else {
                throw .malformedPage
            }
            let segmentCount = Int(bytes[offset + 26])
            guard bytes.count - offset >= 27 + segmentCount else { throw .malformedPage }
            let lacing = bytes[(offset + 27) ..< (offset + 27 + segmentCount)]
            let bodyLength = lacing.reduce(0) { $0 + Int($1) }
            let pageLength = 27 + segmentCount + bodyLength
            guard bytes.count - offset >= pageLength else { throw .malformedPage }
            var check = Data(bytes[offset ..< offset + pageLength])
            let stored = UInt32(bytes[offset + 22]) | UInt32(bytes[offset + 23]) << 8 | UInt32(bytes[offset + 24]) << 16
                | UInt32(bytes[offset + 25]) << 24
            check.replaceSubrange(22 ..< 26, with: Data(count: 4))
            guard crc32(check) == stored else { throw .badChecksum }
            let pageSerial = littleEndian(bytes, at: offset + 14, size: 4)
            if serial == nil { serial = UInt32(pageSerial) }
            guard UInt32(pageSerial) == serial else {
                offset += pageLength
                continue
            }
            let granule = Int64(bitPattern: littleEndian(bytes, at: offset + 6, size: 8))
            if granule >= 0 { finalGranule = granule }
            var cursor = offset + 27 + segmentCount
            for value in lacing {
                let size = Int(value)
                partial.append(contentsOf: bytes[cursor ..< cursor + size])
                cursor += size
                if value < 255 {
                    if headerPackets < 2 {
                        if headerPackets == 0 { head = partial }
                        headerPackets += 1
                    } else {
                        guard packets.count < maximumPackets else { throw .tooManyPackets }
                        packets.append(partial)
                    }
                    partial = Data()
                }
            }
            offset += pageLength
        }
        guard let head, head.count >= 19, head.prefix(8) == Data("OpusHead".utf8), head[head.startIndex + 8] & 0xF0 == 0 else {
            throw .notOpus
        }
        let headBytes = [UInt8](head)
        let channels = Int(headBytes[9])
        guard channels > 0 else { throw .notOpus }
        let preSkip = Int(littleEndian(headBytes, at: 10, size: 2))
        let rate = Int(littleEndian(headBytes, at: 12, size: 4))
        return OggOpusStream(channels: channels, preSkip: preSkip, inputSampleRate: rate, packets: packets, finalGranule: finalGranule)
    }

    /// The audio in one Opus packet, in 48 kHz samples, read from its TOC byte (RFC 6716,
    /// section 3.1): the frame duration of its configuration times its frame count. Nil when
    /// the packet is empty, a code 3 packet has no frame count byte or counts no frames, or
    /// the total exceeds the 120 ms an Opus packet may hold.
    ///
    /// Other LXMF clients write packets of 20, 40 or 60 ms; the decoder must be told.
    public static func packetSamples(_ packet: Data) -> Int? {
        guard let toc = packet.first else { return nil }
        let configuration = Int(toc >> 3)
        // Frame durations in units of 2.5 ms (120 samples at 48 kHz).
        let quarterUnits: Int
        switch configuration {
        case 0 ... 11: quarterUnits = [4, 8, 16, 24][configuration % 4]
        case 12 ... 15: quarterUnits = [4, 8][configuration % 2]
        default: quarterUnits = [1, 2, 4, 8][configuration % 4]
        }
        let frames: Int
        switch toc & 0x03 {
        case 0: frames = 1
        case 1, 2: frames = 2
        default:
            guard packet.count >= 2 else { return nil }
            frames = Int(packet[packet.startIndex + 1] & 0x3F)
        }
        let samples = quarterUnits * 120 * frames
        guard frames > 0, samples <= 5_760 else { return nil }
        return samples
    }

    /// A little-endian unsigned integer of `size` bytes at `offset` (bounds checked by callers).
    private static func littleEndian(_ bytes: [UInt8], at offset: Int, size: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0 ..< size {
            value |= UInt64(bytes[offset + index]) << (8 * UInt64(index))
        }
        return value
    }

    /// The Ogg CRC-32: polynomial 0x04C11DB7, initial value zero, not reflected.
    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0
        for byte in data {
            crc = (crc << 8) ^ crcTable[Int(((crc >> 24) ^ UInt32(byte)) & 0xFF)]
        }
        return crc
    }

    /// The CRC lookup table.
    private static let crcTable: [UInt32] = (0 ..< 256).map { index in
        var value = UInt32(index) << 24
        for _ in 0 ..< 8 {
            value = value & 0x8000_0000 != 0 ? (value << 1) ^ 0x04C1_1DB7 : value << 1
        }
        return value
    }
}

extension Data {
    /// Appends a fixed-width integer in little-endian order.
    fileprivate mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
