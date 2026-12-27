// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What kind of attachment a message carries, by the LXMF field it travels in.
public enum AttachmentKind: String, Codable, Equatable, Sendable {
    /// The one photo of a message (`FIELD_IMAGE`).
    case image
    /// A named file (`FIELD_FILE_ATTACHMENTS`).
    case file
    /// The one voice note of a message (`FIELD_AUDIO`).
    case audio
}

/// Whether the app can show or play an attachment it holds.
public enum AttachmentUsability: String, Codable, Equatable, Sendable {
    /// It was checked and can be previewed, opened or played.
    case ready
    /// Audio in a format this device cannot play (for example Codec2). It can be saved to
    /// Files.
    case unsupportedAudio
    /// Image bytes that do not decode as an image. They can be saved to Files.
    case unreadableImage
}

/// What the check of a named file that may be a video said (`VideoInspecting`). It is kept with
/// the record on this device only.
public enum StoredVideoState: String, Codable, Equatable, Sendable {
    /// The complete file is here and still to be checked. Nothing about it is shown.
    case unchecked
    /// Its check had no result, because it took too long or iOS stopped it. It is checked again.
    /// The text of its message shows, but nothing about the file except its size.
    case undecided
    /// It plays in the conversation.
    case playable
    /// This device cannot play it. It can be saved and shared.
    case unsupported
}

/// The quality a photo or a video is sent at. The pixel sizes and the compression here are those
/// of photos; `VideoPreparing` has its own.
public enum PhotoQuality: String, Codable, CaseIterable, Equatable, Sendable {
    /// Re-encoded to at most `maximumPixelSize` on the long side: the default.
    case small
    /// Re-encoded to a larger size.
    case medium
    /// The source bytes, unchanged.
    case original

    /// The label of the quality control.
    public var title: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .original: return "Original"
        }
    }

    /// Longest side in pixels of a re-encoded photo; nil keeps the source.
    public var maximumPixelSize: Int? {
        switch self {
        case .small: return 640
        case .medium: return 1600
        case .original: return nil
        }
    }

    /// JPEG compression quality of a re-encoded photo.
    public var compressionQuality: Double {
        switch self {
        case .small: return 0.6
        case .medium: return 0.75
        case .original: return 1
        }
    }
}

/// One attachment of a stored message. Its bytes live in the private attachment store
/// (`AttachmentFileStore`) until the user removes them; this record, the caption and the
/// receipt stay.
public struct StoredAttachment: Codable, Equatable, Identifiable, Sendable {
    /// Stable id; also the name of its file in the attachment store.
    public var id: UUID
    /// The field it travels in.
    public var kind: AttachmentKind
    /// The file name for files; a name derived from the format for photos and voice notes.
    public var name: String
    /// Size of the attachment's bytes.
    public var size: Int
    /// The image format ("jpg", "webp") of a photo.
    public var format: String?
    /// The LXMF audio mode of a voice note (`LXMFAudioMode`).
    public var audioMode: UInt8?
    /// Duration of a voice note in seconds, when known.
    public var duration: Double?
    /// The quality a photo was sent at, for our own photos.
    public var quality: PhotoQuality?
    /// Whether the app can show or play it.
    public var usability: AttachmentUsability
    /// Whether the user removed the local copy (Remove attachments). The record stays.
    public var isRemoved: Bool
    /// Upright width in pixels of a photo, measured from its checked bytes when stored, so that
    /// a conversation can lay it out without decoding it. Nil for older records.
    public var pixelWidth: Int?
    /// Upright height in pixels of a photo, as `pixelWidth`.
    public var pixelHeight: Int?
    /// The EXIF orientation of a photo's source (1 to 8), as `pixelWidth`.
    public var orientation: UInt8?
    /// Seconds of opening silence removed from our voice note before it was encoded (RM-086),
    /// for Message info on this device only. Nil when nothing was removed. Never sent.
    public var trimmedLead: Double?
    /// What the video check said about a named file; nil for a file that is not a video. The
    /// duration and the pixel size above are the video's then.
    public var video: StoredVideoState?
    /// How often the check of a received video was started without an end; nil once it ended.
    public var videoChecks: Int?
    /// How often the check of a received video had no result; nil before and after a verdict.
    public var undecidedVideoChecks: Int?
    /// Whether a file of ours is a picture that was added as a photo, so that Edit message lets
    /// it follow Remove metadata again. Nil for other files. Never sent.
    public var isPicture: Bool?
    /// Whether a video of ours was added from Files on iPhone or iPad, so that Edit message sends
    /// the same bytes again. Nil for other files. Never sent.
    public var isFromFiles: Bool?

    /// Creates an attachment record.
    public init(
        id: UUID = UUID(),
        kind: AttachmentKind,
        name: String,
        size: Int,
        format: String? = nil,
        audioMode: UInt8? = nil,
        duration: Double? = nil,
        quality: PhotoQuality? = nil,
        usability: AttachmentUsability = .ready,
        isRemoved: Bool = false,
        geometry: PhotoGeometry? = nil,
        trimmedLead: Double? = nil,
        video: StoredVideoState? = nil,
        isPicture: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.size = size
        self.format = format
        self.audioMode = audioMode
        self.duration = duration
        self.quality = quality
        self.usability = usability
        self.isRemoved = isRemoved
        pixelWidth = geometry?.pixelWidth
        pixelHeight = geometry?.pixelHeight
        orientation = geometry?.orientation
        self.trimmedLead = trimmedLead
        self.video = video
        self.isPicture = isPicture
    }

    /// Whether it may be a video and has no verdict yet.
    public var isUncheckedVideo: Bool {
        video == .unchecked || video == .undecided
    }

    /// Whether it was checked and is a video, playable here or not.
    public var isVideo: Bool {
        video == .playable || video == .unsupported
    }

    /// The record after the video check of a received file.
    public func checked(_ verdict: VideoVerdict) -> StoredAttachment {
        var record = self
        switch verdict {
        case .playable(let facts):
            record.video = .playable
            record.duration = facts.duration
            record.pixelWidth = facts.geometry?.pixelWidth
            record.pixelHeight = facts.geometry?.pixelHeight
            record.orientation = facts.geometry?.orientation
        case .unsupported:
            record.video = .unsupported
        case .notVideo:
            record.video = nil
        case .undecided:
            record.video = .undecided
        }
        return record
    }

    /// The name shown for a photo without a file name: "Photo.jpg".
    public static func photoName(format: String) -> String {
        "Photo.\(format)"
    }

    /// The name of a voice note's file when it is saved: "Voice note.ogg" for Opus in Ogg,
    /// "Voice note.c2" for Codec2, "Voice note.audio" otherwise.
    public static func voiceNoteName(mode: UInt8) -> String {
        if mode == LXMFAudioMode.opusOgg { return "Voice note.ogg" }
        if LXMFAudioMode.isCodec2(mode) { return "Voice note.c2" }
        return "Voice note.audio"
    }
}

/// The attachments of a message as they go to the engine: the LXMF fields with their bytes,
/// plus how they were made (photo quality), so that the store can describe them.
public struct OutgoingAttachments: Equatable, Sendable {
    /// The fields, with the bytes that are sent.
    public var fields: LXMFAttachmentFields
    /// The quality the photo was encoded at, if there is a photo.
    public var photoQuality: PhotoQuality?
    /// The source file name of the photo, for display on this device only.
    public var photoName: String?
    /// The duration of the voice note, if known.
    public var voiceDuration: Double?
    /// Seconds removed from the start of the voice note before encoding, kept locally only.
    public var voiceTrimmedLead: Double?
    /// The prepared video, which is copied from its file and never read into `fields`. It goes
    /// first among the named files.
    public var video: PreparedVideo?
    /// Whether the video was added from Files on iPhone or iPad, kept locally only.
    public var isVideoFromFiles = false
    /// The positions in `fields.files` of pictures added as photos, kept locally only.
    public var pictureFiles: Set<Int>

    /// Creates outgoing attachments.
    public init(fields: LXMFAttachmentFields = LXMFAttachmentFields(), photoQuality: PhotoQuality? = nil,
                photoName: String? = nil, voiceDuration: Double? = nil, voiceTrimmedLead: Double? = nil,
                video: PreparedVideo? = nil, pictureFiles: Set<Int> = []) {
        self.fields = fields
        self.photoQuality = photoQuality
        self.photoName = photoName
        self.voiceDuration = voiceDuration
        self.voiceTrimmedLead = voiceTrimmedLead
        self.video = video
        self.pictureFiles = pictureFiles
    }

    /// Whether nothing is attached.
    public var isEmpty: Bool {
        fields.isEmpty && video == nil
    }
}
