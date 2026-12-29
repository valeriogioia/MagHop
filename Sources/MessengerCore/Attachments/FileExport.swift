// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Which files of a message can be opened, saved or shared, and what a message menu offers.
public enum FileExport {
    /// The files of `message` that can leave the app, in order: every file that was not removed,
    /// with or without a preview. A message whose signature is not verified has none. It reads
    /// the records only; `MessengerModel.hasLocalCopy` checks the disk.
    public static func files(of message: StoredMessage) -> [StoredAttachment] {
        guard SignatureNotice(message) == .none, !message.isCheckingAttachment, !message.isAwaitingPreparation else { return [] }
        // A video has its own screens, also when this device cannot play it.
        return (message.attachments ?? []).filter { $0.kind == .file && !$0.isVideo && !$0.isUncheckedVideo && !$0.isRemoved && $0.usability == .ready }
    }

    /// What the menu of a message offers for its files.
    public enum MenuChoice: Equatable, Sendable {
        /// Nothing: no file, a message that is not verified, or a single file whose copy is gone.
        case nothing
        /// Save and Share… for the one file.
        case one(StoredAttachment)
        /// One Files… action that lists them all, also those whose copy is gone.
        case several
    }

    /// The menu's choice for the `files(of:)` of a message.
    ///
    /// - Parameters:
    ///   - files: The files, in attachment order.
    ///   - hasLocalCopy: Whether the copy of a file is on this device; asked for a single one.
    public static func menuChoice(_ files: [StoredAttachment], hasLocalCopy: (StoredAttachment) -> Bool) -> MenuChoice {
        guard let first = files.first else { return .nothing }
        guard files.count == 1 else { return .several }
        return hasLocalCopy(first) ? .one(first) : .nothing
    }

    /// Whether the file at `url` is the complete copy of `attachment`, by its size. It never reads
    /// the bytes, which can be 25 MB.
    static func isComplete(_ attachment: StoredAttachment, at url: URL) -> Bool {
        guard !attachment.isRemoved,
              let status = FileStatus(at: url), status.isRegularFile else { return false }
        return status.size == attachment.size
    }
}

extension MessengerModel {
    /// Whether the complete private copy of an attachment is on this device.
    public func hasLocalCopy(_ attachment: StoredAttachment, of message: StoredMessage) -> Bool {
        guard let url = attachmentURL(attachment, of: message) else { return false }
        return FileExport.isComplete(attachment, at: url)
    }

    /// Whether a tap on a file of a message opens its details. Before the message left, only for a
    /// file that is under its own name already: a picture beside a video that is still being
    /// prepared is held back with it, although its size is known.
    public func canOpenDetails(of attachment: StoredAttachment, of message: StoredMessage) -> Bool {
        !message.isAwaitingPreparation || hasLocalCopy(attachment, of: message)
    }
}
