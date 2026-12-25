// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// The complete local copy of a file, read once: what is inspected, asked about and handed to
/// the system are the same bytes, whatever happens to the stored file meanwhile.
public struct FileCopy: Equatable, Sendable {
    /// The bytes.
    public let data: Data
    /// The SHA-256 of the bytes.
    public let digest: Data
    /// What the file is and what it can do.
    public let inspection: FileInspection

    /// Reads the copy of `attachment` at `url`; nil when it was removed, is missing, or has not
    /// the recorded size, so it is not the file that arrived. Call it off the main actor: a file
    /// can be 25 MB.
    public init?(_ attachment: StoredAttachment, at url: URL?) {
        guard let url, FileExport.isComplete(attachment, at: url),
              let data = try? Data(contentsOf: url), data.count == attachment.size else { return nil }
        self.data = data
        digest = Data(SHA256.hash(data: data))
        inspection = FileInspection(name: attachment.name, data: data)
    }
}

/// "Open this file?": asked before the first Open or Quick Look of a file from someone outside
/// Contacts or blocked, or of a file whose content can perform actions. One question holds every reason.
public struct FileOpenQuestion: Equatable, Sendable {
    /// The title.
    public static let title = "Open this file?"
    /// The default button, which keeps the file closed.
    public static let cancel = "Cancel"
    /// The button that opens the file.
    public static let confirm = "Open"
    /// The reason for a sender who is not a saved contact.
    public static let unknownSender = "This sender isn’t in your contacts."
    /// The reason for a sender the user blocked, saved or not.
    public static let blockedSender = "You blocked this sender."
    /// The last sentence.
    public static let advice = "Only open it if you trust the sender and expected this file."

    /// The full file name with its extension, as plain text in its own direction.
    public let name: String
    /// "Word document from Alex Rivera".
    public let source: String
    /// Every reason that applies, the sender first, then `advice`.
    public let explanation: String

    /// The question for a file, or nil when nothing needs one.
    ///
    /// - Parameters:
    ///   - name: The file name.
    ///   - inspection: What the file is.
    ///   - sender: The sender's name, or "You".
    ///   - isSenderKnown: Whether we sent it or a saved contact did (`MessengerModel.isKnownSender`).
    ///   - isSenderBlocked: Whether the user blocked the sender; it only matters for a sender who
    ///     is not known.
    public init?(name: String, inspection: FileInspection, sender: String, isSenderKnown: Bool, isSenderBlocked: Bool = false) {
        let senderReason = isSenderKnown ? [] : [isSenderBlocked ? Self.blockedSender : Self.unknownSender]
        let reasons = senderReason + inspection.risks.map(\.explanation)
        guard !reasons.isEmpty else { return nil }
        self.name = FileNameText.isolated(name)
        source = "\(inspection.type.rawValue) from \(FileNameText.isolated(sender))"
        explanation = (reasons + [Self.advice]).joined(separator: " ")
    }

    /// The text under the title of a system alert: the name, the type with the sender, and the
    /// reasons.
    public var message: String {
        "\(name)\n\(source)\n\n\(explanation)"
    }
}

/// The files the user agreed to open, each by the SHA-256 of its bytes in one hidden file beside
/// the attachment (`Attachments/<message id>/.opened-<attachment id>`). The answer belongs to that
/// copy: the same name with other bytes, another attachment and a second message ask again, and
/// removing the attachment removes the answer.
public struct FileOpenApprovals: Sendable {
    /// The attachment store whose message folders hold the answers.
    let attachments: AttachmentFileStore

    /// The name prefix of the files; the leading dot keeps them out of the attachment byte counts.
    static let filePrefix = ".opened-"

    /// The file of one answer.
    func url(messageID: UUID, attachmentID: UUID) -> URL {
        attachments.directory.appendingPathComponent(messageID.uuidString, isDirectory: true)
            .appendingPathComponent(Self.filePrefix + attachmentID.uuidString, isDirectory: false)
    }

    /// Whether the user agreed to open exactly these bytes of this attachment.
    public func isApproved(digest: Data, messageID: UUID, attachmentID: UUID) -> Bool {
        guard digest.count == SHA256.byteCount else { return false }
        return (try? Data(contentsOf: url(messageID: messageID, attachmentID: attachmentID))) == digest
    }

    /// Records that the user agreed to open these bytes. Fails when the attachment's folder is
    /// gone, so an answer never outlives its file; the question then comes again next time.
    public func approve(digest: Data, messageID: UUID, attachmentID: UUID) throws {
        var file = url(messageID: messageID, attachmentID: attachmentID)
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        #if os(iOS)
        try digest.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try digest.write(to: file, options: .atomic)
        #endif
        // The answer is about the copy on this device.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }
}

/// What File details shows and offers now.
public enum FileDetailsState: Equatable, Sendable {
    /// The local copy is being read.
    case loading
    /// The file is here: Open, Save and Share….
    case ready
    /// Opening…: the system viewer or the default app was asked for.
    case opening
    /// The system could not open it: Share… comes first, Save stays.
    case failed
    /// The local copy is gone or incomplete: the metadata only.
    case missing
    /// The sender of the message is not confirmed: the metadata only.
    case unverified(SignatureNotice)

    /// Whether Open is offered, and Space for Quick Look on the Mac.
    public var offersOpen: Bool { self == .ready }

    /// Whether Save and Share… are offered.
    public var offersExport: Bool { self == .ready || self == .failed }

    /// The note in place of the preview: its title and its text.
    public var notice: (title: String, text: String)? {
        switch self {
        case .loading, .ready, .opening: return nil
        case .failed: return ("Couldn’t open this file", "Share it to try another app.")
        case .missing: return (FileDetailsText.missing, "Ask the sender to share it again.")
        case .unverified(let notice): return (notice.title ?? "", notice.detail ?? "")
        }
    }

    /// The note as VoiceOver reads it: "Couldn’t open this file. Share it to try another app."
    public var spokenNotice: String? {
        notice.map { title, text in "\(title). \(text)\(text.hasSuffix(".") ? "" : ".")" }
    }
}

/// The texts of File details and of the Files list.
public enum FileDetailsText {
    /// The title of the screen, and the VoiceOver action that opens it.
    public static let title = "File details"
    /// The title of the list of a message with several files.
    public static let filesTitle = "Files"
    /// The menu action that opens the list.
    public static let filesAction = "Files…"
    /// The primary action.
    public static let open = "Open"
    /// The primary action while the system is asked.
    public static let opening = "Opening…"
    /// The action that hands a copy to another app.
    public static let share = "Share…"
    /// The state of a file whose copy is gone, also on its row in the list.
    public static let missing = "File no longer on this device"
    /// The note of a file without an inline preview.
    #if os(macOS)
    public static let noPreview = "No inline preview."
    #else
    public static let noPreview = "No inline preview. Choose Open to try Quick Look."
    #endif
    /// The hint for the keyboard on the Mac.
    public static let quickLookHint = "Press Space for Quick Look."

    /// "Word document · 84 KB"; the size alone while the type is not known.
    public static func typeAndSize(_ type: FileType?, size: Int) -> String {
        [type?.rawValue, AttachmentSizeText.item(size)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Opening Lake weekend.docx.", announced once.
    public static func spokenOpening(_ name: String) -> String {
        "Opening \(FileNameText.isolated(name))."
    }

    /// A row of the Files list for VoiceOver: the name, the type, the size and, when the copy is
    /// gone, that. `type` is nil until the file was read, and for a missing one.
    public static func spokenRow(name: String, type: FileType?, size: Int, isAvailable: Bool) -> String {
        [FileNameText.isolated(name), type?.rawValue, AttachmentSizeText.item(size), isAvailable ? nil : missing]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

extension MessengerModel {
    /// The answers to "Open this file?" of this identity.
    public var fileOpenApprovals: FileOpenApprovals {
        FileOpenApprovals(attachments: store.attachmentFiles)
    }

    /// Whether the sender of `message` is us or a saved contact whose signature was checked. A
    /// message that only claims to be from a contact counts as from outside Contacts, and so does
    /// one from a contact who is blocked now.
    public func isKnownSender(of message: StoredMessage) -> Bool {
        if message.direction == .outbound { return true }
        return SignatureNotice(message) == .none && !isBlocked(message.peer) && ContactsModel.shared(for: self).contact(message.peer) != nil
    }
}
