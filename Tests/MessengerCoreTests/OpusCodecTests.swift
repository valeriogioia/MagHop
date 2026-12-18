// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Opus voice codec")
struct OpusVoiceCodecTests {
    @Test("Speech-like audio encodes to Ogg Opus and decodes back with its length and energy")
    func roundTrip() throws {
        let seconds = 2.0
        let samples = (0 ..< Int(48_000 * seconds)).map { index -> Float in
            let time = Double(index) / 48_000
            return Float(0.4 * sin(2 * .pi * 220 * time) + 0.2 * sin(2 * .pi * 660 * time))
        }
        let note = try OpusVoiceCodec.encode(samples: samples)
        let stream = try OggOpusStream.read(note)
        #expect(stream.packets.count >= 100)
        #expect(abs(stream.duration - seconds) < 0.05)
        // About 3 KB per second at 24 kbit/s.
        #expect(note.count < 12_000)
        let decoded = try OpusVoiceCodec.decode(note)
        #expect(abs(Double(decoded.count) / 48_000 - seconds) < 0.05)
        let energy = decoded.dropFirst(4800).prefix(48_000).reduce(Float(0)) { $0 + $1 * $1 } / 48_000
        #expect(energy > 0.02)
        let wav = OpusVoiceCodec.wav(decoded)
        #expect(wav.count == 44 + decoded.count * 2)
        #expect(OpusVoiceCodec.levels(decoded, count: 30).count == 30)
        #expect(throws: OpusVoiceCodec.CodecError.unreadable) { try OpusVoiceCodec.decode(Data([1, 2, 3])) }
    }
}

@Suite("Voice notes from other LXMF clients")
struct ForeignVoiceNoteTests {
    /// The bytes of a fixture recorded with libopus (ffmpeg), one second of two tones.
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "ogg", subdirectory: "Fixtures/VoiceNotes"))
        return try Data(contentsOf: url)
    }

    @Test(
        "Ogg Opus with 10, 40 and 60 ms packets, an 8 kHz input and stereo decodes to one second of sound",
        arguments: [
            ("opus-60ms-mono", 2_880), ("opus-40ms-mono", 1_920), ("opus-10ms-mono", 480),
            ("opus-60ms-8khz", 2_880), ("opus-60ms-stereo", 2_880),
        ]
    )
    func decodesPacketDurations(name: String, packetSamples: Int) throws {
        let data = try Self.fixture(name)
        let stream = try OggOpusStream.read(data)
        #expect(Set(stream.packets.map(OggOpusStream.packetSamples)) == [packetSamples])
        #expect(ReceivedAttachments.audioUsability(mode: LXMFAudioMode.opusOgg, data: data).usability == .ready)
        let decoded = try OpusVoiceCodec.decode(data)
        #expect(abs(Double(decoded.count) / 48_000 - 1) < 0.03)
        let energy = decoded.dropFirst(4_800).prefix(24_000).reduce(Float(0)) { $0 + $1 * $1 } / 24_000
        #expect(energy > 0.005)
    }

    @Test("A stream that mixes 20 ms and 60 ms packets decodes in full")
    func decodesMixedDurations() throws {
        let short = try OggOpusStream.read(OpusVoiceCodec.encode(samples: [Float](repeating: 0.1, count: 48_000)))
        let long = try OggOpusStream.read(Self.fixture("opus-60ms-mono"))
        let packets = (short.packets.prefix(25) + long.packets.prefix(10)).map { ($0, OggOpusStream.packetSamples($0)!) }
        let note = OggOpusStream.write(packets: packets, preSkip: short.preSkip)
        let decoded = try OpusVoiceCodec.decode(note)
        #expect(abs(Double(decoded.count) / 48_000 - 1.1) < 0.03)
    }

    @Test("Opus packet durations come from the TOC byte; malformed packets give none")
    func packetSamplesFromTOC() {
        // SILK 60 ms, one frame (configuration 3, code 0).
        #expect(OggOpusStream.packetSamples(Data([3 << 3, 0])) == 2_880)
        // CELT 20 ms, two frames (configuration 31, code 1).
        #expect(OggOpusStream.packetSamples(Data([31 << 3 | 1])) == 1_920)
        // Hybrid 10 ms, code 3 with three frames.
        #expect(OggOpusStream.packetSamples(Data([12 << 3 | 3, 3])) == 1_440)
        // CELT 2.5 ms, one frame.
        #expect(OggOpusStream.packetSamples(Data([16 << 3])) == 120)
        #expect(OggOpusStream.packetSamples(Data()) == nil)
        #expect(OggOpusStream.packetSamples(Data([31 << 3 | 3])) == nil)
        #expect(OggOpusStream.packetSamples(Data([31 << 3 | 3, 0])) == nil)
        // 60 ms frames, three of them: 180 ms is more than a packet may hold.
        #expect(OggOpusStream.packetSamples(Data([3 << 3 | 3, 3])) == nil)
    }

    @Test("Audio that can't play names its format")
    func unsupportedReasonNamesFormat() {
        #expect(VoiceNotePlayability.unsupportedReason(mode: LXMFAudioMode.codec2_700C)
            == "Voice note in an unsupported format (Codec2 700C).")
        #expect(VoiceNotePlayability.unsupportedReason(mode: LXMFAudioMode.opusPTT)
            == "Voice note in an unsupported format (Opus PTT).")
        #expect(VoiceNotePlayability.unsupportedReason(mode: 0x42) == "Voice note in an unsupported format (Audio mode 66).")
        #expect(VoiceNotePlayability.unsupportedReason(mode: LXMFAudioMode.opusOgg) == "This voice note is damaged and can’t play here.")
    }

    @Test("A voice note that couldn't play is a warning in the activity log")
    func failureLineIsClassified() throws {
        let line = "VOICE NOTE not played: Opus (mode 0x10) 6267 B: decode failed (conversionFailed)"
        let classification = try #require(ActivityClassifier.classify(line))
        #expect(classification.category == .messages)
        #expect(classification.severity == .warning)
    }
}
