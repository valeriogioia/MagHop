// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The display rule for the text of a received photo.
///
/// Some senders put an automatic label such as `[IMG_2048.JPG]` in the title or the body of a
/// photo message. For a received message with a photo, a bracketed image file name standing
/// alone on the first or last line of the title or the body is left out of what the app
/// shows, copies, reads aloud and quotes. The stored title and text, the signed payload and
/// the attachment bytes are never changed: the rule only shapes the visible text.
///
/// - The title and the body are checked independently.
/// - A line counts as a label when, trimmed, it is `[name]` with no other brackets, slashes
///   or line breaks inside, and `name` is the photo's known name or ends in an image
///   extension (`jpg`, `jpeg`, `png`, `gif`, `webp`, `heic`, `heif`, `avif`, `bmp`, `tif`,
///   `tiff`, any case). The sender's name can differ from the locally generated `Photo.jpg`.
/// - Only the first and the last line are checked. Ordinary bracketed text, a reference
///   inside a sentence and text-only, outgoing or document-only messages are kept as they are.
///
/// The same rule covers the automatic label of a received voice note (RM-088 follow-up). For
/// an incoming message whose attachments are all voice notes, a title or a body that is
/// exactly `Voice message` once trimmed is left out, each field checked on its own. Genuine
/// captions, including sentences that contain those words, stay verbatim.
public enum PhotoCaption {
    /// The short label of a photo, where a summary is needed and no caption remains.
    public static let summary = "Photo"

    /// The image extensions a bracketed file name label may end in.
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff",
    ]

    /// The automatic label some senders put in the title or the body of a voice note.
    public static let voiceLabel = "Voice message"

    /// Whether the rule applies to `message`: a received message with a photo.
    public static func applies(to message: StoredMessage) -> Bool {
        message.direction == .inbound && (message.attachments ?? []).contains { $0.kind == .image }
    }

    /// Whether the voice label rule applies to `message`: a received message whose
    /// attachments are all voice notes, with at least one.
    public static func appliesToVoice(_ message: StoredMessage) -> Bool {
        guard message.direction == .inbound, let attachments = message.attachments, !attachments.isEmpty else {
            return false
        }
        return attachments.allSatisfy { $0.kind == .audio }
    }

    /// `field` without the automatic voice label: empty when it is blank or, trimmed, exactly
    /// `Voice message`; otherwise unchanged.
    public static func voiceCaption(_ field: String) -> String {
        let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == voiceLabel ? "" : field
    }

    /// The text the app shows, copies, reads aloud and quotes for `message`: for a received
    /// photo, the title and the body without automatic file name labels, joined by a line
    /// break when both remain; for a received voice note, the same without the voice label;
    /// for any other message, its text unchanged.
    public static func visibleText(of message: StoredMessage) -> String {
        if message.isCheckingAttachment { return "" }
        if appliesToVoice(message) {
            return [voiceCaption(message.title), voiceCaption(message.text)]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }
        guard applies(to: message) else { return message.text }
        return visibleText(title: message.title, body: message.text, knownName: knownName(of: message))
    }

    /// The title a bubble shows for `message`: without a file name label for a received
    /// photo, without the voice label for a received voice note, else the stored title.
    public static func visibleTitle(of message: StoredMessage) -> String {
        if message.isCheckingAttachment { return "" }
        if appliesToVoice(message) { return voiceCaption(message.title) }
        guard applies(to: message) else { return message.title }
        return caption(message.title, knownName: knownName(of: message))
    }

    /// The body a bubble shows for `message`: without a file name label for a received photo,
    /// without the voice label for a received voice note, else the stored text.
    public static func visibleBody(of message: StoredMessage) -> String {
        if message.isCheckingAttachment { return "" }
        if appliesToVoice(message) { return voiceCaption(message.text) }
        guard applies(to: message) else { return message.text }
        return caption(message.text, knownName: knownName(of: message))
    }

    /// The name of the photo of `message`, as stored.
    static func knownName(of message: StoredMessage) -> String? {
        message.attachments?.first { $0.kind == .image }?.name
    }

    /// The visible text of a received photo whose title is `title` and body is `body`: each
    /// field without its labels (`caption(_:knownName:)`), the empty ones dropped, joined by a
    /// line break.
    public static func visibleText(title: String, body: String, knownName: String?) -> String {
        [caption(title, knownName: knownName), caption(body, knownName: knownName)]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }

    /// `field` without a file name label on its first or its last line. A field without a
    /// label comes back unchanged; otherwise the remaining lines come back trimmed.
    public static func caption(_ field: String, knownName: String?) -> String {
        let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var lines = trimmed.components(separatedBy: CharacterSet.newlines)
        guard let first = lines.first, let last = lines.last,
              isLabel(first, knownName: knownName) || isLabel(last, knownName: knownName) else { return field }
        if isLabel(first, knownName: knownName) {
            lines.removeFirst()
        }
        if let last = lines.last, isLabel(last, knownName: knownName) {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `line`, trimmed, is a bracketed file name label: `[name]`, where `name` has no
    /// brackets, slashes or line breaks and is `knownName` or an image file name.
    public static func isLabel(_ line: String, knownName: String?) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 2, trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return false }
        let name = String(trimmed.dropFirst().dropLast())
        let forbidden = CharacterSet(charactersIn: "[]/\\").union(.newlines)
        guard name.rangeOfCharacter(from: forbidden) == nil else { return false }
        if let knownName, !knownName.isEmpty, name == knownName { return true }
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return false }
        let ext = name[name.index(after: dot)...].lowercased()
        return imageExtensions.contains(ext)
    }

    /// A short summary of `message` for a preview line or a quote: its visible text trimmed,
    /// or a safe label for an attachment-only message ("Photo", "Video · 0:18", "Voice note", a
    /// file name, "File") or a contact card ("Contact · Eli Brooks"); "Message" when it has
    /// neither. "Attachment" while a received file is still to be checked.
    public static func summary(of message: StoredMessage) -> String {
        if message.isCheckingAttachment { return "Attachment" }
        let text = message.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        if message.hasUncheckedAttachment { return "Attachment" }
        if let video = message.video { return VideoText.summary(duration: video.duration) }
        guard let first = message.attachments?.first else { return "Message" }
        switch first.kind {
        case .image: return summary
        case .audio: return "Voice note"
        case .file: return first.name.isEmpty ? "File" : first.name
        }
    }

    /// The label of an attachment-only message in the chat list and notifications: as
    /// `summary(of:)`, except that a voice note reads "Voice note (0:23)" with its original
    /// duration, or "Voice note" when it is unknown (RM-088). It never holds a transcript,
    /// which lives outside the message.
    public static func previewSummary(of message: StoredMessage) -> String {
        let text = visibleText(of: message).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, let first = message.attachments?.first, first.kind == .audio {
            return VoiceTranscriptText.previewLabel(duration: first.duration)
        }
        return summary(of: message)
    }

    /// The name shown for `attachment` of `message` in Message info and share previews:
    /// "Photo" for a received photo, whose file name is metadata, else the attachment's name.
    public static func displayName(of attachment: StoredAttachment, in message: StoredMessage) -> String {
        attachment.kind == .image && message.direction == .inbound ? summary : attachment.name
    }
}

extension StoredMessage {
    /// The text the app shows, copies, reads aloud and quotes for this message
    /// (`PhotoCaption.visibleText(of:)`). The stored `title` and `text` stay unchanged.
    public var visibleText: String {
        PhotoCaption.visibleText(of: self)
    }
}
