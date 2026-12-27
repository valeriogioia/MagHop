// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import AVFoundation
import Darwin
import Foundation

/// Copies, compresses and shortens videos on this device. See TECHNICAL.md, "Videos".
///
/// Every chosen video has a folder of its own in the working directory, with the working copy
/// and what was prepared from it:
///
///     <directory>/<source id>/source.mov
///     <directory>/<source id>/<uuid>.mov
///     <directory>/<source id>/<uuid>-work.mov    while metadata is removed
public struct VideoPreparer: VideoPreparing {
    /// The working directory.
    private let directory: URL
    /// One video is compressed at a time: together they would not be faster, and each needs memory.
    private static let turns = MediaTurns()
    /// The check of the copies and results.
    private let inspector = VideoInspector()
    /// After how many seconds in which nothing moves a preparation counts as stuck.
    private let stallLimit: Double
    /// Called before each read of a track; tests hold a reader here.
    private let willRead: (@Sendable () -> Void)?
    /// Told one line for the activity log when a preparation fails.
    private let report: (@Sendable (String) -> Void)?

    /// The working directory of the app, inside its temporary files.
    public static var defaultDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("VideoPreparation", isDirectory: true)
    }

    /// Creates a preparer.
    ///
    /// - Parameters:
    ///   - directory: A folder for the working files only; `removeLeftovers()` empties it.
    ///   - report: Told one line for the activity log when a preparation fails: which check, and the
    ///     kind of the track, but nothing of the video.
    public init(directory: URL = VideoPreparer.defaultDirectory, report: (@Sendable (String) -> Void)? = nil) {
        self.init(directory: directory, stallLimit: 30, willRead: nil, report: report)
    }

    /// Creates a preparer with another limit on the lack of progress, for tests.
    init(directory: URL, stallLimit: Double, willRead: (@Sendable () -> Void)?, report: (@Sendable (String) -> Void)? = nil) {
        self.report = report
        self.directory = directory
        self.stallLimit = stallLimit
        self.willRead = willRead
    }

    // MARK: - Working copies

    public func importVideo(from url: URL, name: String) async throws -> VideoSource {
        // A copy to another volume keeps its thread busy for long.
        try await withTaskExecutorPreference(MediaThread()) { try await workingCopy(of: url, name: name) }
    }

    /// Checks and copies a video, on the thread of the caller.
    private func workingCopy(of url: URL, name: String) async throws -> VideoSource {
        try Task.checkCancellation()
        let original = url.resolvingSymlinksInPath()
        guard let values = try? original.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size > 0 else { throw VideoPreparationError.unreadable }
        // Read before the copy: another kind of file is not copied at all.
        guard let movie = try? MovieFile(contentsOf: original), movie.hasVideo else {
            throw Self.error(for: await inspector.inspect(original, name: name))
        }
        let id = UUID()
        let folder = folder(of: id)
        do {
            try createProtected(folder)
            let copy = folder.appendingPathComponent("source." + Self.fileExtension(of: movie.container))
            try Self.copy(original, to: copy, size: size)
            try protect(copy)
            let verdict = await inspector.inspect(copy, name: name)
            try Task.checkCancellation()
            guard let facts = verdict.facts else { throw Self.error(for: verdict) }
            return VideoSource(id: id, url: copy, name: Self.safeName(name, container: movie.container), facts: facts)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw Self.failure(error)
        }
    }

    public func prepare(
        _ request: VideoPreparationRequest, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> PreparedVideo {
        try Task.checkCancellation()
        let source = request.source
        let range = Self.selection(request.range, of: source.facts.duration)
        if request.removesMetadata { return try await prepareClean(request, range: range, progress: progress) }
        let unchanged = PreparedVideo(request: request, url: source.url, name: source.name, facts: source.facts)
        if request.quality == .original, range == nil {
            return unchanged
        }
        let target = folder(of: source.id).appendingPathComponent(UUID().uuidString + "." + source.url.pathExtension)
        let reporter = VideoProgress(progress)
        defer { reporter.close() }
        do {
            let transcoding = VideoTranscoding(
                source: source.url, range: range, quality: request.quality, target: target, stallLimit: stallLimit, willRead: willRead,
                note: { [report] in report?(Self.logLine(for: $0, isLeftOut: true)) }
            )
            let sourceFits = try await transcoding.fitsUnchanged()
            if sourceFits, try await transcoding.isSmallEnough(source.facts) { return unchanged }
            try await Self.turns.run { try await transcoding.run(reporter) }
            try Task.checkCancellation()
            try protect(target)
            let verdict = await inspector.inspect(target, name: source.name)
            try Task.checkCancellation()
            guard let facts = verdict.facts else { throw verdict == .undecided ? VideoPreparationError.interrupted : .failed }
            if sourceFits, facts.size >= source.facts.size {
                // Compressing it again did not help.
                try? FileManager.default.removeItem(at: target)
                return unchanged
            }
            return PreparedVideo(request: request, url: target, name: source.name, facts: facts)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw note(error)
        }
    }

    // MARK: - Without metadata

    /// Prepares a video whose metadata is removed. The source itself is never a result.
    private func prepareClean(
        _ request: VideoPreparationRequest, range: VideoRange?, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> PreparedVideo {
        let source = request.source
        let stem = UUID().uuidString, folder = folder(of: source.id)
        let target = folder.appendingPathComponent(stem + "." + source.url.pathExtension)
        let work = folder.appendingPathComponent(stem + "-work." + source.url.pathExtension)
        let reporter = VideoProgress(progress)
        defer {
            reporter.close()
            try? FileManager.default.removeItem(at: work)
        }
        do {
            var transcoding = VideoTranscoding(
                source: source.url, range: range, quality: request.quality, target: work, stallLimit: stallLimit, willRead: willRead
            )
            transcoding.removesMetadata = true
            let sourceFits = try await transcoding.fitsUnchanged()
            var copiesSource = request.quality == .original && range == nil
            if !copiesSource, sourceFits { copiesSource = try await transcoding.isSmallEnough(source.facts) }
            if copiesSource, let facts = try await cleanCopy(of: source.url, facts: source.facts, at: target, name: source.name, reporter) {
                return PreparedVideo(request: request, url: target, name: source.name, facts: facts)
            }
            let job = transcoding
            do {
                try await Self.turns.run { try await job.run(reporter) }
            } catch var failure as VideoCheckFailure where copiesSource && failure.error == .metadataNotKept {
                // The whole video, which cannot be copied either: no other choice would help.
                failure.error = .metadataNotRemoved
                throw failure
            }
            try Task.checkCancellation()
            let written = await inspector.inspect(work, name: source.name)
            try Task.checkCancellation()
            guard let made = written.facts else { throw written == .undecided ? VideoPreparationError.interrupted : .failed }
            guard let facts = try await cleanCopy(of: work, facts: made, at: target, name: source.name, nil) else {
                throw VideoCheckFailure(check: .notClean, error: .metadataNotRemoved)
            }
            if sourceFits, facts.size >= source.facts.size {
                // Compressing it again did not help.
                let smaller = folder.appendingPathComponent(UUID().uuidString + "." + source.url.pathExtension)
                if let copied = try await cleanCopy(of: source.url, facts: source.facts, at: smaller, name: source.name, nil) {
                    try? FileManager.default.removeItem(at: target)
                    return PreparedVideo(request: request, url: smaller, name: source.name, facts: copied)
                }
            }
            return PreparedVideo(request: request, url: target, name: source.name, facts: facts)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw note(error)
        }
    }

    /// Writes a copy of a movie without metadata, reads it back and checks it.
    ///
    /// - Parameter facts: What the movie holds, which the copy must hold too.
    /// - Returns: What the copy holds; nil, without a file, when the movie cannot be copied without
    ///   compressing it again, or when something is left in the copy or missing from it.
    private func cleanCopy(
        of movie: URL, facts: VideoFacts, at target: URL, name: String, _ reporter: VideoProgress?
    ) async throws -> VideoFacts? {
        do {
            // Reading and writing a file keeps the thread busy.
            let isClean = try await withTaskExecutorPreference(MediaThread()) {
                try await writeCleanCopy(of: movie, to: target, reporter)
            }
            if isClean {
                try protect(target)
                let verdict = await inspector.inspect(target, name: name)
                try Task.checkCancellation()
                if verdict == .undecided { throw VideoPreparationError.interrupted }
                if let copied = verdict.facts, copied.geometry == facts.geometry, copied.hasAudio == facts.hasAudio,
                   copied.hasCaptions == facts.hasCaptions {
                    reporter?.update(1)
                    return copied
                }
            }
        } catch is MovieCleaner.NeedsEncoding {
            // Left to the caller.
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        try? FileManager.default.removeItem(at: target)
        return nil
    }

    /// Writes the copy on the thread of the caller, and returns whether nothing is left in it: by
    /// our own reading of the file, and by the system's.
    private func writeCleanCopy(of movie: URL, to target: URL, _ reporter: VideoProgress?) async throws -> Bool {
        try MovieCleaner.clean(movie, to: target) { reporter?.update($0 * 0.98) }
        guard try MovieCleaner.isClean(target) else { return false }
        let asset = VideoInspector.asset(for: target)
        let (metadata, formats, date, tracks) = try await asset.load(.metadata, .availableMetadataFormats, .creationDate, .tracks)
        guard metadata.isEmpty, formats.isEmpty, date == nil else { return false }
        let known: Set<AVMediaType> = [.video, .audio, .subtitle, .closedCaption, .text]
        for track in tracks {
            guard known.contains(track.mediaType), try await track.load(.metadata).isEmpty else { return false }
        }
        return true
    }

    // MARK: - Removing files

    public func discard(_ source: VideoSource) async {
        try? FileManager.default.removeItem(at: folder(of: source.id))
    }

    public func discard(_ result: PreparedVideo) async {
        let source = result.request.source
        // Only a file of its own, inside the folder of its source.
        guard result.url != source.url, result.url.deletingLastPathComponent().lastPathComponent == source.id.uuidString else { return }
        try? FileManager.default.removeItem(at: folder(of: source.id).appendingPathComponent(result.url.lastPathComponent))
    }

    public func removeLeftovers() async {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Files

    /// The folder with everything about one chosen video.
    private func folder(of id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Creates a folder whose files are protected like the stored attachments.
    private func createProtected(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try protect(folder)
    }

    /// Protects a file, or a folder and the files that are created in it later. A cloned file
    /// keeps the protection of its original, so each file is set too.
    private func protect(_ url: URL) throws {
        #if os(iOS)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path
        )
        #endif
    }

    /// Copies a file: at once by sharing its blocks when the volume can, otherwise in parts, so
    /// that it can be cancelled.
    private static func copy(_ url: URL, to copy: URL, size: Int) throws {
        if clonefile(url.path, copy.path, 0) == 0 { return }
        let values = try copy.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
        if let free = values.volumeAvailableCapacity, free < size { throw VideoPreparationError.noSpace }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: copy.path, contents: nil) else { throw VideoPreparationError.failed }
        let output = try FileHandle(forWritingTo: copy)
        defer { try? output.close() }
        while true {
            try Task.checkCancellation()
            let isDone = try autoreleasepool {
                guard let part = try input.read(upToCount: 4 << 20), !part.isEmpty else { return true }
                try output.write(contentsOf: part)
                return false
            }
            if isDone { return }
        }
    }

    // MARK: - Names and values

    /// The extension of the files of a container.
    private static func fileExtension(of container: MovieFile.Container) -> String {
        container == .quickTime ? "mov" : "mp4"
    }

    /// A name to show and send: the given one without folders, control characters or line breaks,
    /// at most 200 bytes, with an extension that fits the container.
    static func safeName(_ name: String, container: MovieFile.Container) -> String {
        let fitting = container == .quickTime ? ["mov", "qt"] : ["mp4", "m4v", "3gp", "3gpp", "3g2", "mpg4"]
        let plain = FileNameText.plain(name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_"))
        let given = (plain as NSString).pathExtension
        let keepsExtension = fitting.contains(given.lowercased())
        let pathExtension = keepsExtension ? given : fileExtension(of: container)
        var stem = VideoInspector().isCandidate(name: plain) ? (plain as NSString).deletingPathExtension : plain
        while stem.hasPrefix(".") || stem.hasPrefix(" ") { stem.removeFirst() }
        while stem.utf8.count > 195 { stem.removeLast() }
        return (stem.isEmpty ? "Video" : stem) + "." + pathExtension
    }

    /// The selected part inside a video of `duration` seconds, or nil when it is all of it.
    static func selection(_ range: VideoRange?, of duration: Double?) -> VideoRange? {
        guard let range, range.start.isFinite, range.end.isFinite else { return nil }
        let end = min(range.end, duration ?? range.end)
        let start = min(max(0, range.start), max(0, end - 0.1))
        if start < 0.001, let duration, end > duration - 0.001 { return nil }
        return VideoRange(start: start, end: max(end, start + 0.1))
    }

    /// Why a file with this verdict cannot be taken.
    private static func error(for verdict: VideoVerdict) -> VideoPreparationError {
        switch verdict {
        case .notVideo: .unreadable
        case .undecided: .interrupted
        case .playable, .unsupported: .unsupported
        }
    }

    /// The errors of a session that iOS stopped, as in AVError.h: session interrupted, media
    /// services reset, decoder or encoder taken by another app, operation interrupted. Some of
    /// their names do not exist on the Mac.
    private static let interruptions: Set<Int> = [-11_818, -11_819, -11_839, -11_840, -11_847]

    /// Tells the activity log why a preparation failed, and returns the error to throw.
    private func note(_ error: any Error) -> any Error {
        let result = Self.failure(error)
        if !(result is CancellationError) { report?(Self.logLine(for: error)) }
        return result
    }

    /// The line for the activity log: a fixed code, with the kind of the track or the number of the
    /// system's error. It has no name, place or content of the video.
    ///
    /// - Parameter isLeftOut: Whether the video was prepared without the technical tracks.
    static func logLine(for error: any Error, isLeftOut: Bool = false) -> String {
        if let failure = error as? VideoCheckFailure {
            return "VIDEO \(isLeftOut ? "timed data left out" : "not prepared"): \(failure.check.rawValue)" + (failure.track.map { " (\($0))" } ?? "")
        }
        if let known = error as? VideoPreparationError { return "VIDEO not prepared: \(known)" }
        if let known = error as? MovieFile.Failure { return "VIDEO not prepared: structure (\(known))" }
        let system = error as NSError
        let kinds = [AVFoundationErrorDomain: "media", NSOSStatusErrorDomain: "status", NSCocoaErrorDomain: "file", NSPOSIXErrorDomain: "posix"]
        let cause = (system.userInfo[NSUnderlyingErrorKey] as? NSError).map { ", \(kinds[$0.domain] ?? "other") \($0.code)" } ?? ""
        return "VIDEO not prepared: system (\(kinds[system.domain] ?? "other") \(system.code)\(cause))"
    }

    /// The error to report for any error of the system.
    static func failure(_ error: any Error) -> any Error {
        if error is CancellationError || Task.isCancelled { return CancellationError() }
        if error is VideoPreparationError { return error }
        if let failure = error as? VideoCheckFailure { return failure.error }
        if error is MovieFile.Failure { return VideoPreparationError.unreadable }
        var current: NSError? = error as NSError
        for _ in 0 ..< 8 {
            guard let cause = current else { break }
            switch (cause.domain, cause.code) {
            case (AVFoundationErrorDomain, AVError.Code.diskFull.rawValue), (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
                 (NSPOSIXErrorDomain, Int(ENOSPC)), (NSPOSIXErrorDomain, Int(EDQUOT)):
                return VideoPreparationError.noSpace
            case (AVFoundationErrorDomain, let code) where interruptions.contains(code):
                return VideoPreparationError.interrupted
            default:
                current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return VideoPreparationError.failed
    }
}
