// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The words recognised in one voice note on this device (RM-088), with the language that
/// recognised them and whether the person hid them. It belongs to the recording on this
/// device only: it never joins a message field, the wire payload, a log, a backup, a reply,
/// a report or a preview.
public struct VoiceTranscript: Codable, Equatable, Sendable {
    /// The conversation's peer (the chat).
    public var peer: Data
    /// The message that carries the recording.
    public var messageID: UUID
    /// The voice note attachment.
    public var attachmentID: UUID
    /// The recognised words, without quotation marks.
    public var text: String
    /// The identifier of the language that recognised them, for example "en-US".
    public var language: String
    /// Whether Hide transcript folded the result away. The text stays saved.
    public var isHidden: Bool
    /// When the recognition finished.
    public var createdAt: Date

    /// Creates a transcript record.
    public init(peer: Data, messageID: UUID, attachmentID: UUID, text: String, language: String, isHidden: Bool = false, createdAt: Date = Date()) {
        self.peer = peer
        self.messageID = messageID
        self.attachmentID = attachmentID
        self.text = text
        self.language = language
        self.isHidden = isHidden
        self.createdAt = createdAt
    }

    /// The language's name in English for Message info ("English", "Italian"), or the
    /// identifier when the system has no name for it.
    public var languageName: String {
        VoiceTranscriptionLanguage.displayName(of: language)
    }
}

/// The private store of voice note transcripts of one identity (RM-088).
///
/// Each transcript is a small JSON file beside its recording, in the message's folder of the
/// attachment store (`Attachments/<message id>/.transcript-<attachment id>`). The store
/// directory belongs to one identity, and the record names the chat, the message and the
/// attachment, so transcripts are scoped by identity, chat, message and attachment. Removing
/// the recording (Remove attachments), deleting the message or the chat, trimming old messages
/// and erasing the identity all remove the message's folder, and the transcript with it. The
/// files are excluded from device backups and written with the same file protection as the
/// messages.
///
/// The search index is kept in memory, built from the files on first use and checked against
/// them on every read, so a transcript whose source is gone never matches.
///
/// Not thread-safe: use it from the main actor, as the app model does.
public final class VoiceTranscriptStore {
    /// The attachment store whose message folders hold the transcripts.
    public let attachments: AttachmentFileStore
    /// Transcripts read or written in this session, by message and attachment.
    private var cache: [Key: VoiceTranscript] = [:]
    /// Lookups that found no file, so a bubble does not stat its folder on every draw.
    private var misses: Set<Key> = []
    /// Bumped on every change, so observers can redraw.
    public private(set) var revision = 0

    /// The cache key of one voice note.
    private struct Key: Hashable {
        let messageID: UUID
        let attachmentID: UUID
    }

    /// The name prefix of transcript files; the leading dot keeps them out of the attachment
    /// byte counts.
    static let filePrefix = ".transcript-"

    /// Opens the transcripts of the identity whose messenger store is `storeDirectory`.
    public init(storeDirectory: URL) {
        attachments = AttachmentFileStore(storeDirectory: storeDirectory)
    }

    /// The file of one transcript.
    func url(messageID: UUID, attachmentID: UUID) -> URL {
        attachments.directory.appendingPathComponent(messageID.uuidString, isDirectory: true)
            .appendingPathComponent(Self.filePrefix + attachmentID.uuidString, isDirectory: false)
    }

    /// The saved transcript of a voice note, hidden or not; nil when none is saved or its
    /// source was removed.
    public func transcript(messageID: UUID, attachmentID: UUID) -> VoiceTranscript? {
        let key = Key(messageID: messageID, attachmentID: attachmentID)
        let file = url(messageID: messageID, attachmentID: attachmentID)
        if let cached = cache[key] {
            // The folder goes with the source: a cached result outlives it only in memory.
            guard FileManager.default.fileExists(atPath: file.path) else {
                cache[key] = nil
                return nil
            }
            return cached
        }
        if misses.contains(key) { return nil }
        guard let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode(VoiceTranscript.self, from: data),
              decoded.messageID == messageID, decoded.attachmentID == attachmentID else {
            misses.insert(key)
            return nil
        }
        cache[key] = decoded
        return decoded
    }

    /// The saved transcript of the voice note of `message`, if any.
    public func transcript(of message: StoredMessage) -> VoiceTranscript? {
        guard let note = message.attachments?.first(where: { $0.kind == .audio && !$0.isRemoved }),
              let found = transcript(messageID: message.id, attachmentID: note.id), found.peer == message.peer else { return nil }
        return found
    }

    /// Saves a transcript beside its recording. Fails when the recording's folder is gone, so
    /// a late result never brings back a removed source.
    public func save(_ transcript: VoiceTranscript) throws {
        let file = url(messageID: transcript.messageID, attachmentID: transcript.attachmentID)
        let folder = file.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: folder.path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try JSONEncoder().encode(transcript)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: .atomic)
        #endif
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        let key = Key(messageID: transcript.messageID, attachmentID: transcript.attachmentID)
        cache[key] = transcript
        misses.remove(key)
        revision += 1
    }

    /// Hide transcript (true) or reveal the saved result (false). The words and the language
    /// stay. Returns false when no transcript is saved.
    @discardableResult
    public func setHidden(_ hidden: Bool, messageID: UUID, attachmentID: UUID) -> Bool {
        guard var saved = transcript(messageID: messageID, attachmentID: attachmentID) else { return false }
        guard saved.isHidden != hidden else { return true }
        saved.isHidden = hidden
        return (try? save(saved)) != nil
    }

    /// Removes the transcripts of a message (for example after its audio was removed), from
    /// disk and from the index.
    public func remove(messageID: UUID) {
        let folder = attachments.directory.appendingPathComponent(messageID.uuidString, isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for file in files where file.lastPathComponent.hasPrefix(Self.filePrefix) {
                try? FileManager.default.removeItem(at: file)
            }
        }
        forget(messageID: messageID)
    }

    /// Drops the index entries of a message whose folder another path removed.
    public func forget(messageID: UUID) {
        for key in cache.keys where key.messageID == messageID {
            cache[key] = nil
        }
        misses = misses.filter { $0.messageID != messageID }
        revision += 1
    }

    /// The saved transcripts of `messages` (hidden ones included), in message order: the
    /// conversation's search index.
    public func transcripts(in messages: [StoredMessage]) -> [(message: StoredMessage, transcript: VoiceTranscript)] {
        messages.compactMap { message in
            guard message.hasAttachments, let found = transcript(of: message) else { return nil }
            return (message, found)
        }
    }
}
