// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@preconcurrency import AVFoundation
import Foundation

/// Turns the microphone's tapped buffers into mono Float samples at
/// `OpusVoiceCodec.sampleRate` and hands them on.
///
/// The tap block runs on Core Audio's realtime messenger queue, never on the main actor. It is
/// built here, in a nonisolated type, so that it does not inherit the main-actor isolation of
/// the recorder: a block formed inside a `@MainActor` method is main-actor isolated under
/// Swift 6, and the runtime traps (`dispatch_assert_queue`) when the audio queue calls it.
public final class VoiceTapRelay: @unchecked Sendable {
    /// The format of the tapped buffers.
    public let inputFormat: AVAudioFormat
    /// The converter from the input format to the codec format. It is used by one tap, one
    /// buffer at a time, which is why the type is `@unchecked Sendable`.
    private let converter: AVAudioConverter
    /// The codec's input format.
    private let output = OpusVoiceCodec.pcmFormat

    /// Creates a relay for buffers in `inputFormat`, or nil when that format cannot be tapped
    /// or converted (no sample rate, no channels, no converter).
    ///
    /// - Parameter inputFormat: The input node's output format, which the tap must use.
    public init?(inputFormat: AVAudioFormat) {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: OpusVoiceCodec.pcmFormat) else { return nil }
        converter.downmix = true
        self.inputFormat = inputFormat
        self.converter = converter
    }

    /// A tap block that converts each buffer and passes the samples to `deliver`, on the
    /// audio queue. Empty or unconvertible buffers are dropped.
    ///
    /// - Parameter deliver: Receives the converted samples; it must hop to its own actor.
    /// - Returns: The block to install on the input node.
    public func tapBlock(deliver: @escaping @Sendable ([Float]) -> Void) -> AVAudioNodeTapBlock {
        { [self] buffer, _ in
            guard let samples = convert(buffer), !samples.isEmpty else { return }
            deliver(samples)
        }
    }

    /// The samples of one tapped buffer, or nil when conversion fails.
    ///
    /// - Parameter buffer: A buffer in `inputFormat`.
    /// - Returns: Mono samples at the codec rate.
    public func convert(_ buffer: AVAudioPCMBuffer) -> [Float]? {
        guard buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return nil }
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var supplied = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let channel = converted.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
    }
}
