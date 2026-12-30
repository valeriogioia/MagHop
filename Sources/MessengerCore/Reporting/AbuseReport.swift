// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Why the user reports an address (`rpReason`).
public enum ReportReason: String, Codable, CaseIterable, Equatable, Sendable {
    /// Unwanted bulk or commercial messages.
    case spam
    /// Abuse aimed at the user.
    case harassment
    /// Content that may be illegal.
    case illegal
    /// Anything else; the note explains.
    case other

    /// The label of the radio button and of the review.
    public var title: String {
        switch self {
        case .spam: return "Spam"
        case .harassment: return "Harassment"
        case .illegal: return "Illegal content"
        case .other: return "Other"
        }
    }
}

/// The metadata of one attachment of a reported message. Never the file's contents.
public struct ReportedAttachment: Codable, Equatable, Sendable {
    /// The attachment's file name.
    public var name: String
    /// The kind of attachment: "image", "file" or "audio".
    public var type: String
    /// The size of the attachment's bytes.
    public var size: Int

    /// Creates the metadata.
    public init(name: String, type: String, size: Int) {
        self.name = name
        self.type = type
        self.size = size
    }
}

/// One message the user chose to include in a report.
public struct ReportedMessage: Codable, Equatable, Sendable {
    /// The local id of the message (lowercase UUID).
    public var id: String
    /// When the message was written, ISO 8601 in UTC with whole seconds.
    public var sentAt: String
    /// "incoming" for a message from the reported address, "outgoing" for one of ours.
    public var direction: String
    /// The message text as stored, at most `AbuseReport.maximumTextLength` Unicode code points.
    public var text: String
    /// The attachments' metadata only.
    public var attachments: [ReportedAttachment]

    /// Creates a reported message.
    public init(id: String, sentAt: String, direction: String, text: String, attachments: [ReportedAttachment]) {
        self.id = id
        self.sentAt = sentAt
        self.direction = direction
        self.text = text
        self.attachments = attachments
    }
}

/// An abuse report, exactly as it is sent: the JSON body of `POST /api/report` (report API v1,
/// see docs/blocking.md). It holds only the reviewed destination, the reason, the optional note
/// and the explicitly selected messages with their times, plus the request's id, time and API
/// version. It never holds the app version, logs, the local block status, contact profiles,
/// files or unselected messages. Besides the body, the request carries the proof of work, the
/// reporter's identity public key and its signature (`ReportRequest`): the key identifies the
/// reporter's MagHop address, which the review shows.
public struct AbuseReport: Codable, Equatable, Sendable {
    /// The version of the report API.
    public static let apiVersion = 1
    /// The longest note, in Unicode code points.
    public static let maximumNoteLength = 1000
    /// The most messages in a report.
    public static let maximumMessages = 20
    /// The longest message text, in Unicode code points; longer texts are cut to this length,
    /// and the review shows the cut text.
    public static let maximumTextLength = 4000
    /// The largest body, in bytes of UTF-8.
    public static let maximumBodySize = 64 * 1024
    /// Most attachments listed per message (metadata only).
    public static let maximumAttachments = 10
    /// Longest attachment name, in Unicode code points.
    public static let maximumAttachmentNameLength = 255
    /// Longest attachment type, in Unicode code points.
    public static let maximumAttachmentTypeLength = 127

    /// The version of the report API: 1.
    public var version: Int
    /// A random id (lowercase UUID): the same across explicit retries of an unchanged report,
    /// new after any change to the evidence. The server treats a repeated id as one report.
    public var id: String
    /// When the report was prepared, ISO 8601 in UTC with whole seconds.
    public var createdAt: String
    /// The reported `lxmf.delivery` destination: 32 lowercase hexadecimal digits.
    public var reportedDestination: String
    /// The reason.
    public var reason: ReportReason
    /// The optional note; absent from the JSON when empty.
    public var note: String?
    /// The selected messages, oldest first.
    public var messages: [ReportedMessage]

    /// Creates a report.
    public init(
        version: Int = AbuseReport.apiVersion, id: String, createdAt: String, reportedDestination: String,
        reason: ReportReason, note: String?, messages: [ReportedMessage]
    ) {
        self.version = version
        self.id = id
        self.createdAt = createdAt
        self.reportedDestination = reportedDestination
        self.reason = reason
        self.note = note
        self.messages = messages
    }

    /// The canonical body bytes: JSON with sorted keys, no insignificant whitespace, slashes
    /// unescaped, UTF-8. The same report always gives the same bytes, which the proof of work covers.
    public func canonicalBody() throws(ReportBuildError) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(self)
        } catch {
            throw .encodingFailed
        }
    }
}

/// Why a report cannot be prepared.
public enum ReportBuildError: Error, Equatable, Sendable {
    /// No reason is chosen.
    case missingReason
    /// The note is longer than `AbuseReport.maximumNoteLength`.
    case noteTooLong(length: Int)
    /// More than `AbuseReport.maximumMessages` messages are selected.
    case tooManyMessages(count: Int)
    /// The body is larger than `AbuseReport.maximumBodySize`: select fewer messages.
    case tooLarge(bytes: Int)
    /// A selected message is hidden, as a contact card that is not verified: it cannot be sent.
    case hiddenMessage
    /// The destination is not a 16-byte address.
    case invalidDestination
    /// The report could not be encoded.
    case encodingFailed

    /// The message shown on the review.
    public var message: String {
        switch self {
        case .missingReason: return "Choose a reason."
        case .noteTooLong: return "Shorten the note to \(AbuseReport.maximumNoteLength) characters."
        case .tooManyMessages: return "Select up to \(AbuseReport.maximumMessages) messages."
        case .tooLarge: return "The selected messages are too long to send. Select fewer messages."
        case .hiddenMessage: return ReportDraft.hiddenMessageNotice
        case .invalidDestination: return "This address can’t be reported."
        case .encodingFailed: return "The report couldn’t be prepared. Try again."
        }
    }
}

/// Builds the report from the user's choices, locally and without side effects.
public enum ReportBuilder {
    /// Builds the report of `draft`: the reason, the note (trimmed; empty is left out) and the
    /// selected messages among `conversation`, oldest first. Messages of `conversation` that are
    /// not selected are never included. A hidden one among those selected refuses the report.
    ///
    /// - Parameters:
    ///   - draft: The user's choices.
    ///   - conversation: The messages of the reported conversation.
    ///   - createdAt: When the report is prepared.
    public static func build(
        _ draft: ReportDraft, conversation: [StoredMessage], createdAt: Date
    ) throws(ReportBuildError) -> AbuseReport {
        guard draft.destination.count == ContactAddress.byteCount else { throw .invalidDestination }
        guard let reason = draft.reason else { throw .missingReason }
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.unicodeScalars.count <= AbuseReport.maximumNoteLength else {
            throw .noteTooLong(length: note.unicodeScalars.count)
        }
        let selected = conversation
            .filter { draft.selectedMessageIDs.contains($0.id) && $0.peer == draft.destination }
            .sorted { $0.date < $1.date }
        guard selected.allSatisfy(\.canBeEvidence) else { throw .hiddenMessage }
        guard selected.count <= AbuseReport.maximumMessages else { throw .tooManyMessages(count: selected.count) }
        let report = AbuseReport(
            id: draft.submissionID.uuidString.lowercased(),
            createdAt: timestamp(createdAt),
            reportedDestination: draft.destination.hex,
            reason: reason,
            note: note.isEmpty ? nil : note,
            messages: selected.map(reported)
        )
        let body = try report.canonicalBody()
        guard body.count <= AbuseReport.maximumBodySize else { throw .tooLarge(bytes: body.count) }
        return report
    }

    /// A stored message as the report carries it.
    static func reported(_ message: StoredMessage) -> ReportedMessage {
        ReportedMessage(
            id: message.id.uuidString.lowercased(),
            sentAt: timestamp(message.senderDate ?? message.date),
            direction: message.direction == .inbound ? "incoming" : "outgoing",
            text: truncated(message.text, to: AbuseReport.maximumTextLength),
            attachments: (message.attachments ?? []).prefix(AbuseReport.maximumAttachments).map {
                ReportedAttachment(
                    name: truncated($0.name, to: AbuseReport.maximumAttachmentNameLength),
                    type: truncated($0.kind.rawValue, to: AbuseReport.maximumAttachmentTypeLength),
                    size: max(0, $0.size)
                )
            }
        )
    }

    /// `text` cut to at most `limit` Unicode code points.
    static func truncated(_ text: String, to limit: Int) -> String {
        guard text.unicodeScalars.count > limit else { return text }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.prefix(limit))
        return String(scalars)
    }

    /// A date as ISO 8601 in UTC with whole seconds, for example "2026-12-16T14:02:00Z".
    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}

/// The human-readable review of a report: every field of the body, in full, before sending.
public enum ReportPreview {
    /// The line that says what else is sent and what is not.
    public static let signingNotice = "Your identity public key and signature let the service verify that this report comes from your MagHop address and limit reports per identity. Moderators can reply to this address over LXMF. Your contacts, files, logs, block list, email address and other messages are not sent."

    /// The review text of `report`: the recipient, the reporter's own MagHop address (the
    /// signed request identifies it), every field of the body, then a line saying what else is
    /// sent and what is not.
    public static func text(of report: AbuseReport, reporterAddress: Data) -> String {
        var lines: [String] = []
        lines.append("To: MagHop moderators (\(SupportContact.reportAddress))")
        lines.append("From: your MagHop address \(reporterAddress.hex)")
        lines.append("Reported address: \(report.reportedDestination)")
        lines.append("Reason: \(report.reason.title)")
        lines.append("Note: \(report.note ?? "None")")
        lines.append("Report ID: \(report.id)")
        lines.append("Prepared: \(report.createdAt)")
        if report.messages.isEmpty {
            lines.append("Messages: None")
        } else {
            lines.append("Messages (\(report.messages.count)):")
            for message in report.messages {
                let who = message.direction == "incoming" ? "Received" : "Sent"
                lines.append("• \(who) \(message.sentAt): \(message.text)")
                for attachment in message.attachments {
                    lines.append("  Attachment: \(attachment.name), \(attachment.type), \(attachment.size) bytes (file not included)")
                }
            }
        }
        lines.append(ReportPreview.signingNotice)
        return lines.joined(separator: "\n")
    }
}
