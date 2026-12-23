// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Which files of a message can be saved or shared, and how a menu names them.
public enum FileExport {
    /// The files of `message` that can leave the app, in order: every file that was not removed,
    /// with or without a preview. A message whose signature is not verified has none. It reads
    /// the records only; `MessengerModel.hasLocalCopy` checks the disk.
    public static func files(of message: StoredMessage) -> [StoredAttachment] {
        guard SignatureNotice(message) == .none else { return [] }
        return (message.attachments ?? []).filter { $0.kind == .file && !$0.isRemoved && $0.usability == .ready }
    }

    /// `name` cut in the middle when it is longer than `limit` characters, so that its start and
    /// its extension stay visible.
    public static func shortName(_ name: String, limit: Int = 28) -> String {
        guard name.count > limit, limit > 2 else { return name }
        let head = (limit - 1) / 2
        return "\(name.prefix(head))…\(name.suffix(limit - 1 - head))"
    }
}

extension MessengerModel {
    /// Whether the private copy of an attachment is on this device. It never reads the bytes,
    /// which can be 25 MB.
    public func hasLocalCopy(_ attachment: StoredAttachment, of message: StoredMessage) -> Bool {
        guard let url = attachmentURL(attachment, of: message) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
}
