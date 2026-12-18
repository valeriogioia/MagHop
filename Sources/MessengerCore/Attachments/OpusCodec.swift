// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@preconcurrency import AVFoundation
import Foundation

/// Encodes recorded speech to Ogg Opus voice notes (`LXMFAudioMode.opusOgg`, as other LXMF
/// clients send them by default) and decodes them for playback, with the system's Opus codec
/// (`AVAudioConverter`). The container is `OggOpusStream`.
public enum OpusVoiceCodec {
    /// Why audio could not be encoded or decoded.
    public enum CodecError: Error, Equatable, Sendable {
        /// The system has no Opus converter for these formats.
        case unavailable
        /// The converter failed.
        case conversionFailed
        /// The bytes are not a usable Ogg Opus stream.
        case unreadable
    }

    /// The sample rate of the codec (Opus always runs at 48 kHz internally).
    public static let sampleRate = 48_000.0
    /// Samples per Opus packet: 20 ms frames.
    public static let samplesPerPacket: UInt32 = 960
    /// Encoder bit rate for voice: 24 kbit/s, about 3 KB per second.
    public static let bitRate = 24_000
    /// The encoder delay written as the Ogg pre-skip (RFC 7845 recommends the encoder's lookahead).
    public static let preSkip = 312

    /// The mono float PCM format the codec reads and writes.
    public static var pcmFormat: AVAudioFormat {
        AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
    }

    /// The compressed Opus format.
    ///
    /// - Parameters:
    ///   - channels: The channel count.
    ///   - framesPerPacket: Samples per packet at 48 kHz; 0 when packets vary in duration.
    ///     The system decoder rejects every packet whose duration differs from a non-zero value.
    static func opusFormat(channels: UInt32 = 1, framesPerPacket: UInt32 = samplesPerPacket) -> AVAudioFormat? {
        var description = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: framesPerPacket, mBytesPerFrame: 0, mChannelsPerFrame: channels, mBitsPerChannel: 0, mReserved: 0
        )
        return AVAudioFormat(streamDescription: &description)
    }

    /// Encodes mono 48 kHz float samples to an Ogg Opus voice note.
    public static func encode(samples: [Float]) throws(CodecError) -> Data {
        guard let opus = opusFormat(), let converter = AVAudioConverter(from: pcmFormat, to: opus) else { throw .unavailable }
        converter.bitRate = bitRate
        let chunk = AVAudioFrameCount(samplesPerPacket) * 50
        var offset = 0
        var finished = false
        var packets: [(data: Data, samples: Int)] = []
        let maximumPacketSize = max(converter.maximumOutputPacketSize, 1500)
        while !finished {
            let output = AVAudioCompressedBuffer(format: opus, packetCapacity: 64, maximumPacketSize: maximumPacketSize)
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                guard offset < samples.count else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                let count = min(Int(chunk), samples.count - offset)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(count)) else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                buffer.frameLength = AVAudioFrameCount(count)
                // Copy the cursor so the inner closure captures a constant: Xcode 26 SDKs reject a captured `var` here.
                let start = offset
                samples.withUnsafeBufferPointer { source in
                    buffer.floatChannelData![0].update(from: source.baseAddress! + start, count: count)
                }
                offset += count
                inputStatus.pointee = .haveData
                return buffer
            }
            if status == .error { throw .conversionFailed }
            if let descriptions = output.packetDescriptions {
                for index in 0 ..< Int(output.packetCount) {
                    let description = descriptions[index]
                    let start = output.data.advanced(by: Int(description.mStartOffset))
                    packets.append((Data(bytes: start, count: Int(description.mDataByteSize)), Int(samplesPerPacket)))
                }
            }
            finished = status == .endOfStream || (status == .haveData && output.packetCount == 0 && offset >= samples.count)
        }
        guard !packets.isEmpty else { throw .conversionFailed }
        return OggOpusStream.write(packets: packets, channels: 1, preSkip: preSkip, inputSampleRate: Int(sampleRate))
    }

    /// Decodes an Ogg Opus voice note to mono 48 kHz float samples, without the pre-skip.
    /// Stereo is mixed down to mono.
    ///
    /// Packets may last 2.5 to 120 ms: this app writes 20 ms packets, other LXMF clients
    /// often 60 ms. The decoder is told the packet duration when every packet has the same
    /// one, and to read each packet's own duration otherwise.
    public static func decode(_ data: Data) throws(CodecError) -> [Float] {
        guard let stream = try? OggOpusStream.read(data), !stream.packets.isEmpty, (1 ... 2).contains(stream.channels) else {
            throw .unreadable
        }
        let packetSamples = stream.packets.map(OggOpusStream.packetSamples)
        let durations = Set(packetSamples)
        let framesPerPacket = durations.count == 1 ? UInt32(durations.first.flatMap { $0 } ?? 0) : 0
        guard let opus = opusFormat(channels: UInt32(stream.channels), framesPerPacket: framesPerPacket),
              let output = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(stream.channels), interleaved: false
              ),
              let converter = AVAudioConverter(from: opus, to: output) else { throw .unavailable }
        var samples: [Float] = []
        var index = 0
        let maximumPacket = stream.packets.map(\.count).max() ?? 1
        while true {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(samplesPerPacket) * 50) else {
                throw .conversionFailed
            }
            var error: NSError?
            let status = converter.convert(to: pcm, error: &error) { _, inputStatus in
                guard index < stream.packets.count else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                let packet = stream.packets[index]
                let variableFrames = framesPerPacket == 0 ? UInt32(packetSamples[index] ?? 0) : 0
                index += 1
                let buffer = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: max(maximumPacket, 1))
                packet.withUnsafeBytes { raw in
                    if let base = raw.baseAddress {
                        buffer.data.copyMemory(from: base, byteCount: packet.count)
                    }
                }
                buffer.packetDescriptions?.pointee = AudioStreamPacketDescription(
                    mStartOffset: 0, mVariableFramesInPacket: variableFrames, mDataByteSize: UInt32(packet.count)
                )
                buffer.packetCount = 1
                buffer.byteLength = UInt32(packet.count)
                inputStatus.pointee = .haveData
                return buffer
            }
            if status == .error { throw .conversionFailed }
            if let channels = pcm.floatChannelData, pcm.frameLength > 0 {
                let left = UnsafeBufferPointer(start: channels[0], count: Int(pcm.frameLength))
                if stream.channels == 2 {
                    let right = UnsafeBufferPointer(start: channels[1], count: Int(pcm.frameLength))
                    samples.append(contentsOf: zip(left, right).map { ($0 + $1) / 2 })
                } else {
                    samples.append(contentsOf: left)
                }
            }
            if status == .endOfStream || (pcm.frameLength == 0 && index >= stream.packets.count) { break }
        }
        let skip = min(stream.preSkip, samples.count)
        var result = Array(samples.dropFirst(skip))
        let expected = Int(stream.duration * sampleRate)
        if expected > 0, result.count > expected { result.removeLast(result.count - expected) }
        return result
    }

    /// A 16-bit mono WAV file of the samples, for `AVAudioPlayer`.
    public static func wav(_ samples: [Float], sampleRate: Int = 48_000) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = samples.count * 2
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(bytes))
        data.reserveCapacity(data.count + bytes)
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * 32_767))
        }
        return data
    }

    /// Peak levels of `count` equal slices of the samples, from 0 to 1, for a waveform.
    public static func levels(_ samples: [Float], count: Int) -> [Float] {
        guard count > 0, !samples.isEmpty else { return Array(repeating: 0, count: max(0, count)) }
        let slice = max(1, samples.count / count)
        return (0 ..< count).map { index in
            let start = min(index * slice, samples.count)
            let end = min(start + slice, samples.count)
            guard start < end else { return 0 }
            return min(1, samples[start ..< end].reduce(0) { max($0, abs($1)) })
        }
    }
}
