// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// An audio container the app plays from a file attachment. Anything else stays a plain file.
public enum AudioFileContainer: String, CaseIterable, Equatable, Sendable {
    /// MPEG-1/2/2.5 Layer III, with or without an ID3v2 tag.
    case mp3
    /// RIFF/WAVE.
    case wav
    /// An ISO base media file ('ftyp' box) with an audio brand: M4A or AAC in MP4.
    case mp4Audio
    /// AIFF or AIFF-C (IFF 'FORM').
    case aiff
    /// Core Audio Format ('caff').
    case caf
    /// Free Lossless Audio Codec ('fLaC').
    case flac
    /// Raw AAC in ADTS frames, without a container.
    case adts

    /// The uniform type identifier handed to the system player as a hint.
    public var typeIdentifier: String {
        switch self {
        case .mp3: return "public.mp3"
        case .wav: return "com.microsoft.waveform-audio"
        case .mp4Audio: return "com.apple.m4a-audio"
        case .aiff: return "public.aiff-audio"
        case .caf: return "com.apple.coreaudio-format"
        case .flac: return "org.xiph.flac"
        case .adts: return "public.aac-audio"
        }
    }

    /// The file extension of the private temporary copy that the structural check opens. It
    /// comes from the sniffed type, never from the sender's file name.
    public var temporaryExtension: String {
        switch self {
        case .mp3: return "mp3"
        case .wav: return "wav"
        case .mp4Audio: return "m4a"
        case .aiff: return "aiff"
        case .caf: return "caf"
        case .flac: return "flac"
        case .adts: return "aac"
        }
    }

    /// A short name for the activity log and Message info ("MP3", "WAV").
    public var displayName: String {
        switch self {
        case .mp3: return "MP3"
        case .wav: return "WAV"
        case .mp4Audio: return "M4A"
        case .aiff: return "AIFF"
        case .caf: return "CAF"
        case .flac: return "FLAC"
        case .adts: return "AAC"
        }
    }
}

/// Recognizes allowlisted audio containers from the first bytes of a file, in pure Swift.
///
/// The bytes come from the network: every read is bounds-checked and truncated or malformed
/// input returns nil, never a crash. The file name's extension is only a hint: a file is a
/// playback candidate only when the sniffed container matches it (`candidate(name:data:)`).
public enum AudioFileSniffer {
    /// The extensions that may hold each container, lowercased.
    static let extensions: [String: AudioFileContainer] = [
        "mp3": .mp3,
        "wav": .wav, "wave": .wav,
        "m4a": .mp4Audio, "aac": .mp4Audio, "mp4": .mp4Audio,
        "aif": .aiff, "aiff": .aiff, "aifc": .aiff,
        "caf": .caf,
        "flac": .flac,
    ]

    /// The extensions that may hold raw ADTS AAC. "aac" may also hold AAC in MP4.
    static let adtsExtensions: Set<String> = ["aac", "adts"]

    /// Major or compatible 'ftyp' brands accepted as audio in MP4. The structural check still
    /// requires audio tracks only.
    static let mp4Brands: Set<String> = ["M4A ", "M4B ", "mp41", "mp42", "isom", "iso2"]

    /// The container a file name suggests, from its extension; nil for any other name.
    ///
    /// - Parameter name: The attachment's file name, as the sender wrote it.
    public static func hint(forName name: String) -> AudioFileContainer? {
        let pathExtension = (name as NSString).pathExtension.lowercased()
        if let container = extensions[pathExtension] { return container }
        return adtsExtensions.contains(pathExtension) ? .adts : nil
    }

    /// The allowlisted container a file is, when its name and its bytes agree; nil when they
    /// disagree or the bytes are not an allowlisted audio container.
    ///
    /// - Parameters:
    ///   - name: The attachment's file name (a hint only).
    ///   - data: The attachment's bytes.
    public static func candidate(name: String, data: Data) -> AudioFileContainer? {
        guard let sniffed = sniff(data) else { return nil }
        let pathExtension = (name as NSString).pathExtension.lowercased()
        let matches = extensions[pathExtension] == sniffed || (sniffed == .adts && adtsExtensions.contains(pathExtension))
        return matches ? sniffed : nil
    }

    /// The allowlisted container the bytes start with, or nil.
    ///
    /// - Parameter data: The bytes to inspect; any length, including empty.
    public static func sniff(_ data: Data) -> AudioFileContainer? {
        let bytes = [UInt8](data.prefix(4096))
        if isRIFFWave(bytes) { return .wav }
        if isAIFF(bytes) { return .aiff }
        if isCAF(bytes) { return .caf }
        if isFLAC(bytes) { return .flac }
        if isMP4Audio(bytes, total: data.count) { return .mp4Audio }
        if isADTS(data) { return .adts }
        if isMP3(data) { return .mp3 }
        return nil
    }

    // MARK: - Containers

    /// "RIFF" size "WAVE" followed by a chunk header with a printable four-character id.
    static func isRIFFWave(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 20, ascii(bytes, 0, 4) == "RIFF", ascii(bytes, 8, 4) == "WAVE" else { return false }
        return isPrintableFourCC(bytes, 12)
    }

    /// "FORM" size "AIFF" or "AIFC" followed by a chunk header with a printable id.
    static func isAIFF(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 20, ascii(bytes, 0, 4) == "FORM" else { return false }
        let type = ascii(bytes, 8, 4)
        guard type == "AIFF" || type == "AIFC" else { return false }
        return isPrintableFourCC(bytes, 12)
    }

    /// "caff", file version 1, flags 0, then the first chunk ('desc' by the specification).
    static func isCAF(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 12, ascii(bytes, 0, 4) == "caff" else { return false }
        return bytes[4] == 0 && bytes[5] == 1 && bytes[6] == 0 && bytes[7] == 0 && ascii(bytes, 8, 4) == "desc"
    }

    /// "fLaC" followed by a complete STREAMINFO block (type 0, 34 bytes).
    static func isFLAC(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 42, ascii(bytes, 0, 4) == "fLaC" else { return false }
        let type = bytes[4] & 0x7F
        let length = Int(bytes[5]) << 16 | Int(bytes[6]) << 8 | Int(bytes[7])
        return type == 0 && length == 34
    }

    /// An 'ftyp' box at offset 0 whose size fits the file and whose major or compatible brands
    /// include an audio brand.
    static func isMP4Audio(_ bytes: [UInt8], total: Int) -> Bool {
        guard bytes.count >= 16, ascii(bytes, 4, 4) == "ftyp" else { return false }
        let size = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard size >= 16, size <= total, size <= bytes.count, (size - 16) % 4 == 0 else { return false }
        var brands = [ascii(bytes, 8, 4)]
        var offset = 16
        while offset + 4 <= size {
            brands.append(ascii(bytes, offset, 4))
            offset += 4
        }
        return brands.contains { mp4Brands.contains($0) }
    }

    /// An MPEG Layer III stream: an optional ID3v2 tag, then a valid frame header whose frame
    /// is complete and, when the data goes on, is followed by a second valid header.
    static func isMP3(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(4096 + 16))
        var offset = 0
        if bytes.count >= 3, ascii(bytes, 0, 3) == "ID3" {
            guard bytes.count >= 10, (2 ... 4).contains(bytes[3]), bytes[4] != 0xFF else { return false }
            let sizeBytes = bytes[6 ..< 10]
            guard sizeBytes.allSatisfy({ $0 < 0x80 }) else { return false }
            let tagSize = sizeBytes.reduce(0) { $0 << 7 | Int($1) }
            let footer = bytes[5] & 0x10 != 0 ? 10 : 0
            offset = 10 + tagSize + footer
            // The tag may be larger than the prefix read above: read the frames from the data.
            guard offset + 4 <= data.count else { return false }
            let frames = [UInt8](data[data.startIndex + offset ..< data.startIndex + min(data.count, offset + 4096)])
            return framesValid(frames, available: data.count - offset)
        }
        return framesValid(bytes, available: data.count)
    }

    /// Whether `bytes` start with a complete Layer III frame, followed by another header when
    /// more data follows.
    ///
    /// - Parameters:
    ///   - bytes: The bytes from the first frame on (a prefix of the remaining data).
    ///   - available: How many bytes remain in the whole file from the first frame on.
    static func framesValid(_ bytes: [UInt8], available: Int) -> Bool {
        guard let first = frameLength(bytes, at: 0), first <= available else { return false }
        if first + 4 > available { return true }
        guard first + 4 <= bytes.count else { return true }
        return frameLength(bytes, at: first) != nil
    }

    /// The length of the MPEG Layer III frame whose header starts at `offset`, or nil when no
    /// valid header is there.
    static func frameLength(_ bytes: [UInt8], at offset: Int) -> Int? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        let b1 = bytes[offset + 1], b2 = bytes[offset + 2]
        guard bytes[offset] == 0xFF, b1 & 0xE0 == 0xE0 else { return nil }
        let version = (b1 >> 3) & 0x03 // 0: MPEG 2.5, 2: MPEG 2, 3: MPEG 1
        let layer = (b1 >> 1) & 0x03 // 1: Layer III
        guard version != 1, layer == 1 else { return nil }
        let bitrateIndex = Int(b2 >> 4), rateIndex = Int((b2 >> 2) & 0x03)
        guard bitrateIndex != 0, bitrateIndex != 15, rateIndex != 3 else { return nil }
        let padding = Int((b2 >> 1) & 0x01)
        let mpeg1 = version == 3
        let bitratesV1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        let bitratesV2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        let bitrate = (mpeg1 ? bitratesV1 : bitratesV2)[bitrateIndex] * 1000
        let baseRates = [44_100, 48_000, 32_000]
        let sampleRate = baseRates[rateIndex] / (mpeg1 ? 1 : (version == 2 ? 2 : 4))
        let length = (mpeg1 ? 144 : 72) * bitrate / sampleRate + padding
        return length > 4 ? length : nil
    }

    /// A raw ADTS AAC stream: a valid frame header (sync 0xFFF, layer 0, a defined sampling
    /// index and channel configuration, a frame length longer than the header) whose frame is
    /// complete and, when the data goes on, is followed by a second header with the same
    /// stream parameters.
    static func isADTS(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(8192 + 16))
        guard let first = adtsHeader(bytes, at: 0), first.length <= data.count else { return false }
        if first.length + 7 > data.count { return true }
        guard let second = adtsHeader(bytes, at: first.length) else { return false }
        return second.stream == first.stream
    }

    /// The frame length and the fixed stream parameters (MPEG version, profile, sampling index,
    /// channel configuration) of the ADTS header at `offset`, or nil when no valid header is
    /// there.
    static func adtsHeader(_ bytes: [UInt8], at offset: Int) -> (length: Int, stream: Int)? {
        guard offset >= 0, offset + 7 <= bytes.count else { return nil }
        let b1 = bytes[offset + 1], b2 = bytes[offset + 2], b3 = bytes[offset + 3]
        // Sync word 0xFFF, then the MPEG version bit, layer 00 and the protection bit.
        guard bytes[offset] == 0xFF, b1 & 0xF6 == 0xF0 else { return nil }
        let samplingIndex = Int((b2 >> 2) & 0x0F)
        let channels = Int(b2 & 0x01) << 2 | Int(b3 >> 6)
        guard samplingIndex <= 12, (1 ... 7).contains(channels) else { return nil }
        let headerLength = b1 & 0x01 == 0 ? 9 : 7
        let length = Int(b3 & 0x03) << 11 | Int(bytes[offset + 4]) << 3 | Int(bytes[offset + 5] >> 5)
        guard length > headerLength else { return nil }
        let stream = Int((b1 >> 3) & 0x01) << 12 | Int(b2 >> 6) << 8 | samplingIndex << 4 | channels
        return (length, stream)
    }

    // MARK: - Helpers

    /// Four (or `count`) bytes at `offset` as ASCII; empty when out of bounds.
    static func ascii(_ bytes: [UInt8], _ offset: Int, _ count: Int) -> String {
        guard offset >= 0, count >= 0, offset + count <= bytes.count else { return "" }
        return String(decoding: bytes[offset ..< offset + count], as: UTF8.self)
    }

    /// Whether the four bytes at `offset` are printable ASCII (a chunk id).
    static func isPrintableFourCC(_ bytes: [UInt8], _ offset: Int) -> Bool {
        guard offset >= 0, offset + 4 <= bytes.count else { return false }
        return bytes[offset ..< offset + 4].allSatisfy { (0x20 ... 0x7E).contains($0) }
    }
}
