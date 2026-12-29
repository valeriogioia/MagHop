// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import os

/// How Small and Medium compress a video. A shortened Original has `PictureSettings` near its
/// source instead.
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
/// The picture and the sound are always decoded and compressed again, also for a part of the
/// Original: a copy of compressed media would have to start at the key frame before the part, and
/// would hide the pictures in between instead of leaving them out. Captions and timed metadata
/// are cut to the part, and `MovieMetadata` carries the rest over.
struct VideoTranscoding: Sendable {
    /// The working copy to read.
    let source: URL
    /// The part to keep; nil for all of it.
    let range: VideoRange?
    /// The quality.
    let quality: PhotoQuality
    /// The file to write.
    let target: URL
    /// Whether the metadata of the source is left out: only captions are copied then, and the
    /// result still has to go through `MovieCleaner`.
    var removesMetadata = false
    /// After how many seconds in which no sample moves the work counts as stuck; it is four times
    /// as long before the first picture.
    var stallLimit = 30.0
    /// How long after a stop or a cancellation the next job may start, whatever this one does.
    var grace = 4.0
    /// Called before each read of a track; tests hold a reader here.
    var willRead: (@Sendable () -> Void)?
    /// Called whenever a track is about to append, with its kind; tests hold it here.
    var willAppend: (@Sendable (AVMediaType) -> Void)?
    /// Told why technical tracks are left out of the copy.
    var note: (@Sendable (VideoCheckFailure) -> Void)?

    /// How long a job that ends early waits for the running reads and appends.
    private static let callLimit = 2.0

    /// The kinds of tracks that belong to the metadata: captions, chapters, timed metadata and
    /// time codes. A copy without them would lose something the source says.
    private static let metadataKinds: Set<AVMediaType> = [.subtitle, .closedCaption, .text, .metadata, .timecode]

    /// The kinds a camera or an editor adds for its own use, such as how the phone was held or where
    /// faces were. The date and the place are in the metadata of the movie. So one of these that
    /// cannot be copied is left out, and never stops a video.
    private static let technicalKinds: Set<AVMediaType> = [.metadata, .timecode]

    /// The handlers of the technical tracks.
    private static let technicalHandlers: Set<String> = ["meta", "tmcd"]

    /// The handlers of these tracks in the file.
    private static let metadataHandlers: Set<String> = ["sbtl", "subt", "clcp", "text", "meta", "tmcd"]

    /// The tracks that are copied as they are. Without metadata only the captions.
    ///
    /// A track without any sample is left out: it says nothing, and the writer refuses it.
    ///
    /// - Parameters:
    ///   - keepsTechnical: Whether the technical tracks are copied too.
    ///   - start: Where the part starts.
    private func carriedTracks(
        of movie: MovieFile, in tracks: [AVAssetTrack], keepsTechnical: Bool, from start: CMTime
    ) async throws -> [AVAssetTrack] {
        let empty = Set(movie.tracks.filter(\.isEmpty).map(\.id))
        let carried = tracks.filter { Self.metadataKinds.contains($0.mediaType) && !empty.contains($0.trackID) }
        guard !removesMetadata else {
            let chapters = movie.chapterTracks
            return carried.filter { !Self.technicalKinds.contains($0.mediaType) && !chapters.contains($0.trackID) }
        }
        var result: [AVAssetTrack] = []
        for track in carried {
            if Self.technicalKinds.contains(track.mediaType) {
                if !keepsTechnical, try await !isOnlyPlace(track, of: movie) { continue }
                // A time code names its first frame, which a later start would make wrong.
                if track.mediaType == .timecode, start > .zero {
                    note?(VideoCheckFailure(check: .timeCodeMoved, track: track.mediaType.rawValue))
                    continue
                }
            }
            result.append(track)
        }
        return result
    }

    /// Whether a timed metadata track has the place, and the metadata of the movie has none. Some
    /// cameras record a route that way. The draft says that the place is kept, so it must be.
    private func isOnlyPlace(_ track: AVAssetTrack, of movie: MovieFile) async throws -> Bool {
        let names = try await track.load(.formatDescriptions).flatMap { CMMetadataFormatDescriptionGetIdentifiers($0) as? [String] ?? [] }
        guard track.mediaType == .metadata, names.contains(where: { $0.lowercased().contains("location") }) else { return false }
        let details = Data(movie.metadata.flatMap { movie.movie[$0.range] })
        let places = [Data("ISO6709".utf8), Data("loci".utf8), Data([0xA9]) + Data("xyz".utf8)]
        return !places.contains { details.range(of: $0) != nil }
    }

    /// The tracks of the file that must be among them: captions and chapters.
    private func requiredTracks(of movie: MovieFile) -> [MovieFile.Track] {
        let tracks = movie.tracks.filter { !$0.isEmpty }
        guard removesMetadata else {
            return tracks.filter { Self.metadataHandlers.contains($0.handler) && !Self.technicalHandlers.contains($0.handler) }
        }
        let chapters = movie.chapterTracks
        return tracks.filter { MovieCleaner.captionHandlers.contains($0.handler) && !chapters.contains($0.id) }
    }

    // MARK: - Unchanged sources

    /// Whether the source may be sent as it is at this quality: all of it is wanted, and its
    /// picture is not larger than the quality's.
    func fitsUnchanged() async throws -> Bool {
        guard range == nil, let compression = VideoCompression(quality) else { return false }
        guard let video = try await VideoInspector.mainTrack(.video, in: VideoInspector.asset(for: source).load(.tracks)) else { return false }
        let (size, formats) = try await video.load(.naturalSize, .formatDescriptions)
        let common: Set<CMFormatDescription.MediaSubType> = [.h264, .hevc]
        return compression.scale(for: size) == 1 && formats.allSatisfy { common.contains($0.mediaSubType) }
    }

    /// Whether the source is not larger than its compressed copy would be.
    func isSmallEnough(_ facts: VideoFacts) async throws -> Bool {
        guard let compression = VideoCompression(quality), let duration = facts.duration,
              let video = try await VideoInspector.mainTrack(.video, in: VideoInspector.asset(for: source).load(.tracks)) else { return false }
        let rate = compression.videoBitRate(for: try await video.load(.naturalSize), sourceBitRate: 0)
        return Double(facts.size) * 8 <= Double(rate + (facts.hasAudio ? compression.audioBitRate : 0)) * duration * 1.05
    }

    // MARK: - Writing

    /// Writes the copy, on threads of its own, and gives up when nothing moves any more.
    ///
    /// When it fails with technical tracks, it is written once more without them.
    ///
    /// - Throws: `VideoCheckFailure`, `VideoPreparationError`, `CancellationError`, or an error of
    ///   the system.
    func run(_ progress: VideoProgress) async throws {
        do {
            try await run(progress, keepsTechnical: true)
        } catch {
            let hasTechnical = try !removesMetadata && MovieFile(contentsOf: source).tracks.contains { Self.technicalHandlers.contains($0.handler) }
            guard hasTechnical, Self.mayBeTechnical(error) else { throw error }
            try? FileManager.default.removeItem(at: target)
            try await run(progress, keepsTechnical: false)
            note?(error as? VideoCheckFailure ?? VideoCheckFailure(check: .trackNotCopied, track: "system"))
        }
    }

    /// Whether another attempt without the technical tracks may end better: not when the work was
    /// stopped, the storage is full, or something else of the source is the reason.
    private static func mayBeTechnical(_ error: any Error) -> Bool {
        if let failure = error as? VideoCheckFailure, failure.error == .unsupported || failure.check == .embeddedCaptions { return false }
        let reason = VideoPreparer.failure(error)
        return reason as? VideoPreparationError == .failed || reason as? VideoPreparationError == .metadataNotKept
    }

    /// Writes the copy, once.
    private func run(_ progress: VideoProgress, keepsTechnical: Bool) async throws {
        let activity = MediaActivity()
        try await withStallLimit(seconds: stallLimit, grace: grace, activity: activity) {
            try await write(progress, activity, keepsTechnical: keepsTechnical)
        }
    }

    /// Writes the copy.
    private func write(_ progress: VideoProgress, _ activity: MediaActivity, keepsTechnical: Bool) async throws {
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
        func connect(
            _ track: AVAssetTrack, _ output: AVAssetReaderOutput, _ input: AVAssetWriterInput, step: Int = 1, isMain: Bool = false,
            shortestFirst: Double = 0
        ) throws {
            let isMetadata = Self.metadataKinds.contains(track.mediaType)
            guard let index = movie.tracks.firstIndex(where: { $0.id == track.trackID }), reader.canAdd(output), writer.canAdd(input) else {
                throw VideoCheckFailure(check: .trackNotCopied, track: track.mediaType.rawValue, error: isMetadata ? .metadataNotKept : .failed)
            }
            trackIndexes.append(index)
            pumps.append(Pump(
                provider: reader.outputProvider(for: output), receiver: writer.inputReceiver(for: input), writer: writer,
                kind: track.mediaType, step: step,
                bounds: isMetadata ? CMTimeRange(start: start, end: end) : nil,
                shortestFirst: shortestFirst, progress: isMain ? reportTime : nil, activity: activity,
                willRead: willRead, willAppend: willAppend
            ))
        }

        // Every track with captions must be one that the system can copy.
        let carried = try await carriedTracks(of: movie, in: tracks, keepsTechnical: keepsTechnical, from: start)
        if let missing = requiredTracks(of: movie).first(where: { track in !carried.contains { $0.trackID == track.id } }) {
            throw VideoCheckFailure(check: .trackNotSeen, track: missing.name)
        }
        // The captions are copied byte for byte: they must not be metadata by another name.
        if removesMetadata, !carried.isEmpty, (try? MovieCleaner.haveOwnMedia(carried.map(\.trackID), in: movie)) != true {
            throw VideoCheckFailure(check: .mediaPlaces, error: .metadataNotRemoved)
        }
        guard let video = try await VideoInspector.mainTrack(.video, in: tracks) else { throw VideoCheckFailure(check: .noPicture, error: .unsupported) }
        try await checkEmbeddedCaptions(of: asset, tracks: tracks)
        let settings = try await pictureSettings(for: video)
        let picture = try await compressedVideo(video, settings)
        try connect(
            video, picture.output, picture.input, step: settings.step, isMain: true,
            shortestFirst: range == nil ? 0 : 0.5 * Double(settings.step) / settings.frameRate
        )
        for track in try await soundTracks(in: tracks) {
            let sound = try await compressedAudio(track)
            try connect(track, sound.output, sound.input)
        }
        for track in carried {
            let copy = try await copied(track)
            let type = AVAssetTrack.AssociationType.metadataReferent.rawValue
            let describesPicture = try await track.loadAssociatedTracks(ofType: .metadataReferent).contains { $0.trackID == video.trackID }
            if describesPicture, copy.input.canAddTrackAssociation(withTrackOf: picture.input, type: type) {
                copy.input.addTrackAssociation(withTrackOf: picture.input, type: type)
            }
            try connect(track, copy.output, copy.input)
        }

        do {
            try reader.start()
            // Given up meanwhile: nothing may appear at the target any more.
            try Task.checkCancellation()
            try writer.start()
            writer.startSession(atSourceTime: start)
            try await withThrowingTaskGroup(of: Void.self) { group in
                // A track that waits for the reader blocks its thread, so each has its own.
                for pump in pumps { group.addTask(executorPreference: MediaThread()) { try await pump.run() } }
                // Throws as soon as the preparation is cancelled. A track that waits for the
                // reader does not notice that itself.
                group.addTask { while true { try await Task.sleep(for: .seconds(3600)) } }
                do {
                    for _ in pumps { try await group.next() }
                } catch {
                    // The reader is cancelled only between two reads: a read at that moment could
                    // wait for ever. The writer is cancelled only between two appends: one at that
                    // moment ends the app. If one does not end, its track ends when it returns, and
                    // the two are cancelled below.
                    group.cancelAll()
                    let isQuiet = await activity.close(seconds: Self.callLimit)
                    if isQuiet.reader { reader.cancelReading() }
                    if isQuiet.writer { writer.cancelWriting() }
                    throw error
                }
                group.cancelAll()
            }
            try Task.checkCancellation()
            if reader.status == .failed { throw reader.error ?? VideoPreparationError.failed }
            writer.endSession(atSourceTime: end)
            activity.step()
            await writer.finishWriting()
            activity.step()
            guard writer.status == .completed else { throw writer.error ?? VideoPreparationError.failed }
            try Task.checkCancellation()
        } catch {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }

        let isPart = range != nil
        try MovieMetadata.transfer(from: movie, at: source, to: target, trackIndexes: trackIndexes, isPart: isPart, removes: removesMetadata)
        try MovieMetadata.check(
            from: movie, at: source, in: target, trackIndexes: trackIndexes, isPart: isPart, length: length, removes: removesMetadata
        )
        try await checkTimedMetadata(of: asset, originals: carried, from: start, to: end, activity)
        progress.update(1)
    }

    /// The sound to keep: what a player plays, and for Original every other track that this
    /// device decodes, such as another language.
    private func soundTracks(in tracks: [AVAssetTrack]) async throws -> [AVAssetTrack] {
        let sounds = tracks.filter { $0.mediaType == .audio }
        guard !sounds.isEmpty else { return [] }
        guard let main = try await VideoInspector.mainTrack(.audio, in: tracks) else { throw VideoCheckFailure(check: .noSound, error: .unsupported) }
        guard quality == .original else { return [main] }
        var result: [AVAssetTrack] = []
        for track in sounds where try await track.load(.isDecodable) { result.append(track) }
        return result
    }

    /// Captions inside the picture data cannot be copied to a new picture.
    private func checkEmbeddedCaptions(of asset: AVURLAsset, tracks: [AVAssetTrack]) async throws {
        guard !tracks.contains(where: { $0.mediaType == .closedCaption }),
              let group = try await asset.loadMediaSelectionGroup(for: .legible) else { return }
        if group.options.contains(where: { $0.mediaType == .closedCaption }) { throw VideoCheckFailure(check: .embeddedCaptions) }
    }

    // MARK: - Tracks

    /// How the picture is compressed.
    private struct PictureSettings {
        /// The stored width.
        var width: Int
        /// The stored height.
        var height: Int
        /// The average bit rate.
        var bitRate: Int
        /// The frames in a second of the source.
        var frameRate: Double
        /// Of how many source frames one is kept.
        var step: Int
        /// Whether it has 10 bits for each color, with HEVC.
        var isDeep: Bool
        /// Whether HEVC is used instead of H.264.
        var usesHEVC: Bool
        /// The color of the pictures.
        var color: [String: String]
    }

    /// The color of standard video, which every player shows right.
    private static let standardColor = color(
        AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_709_2
    )

    /// The other colors that a shortened Original keeps. Any other one becomes standard color: the
    /// encoder ends the app for a value it does not know, and the values come from the file.
    private static let keptColors = [
        color(AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoYCbCrMatrix_ITU_R_2020),
        color(AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_SMPTE_ST_2084_PQ, AVVideoYCbCrMatrix_ITU_R_2020),
        color(AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_2020),
        color(AVVideoColorPrimaries_P3_D65, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_709_2),
        color(AVVideoColorPrimaries_SMPTE_C, AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrix_ITU_R_601_4),
    ]

    /// Color properties for the encoder and the decoder.
    private static func color(_ primaries: String, _ transfer: String, _ matrix: String) -> [String: String] {
        [AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: matrix]
    }

    /// The settings of the quality, or for Original ones near the source: its size, frames, codec,
    /// bit rate and color.
    private func pictureSettings(for track: AVAssetTrack) async throws -> PictureSettings {
        let (size, rate, bitRate, formats) = try await track.load(
            .naturalSize, .nominalFrameRate, .estimatedDataRate, .formatDescriptions
        )
        let frameRate = rate.isFinite && rate >= 1 ? Double(rate) : VideoCompression.frameRate
        if let compression = VideoCompression(quality) {
            let target = compression.size(for: size)
            return PictureSettings(
                width: target.width, height: target.height,
                bitRate: compression.videoBitRate(for: size, sourceBitRate: Double(bitRate)), frameRate: frameRate,
                step: VideoCompression.frameStep(for: frameRate), isDeep: false, usesHEVC: false, color: Self.standardColor
            )
        }
        /// An even number of pixels, never fewer than the encoder takes.
        func side(_ length: CGFloat) -> Int { max(16, Int((length / 2).rounded()) * 2) }
        let width = side(size.width), height = side(size.height)
        // Editing formats have rates far above what the encoder needs for the same picture.
        let highest = Double(width * height) * min(frameRate, 120) * 0.25
        let wanted = min(max(Double(bitRate), 200_000), max(highest, 200_000))
        let format = formats.first
        /// A color property of the source.
        func property(_ key: CMFormatDescription.Extensions.Key) -> String { format?.extensions[key]?.propertyListRepresentation as? String ?? "" }
        let color = Self.color(property(.colorPrimaries), property(.transferFunction), property(.yCbCrMatrix))
        let isKept = Self.keptColors.contains(color)
        let depth = (format?.extensions[.bitsPerComponent]?.propertyListRepresentation as? NSNumber)?.intValue ?? 8
        let isDeep = isKept && depth > 8
        return PictureSettings(
            width: width, height: height, bitRate: Int(wanted), frameRate: frameRate, step: 1, isDeep: isDeep,
            usesHEVC: isDeep || format?.mediaSubType != .h264, color: isKept ? color : Self.standardColor
        )
    }

    /// The compressed picture, upright in the same way as the source.
    private func compressedVideo(
        _ track: AVAssetTrack, _ settings: PictureSettings
    ) async throws -> (output: AVAssetReaderOutput, input: AVAssetWriterInput) {
        let (size, transform, timescale) = try await track.load(.naturalSize, .preferredTransform, .naturalTimeScale)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: settings.isDeep
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: settings.width, kCVPixelBufferHeightKey as String: settings.height,
            AVVideoColorPropertiesKey: settings.color,
        ])
        let profile = settings.isDeep ? kVTProfileLevel_HEVC_Main10_AutoLevel as String
            : settings.usesHEVC ? kVTProfileLevel_HEVC_Main_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: settings.usesHEVC ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: settings.width, AVVideoHeightKey: settings.height, AVVideoColorPropertiesKey: settings.color,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: settings.bitRate, AVVideoProfileLevelKey: profile,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoExpectedSourceFrameRateKey: max(1, Int((settings.frameRate / Double(settings.step)).rounded())),
            ] as [String: Any],
        ])
        let horizontal = CGFloat(settings.width) / max(1, size.width), vertical = CGFloat(settings.height) / max(1, size.height)
        // The move is in upright pixels, which a quarter turn makes of the other side.
        let isTurned = transform.b != 0 || transform.c != 0
        var scaled = transform
        scaled.tx *= isTurned ? vertical : horizontal
        scaled.ty *= isTurned ? horizontal : vertical
        input.transform = scaled
        input.mediaTimeScale = timescale
        return (output, input)
    }

    /// The compressed sound, in mono or stereo.
    private func compressedAudio(_ track: AVAssetTrack) async throws -> (output: AVAssetReaderOutput, input: AVAssetWriterInput) {
        let (formats, bitRate, language) = try await track.load(.formatDescriptions, .estimatedDataRate, .extendedLanguageTag)
        let description = formats.first?.audioStreamBasicDescription
        // Only values the encoder always takes: others would end the app.
        let sampleRate = description?.mSampleRate == 44_100 ? 44_100 : 48_000
        let channels = description?.mChannelsPerFrame == 1 ? 1 : 2
        let stereoRate = VideoCompression(quality)?.audioBitRate ?? (bitRate > 200_000 ? 256_000 : bitRate > 140_000 ? 192_000 : 128_000)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
        ])
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels == 1 ? (quality == .original ? 96_000 : 64_000) : stereoRate,
        ])
        input.extendedLanguageTag = language
        return (output, input)
    }

    /// A track whose samples are copied without decoding them.
    private func copied(_ track: AVAssetTrack) async throws -> (output: AVAssetReaderOutput, input: AVAssetWriterInput) {
        let (formats, timescale, language) = try await track.load(.formatDescriptions, .naturalTimeScale, .extendedLanguageTag)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        let input = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: nil, sourceFormatHint: formats.first)
        input.mediaTimeScale = timescale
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
        /// Whether it is too short to matter.
        var isSliver: Bool { end - start <= 0.01 }
    }

    /// Checks that the copy has every caption and timed value of the selected part, at its time, and
    /// no other one.
    private func checkTimedMetadata(
        of asset: AVURLAsset, originals: [AVAssetTrack], from start: CMTime, to end: CMTime, _ activity: MediaActivity
    ) async throws {
        guard !originals.isEmpty else { return }
        let copy = VideoInspector.asset(for: target)
        let copies = try await copy.load(.tracks).filter { Self.metadataKinds.contains($0.mediaType) }
        guard copies.count == originals.count else { throw VideoCheckFailure(check: .trackCount) }
        let length = (end - start).seconds
        for (original, written) in zip(originals, copies) {
            let failure = VideoCheckFailure(check: .timedValues, track: original.mediaType.rawValue)
            let expected = try await timedValues(of: original, in: asset, from: start.seconds, length: length, activity)
            let found = try await timedValues(of: written, in: copy, from: 0, length: length, activity)
            // Both in order. A sliver at a cut may be there or not.
            var remaining = expected[...]
            for value in found {
                let match = remaining.firstIndex {
                    $0.digest == value.digest && abs($0.start - value.start) < 0.01 && abs($0.end - value.end) < 0.01
                }
                guard let match else {
                    if value.isSliver { continue }
                    throw failure
                }
                guard remaining[..<match].allSatisfy(\.isSliver) else { throw failure }
                remaining = remaining[(match + 1)...]
            }
            guard remaining.allSatisfy(\.isSliver) else { throw failure }
        }
    }

    /// The values of a track between `from` and `from + length`, without empty captions.
    private func timedValues(
        of track: AVAssetTrack, in asset: AVURLAsset, from: Double, length: Double, _ activity: MediaActivity
    ) async throws -> [TimedValue] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { throw VideoCheckFailure(check: .trackNotCopied, track: track.mediaType.rawValue) }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        let isText = track.mediaType == .subtitle || track.mediaType == .text
        var values: [TimedValue] = []
        while let sample = try await provider.next() {
            try Task.checkCancellation()
            activity.step()
            sample.withUnsafeSampleBuffer { buffer in
                // A gap between timed values is a group without any.
                if track.mediaType == .metadata, AVTimedMetadataGroup(sampleBuffer: buffer)?.items.isEmpty == true { return }
                guard let data = try? buffer.dataBuffer?.dataBytes(), let times = try? buffer.movieTimes() else { return }
                var offset = 0
                for index in 0 ..< buffer.numSamples {
                    let size = buffer.sampleSize(at: index)
                    guard size > 0, offset + size <= data.count else { return }
                    let bytes = data.dropFirst(offset).prefix(size)
                    offset += size
                    // A text sample starts with the length of its text.
                    if isText, bytes.prefix(2).allSatisfy({ $0 == 0 }) { continue }
                    let first = max(0, times[index].start.seconds - from)
                    let last = min(length, times[index].end.seconds - from)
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
    /// The writer of all tracks.
    let writer: AVAssetWriter
    /// The kind of the track.
    let kind: AVMediaType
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
    /// Told each read and append.
    let activity: MediaActivity
    /// Called before each read.
    let willRead: (@Sendable () -> Void)?
    /// Called whenever a sample is about to be appended.
    let willAppend: (@Sendable (AVMediaType) -> Void)?

    /// How long to wait before the writer is asked again whether it takes a sample. It has some in
    /// store meanwhile.
    private static let pause = Duration.milliseconds(2)

    /// The next sample, or nil at the end.
    private func next() async throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent>? {
        try activity.beginRead()
        defer { activity.endRead() }
        willRead?()
        let sample = try await provider.next()
        if progress != nil { activity.start() }
        return sample
    }

    /// Gives a sample to the writer, as soon as it takes one.
    ///
    /// `receiver.append(_:)` would wait by itself, but only `cancelWriting()` ends that wait, and
    /// nobody could tell whether it waits or appends at that moment.
    private func append(_ sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>) async throws {
        while true {
            try Task.checkCancellation()
            let isTaken = try activity.append {
                willAppend?(kind)
                return try receiver.appendImmediately(sample)
            }
            if isTaken { return }
            // A writer that has failed never takes one.
            guard writer.status == .writing else { throw writer.error ?? VideoPreparationError.failed }
            try await Task.sleep(for: Self.pause)
        }
    }

    /// Moves every sample.
    func run() async throws {
        var index = 0
        var following = try await next()
        if shortestFirst > 0, let first = following, let second = try await next() {
            let start = first.outputPresentationTimeStamp
            if (second.outputPresentationTimeStamp - start).seconds < shortestFirst {
                following = try second.withUnsafeSampleBuffer { buffer in
                    let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: start, decodeTimeStamp: .invalid)
                    nonisolated(unsafe) let copy = try CMSampleBuffer(copying: buffer, withNewTiming: [timing])
                    return CMReadySampleBuffer(unsafeBuffer: copy)
                }
            } else {
                try await append(first)
                index = 1
                following = second
            }
        }
        while let sample = following {
            try Task.checkCancellation()
            if index % step == 0, let sample = try cut(sample) {
                try await append(sample)
                progress?(sample.outputPresentationTimeStamp.seconds)
            }
            index += 1
            following = try await next()
        }
        // A stopped reader ends like a finished one.
        try Task.checkCancellation()
        try activity.append { receiver.finish() }
    }

    /// The part of a sample buffer inside `bounds`, or nil when nothing of it is. Samples outside
    /// are left out, not hidden.
    private func cut(
        _ sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>
    ) throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent>? {
        guard let bounds else { return sample }
        return try sample.withUnsafeSampleBuffer { buffer in
            guard buffer.numSamples > 0 else { return nil }
            let parts = try buffer.movieTimes().map { $0.intersection(bounds) }
            guard let first = parts.firstIndex(where: { $0.duration > .zero }),
                  let last = parts.lastIndex(where: { $0.duration > .zero }) else { return nil }
            var inside: CMSampleBuffer?
            let status = CMSampleBufferCopySampleBufferForRange(
                allocator: nil, sampleBuffer: buffer, sampleRange: CFRange(location: first, length: last - first + 1), sampleBufferOut: &inside
            )
            guard status == noErr, let inside else { throw VideoCheckFailure(check: .sampleNotCut) }
            let timings = parts[first ... last].map {
                CMSampleTimingInfo(duration: $0.duration, presentationTimeStamp: $0.start, decodeTimeStamp: .invalid)
            }
            nonisolated(unsafe) let copy = try CMSampleBuffer(copying: inside, withNewTiming: timings)
            // The new times are those of the movie already: nothing is moved or trimmed any more.
            CMRemoveAttachment(copy, key: kCMSampleBufferAttachmentKey_TrimDurationAtStart)
            CMRemoveAttachment(copy, key: kCMSampleBufferAttachmentKey_TrimDurationAtEnd)
            CMSampleBufferSetOutputPresentationTimeStamp(copy, newValue: timings[0].presentationTimeStamp)
            return CMReadySampleBuffer(unsafeBuffer: copy)
        }
    }
}

extension CMSampleBuffer {
    /// When each sample shows in the movie.
    ///
    /// The times of a sample that is read without decoding it are those of its track. They differ
    /// from the movie's when the edit list moves the start, as in the recordings of a phone, whose
    /// timed values begin before the first picture. The buffer says where its first sample goes,
    /// and what the edit list hides of it.
    fileprivate func movieTimes() throws -> [CMTimeRange] {
        guard numSamples > 0 else { return [] }
        let times = try (0 ..< numSamples).map { index in
            let timing = try sampleTimingInfo(at: index)
            return CMTimeRange(start: timing.presentationTimeStamp, duration: timing.duration)
        }
        guard let first = times.first, outputPresentationTimeStamp.isNumeric, outputDuration.isNumeric else { return times }
        var hidden = CMTime.zero
        if let value = CMGetAttachment(self, key: kCMSampleBufferAttachmentKey_TrimDurationAtStart, attachmentModeOut: nil),
           CFGetTypeID(value) == CFDictionaryGetTypeID() {
            hidden = CMTimeMakeFromDictionary((value as! CFDictionary))
        }
        let shift = outputPresentationTimeStamp - first.start - (hidden.isNumeric ? hidden : .zero)
        let shown = CMTimeRange(start: outputPresentationTimeStamp, duration: outputDuration)
        return times.map { CMTimeRange(start: $0.start + shift, duration: $0.duration).intersection(shown) }
    }
}
