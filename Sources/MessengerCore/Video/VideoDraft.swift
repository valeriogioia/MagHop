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
    /// The quality to send at.
    public private(set) var quality: PhotoQuality
    /// The part to send; nil for the whole video.
    public private(set) var range: VideoRange?
    /// A small still picture, as JPEG, once it was drawn.
    public var poster: Data?
    /// Where the preparation stands.
    public private(set) var phase: Phase = .preparing
    /// Whether the same preparation would fail again, so that Try again is no way on.
    public private(set) var isFailureFinal = false
    /// The results for the current range, by quality, so that going back to one is immediate.
    public private(set) var results: [PhotoQuality: PreparedVideo] = [:]

    /// Creates the draft of a chosen file that is still to be copied.
    public init(id: UUID = UUID(), name: String, quality: PhotoQuality = .small) {
        self.id = id
        self.name = name
        self.quality = quality
    }

    /// The result to send, when it is ready.
    public var prepared: PreparedVideo? {
        if case .ready(let video) = phase { return video }
        return nil
    }

    /// The preparation the current choices ask for; nil until the working copy exists.
    public var request: VideoPreparationRequest? {
        source.map { VideoPreparationRequest(source: $0, range: range, quality: quality) }
    }

    /// Whether the unchanged file can go instead of a copy that cannot be made: the whole video, in
    /// a message of at most `limit` bytes.
    public func canUseOriginal(within limit: Int) -> Bool {
        guard quality != .original, range == nil, let source else { return false }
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
        guard quality != self.quality else { return }
        self.quality = quality
        phase = results[quality].map(Phase.ready) ?? .preparing
    }

    /// Keeps only `range` of the video; nil, or a range as long as the video, keeps it whole.
    /// Earlier results no longer fit and are dropped.
    public mutating func setRange(_ range: VideoRange?) {
        let whole = source?.facts.duration.map { VideoRange(start: 0, end: $0) }
        let updated = range == whole ? nil : range
        guard updated != self.range else { return }
        self.range = updated
        results = [:]
        phase = .preparing
    }

    /// Starts again after a cancellation or a failure.
    public mutating func restart() {
        if prepared == nil { phase = .preparing }
    }

    /// Takes a result. Returns false when the choices changed since it was asked for; a result
    /// for another quality of the same range is still kept for later.
    @discardableResult
    public mutating func finish(_ video: PreparedVideo) -> Bool {
        guard video.request.source.id == source?.id, video.request.range == range else { return false }
        results[video.request.quality] = video
        guard video.request.quality == quality else { return false }
        phase = .ready(video)
        return true
    }

    /// Ends the preparation without a result, keeping the choices. `isFinal` tells that it would
    /// fail again.
    public mutating func stop(failed: Bool, isFinal: Bool = false) {
        guard phase == .preparing else { return }
        isFailureFinal = failed && isFinal
        phase = failed ? .failed : .cancelled
    }
}
