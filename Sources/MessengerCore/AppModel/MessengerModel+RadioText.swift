// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What a text waits for when our radio cannot bring it further now (design/radio-send/README.md, Text with
/// no saved server). Its 24 hours go on in every case.
public enum RadioTextWait: Equatable, Sendable {
    /// The radio made all its attempts without an answer, and no server is saved.
    case contact
    /// The radio may only receive, and no server is saved.
    case receiveOnly
    /// The radio is turned off or away, and no server is saved.
    case reconnect
    /// Neither a radio nor a server is saved.
    case route
    /// The radio made all its attempts, and no saved server is connected. `hearsContact` tells whether a radio
    /// that may send is still in use, so that hearing the contact brings another attempt.
    case connection(hearsContact: Bool)

    /// The receipt. A second sentence starts a line of its own where both do not fit on one.
    public var text: String {
        switch self {
        case .contact: "No answer by radio. Waiting for a signal from your contact."
        case .receiveOnly: "Waiting to send. This radio can only receive."
        case .reconnect: "Waiting for the radio to reconnect."
        case .route: "Waiting to send. Add a radio or server."
        case .connection: "Waiting for a connection."
        }
    }

    /// The explanation in Message info.
    public var hint: String {
        switch self {
        case .contact:
            "MagHop can try again if it hears your contact on the radio before the deadline. They don’t need to reply."
        case .receiveOnly:
            "Your radio can’t send on this frequency. Change it in Connection, or add a server there, before the deadline."
        case .reconnect:
            "MagHop can continue once your radio is connected again before the deadline. You can also add a server in Connection."
        case .route:
            "Add a radio or a server in Connection before the deadline to send this message."
        case .connection(hearsContact: true):
            "MagHop can try again if a server connects, or if it hears your contact on the radio, before the deadline."
        case .connection(hearsContact: false):
            "MagHop can try again if a server connects before the deadline."
        }
    }

    /// Whether our radio is the way that Message info names.
    var isByRadio: Bool { self == .contact || self == .reconnect }
}

/// The texts that depend on our radio: what they wait for, and how their 24 hours end.
extension MessengerModel {
    /// Notes the texts that got no answer by radio while no server is connected. Nothing of them is under way
    /// any more, so they can be stopped, and the end of their 24 hours can name the radio, also after a
    /// restart. A file never counts.
    func noteUnansweredByRadio() {
        guard radio != nil else { return }
        for (id, attempt) in outboundAttempts where attempt == .waitingForContact {
            let noted = store.mutateOutbound(id) { message in
                guard !message.hasAttachments, message.delivery?.isInProgress == true,
                      message.isUnansweredByRadio != true || message.delivery != .queued else { return false }
                message.isUnansweredByRadio = true
                message.delivery = .queued
                return true
            }
            guard let noted else { continue }
            outboundTransfers[id] = nil
            scheduleSave()
            reloadConversation(noted.peer)
        }
    }

    /// Forgets that only the radio tried a text, once a server sent it.
    func noteSentByServer(_ id: UUID, status: OutboundStatus) {
        guard case .sent = status, connection == .connected else { return }
        _ = store.mutateOutbound(id) { message in
            guard message.isUnansweredByRadio == true else { return false }
            message.isUnansweredByRadio = nil
            return true
        }
    }

    /// What one of our texts waits for when our radio cannot bring it further now; nil while something is
    /// under way, for a file, and where no radio can be used.
    ///
    /// Without a saved server this holds for every text that did not leave yet, because only the radio can
    /// carry it. With one it holds only once the attempts by radio are used up: before that, and after a
    /// server sent the text, its own status tells more.
    public func radioTextWait(for message: StoredMessage) -> RadioTextWait? {
        guard let radio, message.direction == .outbound, !message.hasAttachments, message.radioChoice?.isByRadio != false else { return nil }
        switch message.delivery ?? .queued {
        case .queued, .waitingForPath, .retrying: break
        default: return nil
        }
        // While the radio is being connected again, and after a restart before it is on, the engine only says
        // that it has no connection.
        let isIdle = switch outboundAttempts[message.id] {
        case .waitingForContact?, .waitingForConnection?, nil: true
        default: false
        }
        let isUsedUp = isIdle && message.isUnansweredByRadio == true
        let settings = if case .connected(let settings) = radio.state { settings } else { radio.configuration?.settings }
        let isListening = settings.flatMap { RadioAdvice($0) }?.isListenOnly == true
        guard !hasSavedServer else {
            return isUsedUp && connection != .connected ? .connection(hearsContact: radio.isInUse && !isListening) : nil
        }
        guard radio.configuration != nil else { return .route }
        if isListening { return .receiveOnly }
        guard radio.isReady else { return .reconnect }
        return isUsedUp ? .contact : nil
    }

    /// The end of the 24 hours of a text as the user should read it, when no server was there to carry it:
    /// the radio got no answer, or nothing could send it.
    func namingRadioExpiry(_ status: OutboundStatus, of id: UUID) -> OutboundStatus {
        guard case .failed = status, let message = store.outboundMessage(id: id), now() >= message.retryDeadline, !hasSavedServer else {
            return status
        }
        if message.isUnansweredByRadio == true { return .failed(reason: MessengerStore.radioExpiry) }
        switch radioTextWait(for: message) {
        case .receiveOnly?, .reconnect?, .route?:
            return message.lastAttemptAt == nil ? .failed(reason: MessengerStore.noRouteExpiry) : status
        case .contact?, .connection?, nil: return status
        }
    }

    /// Ends the messages whose 24 hours are over while the engine does not run, because the radio was turned
    /// off or removed and no server is in use: nothing else looks at their time then. Waits for the next end.
    func expireWithoutEngine() {
        waitExpiry?.cancel()
        waitExpiry = nil
        guard radio != nil, !isEngineRunning, identityDeletion.isIdentityActive else { return }
        let time = now()
        let waiting = store.outboundInProgress.filter { $0.preparation == nil }
        if waiting.contains(where: { time >= $0.retryDeadline }) {
            _ = store.resumeOutbound(now: time, hasRadio: true)
            saveNow()
            for peer in Set(waiting.map(\.peer)) { reloadConversation(peer) }
        }
        guard let next = waiting.map(\.retryDeadline).filter({ $0 > time }).min() else { return }
        waitExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSince(time))))
            guard !Task.isCancelled else { return }
            self?.expireWithoutEngine()
        }
    }
}

/// What VoiceOver says about the waits of the texts in an open chat (`RadioTextWait`): each one once when
/// it begins. A further attempt without an answer brings the same words back, which are not said again.
public struct RadioWaitAnnouncements: Sendable {
    /// What was last heard about a text.
    private struct Heard {
        /// When the 24 hours of the text started: Try again starts afresh.
        let start: Date
        var wait: RadioTextWait?
    }

    private var heard: [UUID: Heard] = [:]

    /// Starts with nothing heard.
    public init() {}

    /// Follows the texts of the chat, and returns what is new about them, each sentence once. What a text
    /// waits for when it is seen for the first time is on the screen already, and stays quiet.
    public mutating func follow(_ messages: [StoredMessage], wait: (StoredMessage) -> RadioTextWait?) -> [String] {
        var news: [String] = []
        var next: [UUID: Heard] = [:]
        for message in messages where message.direction == .outbound && !message.hasAttachments {
            let current = wait(message)
            let start = message.retryWindowStart
            guard let earlier = heard[message.id] else {
                next[message.id] = Heard(start: start, wait: current)
                continue
            }
            let last = earlier.start == start ? earlier.wait : nil
            next[message.id] = Heard(start: start, wait: current ?? last)
            if let current, current.text != last?.text, !news.contains(current.text) { news.append(current.text) }
        }
        heard = next
        return news
    }
}
