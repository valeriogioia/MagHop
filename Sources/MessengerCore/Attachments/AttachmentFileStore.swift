// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The private copies of attachment bytes, one file per attachment under
/// `<store directory>/Attachments/<message id>/<attachment id>`. Nothing here is visible
/// to other apps; the user exports a copy with an explicit save or share.
public struct AttachmentFileStore: Sendable {
    /// The root directory of the attachment files.
    public let directory: URL

    /// Creates the store under a messenger store directory.
    public init(storeDirectory: URL) {
        directory = storeDirectory.appendingPathComponent("Attachments", isDirectory: true)
    }

    /// The file of one attachment.
    public func url(messageID: UUID, attachmentID: UUID) -> URL {
        directory.appendingPathComponent(messageID.uuidString, isDirectory: true)
            .appendingPathComponent(attachmentID.uuidString, isDirectory: false)
    }

    /// Writes the bytes of one attachment, replacing an earlier copy.
    public func write(_ data: Data, messageID: UUID, attachmentID: UUID) throws {
        try write(data, to: url(messageID: messageID, attachmentID: attachmentID))
    }

    /// The bytes of one attachment, or nil when they were removed or never stored.
    public func read(messageID: UUID, attachmentID: UUID) -> Data? {
        try? Data(contentsOf: url(messageID: messageID, attachmentID: attachmentID))
    }

    /// Copies a file in as an attachment without reading it into memory.
    public func copy(_ source: URL, messageID: UUID, attachmentID: UUID) throws {
        let file = url(messageID: messageID, attachmentID: attachmentID)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: source, to: file)
        #if os(iOS)
        // The working copy may be locked with the device; the stored one resumes in the background.
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path)
        #endif
    }

    /// The local still picture of a video, a hidden file beside it that never leaves the device.
    public func posterURL(messageID: UUID, attachmentID: UUID) -> URL {
        url(messageID: messageID, attachmentID: attachmentID).deletingLastPathComponent()
            .appendingPathComponent(".\(attachmentID.uuidString).poster.jpg", isDirectory: false)
    }

    /// The private copy of what was chosen for an attachment that is still to be prepared, hidden
    /// beside it. The attachment itself has no file until it may be sent: whatever finds it
    /// missing sends nothing, also an earlier version of the app that opens this store.
    func sourceURL(messageID: UUID, attachmentID: UUID) -> URL {
        url(messageID: messageID, attachmentID: attachmentID).deletingLastPathComponent()
            .appendingPathComponent(".\(attachmentID.uuidString).source", isDirectory: false)
    }

    /// The prepared file of an attachment whose message may not be sent yet, hidden like its source.
    func preparedURL(messageID: UUID, attachmentID: UUID) -> URL {
        url(messageID: messageID, attachmentID: attachmentID).deletingLastPathComponent()
            .appendingPathComponent(".\(attachmentID.uuidString).prepared", isDirectory: false)
    }

    /// Copies a file into a message's folder as `file`, in one step, without reading it into memory.
    func copy(_ source: URL, to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Under another name first: a copy that was cut off is never taken for the file.
        let part = folder.appendingPathComponent(".\(UUID().uuidString).part", isDirectory: false)
        do {
            try FileManager.default.copyItem(at: source, to: part)
            #if os(iOS)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: part.path)
            #endif
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: part, to: file)
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
    }

    /// Writes bytes into a message's folder as `file`, readable after the first unlock, so that a
    /// send can resume in the background.
    func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    /// Gives a prepared file its own name, so that its message can be sent. One that has it
    /// already, because the app ended in between, stays.
    func release(messageID: UUID, attachmentID: UUID) throws {
        let prepared = preparedURL(messageID: messageID, attachmentID: attachmentID)
        let file = url(messageID: messageID, attachmentID: attachmentID)
        guard FileManager.default.fileExists(atPath: prepared.path) else {
            guard FileManager.default.fileExists(atPath: file.path) else { throw CocoaError(.fileNoSuchFile) }
            return
        }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: prepared, to: file)
    }

    /// Takes back the own name of a file that was released but not sent, for the same reason as
    /// `release`.
    func withhold(messageID: UUID, attachmentID: UUID) {
        let prepared = preparedURL(messageID: messageID, attachmentID: attachmentID)
        guard !FileManager.default.fileExists(atPath: prepared.path) else { return }
        try? FileManager.default.moveItem(at: url(messageID: messageID, attachmentID: attachmentID), to: prepared)
    }

    /// Writes the still picture of a video, protected as the video is.
    public func writePoster(_ data: Data, messageID: UUID, attachmentID: UUID) throws {
        let file = posterURL(messageID: messageID, attachmentID: attachmentID)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    /// Removes one attachment and its still picture, and keeps the rest of the message. Returns
    /// the number of attachment bytes freed.
    @discardableResult
    public func remove(messageID: UUID, attachmentID: UUID) -> Int {
        let file = url(messageID: messageID, attachmentID: attachmentID)
        let freed = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: posterURL(messageID: messageID, attachmentID: attachmentID))
        return freed
    }

    /// Removes every file of a message. Returns the number of bytes freed.
    @discardableResult
    public func removeAll(messageID: UUID) -> Int {
        let folder = directory.appendingPathComponent(messageID.uuidString, isDirectory: true)
        let freed = bytes(in: folder)
        try? FileManager.default.removeItem(at: folder)
        return freed
    }

    /// Bytes held for a message.
    public func bytes(messageID: UUID) -> Int {
        bytes(in: directory.appendingPathComponent(messageID.uuidString, isDirectory: true))
    }

    /// Removes the files of messages that are not in `keep` (after messages were trimmed or
    /// deleted).
    public func removeAll(except keep: Set<UUID>) {
        guard let folders = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent), !keep.contains(id) else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Stores the bytes of outgoing attachments and returns their records, in field order:
    /// the photo, then the video, then the files, then the voice note.
    public func store(_ attachments: OutgoingAttachments, messageID: UUID) throws -> [StoredAttachment] {
        var records: [StoredAttachment] = []
        let fields = attachments.fields
        if let image = fields.image {
            let record = StoredAttachment(
                kind: .image, name: attachments.photoName ?? StoredAttachment.photoName(format: image.format), size: image.data.count,
                format: image.format, quality: attachments.photoQuality, geometry: PhotoGeometry.read(image.data)
            )
            try write(image.data, messageID: messageID, attachmentID: record.id)
            records.append(record)
        }
        if let video = attachments.video {
            var record = StoredAttachment(
                kind: .file, name: video.name, size: video.facts.size, duration: video.facts.duration, quality: video.request.quality,
                geometry: video.facts.geometry, video: .playable
            )
            record.isFromFiles = attachments.isVideoFromFiles ? true : nil
            try copy(video.url, messageID: messageID, attachmentID: record.id)
            guard FileExport.isComplete(record, at: url(messageID: messageID, attachmentID: record.id)) else {
                throw CocoaError(.fileWriteUnknown)
            }
            records.append(record)
        }
        for (index, file) in fields.files.enumerated() {
            let record = StoredAttachment(
                kind: .file, name: file.name, size: file.data.count, isPicture: attachments.pictureFiles.contains(index) ? true : nil
            )
            try write(file.data, messageID: messageID, attachmentID: record.id)
            records.append(record)
        }
        if let audio = fields.audio {
            let record = StoredAttachment(
                kind: .audio, name: StoredAttachment.voiceNoteName(mode: audio.mode), size: audio.data.count,
                audioMode: audio.mode, duration: attachments.voiceDuration,
                usability: ReceivedAttachments.audioUsability(mode: audio.mode, data: audio.data).usability,
                trimmedLead: attachments.voiceTrimmedLead
            )
            try write(audio.data, messageID: messageID, attachmentID: record.id)
            records.append(record)
        }
        return records
    }

    /// The fields of a stored outgoing message, read back from its files, so that a retry or a
    /// resumed send carries the same bytes (and the same message hash). Nil when a file is
    /// missing.
    public func fields(for records: [StoredAttachment], messageID: UUID) -> LXMFAttachmentFields? {
        var fields = LXMFAttachmentFields()
        for record in records {
            // Mapped, so that a video is read from disk as it is packed and not kept twice in memory.
            guard !record.isRemoved,
                  let data = try? Data(contentsOf: url(messageID: messageID, attachmentID: record.id), options: .mappedIfSafe) else {
                return nil
            }
            switch record.kind {
            case .image:
                fields.image = .init(format: record.format ?? "jpg", data: data)
            case .file:
                fields.files.append(.init(name: record.name, data: data))
            case .audio:
                fields.audio = .init(mode: record.audioMode ?? LXMFAudioMode.opusOgg, data: data)
            }
        }
        return fields
    }

    /// The total size of the regular files under a directory. Hidden files (the local
    /// transcripts of voice notes) are not attachment bytes.
    private func bytes(in folder: URL) -> Int {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total = 0
        for case let file as URL in enumerator {
            total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }
}

/// Checks the attachments of a received message before anything previews them.
public enum ReceivedAttachments {
    /// The records and bytes of a received message's attachments, each checked: images must
    /// decode, Opus voice notes must parse as Ogg Opus, other audio is kept as unsupported.
    /// Files are kept as named; Quick Look decides later whether it can preview them.
    public static func records(for fields: LXMFAttachmentFields) -> [(record: StoredAttachment, data: Data)] {
        var result: [(StoredAttachment, Data)] = []
        if let image = fields.image {
            let usable = PhotoEncoder.validate(image.data) != nil
            result.append((StoredAttachment(
                kind: .image, name: StoredAttachment.photoName(format: image.format), size: image.data.count, format: image.format,
                usability: usable ? .ready : .unreadableImage,
                // Measured only from bytes that passed the check, after the whole file arrived.
                geometry: usable ? PhotoGeometry.read(image.data) : nil
            ), image.data))
        }
        for file in fields.files {
            result.append((StoredAttachment(kind: .file, name: LXMFAttachmentFields.safeFileName(file.name), size: file.data.count), file.data))
        }
        if let audio = fields.audio {
            let check = audioUsability(mode: audio.mode, data: audio.data)
            result.append((StoredAttachment(
                kind: .audio, name: StoredAttachment.voiceNoteName(mode: audio.mode), size: audio.data.count, audioMode: audio.mode,
                duration: check.duration, usability: check.usability
            ), audio.data))
        }
        return result
    }

    /// Whether a voice note can be played here: Opus in Ogg that parses, with audio packets.
    public static func audioUsability(mode: UInt8, data: Data) -> (usability: AttachmentUsability, duration: Double?) {
        guard mode == LXMFAudioMode.opusOgg, let stream = try? OggOpusStream.read(data), !stream.packets.isEmpty,
              stream.channels <= 2 else {
            return (.unsupportedAudio, nil)
        }
        return (.ready, stream.duration)
    }
}
