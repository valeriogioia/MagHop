// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The one video of a message being written: the private working copy, what to keep of it, and
/// where its preparation stands (`mvp-video-compose-*` and `mvp-video-prepare-*` boards).
///
/// The source and the prepared files stay on disk; the draft holds only their places and sizes.
public struct VideoDraft: Equatable, Identifiable, Sendable {
    /// Where the preparation stands.
    public enum Phase: Equatable, Sendable {
        /// The file is copied, checked or compressed. Send waits.
        case preparing
        /// The file to send for the current quality and range is ready.
        case ready(PreparedVideo)
        /// The person cancelled it; the choices stay.
        case cancelled
        /// It failed; the choices stay.
        case failed
    }

    /// Stable id of this choice. A result that arrives for another id is stale.
    public let id: UUID
    /// The original file name ("Lake trail.mov").
    public private(set) var name: String
    /// The working copy, once it was copied and checked.
    public private(set) var source: VideoSource?
    /// Whether the person chose it in Files on iPhone or iPad: it is sent byte for byte, without a
    /// quality or a range, whatever Remove metadata says.
    public let isFromFiles: Bool
    /// Whether what is prepared has no date, location or camera details (Remove metadata).
    public private(set) var removesMetadata: Bool
    /// The quality to send at.
    public private(set) var quality: PhotoQuality
    /// The part to send; nil for the whole video.
    public private(set) var range: VideoRange?
    /// A small still picture, as JPEG, once it was drawn.
    public var poster: Data?
    /// Where the preparation stands.
    public private(set) var phase: Phase = .preparing
    /// Why the preparation failed; nil in the other phases.
    public private(set) var failure: VideoPreparationError?
    /// The results for the current range, by quality, so that going back to one is immediate.
    public private(set) var results: [PhotoQuality: PreparedVideo] = [:]

    /// Creates the draft of a chosen file that is still to be copied.
    ///
    /// - Parameters:
    ///   - removesMetadata: What Remove metadata says now.
    ///   - isFromFiles: Whether it is sent as it is, so that the quality and the setting do not count.
    public init(
        id: UUID = UUID(), name: String, quality: PhotoQuality = .small, removesMetadata: Bool = false, isFromFiles: Bool = false
    ) {
        self.id = id
        self.name = name
        self.quality = isFromFiles ? .original : quality
        self.removesMetadata = removesMetadata && !isFromFiles
        self.isFromFiles = isFromFiles
    }

    /// Whether the same preparation would fail again, so that Try again is no way on.
    public var isFailureFinal: Bool {
        failure?.isFinal == true
    }

    /// Whether the details could not be removed, so that this video cannot be sent.
    public var cannotRemoveMetadata: Bool {
        failure == .metadataNotRemoved
    }

    /// Whether what is prepared, or will be, follows Remove metadata when it is `removed`. A video
    /// from Files always does.
    public func followsMetadata(removed: Bool) -> Bool {
        isFromFiles || (removesMetadata == removed && (prepared?.request.removesMetadata ?? removed) == removed)
    }

    /// Follows a changed Remove metadata: what was prepared before no longer fits and is dropped.
    /// A cancelled preparation stays cancelled. Returns whether anything changed.
    @discardableResult
    public mutating func setRemovesMetadata(_ removed: Bool) -> Bool {
        guard !isFromFiles, removesMetadata != removed else { return false }
        removesMetadata = removed
        results = [:]
        failure = nil
        if phase != .cancelled { phase = .preparing }
        return true
    }

    /// The result to send, when it is ready.
    public var prepared: PreparedVideo? {
        if case .ready(let video) = phase { return video }
        return nil
    }

    /// The preparation the current choices ask for; nil until the working copy exists.
    public var request: VideoPreparationRequest? {
        source.map { VideoPreparationRequest(source: $0, range: range, quality: quality, removesMetadata: removesMetadata) }
    }

    /// Whether Original can go instead of a copy that cannot be made: the whole video, in a message
    /// of at most `limit` bytes. Never when the details could not be removed.
    public func canUseOriginal(within limit: Int) -> Bool {
        guard quality != .original, range == nil, !cannotRemoveMetadata, let source else { return false }
        return source.facts.size < limit
    }

    /// The seconds selected, when known.
    public var duration: Double? {
        prepared?.facts.duration ?? range?.duration ?? source?.facts.duration
    }

    /// Takes the working copy and its name. The preparation goes on.
    public mutating func setSource(_ source: VideoSource) {
        self.source = source
        name = source.name
    }

    /// Selects a quality. A result made earlier for it is used again; otherwise the draft waits
    /// for a new preparation.
    public mutating func setQuality(_ quality: PhotoQuality) {
        guard !isFromFiles, quality != self.quality else { return }
        self.quality = quality
        failure = nil
        phase = results[quality].map(Phase.ready) ?? .preparing
    }

    /// Keeps only `range` of the video; nil, or a range as long as the video, keeps it whole.
    /// Earlier results no longer fit and are dropped.
    public mutating func setRange(_ range: VideoRange?) {
        let whole = source?.facts.duration.map { VideoRange(start: 0, end: $0) }
        let updated = range == whole ? nil : range
        guard !isFromFiles, updated != self.range else { return }
        self.range = updated
        failure = nil
        results = [:]
        phase = .preparing
    }

    /// Starts again after a cancellation or a failure.
    public mutating func restart() {
        guard prepared == nil else { return }
        failure = nil
        phase = .preparing
    }

    /// Takes a result. Returns false when the choices changed since it was asked for; a result
    /// for another quality of the same range is still kept for later.
    @discardableResult
    public mutating func finish(_ video: PreparedVideo) -> Bool {
        guard video.request.source.id == source?.id, video.request.range == range,
              video.request.removesMetadata == removesMetadata else { return false }
        results[video.request.quality] = video
        guard video.request.quality == quality else { return false }
        phase = .ready(video)
        return true
    }

    /// Ends the preparation without a result, keeping the choices: after `failure`, or after Cancel
    /// when it is nil.
    public mutating func stop(_ failure: VideoPreparationError? = nil) {
        guard phase == .preparing else { return }
        self.failure = failure
        phase = failure == nil ? .cancelled : .failed
    }
}
