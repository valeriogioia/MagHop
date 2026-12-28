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
        /// Whether the encodings leave out the metadata of the source (Remove metadata).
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

    /// One file of the draft: a file the user chose, never changed, or a picture that was added
    /// as a photo beside the message's one photo and travels as a file. Such a picture follows
    /// Remove metadata like the photo does.
    public struct File: Equatable, Identifiable, Sendable {
        /// Stable id, for removal.
        public var id: UUID
        /// The file name, as sent.
        public private(set) var name: String
        /// The bytes, as sent.
        public private(set) var data: Data
        /// The name and bytes of a picture as it was added, for `settingPhotoMetadata`; nil
        /// for a file, which stays as it is.
        private var added: Added?
        /// Whether `data` leaves out the metadata of the picture (Remove metadata).
        private var removesMetadata = false

        /// A picture as it was added.
        private struct Added: Equatable, Sendable {
            let name: String
            let data: Data
        }

        /// Whether this is a picture that was added as a photo.
        public var isPicture: Bool {
            added != nil
        }

        /// Creates a draft file with a safe name, as a picture when `isPicture` is true.
        public init(id: UUID = UUID(), name: String, data: Data, isPicture: Bool = false) {
            self.id = id
            self.name = LXMFAttachmentFields.safeFileName(name)
            self.data = data
            added = isPicture ? Added(name: self.name, data: data) : nil
        }

        /// Whether the bytes follow Remove metadata when it is `removed`.
        func followsPhotoMetadata(removed: Bool) -> Bool {
            added == nil || removesMetadata == removed
        }

        /// The name and bytes of the file as it was added.
        var original: (name: String, data: Data) {
            added.map { ($0.name, $0.data) } ?? (name, data)
        }

        /// The name of a picture called `name` that was written again from `source` as `encoded`. It
        /// changes only with the format, for one that cannot be written again.
        static func name(_ name: String, of source: Data, encoded: EncodedPhoto) -> String {
            let current = name as NSString
            guard !current.pathExtension.isEmpty, encoded.format != PhotoEncoder.format(of: source) else { return name }
            return "\(current.deletingPathExtension).\(encoded.format)"
        }

        /// The file with the picture written again without its metadata, or with the picture as it
        /// was added. Throws when the metadata cannot be removed: such a picture must not be sent.
        func followingPhotoMetadata(removed: Bool, encode: PhotoEncoding) async throws -> File {
            guard let added, removesMetadata != removed else { return self }
            var updated = self
            updated.removesMetadata = removed
            updated.name = added.name
            updated.data = added.data
            if removed {
                let cleaned = try await encode(added.data, .original, true)
                updated.data = cleaned.data
                updated.name = Self.name(added.name, of: added.data, encoded: cleaned)
            }
            return updated
        }
    }

    /// Encodes the bytes of a photo at a quality, with or without its metadata.
    typealias PhotoEncoding = @Sendable (Data, PhotoQuality, Bool) async throws -> EncodedPhoto

    /// The encoding with `PhotoEncoder`, off the main thread.
    @concurrent
    static func encodePhoto(_ source: Data, quality: PhotoQuality, removingMetadata: Bool) async throws -> EncodedPhoto {
        try PhotoEncoder.encode(source, quality: quality, removingMetadata: removingMetadata)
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
    /// Why the photo or a picture beside it cannot be sent; nil again once it was changed.
    public internal(set) var photoProblem: PhotoMetadataError?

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

    /// Whether the bytes of everything attached are there, so that the size is known. Until then
    /// the draft can be sent all the same: the message waits for them (`MessengerModel.send`).
    public var isReady: Bool {
        (video == nil || video?.prepared != nil) && (photo == nil || photo?.selected != nil)
    }

    /// Whether something attached is known not to work as it is: it has to be changed first.
    public var isBlocked: Bool {
        video?.phase == .failed || photoProblem != nil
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
            sourceName: name ?? Self.unnamedPhoto, source: source, quality: .small, encodings: [.small: small], removesMetadata: removingMetadata
        )
        photoProblem = nil
    }

    /// Sets the photo at `quality` before it was encoded, replacing any earlier one. The app model
    /// encodes the photo of a draft it is given. The caller checked that the bytes are an image.
    public mutating func choosePhoto(_ source: Data, name: String?, quality: PhotoQuality = .small, removingMetadata: Bool) {
        photo = Photo(
            sourceName: name ?? Self.unnamedPhoto, source: source, quality: quality, encodings: [:], removesMetadata: removingMetadata
        )
        photoProblem = nil
    }

    /// Selects a photo quality without encoding it; the app model does.
    public mutating func selectPhotoQuality(_ quality: PhotoQuality) {
        guard photo != nil, photo?.quality != quality else { return }
        photo?.quality = quality
        photoProblem = nil
    }

    /// Whether the photo or a picture beside it is still to be encoded, with Remove metadata as
    /// `removed`.
    func needsPhotoWork(removed: Bool) -> Bool {
        (photo != nil && photo?.selected == nil) || !followsPhotoMetadata(removed: removed)
    }

    /// Whether the photo and every picture beside it follow Remove metadata when it is
    /// `removed`, so that what the draft holds is what may be sent.
    public func followsPhotoMetadata(removed: Bool) -> Bool {
        (photo?.removesMetadata ?? removed) == removed && files.allSatisfy { $0.followsPhotoMetadata(removed: removed) }
    }

    /// The name of a photo that was added without one.
    static let unnamedPhoto = "Photo"
    /// The name of a dropped or pasted file that came without one.
    public static let unnamedFile = "Dropped file"

    /// Why the pictures of a draft cannot follow Remove metadata.
    public struct PhotoMetadataError: Error, Equatable, Sendable {
        /// The file name of the picture whose metadata cannot be removed; nil when it came
        /// without one, or when the picture failed for another reason.
        public let name: String?

        /// Creates the error for the picture called `name`.
        public init(name: String?) {
            self.name = name
        }

        /// Creates the error for a picture that was added as `name`, which may be the name of one
        /// that came without.
        init(chosenName name: String?) {
            self.name = name == AttachmentDraft.unnamedPhoto || name == AttachmentDraft.unnamedFile ? nil : name
        }

        /// The sentence for the user, with a long name shortened in the middle.
        public var text: String {
            guard let name else { return "Could not prepare the photo. Choose another quality or photo." }
            return "The details could not be removed from “\(FileNameText.shortened(name))”. Remove it or choose another photo."
        }
    }

    /// The draft with its photo and the pictures beside it encoded, off the main thread, to follow
    /// Remove metadata as it is now; throws for the first picture that cannot be encoded that way.
    public func settingPhotoMetadata(removed: Bool) async throws(PhotoMetadataError) -> AttachmentDraft {
        try await settingPhotoMetadata(removed: removed) { try await Self.encodePhoto($0, quality: $1, removingMetadata: $2) }
    }

    /// The same with another encoding, which tests hold.
    @concurrent
    func settingPhotoMetadata(removed: Bool, encode: @escaping PhotoEncoding) async throws(PhotoMetadataError) -> AttachmentDraft {
        var updated = self
        if var current = photo {
            // Small as well, because the screens offer it beside a larger one.
            var needed = Set(current.encodings.keys).union([current.quality, .small])
            if current.removesMetadata == removed { needed.subtract(current.encodings.keys) }
            // The selected one first: its failure is the one to tell.
            for quality in needed.sorted(by: { first, _ in first == current.quality }) {
                guard let encoded = try? await encode(current.source, quality, removed) else {
                    // Small beside another quality is only an offer.
                    if quality != current.quality, quality == .small {
                        current.encodings[quality] = nil
                        continue
                    }
                    throw PhotoMetadataError(chosenName: removed ? current.sourceName : nil)
                }
                current.encodings[quality] = encoded
            }
            current.removesMetadata = removed
            updated.photo = current
        }
        for index in files.indices {
            guard let file = try? await files[index].followingPhotoMetadata(removed: removed, encode: encode) else {
                throw PhotoMetadataError(chosenName: removed ? files[index].name : nil)
            }
            updated.files[index] = file
        }
        return updated
    }

    /// Takes the pictures of `encoded`, a copy of `source` made with another metadata choice or
    /// quality, where this draft still holds them; the selected quality stays. What was added or
    /// removed meanwhile stays so.
    public mutating func takePhotoMetadata(from encoded: AttachmentDraft, madeFrom source: AttachmentDraft) {
        if let made = encoded.photo, var current = photo, current.source == made.source {
            if current.removesMetadata == made.removesMetadata {
                current.encodings.merge(made.encodings) { $1 }
            } else {
                current.encodings = made.encodings
                current.removesMetadata = made.removesMetadata
            }
            photo = current
        }
        for index in files.indices {
            if let file = encoded.files.first(where: { $0.id == files[index].id }) { files[index] = file }
        }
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
        photoProblem = nil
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
        photoProblem = nil
    }

    /// Adds a file. Returns false when the draft already holds `maximumFiles`.
    @discardableResult
    public mutating func addFile(name: String, data: Data) -> Bool {
        guard canAddFile else { return false }
        files.append(File(name: name, data: data))
        return true
    }

    /// Adds a picture that the user added as a photo while the message's one photo is another.
    /// It travels as a file and follows Remove metadata, which the app model applies to
    /// the draft. A drawing (`PastedImage.isDrawing`) is a document and never changes. Returns
    /// false when the draft already holds `maximumFiles`.
    @discardableResult
    public mutating func addPicture(name: String, data: Data) -> Bool {
        guard canAddFile else { return false }
        let isDrawing = PastedImage.isDrawing(data, fileExtension: (name as NSString).pathExtension)
        files.append(File(name: name, data: data, isPicture: !isDrawing))
        return true
    }

    /// Removes one file; the rest of the draft stays.
    public mutating func removeFile(id: UUID) {
        files.removeAll { $0.id == id }
        photoProblem = nil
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
        photoProblem = nil
        let sentFiles = Set(sent.files.map(\.id))
        files.removeAll { sentFiles.contains($0.id) }
        if voice == sent.voice {
            voice = nil
        }
        if video?.id == sent.video?.id {
            video = nil
        }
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
        var attachments = OutgoingAttachments(
            fields: fields(), photoQuality: photo?.quality, photoName: photo?.displayName, voiceDuration: voice?.duration,
            voiceTrimmedLead: voice?.trimmedLead, video: video?.prepared,
            pictureFiles: Set(files.indices.filter { files[$0].isPicture })
        )
        attachments.isVideoFromFiles = video?.isFromFiles == true
        return attachments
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
            videoQuality: video?.quality, isVideoFromFiles: video?.isFromFiles == true
        )
    }

    /// Rebuilds a draft from a stored message's attachments (Edit message): the photo comes
    /// back as its sent bytes at Original, the files and the voice note unchanged. Pictures
    /// beside the photo are recognized again, so that they keep following Remove metadata.
    public static func restoring(_ records: [StoredAttachment], fields: LXMFAttachmentFields) -> AttachmentDraft {
        var draft = AttachmentDraft()
        if let image = fields.image {
            let name = records.first { $0.kind == .image }?.name ?? StoredAttachment.photoName(format: image.format)
            let encoded = EncodedPhoto(data: image.data, format: image.format)
            var encodings: [PhotoQuality: EncodedPhoto] = [.original: encoded]
            if let small = try? PhotoEncoder.encode(image.data, quality: .small) { encodings[.small] = small }
            draft.photo = Photo(sourceName: name, source: image.data, quality: .original, encodings: encodings)
        }
        let fileRecords = records.filter { $0.kind == .file }
        draft.files = fields.files.enumerated().map { index, file in
            File(name: file.name, data: file.data, isPicture: index < fileRecords.count && fileRecords[index].isPicture == true)
        }
        if let audio = fields.audio {
            let record = records.first { $0.kind == .audio }
            // No measured opening silence: an edited message is not a fresh recording.
            draft.voice = Voice(mode: audio.mode, data: audio.data, duration: record?.duration, trimmedLead: record?.trimmedLead)
        }
        return draft
    }
}
