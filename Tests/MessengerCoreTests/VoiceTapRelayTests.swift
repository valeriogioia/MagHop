// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@preconcurrency import AVFoundation
import Foundation
@testable import MessengerCore
import Testing

/// A buffer of a 440 Hz tone in `format`, `frames` long, the same on every channel.
private func toneBuffer(format: AVAudioFormat, frames: AVAudioFrameCount, offset: Int = 0) -> AVAudioPCMBuffer {
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for channel in 0 ..< Int(format.channelCount) {
        let data = buffer.floatChannelData![channel]
        for index in 0 ..< Int(frames) {
            data[index] = Float(0.4 * sin(2 * .pi * 440 * Double(offset + index) / format.sampleRate))
        }
    }
    return buffer
}

/// A typical iPhone microphone format that differs from the codec's: 44.1 kHz stereo.
private let hardwareFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false)!

@Suite("Voice tap relay")
struct VoiceTapRelayTests {
    @Test("A 44.1 kHz stereo input becomes 48 kHz mono samples")
    func convertsToCodecRate() throws {
        let relay = try #require(VoiceTapRelay(inputFormat: hardwareFormat))
        var total = 0
        for chunk in 0 ..< 10 {
            let samples = relay.convert(toneBuffer(format: hardwareFormat, frames: 4_410, offset: chunk * 4_410)) ?? []
            total += samples.count
        }
        // One second in; allow for the resampler's latency.
        #expect(abs(total - 48_000) < 1_000)
    }

    @Test("Empty buffers are dropped")
    func dropsEmptyBuffers() throws {
        let relay = try #require(VoiceTapRelay(inputFormat: hardwareFormat))
        let empty = AVAudioPCMBuffer(pcmFormat: hardwareFormat, frameCapacity: 16)!
        #expect(relay.convert(empty) == nil)
    }

    @Test("The tap block delivers samples when called off the main actor")
    func tapRunsOffMainActor() async throws {
        let relay = try #require(VoiceTapRelay(inputFormat: hardwareFormat))
        let buffer = toneBuffer(format: hardwareFormat, frames: 4_410)
        let time = AVAudioTime(sampleTime: 0, atRate: hardwareFormat.sampleRate)
        let count = await withCheckedContinuation { (continuation: CheckedContinuation<Int, Never>) in
            let tap = relay.tapBlock { samples in
                continuation.resume(returning: samples.count)
            }
            // Core Audio calls the tap on its own serial queue, never the main one.
            nonisolated(unsafe) let block = tap
            DispatchQueue(label: "test.realtime-messenger").async {
                block(buffer, time)
            }
        }
        #expect(count > 0)
    }
}
