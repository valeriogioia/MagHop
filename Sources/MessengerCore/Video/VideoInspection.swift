// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What the check of a complete movie file learned about it.
public struct VideoFacts: Codable, Equatable, Sendable {
    /// The duration in seconds, or nil when the file does not say.
    public var duration: Double?
    /// The size of the picture, upright, or nil when the file does not say.
    public var geometry: PhotoGeometry?
    /// Whether the movie has sound.
    public var hasAudio: Bool
    /// Whether the movie holds subtitle or closed caption tracks.
    public var hasCaptions: Bool
    /// The size of the checked file in bytes.
    public var size: Int

    /// Creates the facts.
    public init(duration: Double?, geometry: PhotoGeometry?, hasAudio: Bool, hasCaptions: Bool, size: Int) {
        self.duration = duration
        self.geometry = geometry
        self.hasAudio = hasAudio
        self.hasCaptions = hasCaptions
        self.size = size
    }
}

/// The result of checking a file that may be a video.
public enum VideoVerdict: Equatable, Sendable {
    /// A video within limits that this device plays.
    case playable(VideoFacts)
    /// A video that this device cannot play, or one outside the limits. It can be saved and
    /// shared, and shows "Can’t play this format".
    case unsupported
    /// Not a video, whatever its name says. It stays a plain file.
    case notVideo
    /// The check did not come to an end: it took too long, was cancelled, or iOS stopped it. This
    /// says nothing about the file, which can be checked again.
    case undecided

    /// The facts of a playable video; nil otherwise.
    public var facts: VideoFacts? {
        if case .playable(let facts) = self { return facts }
        return nil
    }
}

/// Checks movie files and draws their posters.
///
/// The files are untrusted. An implementation reads them from disk without loading them whole,
/// ends within its own time limits, and answers `.unsupported`, `.undecided` or nil instead of
/// failing. It never follows a reference from the file to another file or to the network.
public protocol VideoInspecting: Sendable {
    /// Whether a file could be a video, from its name alone. Cheap; decides only whether to run
    /// `inspect(_:name:)`.
    func isCandidate(name: String) -> Bool

    /// Checks a complete file.
    ///
    /// - Parameters:
    ///   - url: The local file. Its path has no extension when it is in the attachment store.
    ///   - name: The file name the sender gave it, a hint only.
    func inspect(_ url: URL, name: String) async -> VideoVerdict

    /// A still picture of a playable video as JPEG, upright and uncropped, or nil when none can
    /// be made within the limits.
    ///
    /// - Parameters:
    ///   - url: The local file.
    ///   - name: The file name, a hint only.
    ///   - time: The position in seconds.
    ///   - maximumPixelSize: The longest side in pixels.
    func poster(of url: URL, name: String, at time: Double, maximumPixelSize: Int) async -> Data?
}
