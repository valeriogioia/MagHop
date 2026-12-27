// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A part of a video, in seconds from its start.
public struct VideoRange: Codable, Equatable, Hashable, Sendable {
    /// Where it starts.
    public var start: Double
    /// Where it ends.
    public var end: Double

    /// Creates a range.
    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    /// The seconds selected.
    public var duration: Double {
        max(0, end - start)
    }
}

/// A video chosen for a draft: a private working copy of what the person picked, recorded,
/// dropped or pasted. Shortening and compression read it and never change it.
public struct VideoSource: Equatable, Identifiable, Sendable {
    /// Stable id of this copy.
    public let id: UUID
    /// The private working copy.
    public let url: URL
    /// The original file name, safe to show and send ("Lake trail.mov").
    public let name: String
    /// What the check of the copy learned.
    public let facts: VideoFacts

    /// Creates a source.
    public init(id: UUID = UUID(), url: URL, name: String, facts: VideoFacts) {
        self.id = id
        self.url = url
        self.name = name
        self.facts = facts
    }
}

/// One preparation: which part of which video, at which quality.
public struct VideoPreparationRequest: Equatable, Sendable {
    /// The chosen video.
    public var source: VideoSource
    /// The part to keep; nil for the whole video.
    public var range: VideoRange?
    /// The quality. Original without a range is the source file, byte for byte, unless its
    /// metadata is removed.
    public var quality: PhotoQuality
    /// Whether the result has no date, location, camera details or other metadata (Remove metadata).
    public var removesMetadata: Bool

    /// Creates a request.
    public init(source: VideoSource, range: VideoRange? = nil, quality: PhotoQuality = .small, removesMetadata: Bool = false) {
        self.source = source
        self.range = range
        self.quality = quality
        self.removesMetadata = removesMetadata
    }
}

/// A video ready to be sent.
public struct PreparedVideo: Equatable, Sendable {
    /// The request it answers. A result whose request is not the draft's current one is stale.
    public let request: VideoPreparationRequest
    /// The private file to send; the source itself when it is sent unchanged. It stays until the
    /// source is discarded.
    public let url: URL
    /// The file name to send: the source's name with the extension of the prepared file.
    public let name: String
    /// What the prepared file holds, measured from the file itself.
    public let facts: VideoFacts

    /// Creates a result.
    public init(request: VideoPreparationRequest, url: URL, name: String, facts: VideoFacts) {
        self.request = request
        self.url = url
        self.name = name
        self.facts = facts
    }
}

/// Why a video could not be taken or prepared. Cancelling throws `CancellationError` instead.
public enum VideoPreparationError: Error, Equatable, Sendable {
    /// It is not a video, or it is damaged.
    case unreadable
    /// It is a video this device cannot play or convert.
    case unsupported
    /// The result would lose metadata of the source (date, place, camera, captions).
    case metadataNotKept
    /// The metadata of the source cannot be removed, or some was still there afterwards.
    case metadataNotRemoved
    /// There is no room for the working files.
    case noSpace
    /// The system stopped the work, for example because the app left the screen.
    case interrupted
    /// The system could not write the result.
    case failed

    /// Whether the same request can never succeed, so that offering to try again is no help.
    public var isFinal: Bool {
        switch self {
        case .unreadable, .unsupported, .metadataNotKept, .metadataNotRemoved: true
        case .noSpace, .interrupted, .failed: false
        }
    }
}

/// Copies, compresses and shortens videos in a private, protected working directory.
public protocol VideoPreparing: Sendable {
    /// Copies a file into the working directory and checks it. The caller keeps `url` readable
    /// until this returns; the file there is not changed.
    ///
    /// - Parameters:
    ///   - url: The chosen file.
    ///   - name: Its file name, made safe by the implementation.
    /// - Throws: `VideoPreparationError`, or `CancellationError` when the task was cancelled.
    func importVideo(from url: URL, name: String) async throws -> VideoSource

    /// Prepares a video, keeping the source's orientation and captions, and its metadata unless the
    /// request removes it: then the result was read again and has none. Cancelling the task
    /// stops the work and removes its partial file. A result of any size is returned: the size
    /// of the whole message is decided by `AttachmentLimitDecision`.
    ///
    /// - Parameters:
    ///   - request: What to prepare.
    ///   - progress: Called with the share done, from 0 to 1 and never decreasing, on any
    ///     thread, and not after this returns. Not called while the share is unknown.
    /// - Throws: `VideoPreparationError`, or `CancellationError` when the task was cancelled.
    func prepare(_ request: VideoPreparationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> PreparedVideo

    /// Removes the working copy of `source` and everything prepared from it.
    func discard(_ source: VideoSource) async

    /// Removes the file of a result that is no longer wanted, after another range for example.
    /// The working copy stays, also when the result is the working copy itself.
    func discard(_ result: PreparedVideo) async

    /// Removes the working files that earlier launches left. Called once at launch, before any
    /// other method.
    func removeLeftovers() async
}

extension VideoPreparing {
    /// Keeps the file until its source is discarded.
    public func discard(_ result: PreparedVideo) async {}
}
