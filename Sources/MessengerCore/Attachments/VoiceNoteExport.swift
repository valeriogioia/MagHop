// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Saving and sharing the original audio of a voice note (RM-085, `mvp-voice-actions-*`,
/// `mvp-voice-export-*` and `mvp-voice-availability-*` boards): when the two actions are
/// offered, the suggested file name, the extension and content type of each audio mode, the
/// one protected temporary copy handed to iOS, and the notice shown before the first export.
public enum VoiceNoteExport {
    /// The two export actions.
    public enum Action: String, Equatable, Sendable, CaseIterable {
        /// Save to Files: the system document picker.
        case saveToFiles
        /// Share…: the system share sheet.
        case share

        /// The label in the message menu and in Message info.
        public var title: String {
            switch self {
            case .saveToFiles: return AttachmentSaveText.save
            case .share: return "Share…"
            }
        }

        /// The VoiceOver custom action on the message.
        public var accessibilityTitle: String {
            switch self {
            case .saveToFiles: return "Save voice note to Files"
            case .share: return "Share voice note"
            }
        }

        /// The SF Symbol at the trailing edge of the menu row.
        public var systemImage: String {
            switch self {
            case .saveToFiles: return "folder"
            case .share: return "square.and.arrow.up"
            }
        }
    }

    /// The confirmation shown for two seconds after a confirmed save.
    public static let savedText = AttachmentSaveText.saved
    /// The title of the alert after a save that failed.
    public static let failureTitle = "Couldn’t save the voice note"
    /// The explanation of the alert after a save that failed.
    public static let failureText = "The original is still in this chat."

    /// Whether Save to Files and Share… are offered for an attachment: a voice note whose
    /// complete original is held on this device. A complete local recording and complete
    /// incoming bytes that passed verification qualify, including audio this device cannot
    /// play; partial, interrupted or removed audio does not.
    ///
    /// - Parameters:
    ///   - attachment: The attachment record.
    ///   - localByteCount: The size of its private copy, or nil when there is none.
    public static func isAvailable(_ attachment: StoredAttachment, localByteCount: Int?) -> Bool {
        guard attachment.kind == .audio, !attachment.isRemoved else { return false }
        switch attachment.usability {
        case .ready, .unsupportedAudio: break
        case .unreadableImage: return false
        }
        guard let localByteCount, localByteCount > 0 else { return false }
        return localByteCount == attachment.size
    }

    /// The extension of the original audio of `mode`: "ogg" for Opus in Ogg, "c2" for raw
    /// Codec2, "opus" for the bare Opus profiles, and the generic "bin" for anything else.
    ///
    /// - Parameter mode: The LXMF audio mode (`LXMFAudioMode`).
    public static func fileExtension(mode: UInt8) -> String {
        if mode == LXMFAudioMode.opusOgg { return "ogg" }
        if LXMFAudioMode.isCodec2(mode) { return "c2" }
        if (LXMFAudioMode.opusLBW...LXMFAudioMode.opusLossless).contains(mode) { return "opus" }
        return "bin"
    }

    /// The MIME type of the original audio of `mode`; unknown data stays generic.
    ///
    /// - Parameter mode: The LXMF audio mode (`LXMFAudioMode`).
    public static func mimeType(mode: UInt8) -> String {
        switch fileExtension(mode: mode) {
        case "ogg": return "audio/ogg"
        case "c2": return "audio/x-codec2"
        case "opus": return "audio/opus"
        default: return "application/octet-stream"
        }
    }

    /// The suggested file name: "Voice note – 16 Dec 2026 22.10.ogg", from the original local
    /// send time (`d MMM yyyy HH.mm`, 24-hour time, English month names whatever the device's
    /// region), else the local arrival time, else the plain stem "Voice note.ogg". It never
    /// contains names, addresses, the relay or the caption.
    ///
    /// - Parameters:
    ///   - sentAt: The original send time, nil when it is unusable.
    ///   - receivedAt: When the note reached this device, if recorded.
    ///   - mode: The LXMF audio mode, for the extension.
    ///   - timeZone: The time zone of the displayed time.
    public static func suggestedFileName(sentAt: Date?, receivedAt: Date? = nil, mode: UInt8, timeZone: TimeZone = .current) -> String {
        let stem = "Voice note"
        let ext = fileExtension(mode: mode)
        guard let date = sentAt ?? receivedAt else { return "\(stem).\(ext)" }
        return "\(stem) – \(fileDate(date, timeZone: timeZone)).\(ext)"
    }

    /// The suggested file name of a message's voice note: its original send time, else its
    /// arrival when the sender's time was unusable.
    ///
    /// - Parameters:
    ///   - message: The message that carries the note.
    ///   - mode: The LXMF audio mode, for the extension.
    ///   - timeZone: The time zone of the displayed time.
    public static func suggestedFileName(for message: StoredMessage, mode: UInt8, timeZone: TimeZone = .current) -> String {
        let sentAt: Date?
        let receivedAt: Date?
        if message.direction == .outbound {
            sentAt = message.date
            receivedAt = nil
        } else if message.usesReceiveTime == true {
            sentAt = nil
            receivedAt = message.receivedAt ?? message.date
        } else {
            sentAt = message.senderDate ?? message.date
            receivedAt = message.receivedAt
        }
        return suggestedFileName(sentAt: sentAt, receivedAt: receivedAt, mode: mode, timeZone: timeZone)
    }

    /// The date part of the file name: "17 Dec 2026 09.37".
    static func fileDate(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMM yyyy HH.mm"
        return formatter.string(from: date)
    }
}

/// The one temporary copy of a voice note handed to the document picker or the share sheet.
/// It is written with complete file protection, replaces any earlier copy, and is removed on
/// completion, cancellation or error, unless `handOver()` left it to the share sheet. The private
/// original is never handed out.
public final class VoiceNoteExportStaging {
    /// The folder of the temporary copy.
    public let folder: URL
    /// The copy currently handed to iOS, if any.
    public private(set) var current: URL?

    /// Creates the staging area.
    ///
    /// - Parameter folder: Where the copy is written; a folder in the temporary directory by
    ///   default.
    public init(folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceNoteExport", isDirectory: true)) {
        self.folder = folder
    }

    /// Writes the one temporary copy, removing any earlier one first, and returns its URL.
    ///
    /// - Parameters:
    ///   - data: The original bytes, unchanged.
    ///   - fileName: The suggested file name.
    public func stage(_ data: Data, fileName: String) throws -> URL {
        release()
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(LXMFAttachmentFields.safeFileName(fileName), isDirectory: false)
        do {
            #if os(iOS)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        current = url
        return url
    }

    /// Removes the temporary copy and its folder.
    public func release() {
        guard let url = current else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        current = nil
    }

    /// Gives up the temporary copy without removing it, and returns its URL: the app it is shared
    /// with may read it after the share sheet closes. The caller removes it, with its folder;
    /// `releaseAll()` does so at the latest.
    public func handOver() -> URL? {
        defer { current = nil }
        return current
    }

    /// Removes every temporary copy left behind, for example by a relaunch during an export.
    public func releaseAll() {
        current = nil
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Whether the notice about copies outside the app was acknowledged, once per identity on this
/// device (`mvp-voice-export-*`, First export). Continue records it for either action; Cancel
/// does not.
public struct VoiceNoteExportNotice {
    /// The title of the notice.
    public static let title = "Before you export"
    /// The text of the notice.
    public static let text = "Copies you save or share leave MagHop. Removing the voice note here won’t delete those copies."

    private let defaults: UserDefaults

    /// Creates the record over a defaults store.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The defaults key for an identity.
    private static func key(_ identity: Data) -> String {
        "voiceNoteExportNotice." + identity.map { String(format: "%02x", $0) }.joined()
    }

    /// Whether the notice must be shown before an export by `identity`.
    ///
    /// - Parameter identity: Our own address (`MessengerModel.ownDestination`).
    public func needsNotice(for identity: Data) -> Bool {
        !defaults.bool(forKey: Self.key(identity))
    }

    /// Records that `identity` acknowledged the notice (Continue).
    ///
    /// - Parameter identity: Our own address (`MessengerModel.ownDestination`).
    public func acknowledge(for identity: Data) {
        defaults.set(true, forKey: Self.key(identity))
    }
}

extension MessengerModel {
    /// Whether Save to Files and Share… are offered for a voice note of `message`: its complete
    /// original is in the private store (`VoiceNoteExport.isAvailable`). Checked again each
    /// time a menu, Message info or an export opens.
    public func canExportVoiceNote(_ attachment: StoredAttachment, of message: StoredMessage) -> Bool {
        guard attachment.kind == .audio, let url = attachmentURL(attachment, of: message) else { return false }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
        return VoiceNoteExport.isAvailable(attachment, localByteCount: size)
    }

    /// The voice note of `message` that can be saved or shared, if any.
    public func exportableVoiceNote(of message: StoredMessage) -> StoredAttachment? {
        message.attachments?.first { $0.kind == .audio && canExportVoiceNote($0, of: message) }
    }
}

/// The words of saving an attachment: Save to Files on iOS; on the Mac, Save… for the save
/// panel, where the user chooses the folder.
public enum AttachmentSaveText {
    /// The spoken action for one file: "Save cabin.gpx" on the Mac, "Save cabin.gpx to Files"
    /// on iOS.
    public static func spoken(_ name: String) -> String {
        #if os(macOS)
        "Save \(name)"
        #else
        "Save \(name) to Files"
        #endif
    }

    /// The hint of a file row whose tap saves a copy.
    public static let savesCopyHint: String = {
        #if os(macOS)
        "Saves a copy"
        #else
        "Saves a copy to Files"
        #endif
    }()

    /// The spoken Save action of a voice note this device cannot play.
    public static let spokenVoiceNote: String = {
        #if os(macOS)
        "Save voice note"
        #else
        "Save audio to Files"
        #endif
    }()

    #if os(macOS)
    /// The action.
    public static let save = "Save…"
    /// The confirmation.
    public static let saved = "Saved"
    #else
    /// The action.
    public static let save = "Save to Files"
    /// The confirmation.
    public static let saved = "Saved to Files"
    #endif
}
