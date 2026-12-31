// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What is asked before a photo, a video or a file goes over our own radio: Send by radio?, or what to
/// do with one that is too large for it (design/radio-send/README.md).
///
/// How long a transfer takes can only be said after transfers with real radios were measured. Until
/// then the time counts as unknown, and every file asks.
public struct RadioFileQuestion: Equatable, Sendable {
    /// What is sent, as the question names it.
    public enum Item: String, Sendable {
        case photo
        case video
        case file
    }

    /// The answer that keeps the message for a server.
    public static let waitTitle = "Wait for server"
    /// The answer that sends this message by radio.
    public static let radioTitle = "Send by radio"

    /// What is sent.
    public let item: Item
    /// The size of the whole message, or nil while it is not known.
    public let size: Int?
    /// Whether the airtime limit would stop the radio for longer than the other side waits, so that the
    /// transfer cannot end. It holds for this message and these radio settings only.
    public let isTooLarge: Bool
    /// Whether a server is saved, connected or not, so that the message can wait for it.
    public let hasServer: Bool
    /// Whether a message that is in the chat already is tried again. The draft is another one then.
    public var isRetry = false

    /// The reason of a message that turned out to be too large after it was sent by radio.
    static let tooLargeReason = "File too large for radio"

    /// The title of the question.
    public var title: String { isTooLarge ? Self.tooLargeReason : "Send by radio?" }

    /// Beside the size of the draft.
    public var hint: String { isTooLarge ? "Too large for radio" : "Radio time unavailable" }

    /// The answer that sends nothing and keeps the draft.
    public var cancelTitle: String { isTooLarge && !hasServer ? isRetry ? "Back to chat" : "Back to draft" : "Cancel" }

    /// The explanation under the title.
    public var message: String {
        guard !isTooLarge else {
            return "The transfer would time out while the radio is paused. "
                + (hasServer ? "MagHop can wait up to 24 hours for a server."
                    : isRetry ? "Choose a smaller file in a new message or add a server in Connection."
                    : "Choose a smaller file or add a server in Connection. Your draft is saved.")
        }
        let size = size.map { " (\(AttachmentSizeText.amount($0)))" } ?? ""
        return "MagHop can’t estimate how long it will take to send this \(item.rawValue)\(size). "
            + (hasServer ? "You can wait up to 24 hours for a server instead." : "Your radio may be busy during the transfer.")
    }

    /// Whether a message of `size` bytes can go by a radio with these settings at all: it must fit the
    /// part of an hour that files may use, because the other side gives up on a transfer that pauses.
    static func canGo(size: Int, settings: RNodeSettings) -> Bool {
        guard let airtime = RadioLinkEstimate.airtime(size: size, settings: settings) else { return false }
        return RadioBudget.fits(airtime, for: .transfer, limit: RadioBand.dutyCycle(for: settings))
    }
}

extension MessengerModel {
    /// The question before these attachments are sent, or nil when nothing is asked: a server is
    /// connected, or no radio is on that may send.
    public func radioFileQuestion(caption: String, draft: AttachmentDraft) -> RadioFileQuestion? {
        guard !draft.isEmpty, let settings = settingsOfOnlyRadio else { return nil }
        return radioFileQuestion(
            about: draft.video != nil ? .video : draft.photo != nil ? .photo : .file,
            size: draft.isReady ? limitDecision(caption: caption, draft: draft).total : nil, settings: settings
        )
    }

    /// The question before a message with attachments is tried again, or nil when nothing is asked.
    public func radioFileQuestion(retrying messageID: UUID) -> RadioFileQuestion? {
        guard let message = store.outboundMessage(id: messageID), let records = message.attachments, !records.isEmpty,
              let settings = settingsOfOnlyRadio else { return nil }
        var question = radioFileQuestion(
            about: message.video != nil ? .video : records.contains { $0.kind == .image } ? .photo : .file,
            size: message.preparation == nil ? message.encodedSize : nil, settings: settings
        )
        question.isRetry = true
        return question
    }

    /// The settings of our radio when it is the only way that can send now, otherwise nil.
    private var settingsOfOnlyRadio: RNodeSettings? {
        guard connectionPhase != .connected, let radio, radio.canSend, case .connected(let settings) = radio.state else { return nil }
        return settings
    }

    /// The question about something of `size` bytes, nil while the size is not known.
    private func radioFileQuestion(about item: RadioFileQuestion.Item, size: Int?, settings: RNodeSettings) -> RadioFileQuestion {
        RadioFileQuestion(
            item: item, size: size, isTooLarge: size.map { !RadioFileQuestion.canGo(size: $0, settings: settings) } ?? false,
            hasServer: self.settings.isComplete
        )
    }
}
