// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// What a video may be for the app to play it.
public enum VideoLimits {
    /// The largest file, far above what a message carries: a chosen video can be compressed.
    public static let maximumSize = 16_000_000_000
    /// The longest duration in seconds.
    public static let maximumDuration: Double = 6 * 60 * 60
    /// The longest side in pixels.
    public static let maximumSide = 8192
    /// The most pixels in a frame.
    public static let maximumPixels = 8192 * 4320
    /// The seconds a check may take. A good file needs less than one, but far more on a device
    /// that is busy, and it must not be taken for a bad one then.
    static let inspectionTime: Double = 20
    /// The seconds a poster may take.
    static let posterTime: Double = 15
    /// The largest side of a poster in pixels.
    static let maximumPosterSide = 2048
}

/// Checks movie files and draws their posters. See TECHNICAL.md, "Videos".
///
/// 1. `MovieFile` reads the boxes in pure Swift. Without a movie box and a picture track the file
///    is not a video, whatever its name says.
/// 2. A movie that is damaged, refers to other files, or is outside `VideoLimits` is not opened.
/// 3. AVFoundation opens the rest, with references forbidden and a time limit, and one frame is
///    decoded as proof.
public struct VideoInspector: VideoInspecting {
    /// The extensions of the containers this code reads.
    private static let movieExtensions: Set<String> = ["mov", "qt", "mp4", "m4v", "mpg4", "3gp", "3gpp", "3g2"]
    /// The extensions of videos that no system player opens.
    private static let otherExtensions: Set<String> = ["webm", "mkv", "avi"]

    /// Creates an inspector.
    public init() {}

    public func isCandidate(name: String) -> Bool {
        let pathExtension = (name as NSString).pathExtension.lowercased()
        return Self.movieExtensions.contains(pathExtension) || Self.otherExtensions.contains(pathExtension)
    }

    public func inspect(_ url: URL, name: String) async -> VideoVerdict {
        await withTaskExecutorPreference(MediaThread()) { await verdict(url) }
    }

    /// The verdict about a file. It reads the file on the thread of the caller.
    private func verdict(_ url: URL) async -> VideoVerdict {
        let movie: MovieFile
        do {
            movie = try MovieFile(contentsOf: url)
        } catch is MovieFile.Failure {
            return Self.isOtherVideo(url) ? .unsupported : .notVideo
        } catch {
            // The file is there, but cannot be read now: a protected one before the first unlock.
            var isFolder: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            return exists && !isFolder.boolValue ? .undecided : .notVideo
        }
        guard movie.hasVideo else { return .notVideo }
        guard Self.isAllowed(movie) else { return .unsupported }
        let asset = Self.asset(for: url)
        return await withTimeLimit(seconds: VideoLimits.inspectionTime) { await Self.verdict(of: asset, size: movie.size) } ?? .undecided
    }

    public func poster(of url: URL, name: String, at time: Double, maximumPixelSize: Int) async -> Data? {
        await withTaskExecutorPreference(MediaThread()) { await picture(of: url, at: time, maximumPixelSize: maximumPixelSize) }
    }

    /// A frame as JPEG. It reads the file on the thread of the caller.
    private func picture(of url: URL, at time: Double, maximumPixelSize: Int) async -> Data? {
        guard let movie = try? MovieFile(contentsOf: url), movie.hasVideo, Self.isAllowed(movie) else { return nil }
        let side = min(max(16, maximumPixelSize), VideoLimits.maximumPosterSide)
        let asset = Self.asset(for: url)
        return await withTimeLimit(seconds: VideoLimits.posterTime) {
            guard let facts = try? await Self.details(of: asset, size: movie.size) else { return nil }
            let latest = max(0, (facts.duration ?? 0) - 0.05)
            let position = time.isFinite ? min(max(0, time), latest) : 0
            guard let image = try? await Self.frame(of: asset, at: position, maximumSide: side) else { return nil }
            return Self.jpeg(image)
        }
    }

    // MARK: - Opening

    /// The asset for a movie file that may come from the network: it never follows a reference to
    /// another file or address, and its type is given, because a stored file has no extension.
    /// Use it wherever a received video is opened, also to play it.
    public static func asset(for url: URL) -> AVURLAsset {
        let isQuickTime = (try? MovieFile(contentsOf: url))?.container != .mpeg4
        return AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue),
            AVURLAssetOverrideMIMETypeKey: isQuickTime ? "video/quicktime" : "video/mp4",
        ])
    }

    /// Whether the structure of a movie lets AVFoundation see it.
    static func isAllowed(_ movie: MovieFile) -> Bool {
        !movie.isTruncated && movie.size <= VideoLimits.maximumSize && !movie.tracks.contains { $0.refersOutside }
    }

    /// Whether the file is a video in a container that no system player opens: Matroska, WebM or
    /// AVI, by its first bytes.
    private static func isOtherVideo(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 64), head.count >= 12 else { return false }
        if head.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) {
            return head.range(of: Data("webm".utf8)) != nil || head.range(of: Data("matroska".utf8)) != nil
        }
        return head.prefix(4) == Data("RIFF".utf8) && head.dropFirst(8).prefix(4) == Data("AVI ".utf8)
    }

    // MARK: - Reading

    /// Whether this device plays a video that is within limits, with one frame decoded as proof.
    private static func verdict(of asset: AVURLAsset, size: Int) async -> VideoVerdict {
        do {
            guard let facts = try await details(of: asset, size: size) else { return .unsupported }
            _ = try await frame(of: asset, at: 0, maximumSide: 64)
            return .playable(facts)
        } catch {
            return verdict(after: error)
        }
    }

    /// What an error of the system says about the file: nothing when the check was stopped.
    static func verdict(after error: any Error) -> VideoVerdict {
        let reason = VideoPreparer.failure(error)
        return reason is CancellationError || reason as? VideoPreparationError == .interrupted ? .undecided : .unsupported
    }

    /// The track of a kind that a player shows or plays: the first one that is on and that this
    /// device decodes.
    static func mainTrack(_ kind: AVMediaType, in tracks: [AVAssetTrack]) async throws -> AVAssetTrack? {
        for track in tracks where track.mediaType == kind {
            let (isEnabled, isDecodable) = try await track.load(.isEnabled, .isDecodable)
            if isEnabled, isDecodable { return track }
        }
        return nil
    }

    /// What the tracks of a playable video say, without decoding one; nil for a video that is not
    /// playable or outside the limits.
    private static func details(of asset: AVURLAsset, size: Int) async throws -> VideoFacts? {
        let (isPlayable, isProtected, duration, tracks) = try await asset.load(.isPlayable, .hasProtectedContent, .duration, .tracks)
        guard isPlayable, !isProtected, let video = try await mainTrack(.video, in: tracks) else { return nil }
        // Every picture that is on must be within the limits, the one that is played gives the facts.
        for track in tracks where track.mediaType == .video && track != video {
            let (isEnabled, size, transform) = try await track.load(.isEnabled, .naturalSize, .preferredTransform)
            if isEnabled, geometry(size, transform) == nil { return nil }
        }
        let (naturalSize, transform) = try await video.load(.naturalSize, .preferredTransform)
        guard let geometry = geometry(naturalSize, transform) else { return nil }
        let seconds = duration.isNumeric ? duration.seconds : nil
        if let seconds {
            guard seconds.isFinite, seconds > 0, seconds <= VideoLimits.maximumDuration else { return nil }
        }
        let captions: Set<AVMediaType> = [.subtitle, .closedCaption]
        return VideoFacts(
            duration: seconds, geometry: geometry, hasAudio: tracks.contains { $0.mediaType == .audio },
            hasCaptions: tracks.contains { captions.contains($0.mediaType) }, size: size
        )
    }

    /// The upright size of a picture, or nil when it is empty or outside the limits.
    static func geometry(_ size: CGSize, _ transform: CGAffineTransform) -> PhotoGeometry? {
        let upright = CGRect(origin: .zero, size: size).applying(transform)
        let width = upright.width.rounded(), height = upright.height.rounded()
        let side = CGFloat(VideoLimits.maximumSide)
        guard width >= 1, height >= 1, width <= side, height <= side,
              Int(width) * Int(height) <= VideoLimits.maximumPixels else { return nil }
        return PhotoGeometry(pixelWidth: Int(width), pixelHeight: Int(height))
    }

    // MARK: - Pictures

    /// An upright frame near `seconds`, at most `maximumSide` pixels wide and high.
    private static func frame(of asset: AVURLAsset, at seconds: Double, maximumSide: Int) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumSide, height: maximumSide)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// The image as JPEG without any metadata.
    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// The result of `work`, or nil when it needs longer than `seconds` or the task is cancelled.
///
/// The system frameworks do not promise to stop when they are asked to, so this returns without
/// waiting for work that goes on. The work has a thread of its own: a file that makes a framework
/// hang holds that one, and none of the Swift concurrency pool.
func withTimeLimit<Result: Sendable>(
    seconds: Double, _ work: @escaping @Sendable () async -> Result?
) async -> Result? {
    let pending = OSAllocatedUnfairLock<CheckedContinuation<Result?, Never>?>(initialState: nil)
    /// Hands over the first result only.
    @Sendable func finish(_ result: Result?) {
        pending.withLock { continuation in
            defer { continuation = nil }
            return continuation
        }?.resume(returning: result)
    }
    let worker = Task(executorPreference: MediaThread()) { await work() }
    return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            pending.withLock { $0 = continuation }
            if Task.isCancelled { finish(nil) }
            let timer = Task {
                try? await Task.sleep(for: .seconds(seconds))
                finish(nil)
                worker.cancel()
            }
            Task {
                let result = await worker.value
                finish(result)
                timer.cancel()
            }
        }
    } onCancel: {
        worker.cancel()
        finish(nil)
    }
}
