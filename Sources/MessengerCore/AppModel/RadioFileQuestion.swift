// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the user chose for a message with attachments while our radio was the only way.
public struct RadioChoice: Codable, Equatable, Sendable {
    /// Whether it goes by radio. If not, it waits for a server, also when no other way comes.
    public var isByRadio: Bool
    /// The settings of the radio then. With slower ones the choice does not count any more.
    public var settings: RNodeSettings?
}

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
    /// Seconds that a message already sent may still wait for a server; nil for 24 hours.
    public var remaining: TimeInterval?

    /// The title of the question.
    public var title: String { isTooLarge ? "File too large for radio" : "Send by radio?" }

    /// Beside the size of the draft.
    public var hint: String { isTooLarge ? "Too large for radio" : "Radio time unavailable" }

    /// The answer that sends nothing and keeps the draft.
    public var cancelTitle: String { isTooLarge && !hasServer ? isRetry ? "Back to chat" : "Back to draft" : "Cancel" }

    /// How long the message can wait for a server: to the nearest hour, so that it still says 24 hours
    /// just after Send, and in minutes below one hour.
    private var waitText: String {
        guard let remaining, remaining < 24 * 3600 else { return "24 hours" }
        let hours = Int((remaining / 3600).rounded())
        if remaining >= 3600 { return hours == 1 ? "1 hour" : "\(hours) hours" }
        let minutes = max(1, Int(remaining / 60))
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// The explanation under the title.
    public var message: String {
        guard !isTooLarge else {
            return "The transfer would time out while the radio is paused. "
                + (hasServer ? "MagHop can wait up to \(waitText) for a server."
                    : isRetry ? "Choose a smaller file in a new message or add a server in Connection."
                    : "Choose a smaller file or add a server in Connection. Your draft is saved.")
        }
        let size = size.map { " (\(AttachmentSizeText.amount($0)))" } ?? ""
        return "MagHop can’t estimate how long it will take to send this \(item.rawValue)\(size). "
            + (hasServer ? "You can wait up to \(waitText) for a server instead." : "Your radio may be busy during the transfer.")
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
    /// connected or was a moment ago, or no radio is on that may send. In the first seconds the message
    /// just waits, and asks in its chat when no server comes (`radioDecision(for:)`).
    public func radioFileQuestion(caption: String, draft: AttachmentDraft) -> RadioFileQuestion? {
        guard !draft.isEmpty, hasOnlyRadio, let settings = settingsOfOnlyRadio else { return nil }
        return radioFileQuestion(
            about: draft.video != nil ? .video : draft.photo != nil ? .photo : .file,
            size: draft.isReady ? limitDecision(caption: caption, draft: draft).total : nil, settings: settings
        )
    }

    /// The question before a message with attachments is tried again, or nil when nothing is asked.
    public func radioFileQuestion(retrying messageID: UUID) -> RadioFileQuestion? {
        guard let message = store.outboundMessage(id: messageID), let records = message.attachments, !records.isEmpty,
              hasOnlyRadio, let settings = settingsOfOnlyRadio else { return nil }
        var question = radioFileQuestion(
            about: Self.radioItem(of: message, records),
            size: message.preparation == nil ? message.encodedSize : nil, settings: settings
        )
        question.isRetry = true
        return question
    }

    // MARK: After Send

    /// The question about a message with attachments that was sent already, or nil when nothing has to be
    /// decided: no server is there for a while, only our radio, and the user did not choose for it yet.
    /// A yes counts for radio settings that are not slower, and for a message that can go at all.
    ///
    /// It ends by itself when a server is there again. Until it is answered nothing is sent by radio,
    /// and the 24 hours of the message go on.
    public func radioDecision(for message: StoredMessage) -> RadioFileQuestion? {
        guard message.direction == .outbound, message.preparation == nil, let records = message.attachments, !records.isEmpty,
              hasOnlyRadio, let state = message.delivery, !isBlocked(message.peer) else { return nil }
        switch state {
        case .queued, .waitingForPath, .preparing, .retrying: break
        default: return nil
        }
        guard message.radioChoice?.isByRadio != false, let settings = settingsOfOnlyRadio else { return nil }
        var question = radioFileQuestion(about: Self.radioItem(of: message, records), size: message.encodedSize, settings: settings)
        if let choice = message.radioChoice, !question.isTooLarge, let chosen = choice.settings,
           !RadioLinkEstimate.isLonger(size: message.encodedSize ?? 0, with: settings, than: chosen) { return nil }
        let remaining = message.retryDeadline.timeIntervalSince(now())
        guard remaining > 0 else { return nil }
        // In whole minutes: the question changes only when its words may.
        question.remaining = (remaining / 60).rounded(.down) * 60
        return question
    }

    /// The first message of a conversation that waits for the decision about our radio.
    public func radioDecision(in destination: Data) -> (id: UUID, question: RadioFileQuestion)? {
        guard hasOnlyRadio, settingsOfOnlyRadio != nil else { return nil }
        for message in messages(with: destination) {
            if let question = radioDecision(for: message) { return (message.id, question) }
        }
        return nil
    }

    /// Answers `radioDecision(for:)`: the message goes by radio, or waits for a server for the rest of
    /// its time. Returns false when nothing is asked any more.
    @discardableResult
    public func decideAboutRadio(messageID: UUID, byRadio: Bool) async -> Bool {
        guard let message = store.outboundMessage(id: messageID), let question = radioDecision(for: message),
              !(byRadio && question.isTooLarge), let choice = radioChoice(byRadio: byRadio) else { return false }
        _ = store.mutateOutbound(messageID) { message in
            message.radioChoice = choice
            return true
        }
        saveNow()
        reloadConversation(message.peer)
        await setRadioChoice(choice, for: messageID)
        return true
    }

    /// The choice to keep with a message for an answer; nil when nothing was asked, or when the radio
    /// that was asked about is gone.
    func radioChoice(byRadio: Bool?) -> RadioChoice? {
        guard let byRadio else { return nil }
        guard byRadio else { return RadioChoice(isByRadio: false) }
        return settingsOfOnlyRadio.map { RadioChoice(isByRadio: true, settings: $0) }
    }

    /// Tells the engine what the user chose for a message.
    func setRadioChoice(_ choice: RadioChoice, for id: UUID) async {
        await (engine as? LXMFMessengerEngine)?.setRadioChoice(choice.isByRadio ? choice.settings : nil, for: id)
    }

    /// Follows whether a server is there: `isWithoutServer` comes after `serverGraceTime`, and goes at once.
    func followServers() {
        guard connectionPhase != .connected else {
            serverGrace?.cancel()
            serverGrace = nil
            if isWithoutServer { isWithoutServer = false }
            return
        }
        guard serverGrace == nil, !isWithoutServer else { return }
        serverGrace = Task { [weak self, serverGraceTime] in
            try? await Task.sleep(for: .seconds(serverGraceTime))
            guard !Task.isCancelled, let self else { return }
            serverGrace = nil
            isWithoutServer = connectionPhase != .connected
        }
    }

    /// Starts the wait again when the app comes back: while it slept no server could stay connected.
    func restartServerGrace() {
        guard connectionPhase != .connected else { return }
        serverGrace?.cancel()
        serverGrace = nil
        isWithoutServer = false
        followServers()
    }

    /// Whether no server is there and none is expected: for `serverGraceTime`, or because the user
    /// disconnected them.
    private var hasOnlyRadio: Bool { isWithoutServer || runsWithoutServers }

    /// What a message carries, as the question names it.
    private static func radioItem(of message: StoredMessage, _ records: [StoredAttachment]) -> RadioFileQuestion.Item {
        message.video != nil ? .video : records.contains { $0.kind == .image } ? .photo : .file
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
