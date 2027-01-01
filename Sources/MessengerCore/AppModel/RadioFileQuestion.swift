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

    /// What VoiceOver says when a server comes while the question about a draft is open.
    public static let serverReturned = "Server available. Your draft is ready to send."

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
    /// The name of the only file of the message, for VoiceOver.
    public var name: String?
    /// Whether a message that failed is tried again. The draft is another one then.
    public var isRetry = false
    /// Until when a message that was sent already may still wait; nil before Send and for a new try.
    public var deadline: Date?

    /// The title of the question.
    public var title: String { isTooLarge ? "File too large for radio" : "Send by radio?" }

    /// Beside the size of the draft.
    public var hint: String { isTooLarge ? "Too large for radio" : "Radio time unavailable" }

    /// The reason beside the time of a message that waits for the decision.
    public var receiptText: String { isTooLarge ? hint : title }

    /// The answer that decides nothing: the draft stays, or the message goes on waiting for the decision.
    public var cancelTitle: String {
        guard deadline == nil else { return "Decide later" }
        guard isTooLarge, !hasServer else { return "Cancel" }
        return isRetry ? "Back to chat" : "Back to draft"
    }

    /// Why it is asked.
    public var reason: String {
        guard !isTooLarge else { return "The transfer would time out while the radio is paused." }
        let size = size.map { " (\(AttachmentSizeText.amount($0)))" } ?? ""
        return "MagHop can’t estimate how long it will take to send this \(item.rawValue)\(size)."
    }

    /// What can be done, at `now`: for a message that was sent already with the time its 24 hours end.
    public func advice(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard hasServer else {
            guard isTooLarge else { return "Your radio may be busy during the transfer." }
            guard deadline == nil else { return "Add a server in Connection to send this file." }
            return isRetry ? "Choose a smaller file in a new message or add a server in Connection."
                : "Choose a smaller file or add a server in Connection. Your draft is saved."
        }
        if let deadline {
            return "MagHop will use a server if one connects before "
                + Self.moment(deadline, now: now, calendar: calendar, locale: locale) + "."
        }
        return isTooLarge ? "MagHop can wait up to 24 hours for a server." : "You can wait up to 24 hours for a server instead."
    }

    /// "09:36 tomorrow", for an end within the next 24 hours.
    private static func moment(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let day: String
        if calendar.isDate(date, inSameDayAs: now) {
            day = "today"
        } else if calendar.isDate(date, inSameDayAs: tomorrow) {
            day = "tomorrow"
        } else {
            return MessageInfo.describeRelative(date, now: now, calendar: calendar, locale: locale).lowercasedFirstLetter
        }
        return "\(ConversationLateness.time(date, calendar: calendar, locale: locale)) \(day)"
    }

    /// The explanation in Message info while the decision is open.
    var infoHint: String {
        hasServer ? "MagHop will use a server if one connects before the deadline. Choose Review in the chat to see your options."
            : "Choose Review in the chat to see your options. You can also add a server in Connection."
    }

    /// What VoiceOver reads for Review.
    public var reviewLabel: String { "Review delivery options for \(name ?? "this \(item.rawValue)")" }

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
    ///
    /// - Parameter isOpen: Whether the question is on screen. Then only a server that is connected ends it,
    ///   not one that was just saved, nor the first seconds after the app comes back.
    public func radioFileQuestion(caption: String, draft: AttachmentDraft, isOpen: Bool = false) -> RadioFileQuestion? {
        guard !draft.isEmpty, hasOnlyRadio || isOpen, let settings = settingsOfOnlyRadio else { return nil }
        return radioFileQuestion(
            about: draft.video != nil ? .video : draft.photo != nil ? .photo : .file,
            size: draft.isReady ? limitDecision(caption: caption, draft: draft).total : nil, settings: settings
        )
    }

    /// The question before a message with attachments is tried again, or nil when nothing is asked.
    /// `isOpen` is whether it is on screen already.
    public func radioFileQuestion(retrying messageID: UUID, isOpen: Bool = false) -> RadioFileQuestion? {
        guard let message = store.outboundMessage(id: messageID), let records = message.attachments, !records.isEmpty,
              hasOnlyRadio || isOpen, let settings = settingsOfOnlyRadio else { return nil }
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
    /// and the 24 hours of the message go on. `isOpen` is whether the question is on screen already.
    public func radioDecision(for message: StoredMessage, isOpen: Bool = false) -> RadioFileQuestion? {
        guard message.direction == .outbound, message.preparation == nil, let records = message.attachments, !records.isEmpty,
              hasOnlyRadio || isOpen, let state = message.delivery, !isBlocked(message.peer) else { return nil }
        switch state {
        case .queued, .waitingForPath, .preparing, .retrying: break
        default: return nil
        }
        guard message.radioChoice?.isByRadio != false, let settings = settingsOfOnlyRadio else { return nil }
        var question = radioFileQuestion(about: Self.radioItem(of: message, records), size: message.encodedSize, settings: settings)
        if let choice = message.radioChoice, !question.isTooLarge, let chosen = choice.settings,
           !RadioLinkEstimate.isLonger(size: message.encodedSize ?? 0, with: settings, than: chosen) { return nil }
        guard message.retryDeadline > now() else { return nil }
        question.deadline = message.retryDeadline
        if records.count == 1, question.item == .file { question.name = records[0].name }
        return question
    }

    /// Notes on each message whether it waits for the decision about our radio, and goes on noting it. A
    /// message whose 24 hours end that way says so (`StoredMessage.awaitsRadioChoice`), also after a
    /// restart, when nothing else tells it any more.
    func noteRadioDecisions() {
        guard radio != nil else { return }
        let asked = withObservationTracking {
            guard hasOnlyRadio, settingsOfOnlyRadio != nil, messagesRevision >= 0 else { return [StoredMessage]() }
            return store.outboundInProgress.filter { radioDecision(for: $0) != nil }
        } onChange: { [weak self] in
            Task { @MainActor in self?.noteRadioDecisions() }
        }
        for message in asked where message.awaitsRadioChoice != true { setAwaitsRadioChoice(true, message.id) }
    }

    /// Forgets the open decisions: a server is there, and carries these messages.
    func endRadioDecisions() {
        for message in store.outboundInProgress where message.awaitsRadioChoice == true { setAwaitsRadioChoice(nil, message.id) }
    }

    /// Keeps with a message whether it waits for the decision.
    private func setAwaitsRadioChoice(_ awaits: Bool?, _ id: UUID) {
        guard let message = store.mutateOutbound(id, { $0.awaitsRadioChoice = awaits; return true }) else { return }
        scheduleSave()
        reloadConversation(message.peer)
    }

    /// The end of the 24 hours of a message as the user should read it: nobody chose, when the decision
    /// about our radio was still open.
    func namingMissedRadioChoice(_ status: OutboundStatus, of id: UUID) -> OutboundStatus {
        guard case .failed = status, let message = store.outboundMessage(id: id), message.awaitsRadioChoice == true,
              now() >= message.retryDeadline else { return status }
        return .failed(reason: MessengerStore.missedRadioChoice)
    }

    /// Answers `radioDecision(for:)`: the message goes by radio, or waits for a server for the rest of
    /// its time. Returns false when nothing is asked any more, or when the answer is not possible now.
    @discardableResult
    public func decideAboutRadio(messageID: UUID, byRadio: Bool) async -> Bool {
        guard let message = store.outboundMessage(id: messageID), let question = radioDecision(for: message, isOpen: true),
              byRadio ? !question.isTooLarge : question.hasServer, let choice = radioChoice(byRadio: byRadio) else { return false }
        _ = store.mutateOutbound(messageID) { message in
            message.radioChoice = choice
            message.awaitsRadioChoice = nil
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

    /// Whether our radio is on its own for now: none of the servers in use came for `serverGraceTime`, or
    /// none is in use (`runsWithoutServers`), which asks at once.
    private var hasOnlyRadio: Bool { isWithoutServer || runsWithoutServers }

    /// Whether the user chose Wait for server for a message and no server is saved any more. It still never
    /// goes by radio, and only a new server can carry it.
    public func needsNewServer(_ message: StoredMessage) -> Bool {
        message.radioChoice?.isByRadio == false && message.delivery?.isInProgress == true && !hasSavedServer
    }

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
            hasServer: hasSavedServer
        )
    }
}
