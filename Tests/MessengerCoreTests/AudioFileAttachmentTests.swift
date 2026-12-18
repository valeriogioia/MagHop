// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
@testable import MessengerCore
import Testing

/// Bytes from ASCII text.
private func ascii(_ text: String) -> [UInt8] {
    Array(text.utf8)
}

/// A big-endian 32-bit value.
private func be32(_ value: Int) -> [UInt8] {
    [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
}

/// Minimal headers of every allowlisted container.
private enum Headers {
    static let wav = Data(ascii("RIFF") + [0x24, 0, 0, 0] + ascii("WAVE") + ascii("fmt ") + [16, 0, 0, 0] + [UInt8](repeating: 0, count: 16))
    static let aiff = Data(ascii("FORM") + be32(100) + ascii("AIFF") + ascii("COMM") + be32(18) + [UInt8](repeating: 0, count: 18))
    static let aifc = Data(ascii("FORM") + be32(100) + ascii("AIFC") + ascii("FVER") + be32(4) + [UInt8](repeating: 0, count: 4))
    static let caf = Data(ascii("caff") + [0, 1, 0, 0] + ascii("desc") + [UInt8](repeating: 0, count: 40))
    static let flac = Data(ascii("fLaC") + [0x80, 0, 0, 34] + [UInt8](repeating: 0, count: 34))
    static let m4a = Data(be32(24) + ascii("ftyp") + ascii("M4A ") + be32(0) + ascii("M4A ") + ascii("isom") + [UInt8](repeating: 0, count: 16))

    /// One MPEG-1 Layer III frame at 128 kbit/s and 44.1 kHz (417 bytes).
    static let mp3Frame: [UInt8] = [0xFF, 0xFB, 0x90, 0x00] + [UInt8](repeating: 0, count: 413)
    /// Three frames, no tag.
    static let mp3 = Data(mp3Frame + mp3Frame + mp3Frame)
    /// An ID3v2.4 tag of 20 bytes, then two frames.
    static let mp3WithTag = Data(ascii("ID3") + [4, 0, 0, 0, 0, 0, 20] + [UInt8](repeating: 0, count: 20) + mp3Frame + mp3Frame)

    /// An ADTS header: MPEG-4 AAC LC, 44.1 kHz, mono, no CRC, for a frame of `length` bytes.
    static func adtsHeader(length: Int, samplingIndex: UInt8 = 4, channels: UInt8 = 1, layer: UInt8 = 0) -> [UInt8] {
        [
            0xFF, 0xF1 | layer << 1,
            0x40 | samplingIndex << 2 | channels >> 2,
            (channels & 0x03) << 6 | UInt8(length >> 11 & 0x03),
            UInt8(length >> 3 & 0xFF),
            UInt8(length & 0x07) << 5 | 0x1F,
            0xFC,
        ]
    }

    /// One ADTS frame of 100 bytes.
    static let adtsFrame: [UInt8] = adtsHeader(length: 100) + [UInt8](repeating: 0, count: 93)
    /// Three frames.
    static let adts = Data(adtsFrame + adtsFrame + adtsFrame)

    static let all: [(Data, AudioFileContainer, String)] = [
        (wav, .wav, "a.wav"), (aiff, .aiff, "a.aiff"), (aifc, .aiff, "a.aifc"), (caf, .caf, "a.caf"),
        (flac, .flac, "a.flac"), (m4a, .mp4Audio, "a.m4a"), (mp3, .mp3, "a.mp3"), (mp3WithTag, .mp3, "a.mp3"),
        (adts, .adts, "a.aac"),
    ]
}

/// Files that are not audio.
private enum Impostors {
    static let machO = Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0, 0, 0x01] + [UInt8](repeating: 0, count: 64))
    static let elf = Data([0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0] + [UInt8](repeating: 0, count: 64))
    static let pe = Data(ascii("MZ") + [UInt8](repeating: 0x90, count: 126))
    static let zip = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0, 0, 0] + [UInt8](repeating: 0, count: 64))
    static let pdf = Data(ascii("%PDF-1.7\n%âãÏÓ\n1 0 obj\n<<>>\nendobj\n"))
    static let all: [Data] = [machO, elf, pe, zip, pdf]
}

@Suite("Audio file sniffer")
struct AudioFileSnifferTests {
    @Test("Recognizes every allowlisted container from its header")
    func validHeaders() {
        for (data, container, name) in Headers.all {
            #expect(AudioFileSniffer.sniff(data) == container, "\(name)")
            #expect(AudioFileSniffer.candidate(name: name, data: data) == container, "\(name)")
        }
    }

    @Test("The extension is a hint: a mismatch is not a candidate")
    func extensionMismatch() {
        #expect(AudioFileSniffer.candidate(name: "song.mp3", data: Headers.wav) == nil)
        #expect(AudioFileSniffer.candidate(name: "song.wav", data: Headers.mp3) == nil)
        #expect(AudioFileSniffer.candidate(name: "song.txt", data: Headers.wav) == nil)
        #expect(AudioFileSniffer.candidate(name: "song", data: Headers.wav) == nil)
        #expect(AudioFileSniffer.candidate(name: "SONG.WAV", data: Headers.wav) == .wav)
        #expect(AudioFileSniffer.hint(forName: "clip.aac") == .mp4Audio)
        // "aac" holds AAC in MP4 or raw ADTS; other audio extensions never hold ADTS.
        #expect(AudioFileSniffer.candidate(name: "clip.aac", data: Headers.m4a) == .mp4Audio)
        #expect(AudioFileSniffer.candidate(name: "clip.adts", data: Headers.adts) == .adts)
        #expect(AudioFileSniffer.candidate(name: "clip.m4a", data: Headers.adts) == nil)
        #expect(AudioFileSniffer.candidate(name: "clip.mp3", data: Headers.adts) == nil)
        #expect(AudioFileSniffer.candidate(name: "clip.aac", data: Headers.mp3) == nil)
    }

    @Test("Raw ADTS AAC needs a valid header, a complete frame and a matching second header")
    func adts() {
        // A single complete frame, and a frame with CRC (9-byte header).
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame)) == .adts)
        var crc = Headers.adtsFrame
        crc[1] = 0xF0
        #expect(AudioFileSniffer.sniff(Data(crc + crc)) == .adts)
        // Truncated: the header alone, or a frame cut short.
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame.prefix(6))) == nil)
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame.prefix(50))) == nil)
        // A frame length shorter than its header, or zero.
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsHeader(length: 7) + [UInt8](repeating: 0, count: 40))) == nil)
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsHeader(length: 0) + [UInt8](repeating: 0, count: 40))) == nil)
        // A frame length larger than the file.
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsHeader(length: 8000) + [UInt8](repeating: 0, count: 200))) == nil)
        // Reserved sampling indexes, channel configuration 0 and a nonzero layer.
        for index: UInt8 in [13, 14, 15] {
            let header = Headers.adtsHeader(length: 100, samplingIndex: index)
            #expect(AudioFileSniffer.sniff(Data(header + [UInt8](repeating: 0, count: 93))) == nil)
        }
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsHeader(length: 100, channels: 0) + [UInt8](repeating: 0, count: 93))) == nil)
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsHeader(length: 100, layer: 2) + [UInt8](repeating: 0, count: 93))) == nil)
        // Garbage, an executable or a different stream where the second header should be.
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame + [0x50, 0x4B, 0x03, 0x04] + [UInt8](repeating: 0, count: 100))) == nil)
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame) + Impostors.machO) == nil)
        let stereo = Headers.adtsHeader(length: 100, channels: 2) + [UInt8](repeating: 0, count: 93)
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame + stereo)) == nil)
        let otherRate = Headers.adtsHeader(length: 100, samplingIndex: 3) + [UInt8](repeating: 0, count: 93)
        #expect(AudioFileSniffer.sniff(Data(Headers.adtsFrame + otherRate)) == nil)
        // ADTS sync not at the start.
        #expect(AudioFileSniffer.sniff(Impostors.zip + Headers.adts) == nil)
    }

    @Test("Every truncation of a valid header is handled without crashing")
    func truncated() {
        for (data, _, _) in Headers.all {
            for length in 0 ..< data.count {
                _ = AudioFileSniffer.sniff(data.prefix(length))
                _ = AudioFileSniffer.sniff(data.suffix(length))
            }
        }
        // Too short for the fixed header part.
        #expect(AudioFileSniffer.sniff(Headers.wav.prefix(11)) == nil)
        #expect(AudioFileSniffer.sniff(Headers.flac.prefix(41)) == nil)
        #expect(AudioFileSniffer.sniff(Headers.caf.prefix(8)) == nil)
        // A frame cut short.
        #expect(AudioFileSniffer.sniff(Data(Headers.mp3Frame.prefix(200))) == nil)
    }

    @Test("Empty data is not audio")
    func empty() {
        #expect(AudioFileSniffer.sniff(Data()) == nil)
        #expect(AudioFileSniffer.candidate(name: "a.mp3", data: Data()) == nil)
    }

    @Test("Renamed executables, archives and documents are not audio")
    func renamedFiles() {
        for data in Impostors.all {
            #expect(AudioFileSniffer.sniff(data) == nil)
            for name in ["a.mp3", "a.wav", "a.m4a", "a.aiff", "a.caf", "a.flac", "a.aac"] {
                #expect(AudioFileSniffer.candidate(name: name, data: data) == nil)
            }
        }
    }

    @Test("Polyglot and look-alike attempts are rejected")
    func polyglots() {
        // RIFF holding AVI, not WAVE.
        #expect(AudioFileSniffer.sniff(Data(ascii("RIFF") + [0, 0, 0, 0] + ascii("AVI LIST") + [UInt8](repeating: 0, count: 16))) == nil)
        // Audio magic not at the start: a zip whose first entry is an MP3.
        #expect(AudioFileSniffer.sniff(Impostors.zip + Headers.mp3) == nil)
        // A PDF with a WAV appended.
        #expect(AudioFileSniffer.sniff(Impostors.pdf + Headers.wav) == nil)
        // An ID3 tag that claims more bytes than the file has.
        #expect(AudioFileSniffer.sniff(Data(ascii("ID3") + [3, 0, 0, 0x7F, 0x7F, 0x7F, 0x7F] + [UInt8](repeating: 0, count: 40))) == nil)
        // An ID3 tag with an invalid (non-syncsafe) size.
        #expect(AudioFileSniffer.sniff(Data(ascii("ID3") + [3, 0, 0, 0, 0, 0, 0x80]) + Headers.mp3) == nil)
        // An ID3 tag followed by an executable instead of frames.
        #expect(AudioFileSniffer.sniff(Data(ascii("ID3") + [4, 0, 0, 0, 0, 0, 0]) + Impostors.machO) == nil)
        // A frame sync followed by garbage where the next frame should start.
        #expect(AudioFileSniffer.sniff(Data(Headers.mp3Frame + [0x50, 0x4B, 0x03, 0x04] + [UInt8](repeating: 0, count: 500))) == nil)
        // Layer I and reserved headers.
        #expect(AudioFileSniffer.sniff(Data([0xFF, 0xFF, 0x90, 0x00] + [UInt8](repeating: 0, count: 600))) == nil)
        #expect(AudioFileSniffer.sniff(Data([0xFF, 0xFB, 0xF0, 0x00] + [UInt8](repeating: 0, count: 600))) == nil)
        // An MP4 with only video brands.
        #expect(AudioFileSniffer.sniff(Data(be32(16) + ascii("ftyp") + ascii("qt  ") + be32(0) + [UInt8](repeating: 0, count: 16))) == nil)
        // An 'ftyp' box larger than the file.
        #expect(AudioFileSniffer.sniff(Data(be32(4096) + ascii("ftyp") + ascii("M4A ") + be32(0))) == nil)
        // FLAC whose first block is not STREAMINFO.
        #expect(AudioFileSniffer.sniff(Data(ascii("fLaC") + [0x84, 0, 0, 34] + [UInt8](repeating: 0, count: 34))) == nil)
    }

    @Test("Random bytes never crash the sniffer")
    func randomBytes() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 2000 {
            let count = Int.random(in: 0 ... 64, using: &generator)
            var bytes = (0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) }
            // Seed some runs with a real magic so that the deeper checks run too.
            if let magic = [ascii("ID3"), [0xFF, 0xFB], [0xFF, 0xF1], ascii("RIFF"), ascii("FORM"), ascii("fLaC")].randomElement(), Bool.random() {
                bytes = magic + bytes
            }
            _ = AudioFileSniffer.sniff(Data(bytes))
        }
    }
}

/// Writes `seconds` of a tone with AVAudioFile and returns the file's bytes.
private func generatedAudio(
    extension fileExtension: String, settings: [String: Any], seconds: Double = 1, sampleRate: Double = 16_000, channels: AVAudioChannelCount = 1
) throws -> Data {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AudioFileTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("fixture." + fileExtension)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels))
    let frames = AVAudioFrameCount(seconds * sampleRate)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    for channel in 0 ..< Int(channels) {
        let samples = try #require(buffer.floatChannelData?[channel])
        for index in 0 ..< Int(frames) {
            samples[index] = Float(0.5 * sin(2 * Double.pi * 440 * Double(index) / sampleRate) * Double(index) / Double(frames))
        }
    }
    do {
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
    return try Data(contentsOf: url)
}

/// Linear PCM settings for WAV, AIFF or CAF.
private func pcmSettings(sampleRate: Double = 16_000, channels: Int = 1, bigEndian: Bool = false) -> [String: Any] {
    [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: bigEndian,
    ]
}

@Suite("Audio file validation")
struct AudioFileValidationTests {
    @Test("A generated WAV is playable, with its format and a waveform")
    func wavPlayable() async throws {
        let data = try generatedAudio(extension: "wav", settings: pcmSettings())
        let verdict = await AudioFileValidator.validate(name: "Tone.wav", data: data)
        let facts = try #require(verdict.facts)
        #expect(facts.container == .wav)
        #expect(abs(facts.duration - 1) < 0.01)
        #expect(facts.channels == 1)
        #expect(facts.sampleRate == 16_000)
        #expect(facts.size == data.count)
        #expect(facts.levels.count == VoiceWaveform.barCount)
        // The tone fades in: the last bar is the loudest.
        #expect(facts.levels.last == 1)
        #expect((facts.levels.first ?? 1) < 0.2)
    }

    @Test("A generated stereo CAF is playable")
    func cafPlayable() async throws {
        let data = try generatedAudio(extension: "caf", settings: pcmSettings(sampleRate: 44_100, channels: 2), seconds: 0.5, sampleRate: 44_100, channels: 2)
        let facts = try #require(await AudioFileValidator.validate(name: "Tone.caf", data: data).facts)
        #expect(facts.container == .caf)
        #expect(facts.channels == 2)
        #expect(abs(facts.duration - 0.5) < 0.01)
    }

    @Test("A generated AIFF is playable")
    func aiffPlayable() async throws {
        let data = try generatedAudio(extension: "aiff", settings: pcmSettings(bigEndian: true))
        #expect(await AudioFileValidator.validate(name: "Tone.aiff", data: data).facts?.container == .aiff)
    }

    @Test("A generated AAC in M4A is playable")
    func m4aPlayable() async throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1]
        let data = try generatedAudio(extension: "m4a", settings: settings, sampleRate: 44_100)
        let facts = try #require(await AudioFileValidator.validate(name: "Tone.m4a", data: data).facts)
        #expect(facts.container == .mp4Audio)
        #expect(abs(facts.duration - 1) < 0.1)
    }

    @Test("A generated raw ADTS AAC is playable; renamed to .m4a it is not")
    func adtsPlayable() async throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0, AVNumberOfChannelsKey: 1]
        let data = try generatedAudio(extension: "aac", settings: settings, sampleRate: 44_100)
        #expect(AudioFileSniffer.sniff(data) == .adts)
        let facts = try #require(await AudioFileValidator.validate(name: "Tone.aac", data: data).facts)
        #expect(facts.container == .adts)
        #expect(abs(facts.duration - 1) < 0.1)
        #expect(await AudioFileValidator.validate(name: "Tone.m4a", data: data) == .rejected(.notAudio))
        // Cut mid-stream: never a crash.
        _ = await AudioFileValidator.validate(name: "Tone.aac", data: data.prefix(data.count / 2))
    }

    @Test("A real file under the wrong extension is not playable")
    func renamedAudio() async throws {
        let data = try generatedAudio(extension: "wav", settings: pcmSettings())
        #expect(await AudioFileValidator.validate(name: "Tone.mp3", data: data) == .rejected(.notAudio))
    }

    @Test("Fake, empty, missing and executable files are rejected")
    func fakes() async {
        #expect(await AudioFileValidator.validate(name: "a.wav", data: nil) == .rejected(.missing))
        #expect(await AudioFileValidator.validate(name: "a.wav", data: Data()) == .rejected(.size))
        for data in Impostors.all {
            #expect(await AudioFileValidator.validate(name: "a.wav", data: data) == .rejected(.notAudio))
        }
        // Right magic, nothing decodable behind it.
        let header = Data(ascii("RIFF") + [0xFF, 0xFF, 0, 0] + ascii("WAVE") + ascii("junk")) + Impostors.machO
        #expect(await AudioFileValidator.validate(name: "a.wav", data: header).facts == nil)
        #expect(await AudioFileValidator.validate(name: "a.flac", data: Headers.flac).facts == nil)
        #expect(await AudioFileValidator.validate(name: "a.caf", data: Headers.caf).facts == nil)
    }

    @Test("Truncated audio never crashes the check")
    func truncatedAudio() async throws {
        let data = try generatedAudio(extension: "wav", settings: pcmSettings())
        for length in [1, 12, 44, 100, data.count / 2] {
            let verdict = await AudioFileValidator.validate(name: "Tone.wav", data: data.prefix(length))
            if let facts = verdict.facts {
                #expect(facts.duration <= 1)
            }
        }
    }

    @Test("Limits on duration, channels and sample rate")
    func limits() {
        #expect(AudioFileLimits.rejection(duration: 60, channels: 2, sampleRate: 44_100) == nil)
        #expect(AudioFileLimits.rejection(duration: 1800, channels: 1, sampleRate: 8000) == nil)
        #expect(AudioFileLimits.rejection(duration: 1800.5, channels: 1, sampleRate: 48_000) == .tooLong)
        #expect(AudioFileLimits.rejection(duration: 0, channels: 1, sampleRate: 48_000) == .empty)
        #expect(AudioFileLimits.rejection(duration: .nan, channels: 1, sampleRate: 48_000) == .empty)
        #expect(AudioFileLimits.rejection(duration: 10, channels: 0, sampleRate: 48_000) == .channels)
        #expect(AudioFileLimits.rejection(duration: 10, channels: 9, sampleRate: 48_000) == .channels)
        #expect(AudioFileLimits.rejection(duration: 10, channels: 2, sampleRate: 4000) == .sampleRate)
        #expect(AudioFileLimits.rejection(duration: 10, channels: 2, sampleRate: 384_000) == .sampleRate)
        #expect(AudioFileLimits.rejection(duration: 10, channels: 2, sampleRate: .infinity) == .sampleRate)
    }
}

@Suite("Audio file bubble")
struct AudioFileBubbleTests {
    private let facts = AudioFileFacts(container: .mp3, duration: 5, channels: 2, sampleRate: 44_100, size: 1000, levels: [0.5])

    @Test("A file that fails the check falls back to the file row")
    func fallback() {
        let file = StoredAttachment(kind: .file, name: "Song.mp3", size: 1000)
        #expect(AudioFileBubbleState.decide(file, verdict: nil) == .checking)
        #expect(AudioFileBubbleState.decide(file, verdict: .playable(facts)) == .player(facts))
        for rejection in [AudioFileRejection.notAudio, .unreadable, .tracks, .tooLong, .channels, .sampleRate, .size, .missing] {
            #expect(AudioFileBubbleState.decide(file, verdict: .rejected(rejection)) == .fileRow)
        }
    }

    @Test("Only audio-named files that are still on the device become players")
    func candidates() {
        #expect(AudioFileBubbleState.decide(StoredAttachment(kind: .file, name: "Report.pdf", size: 10), verdict: .playable(facts)) == .fileRow)
        #expect(AudioFileBubbleState.decide(StoredAttachment(kind: .file, name: "Song.mp3", size: 10, isRemoved: true), verdict: nil) == .fileRow)
        #expect(AudioFileBubbleState.decide(StoredAttachment(kind: .audio, name: "Voice note.ogg", size: 10), verdict: nil) == .fileRow)
        #expect(AudioFileBubbleState.decide(StoredAttachment(kind: .image, name: "Photo.mp3", size: 10), verdict: nil) == .fileRow)
    }

    @Test("VoiceOver and secondary text")
    func text() {
        #expect(AudioFileText.controlLabel(name: "Song.mp3", size: 87_000, duration: 65, isPlaying: false) == "Play, audio file, Song.mp3, 87 KB, 1 minute 5 seconds")
        #expect(AudioFileText.controlLabel(name: "Song.mp3", size: 500, duration: nil, isPlaying: true) == "Pause, audio file, Song.mp3, 500 B")
        #expect(AudioFileText.detail(name: "Song.mp3", size: 524_288) == "Song.mp3 · 524 KB")
        #expect(AudioFileText.logDetail(container: .flac, size: 12) == "FLAC file 12 B")
    }
}
