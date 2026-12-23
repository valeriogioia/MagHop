// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import os

/// How a quality compresses a video. Original keeps the media as it is.
struct VideoCompression: Equatable, Sendable {
    /// The longest short side of the picture in pixels.
    var shortSide: Double
    /// The longest long side: 21:9 at the short side.
    var longSide: Double
    /// The average video bit rate of a full 16:9 picture at the short side.
    var bitRate: Double
    /// The bit rate of stereo sound.
    var audioBitRate: Int

    /// 720p: about 13 MB for a minute.
    static let small = VideoCompression(shortSide: 720, longSide: 1680, bitRate: 1_600_000, audioBitRate: 96_000)
    /// 1080p: about 33 MB for a minute.
    static let medium = VideoCompression(shortSide: 1080, longSide: 2520, bitRate: 4_200_000, audioBitRate: 128_000)
    /// The most frames in a second.
    static let frameRate = 30.0

    /// The compression of a quality; nil for Original.
    init?(_ quality: PhotoQuality) {
        switch quality {
        case .small: self = .small
        case .medium: self = .medium
        case .original: return nil
        }
    }

    /// Creates a compression.
    private init(shortSide: Double, longSide: Double, bitRate: Double, audioBitRate: Int) {
        self.shortSide = shortSide
        self.longSide = longSide
        self.bitRate = bitRate
        self.audioBitRate = audioBitRate
    }

    /// The factor that brings a picture inside the limits; 1 when it is there already.
    func scale(for size: CGSize) -> Double {
        let short = Double(min(size.width, size.height)), long = Double(max(size.width, size.height))
        guard short > 0 else { return 1 }
        return min(1, shortSide / short, longSide / long)
    }

    /// The compressed size of a picture, with even sides as the encoder needs.
    func size(for size: CGSize) -> (width: Int, height: Int) {
        let scale = scale(for: size)
        /// An even number of pixels, never fewer than the encoder takes.
        func side(_ length: CGFloat) -> Int { max(16, Int((Double(length) * scale / 2).rounded()) * 2) }
        return (side(size.width), side(size.height))
    }

    /// The video bit rate for a source: less for a small picture, and never more than it has.
    func videoBitRate(for size: CGSize, sourceBitRate: Double) -> Int {
        let target = self.size(for: size)
        let full = shortSide * shortSide * 16 / 9
        let share = min(1, Double(target.width * target.height) / full)
        let wanted = bitRate * max(0.1, share)
        return Int(sourceBitRate > 0 ? min(wanted, max(sourceBitRate, 100_000)) : wanted)
    }

    /// Of how many source frames one is kept: every second at 60 frames a second.
    static func frameStep(for frameRate: Double) -> Int {
        max(1, Int((frameRate / Self.frameRate - 0.1).rounded(.up)))
    }
}

/// Reports the share of a preparation that is done: from 0 to 1, never decreasing, and never
/// after `close()`.
final class VideoProgress: Sendable {
    /// The last reported share, or nil after the end.
    private let last = OSAllocatedUnfairLock<Double?>(initialState: 0)
    /// The receiver.
    private let report: @Sendable (Double) -> Void

    /// Creates a reporter.
    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    /// Reports `share`, in steps of one percent.
    func update(_ share: Double) {
        last.withLock { last in
            guard let previous = last, share.isFinite, share >= previous + 0.01 || (share >= 1 && previous < 1) else { return }
            last = min(1, share)
            report(min(1, share))
        }
    }

    /// Ends the reports.
    func close() {
        last.withLock { $0 = nil }
    }
}

/// Writes one shortened or compressed copy of a movie.
///
/// Small and Medium decode the picture and the sound and compress them with H.264 and AAC, which
/// every current player opens. Original copies the compressed media of the selected part. In
/// both cases captions, timed metadata and time codes are copied, and `MovieMetadata` carries
/// the rest over.
struct VideoTranscoding: Sendable {
    /// The working copy to read.
    let source: URL
    /// The part to keep; nil for all of it.
    let range: VideoRange?
    /// The quality.
    let quality: PhotoQuality
    /// The file to write.
    let target: URL

    /// The kinds of tracks that belong to the metadata: captions, chapters, timed metadata and
    /// time codes. A copy without them would lose something the source says.
    private static let metadataKinds: Set<AVMediaType> = [.subtitle, .closedCaption, .text, .metadata, .timecode]

    // MARK: - Unchanged sources

    /// Whether the source may be sent as it is at this quality: all of it is wanted, and its
    /// picture is not larger than the quality's.
    func fitsUnchanged() async throws -> Bool {
        guard range == nil, let compression = VideoCompression(quality) else { return false }
        guard let video = try await mainTrack(.video, in: VideoInspector.asset(for: source).load(.tracks)) else { return false }
        let (size, formats) = try await video.load(.naturalSize, .formatDescriptions)
        let common: Set<CMFormatDescription.MediaSubType> = [.h264, .hevc]
        return compression.scale(for: size) == 1 && formats.allSatisfy { common.contains($0.mediaSubType) }
    }

    /// Whether the source is not larger than its compressed copy would be.
    func isSmallEnough(_ facts: VideoFacts) async throws -> Bool {
        guard let compression = VideoCompression(quality), let duration = facts.duration,
              let video = try await mainTrack(.video, in: VideoInspector.asset(for: source).load(.tracks)) else { return false }
        let rate = compression.videoBitRate(for: try await video.load(.naturalSize), sourceBitRate: 0)
        return Double(facts.size) * 8 <= Double(rate + (facts.hasAudio ? compression.audioBitRate : 0)) * duration * 1.05
    }

    // MARK: - Writing

    /// Writes the copy.
    ///
    /// - Throws: `VideoPreparationError`, `CancellationError`, or an error of the system.
    func run(_ progress: VideoProgress) async throws {
        let movie = try MovieFile(contentsOf: source)
        let asset = VideoInspector.asset(for: source)
        let (duration, tracks) = try await asset.load(.duration, .tracks)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: target, fileType: movie.container == .quickTime ? .mov : .mp4)
        let start = range.map { CMTime(seconds: $0.start, preferredTimescale: 600) } ?? .zero
        let end = range.map { CMTime(seconds: $0.end, preferredTimescale: 600) } ?? duration
        if range != nil { reader.timeRange = CMTimeRange(start: start, end: end) }

        let first = start.seconds, length = max(0.001, (end - start).seconds)
        /// Reports how far the picture is; the rest is for finishing the file.
        let reportTime: @Sendable (Double) -> Void = { progress.update(($0 - first) / length * 0.98) }

        var pumps: [Pump] = []
        var trackIndexes: [Int] = []
        /// Connects a source track to a new track of the copy.
        func connect(_ track: AVAssetTrack, _ output: AVAssetReaderOutput, _ input: AVAssetWriterInput, step: Int = 1, isMain: Bool = false, shortestFirst: Double = 0) throws {
            let isMetadata = Self.metadataKinds.contains(track.mediaType)
            guard let index = movie.tracks.firstIndex(where: { $0.id == track.trackID }), reader.canAdd(output), writer.canAdd(input) else {
                throw isMetadata ? VideoPreparationError.metadataNotKept : .failed
            }
            trackIndexes.append(index)
            pumps.append(Pump(
                provider: reader.outputProvider(for: output), receiver: writer.inputReceiver(for: input), step: step,
                bounds: isMetadata && range != nil ? CMTimeRange(start: start, end: end) : nil,
                shortestFirst: shortestFirst, progress: isMain ? reportTime : nil
            ))
        }

        // A time code names its first frame, which a later start would make wrong.
        if start > .zero, tracks.contains(where: { $0.mediaType == .timecode }) { throw VideoPreparationError.metadataNotKept }
        guard let video = try await mainTrack(.video, in: tracks) else { throw VideoPreparationError.unsupported }
        var copies: [AVAssetTrack] = tracks
        var writtenVideo: AVAssetWriterInput?
        if let compression = VideoCompression(quality) {
            try await checkEmbeddedCaptions(of: asset, tracks: tracks)
            let compressed = try await compressedVideo(video, compression)
            let frameRate = Double(try await video.load(.nominalFrameRate))
            try connect(video, compressed.output, compressed.input, step: compressed.step, isMain: true, shortestFirst: range == nil ? 0 : 0.5 / max(1, frameRate))
            writtenVideo = compressed.input
            if tracks.contains(where: { $0.mediaType == .audio }) {
                guard let audio = try await mainTrack(.audio, in: tracks) else { throw VideoPreparationError.unsupported }
                let compressed = try await compressedAudio(audio, compression)
                try connect(audio, compressed.output, compressed.input)
            }
            copies = tracks.filter { Self.metadataKinds.contains($0.mediaType) }
        }
        for track in copies {
            let copy = try await copied(track)
            if track.trackID == video.trackID { writtenVideo = copy.input }
            if track.mediaType == .metadata, let writtenVideo, track.trackID != video.trackID {
                let type = AVAssetTrack.AssociationType.metadataReferent.rawValue
                if copy.input.canAddTrackAssociation(withTrackOf: writtenVideo, type: type) {
                    copy.input.addTrackAssociation(withTrackOf: writtenVideo, type: type)
                }
            }
            try connect(track, copy.output, copy.input, isMain: track.trackID == video.trackID)
        }

        do {
            try reader.start()
            try writer.start()
            writer.startSession(atSourceTime: start)
            try await withThrowingTaskGroup(of: Void.self) { group in
                for pump in pumps { group.addTask { try await pump.run() } }
                do {
                    try await group.waitForAll()
                } catch {
                    // Wakes the tracks that still wait for the reader or the writer.
                    reader.cancelReading()
                    writer.cancelWriting()
                    throw error
                }
            }
            try Task.checkCancellation()
            if reader.status == .failed { throw reader.error ?? VideoPreparationError.failed }
            writer.endSession(atSourceTime: end)
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? VideoPreparationError.failed }
        } catch {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }

        try MovieMetadata.transfer(from: movie, at: source, to: target, trackIndexes: trackIndexes)
        guard try MovieMetadata.isKept(from: movie, at: source, in: target, trackIndexes: trackIndexes),
              try await isTimedMetadataKept(of: asset, tracks: tracks, from: start, to: end) else { throw VideoPreparationError.metadataNotKept }
        progress.update(1)
    }

    /// The track a player shows or plays: the first one that is on and that this device decodes.
    private func mainTrack(_ kind: AVMediaType, in tracks: [AVAssetTrack]) async throws -> AVAssetTrack? {
        for track in tracks where track.mediaType == kind {
            let (isEnabled, isDecodable) = try await track.load(.isEnabled, .isDecodable)
            if isEnabled, isDecodable { return track }
        }
        return nil
    }

    /// Captions inside the picture data cannot be copied to a new picture.
    private func checkEmbeddedCaptions(of asset: AVURLAsset, tracks: [AVAssetTrack]) async throws {
        guard !tracks.contains(where: { $0.mediaType == .closedCaption }),
              let group = try await asset.loadMediaSelectionGroup(for: .legible) else { return }
        if group.options.contains(where: { $0.mediaType == .closedCaption }) { throw VideoPreparationError.metadataNotKept }
    }

    // MARK: - Tracks

    /// The color of standard video, which every player shows right.
    private static let standardColor: [String: String] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]

    /// The compressed picture, upright in the same way as the source.
    private func compressedVideo(
        _ track: AVAssetTrack, _ compression: VideoCompression
    ) async throws -> (output: AVAssetReaderOutput, input: AVAssetWriterInput, step: Int) {
        let (size, transform, rate, bitRate) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate
        )
        let timescale = try await track.load(.naturalTimeScale)
        let target = compression.size(for: size)
        let step = VideoCompression.frameStep(for: Double(rate))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: target.width, kCVPixelBufferHeightKey as String: target.height,
            AVVideoColorPropertiesKey: Self.standardColor,
        ])
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: target.width, AVVideoHeightKey: target.height,
            AVVideoColorPropertiesKey: Self.standardColor,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: compression.videoBitRate(for: size, sourceBitRate: Double(bitRate)),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoExpectedSourceFrameRateKey: max(1, Int((Double(rate) / Double(step)).rounded())),
            ] as [String: Any],
        ])
        var scaled = transform
        scaled.tx *= CGFloat(target.width) / max(1, size.width)
        scaled.ty *= CGFloat(target.height) / max(1, size.height)
        if transform.b != 0 || transform.c != 0 {
            // A quarter turn moves by the other side.
            scaled.tx = transform.tx * CGFloat(target.height) / max(1, size.height)
            scaled.ty = transform.ty * CGFloat(target.width) / max(1, size.width)
        }
        input.transform = scaled
        input.mediaTimeScale = timescale
        return (output, input, step)
    }

    /// The compressed sound, in mono or stereo.
    private func compressedAudio(
        _ track: AVAssetTrack, _ compression: VideoCompression
    ) async throws -> (output: AVAssetReaderOutput, input: AVAssetWriterInput) {
        let (formats, language) = try await track.load(.formatDescriptions, .extendedLanguageTag)
        let description = formats.first?.audioStreamBasicDescription
        // Only values the encoder always takes: others would end the app.
        let sampleRate = description?.mSampleRate == 44_100 ? 44_100 : 48_000
        let channels = description?.mChannelsPerFrame == 1 ? 1 : 2
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
        ])
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels == 1 ? 64_000 : compression.audioBitRate,
        ])
        input.extendedLanguageTag = language
        return (output, input)
    }

    /// A track whose samples are copied without decoding them.
    private func copied(_ track: AVAssetTrack) async throws -> (output: AVAssetReaderOutput, input: AVAssetWriterInput) {
        let (formats, transform, timescale, language) = try await track.load(
            .formatDescriptions, .preferredTransform, .naturalTimeScale, .extendedLanguageTag
        )
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let input = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: nil, sourceFormatHint: formats.first)
        if track.mediaType == .video { input.transform = transform }
        if track.mediaType != .audio { input.mediaTimeScale = timescale }
        input.extendedLanguageTag = language
        return (output, input)
    }

    // MARK: - Checks

    /// One caption or timed value: when it applies, and a digest of what it says.
    private struct TimedValue {
        /// Seconds from the start of the copy.
        var start: Double
        /// Seconds from the start of the copy.
        var end: Double
        /// The digest of its bytes.
        var digest: Int
    }

    /// Whether every caption and timed value of the selected part is in the copy, at its time.
    private func isTimedMetadataKept(
        of asset: AVURLAsset, tracks: [AVAssetTrack], from start: CMTime, to end: CMTime
    ) async throws -> Bool {
        let originals = tracks.filter { Self.metadataKinds.contains($0.mediaType) }
        guard !originals.isEmpty else { return true }
        let copy = VideoInspector.asset(for: target)
        let copies = try await copy.load(.tracks).filter { Self.metadataKinds.contains($0.mediaType) }
        guard copies.count == originals.count else { return false }
        let length = (end - start).seconds
        for (original, written) in zip(originals, copies) {
            let expected = try await timedValues(of: original, in: asset, from: start.seconds, length: length)
            let found = try await timedValues(of: written, in: copy, from: 0, length: length)
            // In order, each one in the copy. A sliver at a cut may be there or not.
            var remaining = found[...]
            for value in expected where value.end - value.start > 0.01 {
                guard let match = remaining.firstIndex(where: {
                    $0.digest == value.digest && abs($0.start - value.start) < 0.01 && abs($0.end - value.end) < 0.01
                }) else { return false }
                remaining = remaining[(match + 1)...]
            }
        }
        return true
    }

    /// The values of a track between `from` and `from + length`, without empty captions.
    private func timedValues(
        of track: AVAssetTrack, in asset: AVURLAsset, from: Double, length: Double
    ) async throws -> [TimedValue] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw VideoPreparationError.metadataNotKept }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        let isText = track.mediaType == .subtitle || track.mediaType == .text
        var values: [TimedValue] = []
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            sample.withUnsafeSampleBuffer { buffer in
                guard let data = try? buffer.dataBuffer?.dataBytes() else { return }
                var offset = 0
                for index in 0 ..< buffer.numSamples {
                    let size = buffer.sampleSize(at: index)
                    guard size > 0, offset + size <= data.count, let timing = try? buffer.sampleTimingInfo(at: index) else { return }
                    let bytes = data.dropFirst(offset).prefix(size)
                    offset += size
                    // A text sample starts with the length of its text.
                    if isText, bytes.prefix(2).allSatisfy({ $0 == 0 }) { continue }
                    let first = max(0, timing.presentationTimeStamp.seconds - from)
                    let last = min(length, (timing.presentationTimeStamp + timing.duration).seconds - from)
                    guard last > first else { continue }
                    var hasher = Hasher()
                    bytes.withUnsafeBytes { hasher.combine(bytes: $0) }
                    values.append(TimedValue(start: first, end: last, digest: hasher.finalize()))
                }
            }
        }
        return values
    }
}

/// Moves the samples of one track from the reader to the writer.
///
/// It is unchecked because the two ends are classes of the system that are not marked as
/// sendable: each pump is used by one task only.
private struct Pump: @unchecked Sendable {
    /// The end that reads.
    let provider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>
    /// The end that writes.
    let receiver: AVAssetWriterInput.SampleBufferReceiver
    /// Of how many samples one is kept.
    let step: Int
    /// The part outside which samples are cut, for captions and timed values: the writer would
    /// keep one that is already on at the start in full, and move all later ones. Nil to leave
    /// the samples as they are.
    let bounds: CMTimeRange?
    /// The shortest time the first frame may show, in seconds: a cut can leave a sliver of the
    /// frame before it, which some readers refuse. The next frame then takes its place.
    let shortestFirst: Double
    /// Told the time in seconds of each sample.
    let progress: (@Sendable (Double) -> Void)?

    /// Moves every sample.
    func run() async throws {
        var index = 0
        var following = try await provider.next()
        if shortestFirst > 0, let first = following, let second = try await provider.next() {
            let start = first.outputPresentationTimeStamp
            if (second.outputPresentationTimeStamp - start).seconds < shortestFirst {
                following = try second.withUnsafeSampleBuffer { buffer in
                    let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: start, decodeTimeStamp: .invalid)
                    nonisolated(unsafe) let copy = try CMSampleBuffer(copying: buffer, withNewTiming: [timing])
                    return CMReadySampleBuffer(unsafeBuffer: copy)
                }
            } else {
                try await receiver.append(first)
                index = 1
                following = second
            }
        }
        while let sample = following {
            try Task.checkCancellation()
            if index % step == 0, let sample = try cut(sample) {
                try await receiver.append(sample)
                progress?(sample.presentationTimeStamp.seconds)
            }
            index += 1
            following = try await provider.next()
        }
        receiver.finish()
    }

    /// The sample inside `bounds`, or nil when nothing of it is.
    private func cut(
        _ sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>
    ) throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent>? {
        guard let bounds else { return sample }
        return try sample.withUnsafeSampleBuffer { buffer in
            guard buffer.numSamples > 0 else { return sample }
            var isInside = false
            let timings = try buffer.sampleTimingInfos().map { timing in
                let whole = CMTimeRange(start: timing.presentationTimeStamp, duration: timing.duration)
                let part = whole.intersection(bounds)
                guard part.duration > .zero else {
                    return CMSampleTimingInfo(duration: .zero, presentationTimeStamp: max(bounds.start, whole.start), decodeTimeStamp: .invalid)
                }
                isInside = true
                return CMSampleTimingInfo(duration: part.duration, presentationTimeStamp: part.start, decodeTimeStamp: .invalid)
            }
            guard isInside else { return nil }
            nonisolated(unsafe) let copy = try CMSampleBuffer(copying: buffer, withNewTiming: timings)
            return CMReadySampleBuffer(unsafeBuffer: copy)
        }
    }
}
