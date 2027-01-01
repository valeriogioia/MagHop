// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The receipt shown under an outgoing message: one state, with an icon and a short text, and
/// for offline delivery an optional note below it and a Try again action.
///
/// Queued means stored locally with nothing under way, Trying to reach Maya… means the engine
/// looks for the recipient's path or opens a link now, Waiting for path and Waiting for link mean
/// it waits between two attempts, Sent means handed off to the network, Stored for delivery means a relay accepted the message, Delivered
/// means a delivery proof from the recipient was received. A failure shows
/// `Not delivered: <reason>` with a short reason; a failure of offline delivery shows
/// `Not delivered` or `Storage unconfirmed` with the reason in the note.
public struct DeliveryReceipt: Equatable, Sendable {
    /// The state of the receipt, which selects its icon and color.
    public enum Kind: Equatable, Sendable {
        /// Stored locally, waiting for the connection.
        case queued
        /// A direct attempt runs: looking for a path to the recipient, or opening a link.
        case reaching
        /// Between two attempts, without a path to the recipient.
        case waitingForPath
        /// Waiting for one of the engine's links to become free.
        case waitingForLink
        /// Our radio used up its airtime; the message goes when it may send again.
        case waitingForAirtime
        /// Our radio made all its attempts without an answer; the text goes again when its contact is heard.
        case waitingForContact
        /// A link transfer of the message is under way; not every part went out yet.
        case sending
        /// Handed off to the network.
        case sent
        /// Delivery proof received.
        case delivered
        /// Given up.
        case failed
        /// Computing the anti-spam stamp for offline delivery.
        case preparing
        /// Uploading to a relay.
        case sendingToRelay
        /// A relay holds the message for the recipient.
        case stored
        /// The relay stopped responding before confirming storage.
        case unconfirmed
        /// The latest attempt failed; the app tries again inside the 24-hour window.
        case retrying
        /// The user stopped the attempts.
        case stopped
        /// Accepted while its photo or video is still being prepared.
        case preparingMedia
        /// Ready, but it waits for the answer to "Send directly?".
        case directChoice
        /// Ready, but it waits for the decision about our radio.
        case radioChoice
    }

    /// The state of the receipt.
    public let kind: Kind
    /// The visible text next to the time, for example `Delivered` or
    /// `Not delivered: No path to the recipient.`
    public let text: String
    /// A sentence shown under the receipt, for example `Encrypted and ready for Alice to collect.`
    public let note: String?
    /// Whether Try again is offered.
    public private(set) var canRetry: Bool
    /// "Trying until tomorrow at 14:06", under the receipt of a message still trying one hour
    /// or more into its window; nil otherwise.
    public private(set) var deadlineText: String?

    /// "Transfer interrupted. Next attempt at 10:14.", under a message whose transfer stopped
    /// before it completed and that is still being tried; nil otherwise.
    public private(set) var interruptionText: String?

    /// The sentence about what happens next that ends `interruptionText` or else `note`, for
    /// example "Next attempt at 10:14."; nil when neither has one. A line too narrow for both
    /// sentences starts a new one with it (see `RetryNoteLines`).
    public private(set) var nextStep: String?

    /// How long a message tries before its receipt shows until when it keeps trying.
    public static let longWaitThreshold: TimeInterval = 3600

    /// Creates the receipt of a stored outbound message at `now`, with "Trying until …" once
    /// the message has tried for an hour in its current window.
    ///
    /// - Parameters:
    ///   - message: The outbound message.
    ///   - recipientName: The recipient's name, for a direct attempt and the note of a stored
    ///     message; nil when it has none.
    ///   - now: The current time.
    ///   - calendar: The calendar and time zone of the deadline.
    ///   - locale: The locale of the deadline.
    ///   - chosenRelayName: The name of the relay the owner chose, which a retrying note names;
    ///     nil in Automatic.
    ///   - transfer: The transfer line shown under the message
    ///     (`MessengerModel.visibleOutboundTransfer(for:)`): while it shows progress of a direct
    ///     transfer, the receipt reads "Sending", never Queued or Sent.
    ///   - attempt: What the engine does next for the message
    ///     (`MessengerModel.attemptState(for:)`): a direct attempt it reports as running takes the
    ///     place of the stored state; the rest is told under an interrupted transfer or a failed
    ///     attempt.
    ///   - radioDecision: What has to be decided before it goes by our radio
    ///     (`MessengerModel.radioDecision(for:)`).
    ///   - needsNewServer: Whether it waits for a server and none is saved
    ///     (`MessengerModel.needsNewServer(_:)`).
    public init(
        message: StoredMessage,
        recipientName: String? = nil,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current,
        chosenRelayName: String? = nil,
        transfer: OutboundTransferState? = nil,
        attempt: OutboundAttemptState? = nil,
        radioDecision: RadioFileQuestion? = nil,
        needsNewServer: Bool = false
    ) {
        let state = message.delivery ?? .queued
        if let radioDecision {
            self.init(kind: .radioChoice, text: radioDecision.receiptText, note: nil, canRetry: false)
            deadlineText = Self.deadlineText(of: message, now: now, calendar: calendar, locale: locale)
            return
        }
        if let preparation = message.preparation, let own = Self.receipt(of: preparation, state: state) {
            self = own
            return
        }
        let visibleTransfer = OutboundTransferState.visible(transfer, delivery: state)
        if case .progress? = visibleTransfer, Self.showsSending(state) {
            self.init(kind: .sending, text: "Sending", note: nil, canRetry: false)
            return
        }
        if attempt == .waitingForContact, state.isStoppable {
            self.init(kind: .waitingForContact, text: Self.unansweredText, note: nil, canRetry: false)
            deadlineText = Self.deadlineText(of: message, now: now, calendar: calendar, locale: locale)
            return
        }
        let next = OutboundRetryText.next(attempt, now: now, calendar: calendar, locale: locale)
        // The line of an interrupted transfer tells what happens next: the note leaves it out.
        let isInterrupted = visibleTransfer == .interrupted
        if case .waitingForAirtime(let until)? = attempt, state.isStoppable {
            // A time that passed says nothing any more.
            let time = until.flatMap { $0 > now ? $0 : nil }.map { "Next try \(OutboundRetryText.time($0, now: now, calendar: calendar, locale: locale))" }
            self.init(
                kind: .waitingForAirtime, text: "Radio limit reached · \(time ?? "Will retry automatically")", note: nil, canRetry: false
            )
        } else if needsNewServer, state == .queued || state == .waitingForPath {
            self.init(kind: .queued, text: "Waiting for server · Add a server in Connection", note: nil, canRetry: false)
        } else if let live = Self.liveAttempt(attempt, state: state, recipientName: recipientName) {
            self.init(kind: live.kind, text: live.text, note: nil, canRetry: false)
        } else {
            self.init(
                state, recipientName: recipientName, chosenRelayName: chosenRelayName, retryText: isInterrupted ? nil : next
            )
        }
        if isInterrupted {
            interruptionText = "Transfer interrupted. \(next)"
            nextStep = next
        }
        if (message.delivery ?? .queued).isInProgress, kind != .sent {
            deadlineText = Self.deadlineText(of: message, now: now, calendar: calendar, locale: locale)
        }
    }

    /// The receipt of a text that got no answer by radio while no server is saved. The second sentence
    /// starts a line of its own where both do not fit on one.
    public static let unansweredText = "No answer by radio. Waiting for a signal from your contact."

    /// "Trying until tomorrow at 14:06" for a message that waits for an hour or more; nil before and after.
    private static func deadlineText(of message: StoredMessage, now: Date, calendar: Calendar, locale: Locale) -> String? {
        guard now.timeIntervalSince(message.retryWindowStart) >= longWaitThreshold, now < message.retryDeadline else { return nil }
        return "Trying until " + MessageInfo.describeRelative(message.retryDeadline, now: now, calendar: calendar, locale: locale)
            .lowercasedFirstLetter
    }

    /// The receipt of a message whose photo or video is not ready, or did not work out: nothing of
    /// it was sent. Nil once it was stopped or its 24 hours passed, which read as for any message.
    private static func receipt(of preparation: PendingPreparation, state: DeliveryState) -> DeliveryReceipt? {
        if let problem = preparation.problemText, !state.isInProgress, state != .stopped {
            return DeliveryReceipt(kind: .failed, text: "Not sent", note: problem, canRetry: preparation.canRetry)
        }
        guard state.isInProgress else {
            guard !preparation.canRetry else { return nil }
            var receipt = DeliveryReceipt(state)
            receipt.canRetry = false
            return receipt
        }
        if let question = preparation.directChoiceText {
            return DeliveryReceipt(kind: .directChoice, text: "Send directly?", note: question, canRetry: false)
        }
        return DeliveryReceipt(kind: .preparingMedia, text: preparation.text, note: nil, canRetry: false)
    }

    /// Creates a receipt from its parts.
    private init(kind: Kind, text: String, note: String?, canRetry: Bool) {
        self.kind = kind
        self.text = text
        self.note = note
        self.canRetry = canRetry
    }

    /// The kind and text of a message whose stored `state` says less than what the engine reported
    /// it does now; nil when the stored state tells it.
    ///
    /// Without a connection nothing is under way, so a message that waited for a path is Queued; so
    /// is one whose path was found and whose stamp is being computed. A message that already went
    /// out stays Sent.
    private static func liveAttempt(
        _ attempt: OutboundAttemptState?, state: DeliveryState, recipientName: String?
    ) -> (kind: Kind, text: String)? {
        guard state.isStoppable else { return nil }
        switch attempt {
        case .reachingRecipient?:
            return (.reaching, reachingText(recipientName))
        case .waitingForLink?:
            return (.waitingForLink, "Waiting for link")
        case .waitingForConnection? where state == .waitingForPath, .trying? where state == .waitingForPath:
            return (.queued, "Queued")
        case .waitingForServer? where state == .queued || state == .waitingForPath:
            return (.queued, "Waiting for server")
        case .waitingForConnection?, .waitingForServer?, .waitingForContact?, .trying?, .scheduled?, .waitingForAirtime?, nil:
            return nil
        }
    }

    /// "Trying to reach Maya…", or "Trying to reach the recipient…" without a name.
    ///
    /// - Parameter name: The recipient's name as the conversation shows it, already free of control
    ///   characters. A right-to-left name is isolated, so the words around it keep their order.
    static func reachingText(_ name: String?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return "Trying to reach the recipient…" }
        let isRightToLeft = trimmed.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFE, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
            default: false
            }
        }
        return "Trying to reach \(isRightToLeft ? "\u{2068}\(trimmed)\u{2069}" : trimmed)…"
    }

    /// Whether a direct transfer in progress reads "Sending" over `state`: the states before
    /// the message went out. Uploads to a relay keep "Sending to relay…".
    static func showsSending(_ state: DeliveryState) -> Bool {
        switch state {
        case .queued, .waitingForPath, .retrying: return true
        default: return false
        }
    }

    /// Creates the receipt of a stored delivery state.
    ///
    /// - Parameters:
    ///   - state: The delivery state.
    ///   - recipientName: The recipient's name, for the note of a stored message.
    ///   - chosenRelayName: The name of the relay the owner chose, which a retrying note names;
    ///     nil in Automatic.
    ///   - retryText: What happens next, for the notes of a failed attempt (see
    ///     `OutboundRetryText`); nil leaves it out.
    public init(
        _ state: DeliveryState, recipientName: String? = nil, chosenRelayName: String? = nil,
        retryText: String? = OutboundRetryText.whileOpen
    ) {
        var note: String?
        switch state {
        case .queued:
            kind = .queued
            text = "Queued"
        case .waitingForPath:
            kind = .waitingForPath
            text = "Waiting for path"
        case .sent:
            kind = .sent
            text = "Sent"
        case .delivered:
            kind = .delivered
            text = "Delivered"
        case .failed(let reason):
            kind = .failed
            // That reason is the whole sentence.
            text = (reason == MessengerStore.radioExpiry ? "" : "Not delivered: ") + Self.shortFailureReason(reason)
        case .preparing:
            kind = .preparing
            text = "Preparing for offline delivery…"
        case .sendingToRelay:
            kind = .sendingToRelay
            text = "Sending to relay…"
        case .storedForDelivery:
            kind = .stored
            text = "Stored for delivery"
            let name = recipientName?.trimmingCharacters(in: .whitespacesAndNewlines)
            note = "Encrypted and ready for \(name?.isEmpty == false ? name! : "the recipient") to collect."
        case .storageUnconfirmed:
            kind = .unconfirmed
            text = "Storage unconfirmed"
            note = Self.joined("The relay stopped responding before confirming storage.", next: retryText)
        case .relayFailed(let failure):
            kind = .failed
            text = "Not delivered"
            note = Self.relayFailureNote(failure)
        case .retrying(let failure):
            kind = .retrying
            text = "Retrying delivery"
            if failure == .recipientUnreachable || failure == .noRelay {
                note = Self.recipientUnreachableNote(recipientName, next: retryText)
            } else {
                note = chosenRelayName.map { Self.retryingNote(failure, chosenRelay: $0, next: retryText) }
                    ?? Self.retryingNote(failure, next: retryText)
            }
        case .stopped:
            kind = .stopped
            text = "Not delivered: Sending stopped."
        }
        self.note = note
        nextStep = retryText.flatMap { next in note?.hasSuffix(" " + next) == true ? next : nil }
        canRetry = state.isRetryable
    }

    /// The receipt, its note, the interruption, and the deadline as one text for VoiceOver, without
    /// the ellipsis of a step under way: "Trying to reach Maya".
    public var spokenText: String {
        [text.hasSuffix("…") ? String(text.dropLast()) : text, note, interruptionText, deadlineText].compactMap { $0 }.reduce("") { spoken, part in
            guard !spoken.isEmpty else { return part }
            return spoken + (spoken.hasSuffix(".") || spoken.hasSuffix("?") ? " " : ". ") + part
        }
    }

    /// A reason followed by what happens next, when given.
    private static func joined(_ reason: String, next: String?) -> String {
        [reason, next].compactMap { $0 }.joined(separator: " ")
    }

    /// The explanation of a failed attempt that no relay took part in, because the message goes
    /// directly only or because no relay could be tried after the direct attempts: "Maya couldn’t
    /// be reached directly. Next attempt at 09:49."
    ///
    /// - Parameters:
    ///   - name: The recipient's name; nil or blank reads "The recipient".
    ///   - next: What happens next (see `OutboundRetryText`); nil leaves it out.
    static func recipientUnreachableNote(_ name: String?, next: String?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return joined("\(trimmed.isEmpty ? "The recipient" : trimmed) couldn’t be reached directly.", next: next)
    }

    /// The explanation of a failed attempt that will be retried (`mvp-offline-recovery-*`):
    /// "No relay answered. Next attempt at 09:49."
    ///
    /// - Parameters:
    ///   - failure: Why the attempt failed.
    ///   - next: What happens next (see `OutboundRetryText`); nil leaves it out.
    public static func retryingNote(_ failure: RelayFailure, next: String? = OutboundRetryText.whileOpen) -> String {
        switch failure {
        case .unreachable:
            return joined("No relay answered.", next: next)
        case .declined:
            return joined("The relay declined this attempt.", next: next)
        case .noRelay, .recipientUnreachable:
            return recipientUnreachableNote(nil, next: next)
        }
    }

    /// The explanation of a failed attempt that will be retried on the relay the owner chose
    /// (`mvp-offline-context-*`): "Home Relay isn’t responding. Next attempt at 09:49."
    ///
    /// - Parameters:
    ///   - failure: Why the attempt failed.
    ///   - name: The name of the chosen relay.
    ///   - next: What happens next (see `OutboundRetryText`); nil leaves it out.
    public static func retryingNote(
        _ failure: RelayFailure, chosenRelay name: String, next: String? = OutboundRetryText.whileOpen
    ) -> String {
        switch failure {
        case .unreachable:
            return joined("\(name) isn’t responding.", next: next)
        case .declined:
            return joined("\(name) declined this deposit.", next: next)
        case .noRelay, .recipientUnreachable:
            return recipientUnreachableNote(nil, next: next)
        }
    }

    /// The explanation of a failed offline delivery.
    public static func relayFailureNote(_ failure: RelayFailure) -> String {
        switch failure {
        case .noRelay:
            return "No relay is available for offline delivery. Your message is saved on this device."
        case .unreachable:
            return "The relay did not respond. Your message is saved on this device."
        case .declined:
            return "The relay declined this message. Your message is saved on this device."
        case .recipientUnreachable:
            return "The recipient couldn’t be reached directly. Your message is saved on this device."
        }
    }

    /// What VoiceOver says when a message on screen reaches `state`, once: "Message stored for
    /// delivery.", "Message delivered." and the end of the 24 hours of a text that only our radio tried;
    /// nil for other states.
    public static func transitionAnnouncement(for state: DeliveryState) -> String? {
        switch state {
        case .storedForDelivery: return "Message stored for delivery."
        case .delivered: return "Message delivered."
        case .stopped: return "Sending stopped."
        case .failed(reason: MessengerStore.radioExpiry): return DeliveryReceipt(state).text
        default: return nil
        }
    }

    /// Maps a failure reason of the engine to a short sentence for the user, for example
    /// `No path to the recipient.`; an unknown reason is kept, ending with a period.
    public static func shortFailureReason(_ reason: String) -> String {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        // The end of a retry window ("No path to the recipient after 24 hours") reads as written.
        if lowered.contains(" hour") || lowered.hasSuffix(" in time") {
            return trimmed.hasSuffix(".") ? trimmed : trimmed + "."
        }
        let known: [(fragment: String, text: String)] = [
            ("recipient was not found", "No path to the recipient."),
            ("no path", "No path to the recipient."),
            ("no delivery confirmation", "No delivery confirmation."),
            ("stopped before", "Disconnected before delivery."),
            ("app was closed", "The app was closed before sending."),
            ("address is not valid", "The address is not valid."),
            ("to yourself", "You can't message yourself."),
            ("message is empty", "The message is empty."),
            ("too long", "The message is too long."),
            ("too much work", "The recipient asks for too much work per message."),
            ("cannot be sent to this recipient", "This recipient can't receive the message."),
            ("cannot be prepared", "The message couldn't be prepared."),
            ("stamp could not be generated", "The message couldn't be prepared."),
            ("packet was refused", "The connection refused the message."),
        ]
        if let match = known.first(where: { lowered.contains($0.fragment) }) {
            return match.text
        }
        guard !trimmed.isEmpty else { return "Unknown error." }
        return trimmed.hasSuffix(".") ? trimmed : trimmed + "."
    }
}

/// The verification notice of a received message, or none when its signature is valid
/// (the four incoming signature states of the design: valid, pending, unavailable, invalid).
public enum SignatureNotice: Equatable, Sendable {
    /// The signature matches: no notice.
    case none
    /// The sender's key is not known yet and the data to check the signature is still kept:
    /// the body stays readable with a neutral label, a clock and "Waiting for sender identity".
    case pending
    /// The signature was never checked and never can be, because the data to check it is gone
    /// (it expired, was dropped, or arrived before it was kept;
    /// `StoredMessage.signatureCheckEnded`): the body stays readable with a neutral label.
    /// The signature did not fail a check.
    case unavailable
    /// The signature does not match: the body is hidden until the user asks for it.
    case invalid

    /// Creates the notice of a stored message; outgoing messages have none.
    public init(_ message: StoredMessage) {
        guard message.direction == .inbound else {
            self = .none
            return
        }
        switch message.signature {
        case .invalid?: self = .invalid
        case .unknownSender?: self = message.signatureCheckEnded == true ? .unavailable : .pending
        case .valid?, nil: self = .none
        }
    }

    /// Whether the body stays readable under a neutral notice (pending or unavailable).
    public var isNeutral: Bool {
        self == .pending || self == .unavailable
    }

    /// The leading label of the notice.
    public var title: String? {
        switch self {
        case .none: return nil
        case .pending: return "Not verified yet"
        case .unavailable: return "Couldn’t verify message"
        case .invalid: return "Invalid signature"
        }
    }

    /// The explanation of the notice.
    public var detail: String? {
        switch self {
        case .none: return nil
        case .pending: return "Waiting for sender identity"
        case .unavailable: return "MagHop lacks the data to check who sent this."
        case .invalid: return "The sender of this message could not be confirmed."
        }
    }

    /// The value of the Signature row in Message info, or nil when the stored verdict is shown
    /// as is (`MessageInfo.signatureText`).
    public var infoValue: String? {
        switch self {
        case .pending: return "Not verified yet"
        case .unavailable: return "Couldn’t verify"
        case .none, .invalid: return nil
        }
    }

    /// The hint under the rows of Message info, which explains when a neutral check can or
    /// cannot resolve without guessing which cause applies.
    public var infoHint: String? {
        switch self {
        case .pending:
            return "MagHop can check the signature if the sender announces their identity within 7 days of arrival."
        case .unavailable:
            return "Older versions didn’t save the data needed to verify the sender. For new messages, MagHop keeps it for up to 7 days."
        case .none, .invalid:
            return nil
        }
    }

    /// The explanation under a message whose sender is unverified: "Waiting for sender identity"
    /// while the signature can still be checked, nothing once it never can
    /// (`StoredMessage.signatureCheckEnded`), so the message no longer claims to wait.
    public static func pendingDetail(for message: StoredMessage) -> String? {
        SignatureNotice(message) == .pending ? SignatureNotice.pending.detail : nil
    }

    /// The text that replaces an invalidly signed body in the chat list and its search.
    public static let invalidPreview = "Message with invalid signature"
}

/// A command on a message, offered in its context menu, as a VoiceOver action, and in Message
/// info (`mvp-message-actions-*` and `mvp-received-actions-*` boards).
public enum MessageAction: String, Equatable, Sendable, CaseIterable {
    /// Copies the complete text.
    case copy
    /// Stops the attempts of a message still being sent.
    case stopSending
    /// Sends a failed, expired, or stopped message again, with a new 24-hour window.
    case tryAgain
    /// Shows the body of a message with an invalid signature.
    case showMessage
    /// Hides the body of a message with an invalid signature again.
    case hideMessage
    /// Opens Message info.
    case info
    /// Removes a failed, expired, or stopped message from this device, after a confirmation.
    case deleteMessage

    /// The label of the command.
    public var title: String {
        switch self {
        case .copy: return "Copy"
        case .stopSending: return "Stop sending"
        case .tryAgain: return "Try again"
        case .showMessage: return "Show message"
        case .hideMessage: return "Hide message"
        case .info: return "Message info"
        case .deleteMessage: return "Delete message"
        }
    }

    /// The SF Symbol of the command.
    public var systemImage: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .stopSending: return "stop.circle"
        case .tryAgain: return "arrow.counterclockwise"
        case .showMessage: return "eye"
        case .hideMessage: return "eye.slash"
        case .info: return "info.circle"
        case .deleteMessage: return "trash"
        }
    }

    /// Whether the command removes data and is shown in the destructive color.
    public var isDestructive: Bool {
        self == .deleteMessage
    }

    /// The commands of a message, in menu order:
    /// - still being sent: Copy, Stop sending, Message info;
    /// - sent, stored or delivered: Copy, Message info;
    /// - failed, expired, or stopped: Copy, Try again, Message info, Delete message;
    /// - with a photo or video that cannot be sent as it is: Copy, Message info, Delete message;
    /// - received: Copy, Message info; without Copy for a contact card that is not verified;
    /// - invalid signature: Show message, Message info; once shown: Copy, Hide message, Message info.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - isRevealed: Whether the body of an invalidly signed message is shown.
    public static func actions(for message: StoredMessage, isRevealed: Bool = false) -> [MessageAction] {
        if message.direction == .inbound {
            guard SignatureNotice(message) == .invalid else { return message.withheldContactReason == nil ? [.copy, .info] : [.info] }
            return isRevealed ? [.copy, .hideMessage, .info] : [.showMessage, .info]
        }
        let state = message.delivery ?? .queued
        if state.isStoppable {
            return [.copy, .stopSending, .info]
        }
        if message.isLocallyDeletable {
            // What would fail the same way again is changed first (Edit draft).
            return message.preparation?.canRetry == false ? [.copy, .info, .deleteMessage] : [.copy, .tryAgain, .info, .deleteMessage]
        }
        return [.copy, .info]
    }
}

/// The day separators of a conversation.
public enum ConversationDays {
    /// The ids of the messages that start a day, and so get a date separator above them: the
    /// first message, and every message on a different day than the one before. Days are those
    /// of arrival (`StoredMessage.orderingTime`), as the conversation is in arrival order; the
    /// separator shows that day. A day whose last message was deleted has no message left, so
    /// its separator disappears with it.
    ///
    /// - Parameters:
    ///   - messages: The conversation, oldest first.
    ///   - calendar: The calendar and time zone of the days.
    public static func firstOfDay(in messages: [StoredMessage], calendar: Calendar = .current) -> Set<UUID> {
        var ids: Set<UUID> = []
        for (index, message) in messages.enumerated() {
            if index == 0 || !calendar.isDate(messages[index - 1].orderingTime, inSameDayAs: message.orderingTime) {
                ids.insert(message.id)
            }
        }
        return ids
    }
}

/// The timing line of a late message (`mvp-offline-arrival` board). Conversations are in
/// arrival order (see `MessengerStore.orders`), so a message that waited on a relay or behind
/// retries lands at the end of the conversation with the messages that arrived with it. Its
/// time line shows when it was sent and when it arrived instead: "Sent 08:46 · Arrived 09:41",
/// "Sent yesterday, 22:10 · Arrived 09:39", or "Sent Dec 15, 18:20 · Arrived 09:40".
public enum ConversationLateness {
    /// Seconds a received message must have taken from its send time to this device before it
    /// is labelled; exactly this long is an ordinary arrival.
    public static let delayThreshold: TimeInterval = 2 * 60

    /// Whether `message` gets the timing line: a received message with a usable sender time
    /// and a recorded arrival more than `delayThreshold` after it, measured before rounding.
    /// Routes and receipts never make a message late. A message placed by its receive time
    /// (unusable sender time) shows "Received 09:41" instead, and one without a recorded
    /// arrival keeps its send time.
    public static func isLabelled(_ message: StoredMessage) -> Bool {
        guard message.direction == .inbound, message.usesReceiveTime != true, let receivedAt = message.receivedAt else {
            return false
        }
        let delay = receivedAt.timeIntervalSince(message.date)
        return delay.isFinite && delay > delayThreshold
    }

    /// The ids of the labelled messages of a conversation (see `isLabelled(_:)`).
    ///
    /// - Parameter messages: The conversation.
    public static func deliveredLater(in messages: [StoredMessage]) -> Set<UUID> {
        Set(messages.lazy.filter(isLabelled).map(\.id))
    }

    /// The timing line of a labelled message: "Sent 08:46 · Arrived 09:41", or at accessibility
    /// text sizes the two phrases stacked without the dot. The arrival is a time only, as the
    /// day chip above shows its day; the send time reads "yesterday, 22:10" when it was the day
    /// before an arrival today, and gets a date ("Dec 15, 18:20", with the year outside the
    /// current year) on other days. Nil for a message that is not labelled.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - now: The current time, for "yesterday" and the current year.
    ///   - stacked: Whether to put the phrases on two lines, for accessibility text sizes.
    ///   - calendar: The calendar and time zone of the times.
    ///   - locale: The locale of the times.
    public static func timeLabel(
        for message: StoredMessage, now: Date, stacked: Bool = false, calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard isLabelled(message), let receivedAt = message.receivedAt else { return nil }
        let sent = sentDay(message.date, arrival: receivedAt, now: now, calendar: calendar, locale: locale)
        let clock = time(message.date, calendar: calendar, locale: locale)
        let sentPhrase = sent.map { "Sent \($0), \(clock)" } ?? "Sent \(clock)"
        let arrivedPhrase = "Arrived \(time(receivedAt, calendar: calendar, locale: locale))"
        return stacked ? "\(sentPhrase)\n\(arrivedPhrase)" : "\(sentPhrase) · \(arrivedPhrase)"
    }

    /// The timing line for VoiceOver: "Sent at 08:46, arrived at 09:41", "Sent yesterday at
    /// 22:10, arrived at 09:39" or "Sent Dec 15 at 18:20, arrived at 09:40". Nil for a message
    /// that is not labelled.
    ///
    /// - Parameters:
    ///   - message: The message.
    ///   - now: The current time, for "yesterday" and the current year.
    ///   - calendar: The calendar and time zone of the times.
    ///   - locale: The locale of the times.
    public static func spokenLabel(
        for message: StoredMessage, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String? {
        guard isLabelled(message), let receivedAt = message.receivedAt else { return nil }
        let sent = sentDay(message.date, arrival: receivedAt, now: now, calendar: calendar, locale: locale)
        let clock = time(message.date, calendar: calendar, locale: locale)
        let sentPhrase = sent.map { "Sent \($0) at \(clock)" } ?? "Sent at \(clock)"
        return "\(sentPhrase), arrived at \(time(receivedAt, calendar: calendar, locale: locale))"
    }

    /// The day of the send time: nil on the day of arrival, "yesterday" the day before an
    /// arrival today, otherwise "Dec 15" (with the year outside the current year).
    static func sentDay(_ sent: Date, arrival: Date, now: Date, calendar: Calendar, locale: Locale) -> String? {
        if calendar.isDate(sent, inSameDayAs: arrival) {
            return nil
        }
        if calendar.isDate(arrival, inSameDayAs: now), let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(sent, inSameDayAs: yesterday) {
            return "yesterday"
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if calendar.component(.year, from: sent) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return sent.formatted(style)
    }

    /// A time of day in the device's short style, "22:10" or "10:10 PM".
    static func time(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }
}

/// The copy of the local deletion of a message (`mvp-failed-message-*` boards): the alert, its
/// confirmation, and the sentence announced once the message is gone. Deletion never recalls a
/// transmission or a copy held by a relay or the recipient.
public enum LocalMessageDeletion {
    /// The title of the alert.
    public static let title = "Delete this message?"
    /// The body of the alert, also its accessibility description.
    public static let message = "This removes the message from this device."
    /// The destructive button of the alert; Cancel is the default.
    public static let confirm = "Delete for me"
    /// Announced once, and shown briefly, after the message was removed.
    public static let announcement = "Message deleted."
    /// Announced when the deletion could not be saved; the message stays.
    public static let failureAnnouncement = "Couldn't delete the message."
}

/// What Message info shows for one of our messages (`mvp-retry-window-*`, second screen): the
/// original send time, the delivery status, and, while it is still trying, until when and the
/// last attempt; after its window ended, when the window ended.
public struct OutboundMessageInfo: Equatable, Sendable {
    /// The Original send time row.
    public let sent: String
    /// The Status row: the receipt text, for example "Waiting for path".
    public let status: String
    /// The state of the Status row, which selects its symbol and color.
    public let statusKind: DeliveryReceipt.Kind
    /// The Trying until row, while the message is still trying; nil otherwise.
    public let tryingUntil: String?
    /// The Last attempt row, while the message is still trying: a time, "No attempts yet", or
    /// "Unavailable" for messages stored by earlier versions. Also after the 24 hours of a text that only
    /// our radio tried.
    public let lastAttempt: String?
    /// The Next attempt row, while the engine has one scheduled; nil otherwise.
    public let nextAttempt: String?
    /// The title of that row: "Next try" when the message waits for the airtime of our radio.
    public let nextAttemptTitle: String
    /// The Retry window ended row, after the window ended without delivery; nil otherwise.
    public let windowEnded: String?
    /// The explanation under the rows while the message is still trying.
    public let hint: String?
    /// The Route row: the route recorded for this message (see `OutboundRouteText`).
    public let route: String
    /// The delivery confirmation rows and explanation (`mvp-receipt-info-*`).
    public let confirmation: OutboundConfirmationInfo

    /// The explanation of when retries run: on iOS while the app is open; on the Mac while it
    /// runs, which closing the window does not stop and quitting does (audit 11).
    public static let retryHint: String = {
        #if os(macOS)
        "MagHop retries while it’s running, also with its window closed. Quitting MagHop stops the retries until it opens again."
        #else
        "MagHop retries while the app is open."
        #endif
    }()

    /// The explanation of a message that the user keeps for a server while none is saved.
    static let newServerHint = "Add a server in Connection. MagHop won’t send this message by radio."

    /// The explanation of a message that waits for the airtime of our radio.
    public static let airtimeHint = "Radio limit reached. MagHop will try again automatically when airtime is available and the app is open."

    /// The explanation of a text that got no answer by radio while no server is saved.
    public static let contactHint = "MagHop can try again if it hears your contact on the radio before the deadline. They don’t need to reply."

    /// Creates the information of an outbound message at `now`.
    ///
    /// - Parameters:
    ///   - message: The outbound message.
    ///   - now: The current time, for "Today" and "Tomorrow".
    ///   - calendar: The calendar and time zone of the displayed times.
    ///   - locale: The locale of the displayed times.
    ///   - relayName: The name of the relay that stored the message, when known.
    ///   - receiptSupport: Whether the recipient was seen to support delivery receipts.
    ///   - receiptsAvailableSince: When this device first had delivery receipts.
    ///   - attempt: What the engine does next for the message, when it said so.
    ///   - recipientName: The recipient's name, for the status of a direct attempt.
    ///   - transfer: The transfer line shown under the message, so that the status is that of its
    ///     receipt.
    ///   - radioDecision: What has to be decided before it goes by our radio.
    ///   - needsNewServer: Whether it waits for a server and none is saved.
    ///   - radioName: The name of our radio, for the route of a message that waits for it.
    public init(
        message: StoredMessage,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = .current,
        relayName: String? = nil,
        receiptSupport: ReceiptSupport = .notSeenYet,
        receiptsAvailableSince: Date? = nil,
        attempt: OutboundAttemptState? = nil,
        recipientName: String? = nil,
        transfer: OutboundTransferState? = nil,
        radioDecision: RadioFileQuestion? = nil,
        needsNewServer: Bool = false,
        radioName: String? = nil
    ) {
        let state = message.delivery ?? .queued
        let waitsForAirtime = if case .waitingForAirtime? = attempt { state.isStoppable } else { false }
        nextAttemptTitle = waitsForAirtime ? "Next try" : "Next attempt"
        let next: Date? = switch attempt {
        case .scheduled(let date)?: date
        case .waitingForAirtime(let until)? where waitsForAirtime: until.flatMap { $0 > now ? $0 : nil }
        default: nil
        }
        nextAttempt = state.isInProgress && now < message.retryDeadline
            ? next.map { MessageInfo.describeRelative($0, now: now, calendar: calendar, locale: locale) } : nil
        sent = MessageInfo.describeRelative(message.date, now: now, calendar: calendar, locale: locale)
        let receipt = DeliveryReceipt(
            message: message, recipientName: recipientName, now: now, calendar: calendar, locale: locale, transfer: transfer,
            attempt: attempt, radioDecision: radioDecision, needsNewServer: needsNewServer
        )
        status = receipt.text
        statusKind = receipt.kind
        route = radioDecision != nil ? "Needs review" : OutboundRouteText.text(for: message, attempt: attempt, radioName: radioName)
        confirmation = OutboundConfirmationInfo(
            message: message, now: now, calendar: calendar, locale: locale, relayName: relayName, receiptSupport: receiptSupport,
            receiptsAvailableSince: receiptsAvailableSince
        )
        if state.isInProgress, now < message.retryDeadline {
            tryingUntil = MessageInfo.describeRelative(message.retryDeadline, now: now, calendar: calendar, locale: locale)
            if message.isAwaitingPreparation {
                lastAttempt = nil
            } else if let last = message.lastAttemptAt {
                lastAttempt = MessageInfo.describeRelative(last, now: now, calendar: calendar, locale: locale)
            } else {
                lastAttempt = message.retryStartedAt != nil ? "No attempts yet" : "Unavailable"
            }
            hint = message.isAwaitingPreparation ? nil : radioDecision?.infoHint
                ?? (needsNewServer ? Self.newServerHint : waitsForAirtime ? Self.airtimeHint
                    : attempt == .waitingForContact ? Self.contactHint : Self.retryHint)
            windowEnded = nil
        } else {
            tryingUntil = nil
            // Only for a text that the radio alone tried: the others never said it.
            lastAttempt = state == .failed(reason: MessengerStore.radioExpiry)
                ? message.lastAttemptAt.map { MessageInfo.describeRelative($0, now: now, calendar: calendar, locale: locale) } : nil
            hint = nil
            if case .failed = state, now >= message.retryDeadline {
                windowEnded = MessageInfo.describeRelative(message.retryDeadline, now: now, calendar: calendar, locale: locale)
            } else {
                windowEnded = nil
            }
        }
    }
}

/// The two sentences of a retry note for a line too narrow for both: the reason, then the whole
/// sentence about what happens next, whose time stays with its preposition.
public struct RetryNoteLines: Equatable, Sendable {
    /// Why the attempt failed: "Alice couldn’t be reached directly."
    public let reason: String
    /// What happens next, with a no-break space before the time: "Next attempt at 21:50."
    public let next: String

    /// Splits `text` before `nextStep`; nil when the text does not end with it, or is nothing else.
    ///
    /// - Parameters:
    ///   - text: The note, for example `DeliveryReceipt.note`.
    ///   - nextStep: The sentence that ends it (`DeliveryReceipt.nextStep`).
    public init?(_ text: String, nextStep: String?) {
        guard let nextStep, !nextStep.isEmpty, text.hasSuffix(" " + nextStep) else { return nil }
        reason = String(text.dropLast(nextStep.count + 1))
        next = nextStep.replacingOccurrences(of: " at ", with: " at\u{00A0}")
    }
}

/// What happens next to a message whose latest attempt failed, from what the engine reported.
public enum OutboundRetryText {
    /// Said when the engine reported no attempt and no time: never a guess.
    public static let whileOpen = "Retrying while the app is open."

    /// "Trying again now…", "Next attempt at 09:49." (with the day when it is not today), or
    /// "Waiting for a connection to the server."
    ///
    /// - Parameters:
    ///   - attempt: What the engine does next, or nil when it did not say.
    ///   - now: The current time, to tell whether the attempt is today.
    ///   - calendar: The calendar and time zone of the time.
    ///   - locale: The locale of the time.
    public static func next(_ attempt: OutboundAttemptState?, now: Date, calendar: Calendar, locale: Locale) -> String {
        switch attempt {
        case .trying?, .reachingRecipient?:
            return "Trying again now…"
        case .scheduled(let date)? where calendar.isDate(date, inSameDayAs: now):
            return "Next attempt at \(ConversationLateness.time(date, calendar: calendar, locale: locale))."
        case .scheduled(let date)?:
            let day = MessageInfo.describeRelative(date, now: now, calendar: calendar, locale: locale)
            return "Next attempt \(day.lowercasedFirstLetter)."
        case .waitingForConnection?, .waitingForServer?:
            return "Waiting for a connection to the server."
        case .waitingForContact?:
            return "Waiting for a signal from your contact."
        case .waitingForLink?, .waitingForAirtime?, nil:
            return whileOpen
        }
    }

    /// "at 09:49", or with the day when it is not today: "tomorrow at 00:15".
    public static func time(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        guard !calendar.isDate(date, inSameDayAs: now) else {
            return "at \(ConversationLateness.time(date, calendar: calendar, locale: locale))"
        }
        return MessageInfo.describeRelative(date, now: now, calendar: calendar, locale: locale).lowercasedFirstLetter
    }
}

extension String {
    /// The string with its first letter lowercased: "tomorrow at 14:06".
    var lowercasedFirstLetter: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}

/// The unread messages of a conversation captured when it opens (RM-062, `mvp-unread-*`
/// boards): the conversation opens at the earliest of them under "N unread messages", which
/// keeps its count for the visit. Without unread messages it opens at the latest message.
///
/// A peer counts its unread messages rather than flagging each one, so the captured messages
/// are its latest `unreadCount` received messages. Sent messages never count. Capturing and
/// reading send nothing and change no delivery receipt.
public struct ConversationUnread: Equatable, Sendable {
    /// The captured messages, in conversation order (arrival).
    public let ids: [UUID]
    /// Whether messages that were not captured sit between the captured ones (relay history
    /// that arrived late), so each captured row is marked "Unread at open".
    public let isInterleaved: Bool

    /// Captures the unread messages of a conversation: its last `unreadCount` incoming messages
    /// in conversation order, which is arrival order, so a late relay batch is captured at the
    /// end of the conversation, where it landed.
    ///
    /// - Parameters:
    ///   - messages: The conversation, in arrival order.
    ///   - unreadCount: The peer's unread count, read before the conversation marks it read.
    public init(messages: [StoredMessage], unreadCount: Int) {
        guard unreadCount > 0 else {
            ids = []
            isInterleaved = false
            return
        }
        let incoming = messages.enumerated().filter { $0.element.direction == .inbound }
        let captured = Set(incoming.suffix(unreadCount).map(\.offset))
        ids = captured.sorted().map { messages[$0].id }
        if let first = captured.min(), let last = captured.max() {
            isInterleaved = incoming.contains { $0.offset > first && $0.offset < last && !captured.contains($0.offset) }
        } else {
            isInterleaved = false
        }
    }

    /// The message the conversation opens at, under the divider; nil opens at the latest.
    public var firstID: UUID? { ids.first }

    /// How many messages were unread at open.
    public var count: Int { ids.count }

    /// Whether `id` was unread when the conversation opened.
    public func contains(_ id: UUID) -> Bool {
        ids.contains(id)
    }

    /// The id of the first unread message, or nil when nothing is unread.
    public static func firstUnreadMessageID(in messages: [StoredMessage], unreadCount: Int) -> UUID? {
        ConversationUnread(messages: messages, unreadCount: unreadCount).firstID
    }

    /// The divider: "1 unread message" or "3 unread messages".
    public static func dividerTitle(_ count: Int) -> String {
        count == 1 ? "1 unread message" : "\(count) unread messages"
    }

    /// The live count while reading: "1 new message" or "2 new messages".
    public static func newMessagesTitle(_ count: Int) -> String {
        count == 1 ? "1 new message" : "\(count) new messages"
    }

    /// The label next to the send time of a captured row in interleaved history.
    public static let unreadAtOpen = "Unread at open"

    /// The incoming messages of `messages` that are new since `known`, in order: those a reader
    /// away from the bottom has not seen yet. Sent messages and known ids are excluded.
    public static func newIncoming(in messages: [StoredMessage], known: Set<UUID>) -> [UUID] {
        messages.filter { $0.direction == .inbound && !known.contains($0.id) }.map(\.id)
    }
}
