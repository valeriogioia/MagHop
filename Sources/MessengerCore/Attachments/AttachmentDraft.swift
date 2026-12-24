// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The attachments of a message being written: at most one photo, named files, and at most
/// one voice note, with the caption kept by the composer (`mvp-attachments-*` boards). A video
/// takes the place of the photo and the voice note (`mvp-video-compose-*` boards).
///
/// Every size the composer shows comes from here, computed from the exact bytes that would be
/// sent: the photo at each quality, the files unchanged, and the total of the complete packed
/// message with the caption, fields and envelope.
public struct AttachmentDraft: Equatable, Sendable {
    /// The photo of the draft, with its encodings.
    public struct Photo: Equatable, Sendable {
        /// The name the picker gave it ("Lake cabin.heic"), or "Photo".
        public var sourceName: String
        /// The bytes of the source.
        public var source: Data
        /// The selected quality.
        public var quality: PhotoQuality
        /// The encoding at each quality computed so far.
        public var encodings: [PhotoQuality: EncodedPhoto]
        /// Whether the encodings leave out the metadata of the source (Remove photo metadata).
        public var removesMetadata = false

        /// The encoding sent at the selected quality.
        public var selected: EncodedPhoto? {
            encodings[quality]
        }

        /// The display name for the selected encoding: the source name with the sent format's
        /// extension ("Lake cabin.jpg").
        public var displayName: String {
            let format = selected?.format ?? "jpg"
            let stem = (sourceName as NSString).deletingPathExtension
            return "\(stem.isEmpty ? "Photo" : stem).\(format)"
        }
    }

    /// One file of the draft.
    public struct File: Equatable, Identifiable, Sendable {
        /// Stable id, for removal.
        public var id: UUID
        /// The file name, as sent.
        public var name: String
        /// The bytes, unchanged.
        public var data: Data

        /// Creates a draft file with a safe name.
        public init(id: UUID = UUID(), name: String, data: Data) {
            self.id = id
            self.name = LXMFAttachmentFields.safeFileName(name)
            self.data = data
        }
    }

    /// The voice note of the draft (the seam with the voice note recorder).
    public typealias Voice = VoiceNoteDraft

    /// What adding an item would replace, so that the composer can confirm it first.
    public enum Replacement: Equatable, Sendable {
        /// Nothing is replaced.
        case none
        /// The current photo would be replaced (a message carries one photo).
        case photo
        /// The current voice note would be replaced (a message carries one voice note).
        case voiceNote
        /// The current video would be replaced (a message carries one video, without an inline
        /// photo or a voice note).
        case video
    }

    /// The photo, if any.
    public private(set) var photo: Photo?
    /// The files, in the order they were added.
    public private(set) var files: [File] = []
    /// The voice note, if any.
    public private(set) var voice: Voice?
    /// The video, if any. `MessengerModel` keeps and prepares it and puts it here (see
    /// `MessengerModel+Videos`).
    public internal(set) var video: VideoDraft?

    /// Most files in one message.
    public static let maximumFiles = 10

    /// Creates an empty draft.
    public init() {}

    /// The same draft with `video` as its video.
    public func with(video: VideoDraft?) -> AttachmentDraft {
        var draft = self
        draft.video = video
        return draft
    }

    /// Whether nothing is attached.
    public var isEmpty: Bool {
        photo == nil && files.isEmpty && voice == nil && video == nil
    }

    /// Whether everything attached is ready to be sent: a video must be prepared first.
    public var isReady: Bool {
        video == nil || video?.prepared != nil
    }

    /// Number of attached items.
    public var count: Int {
        (photo == nil ? 0 : 1) + files.count + (voice == nil ? 0 : 1) + (video == nil ? 0 : 1)
    }

    /// "1 attachment", "3 attachments".
    public var countText: String {
        count == 1 ? "1 attachment" : "\(count) attachments"
    }

    /// What adding a photo would replace.
    public var photoReplacement: Replacement {
        video != nil ? .video : photo == nil ? .none : .photo
    }

    /// What adding a voice note would replace.
    public var voiceReplacement: Replacement {
        video != nil ? .video : voice == nil ? .none : .voiceNote
    }

    /// What adding a video would replace, each asked for on its own.
    public var videoReplacements: [Replacement] {
        (photo == nil ? [] : [.photo]) + (voice == nil ? [] : [.voiceNote]) + (video == nil ? [] : [.video])
    }

    /// Whether another file can be added. The video travels as a named file too.
    public var canAddFile: Bool {
        files.count + (video == nil ? 0 : 1) < Self.maximumFiles
    }

    /// Sets the photo at Small, replacing any earlier one (confirm with `photoReplacement`
    /// first), with or without its metadata. Throws when the bytes are not a readable image.
    public mutating func setPhoto(_ source: Data, name: String?, removingMetadata: Bool = false) throws(PhotoEncoder.EncodeError) {
        let small = try PhotoEncoder.encode(source, quality: .small, removingMetadata: removingMetadata)
        photo = Photo(
            sourceName: name ?? "Photo", source: source, quality: .small, encodings: [.small: small], removesMetadata: removingMetadata
        )
    }

    /// The draft with its photo encoded again, off the main thread, to follow Remove photo
    /// metadata as it is now; nil when the photo cannot be encoded that way.
    @concurrent
    public func settingPhotoMetadata(removed: Bool) async -> AttachmentDraft? {
        guard var current = photo, current.removesMetadata != removed else { return self }
        current.removesMetadata = removed
        for quality in Array(current.encodings.keys) {
            guard let encoded = try? PhotoEncoder.encode(current.source, quality: quality, removingMetadata: removed) else { return nil }
            current.encodings[quality] = encoded
        }
        var updated = self
        updated.photo = current
        return updated
    }

    /// Selects a photo quality, encoding it when needed.
    public mutating func setPhotoQuality(_ quality: PhotoQuality) throws(PhotoEncoder.EncodeError) {
        guard var current = photo else { return }
        if current.encodings[quality] == nil {
            current.encodings[quality] = try PhotoEncoder.encode(
                current.source, quality: quality, removingMetadata: current.removesMetadata
            )
        }
        current.quality = quality
        photo = current
    }

    /// Encodes the photo at every quality, so that their sizes can be shown.
    public mutating func encodeAllQualities() {
        guard var current = photo else { return }
        for quality in PhotoQuality.allCases where current.encodings[quality] == nil {
            current.encodings[quality] = try? PhotoEncoder.encode(
                current.source, quality: quality, removingMetadata: current.removesMetadata
            )
        }
        photo = current
    }

    /// Removes the photo; the rest of the draft stays.
    public mutating func removePhoto() {
        photo = nil
    }

    /// Adds a file. Returns false when the draft already holds `maximumFiles`.
    @discardableResult
    public mutating func addFile(name: String, data: Data) -> Bool {
        guard canAddFile else { return false }
        files.append(File(name: name, data: data))
        return true
    }

    /// Removes one file; the rest of the draft stays.
    public mutating func removeFile(id: UUID) {
        files.removeAll { $0.id == id }
    }

    /// Sets the voice note, replacing any earlier one (confirm with `voiceReplacement` first).
    public mutating func setVoice(_ voice: Voice) {
        self.voice = voice
    }

    /// Removes the voice note.
    public mutating func removeVoice() {
        voice = nil
    }

    /// Removes everything.
    public mutating func clear() {
        self = AttachmentDraft()
    }

    /// Removes the items of `sent`, the draft as it was when it was handed to a send, and keeps
    /// what was added since. The photo is recognized by its source, so it goes also when
    /// another quality was selected or encoded meanwhile.
    public mutating func removeSent(_ sent: AttachmentDraft) {
        if let source = sent.photo?.source, photo?.source == source {
            photo = nil
        }
        let sentFiles = Set(sent.files.map(\.id))
        files.removeAll { sentFiles.contains($0.id) }
        if voice == sent.voice {
            voice = nil
        }
        if video?.id == sent.video?.id {
            video = nil
        }
    }

    /// Takes the photo of `encoded`, a copy of this draft whose photo was encoded at another
    /// quality or with another metadata choice, and keeps the files and the voice note as they
    /// are now. Returns false, without a change, when this draft has no photo or another one.
    @discardableResult
    public mutating func takePhotoQuality(from encoded: AttachmentDraft) -> Bool {
        guard let updated = encoded.photo, updated.source == photo?.source else { return false }
        photo = updated
        return true
    }

    /// The fields as they would be sent, with the photo at `quality` (the selected one when
    /// nil).
    public func fields(photoQuality quality: PhotoQuality? = nil) -> LXMFAttachmentFields {
        var fields = LXMFAttachmentFields()
        if let photo, let encoded = photo.encodings[quality ?? photo.quality] ?? photo.selected {
            fields.image = .init(format: encoded.format, data: encoded.data)
        }
        fields.files = files.map { .init(name: $0.name, data: $0.data) }
        if let voice {
            fields.audio = .init(mode: voice.mode, data: voice.data)
        }
        return fields
    }

    /// The attachments to hand to the app model.
    public var outgoing: OutgoingAttachments {
        OutgoingAttachments(
            fields: fields(), photoQuality: photo?.quality, photoName: photo?.displayName, voiceDuration: voice?.duration,
            voiceTrimmedLead: voice?.trimmedLead, video: video?.prepared
        )
    }

    /// The exact packed length of the message with `caption`, with the photo at `quality`, and
    /// with the delivery receipt marker when `carriesReceiptMarker` is true.
    public func total(caption: String, photoQuality quality: PhotoQuality? = nil, carriesReceiptMarker: Bool = false) -> Int {
        MessageSizing.packedLength(
            content: caption, attachments: fields(photoQuality: quality),
            unloadedFiles: video?.prepared.map { [.init(name: $0.name, size: $0.facts.size)] } ?? [],
            carriesReceiptMarker: carriesReceiptMarker
        )
    }

    /// The size of the photo at a quality, when it was encoded.
    public func photoSize(at quality: PhotoQuality) -> Int? {
        photo?.encodings[quality]?.data.count
    }

    /// The limit decision for the draft with `caption`, against the selected relay, with the
    /// delivery receipt marker when `carriesReceiptMarker` is true.
    public func limitDecision(caption: String, relay: RelaySelection?, carriesReceiptMarker: Bool = false) -> AttachmentLimitDecision {
        let smallTotal: Int?
        if let photo, photo.quality != .small, photo.encodings[.small] != nil {
            smallTotal = total(caption: caption, photoQuality: .small, carriesReceiptMarker: carriesReceiptMarker)
        } else {
            smallTotal = nil
        }
        return AttachmentLimitDecision(
            total: total(caption: caption, carriesReceiptMarker: carriesReceiptMarker), smallTotal: smallTotal, relay: relay,
            videoQuality: video?.quality
        )
    }

    /// Rebuilds a draft from a stored message's attachments (Edit message): the photo comes
    /// back as its sent bytes at Original, the files and the voice note unchanged.
    public static func restoring(_ records: [StoredAttachment], fields: LXMFAttachmentFields) -> AttachmentDraft {
        var draft = AttachmentDraft()
        if let image = fields.image {
            let name = records.first { $0.kind == .image }?.name ?? StoredAttachment.photoName(format: image.format)
            let encoded = EncodedPhoto(data: image.data, format: image.format)
            var encodings: [PhotoQuality: EncodedPhoto] = [.original: encoded]
            if let small = try? PhotoEncoder.encode(image.data, quality: .small) { encodings[.small] = small }
            draft.photo = Photo(sourceName: name, source: image.data, quality: .original, encodings: encodings)
        }
        draft.files = fields.files.map { File(name: $0.name, data: $0.data) }
        if let audio = fields.audio {
            let record = records.first { $0.kind == .audio }
            // No measured opening silence: an edited message is not a fresh recording.
            draft.voice = Voice(mode: audio.mode, data: audio.data, duration: record?.duration, trimmedLead: record?.trimmedLead)
        }
        return draft
    }
}
