// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A sentence the screens announce once to VoiceOver. A new `id` means a new announcement,
/// even when the text repeats.
public struct ModelAnnouncement: Equatable, Sendable {
    /// Increases with every announcement.
    public let id: Int
    /// What VoiceOver says.
    public let text: String
}

/// Where the latest check for messages on the relay stands, as the app model keeps it.
public enum InboxSyncProgress: Equatable, Sendable {
    /// No check ran in this launch.
    case idle
    /// Asking the relay since `since`.
    case checking(since: Date)
    /// Downloading: `completed` of `total` messages are saved. `transfer` is the share of the bytes
    /// of the transfer in flight that arrived, 0 to 1, or nil while none is known.
    case downloading(completed: Int, total: Int, transfer: Double? = nil)
    /// The check completed at `at`; `newMessages` were saved in `chats` conversations.
    case finished(at: Date, newMessages: Int, chats: Int)
    /// The check failed.
    case failed(InboxSyncFailure)
    /// Relays are known but none answered; the engine checks again at `retryAt`.
    case relayUnreachable(retryAt: Date)
    /// Try again looks for the chosen relay, never heard, since `since`: the engine waits for
    /// its path until `until`, then checks it or reports `.relayNotFound`.
    case lookingForRelay(since: Date, until: Date)
    /// The chosen relay did not answer the lookup that ended at `at`.
    case relayNotFound(at: Date)

    /// Whether a check, or the lookup of the chosen relay before it, is running.
    public var isActive: Bool {
        switch self {
        case .checking, .downloading, .lookingForRelay: return true
        case .idle, .finished, .failed, .relayUnreachable, .relayNotFound: return false
        }
    }
}

/// What a request of the user to check for messages did (`MessengerModel.retryInboxSync()`).
public enum InboxRefreshRequest: Equatable, Sendable {
    /// The engine was asked for a check.
    case started
    /// A check was already running or asked for; the request joined it.
    case joined
    /// Not connected: nothing was asked for or queued.
    case offline
    /// Relay selection is Off: no relay is checked.
    case disabled
}

/// What a check for messages has to say: its progress, its result, or a failure to recover from.
///
/// `ChatsSyncStatus` takes the texts of the status, the ring and the result from it. A failure
/// is the callout with Try again in Chats (`mvp-offline-recovery-*` boards) or the popover of
/// the Mac's refresh control, with "Last updated at 09:39" after an earlier success.
public enum InboxSyncLine: Equatable, Sendable {
    /// Nothing to show: no check yet, a check that has not lasted `checkingDelay`, or a
    /// completed check.
    case none
    /// "Checking for messages…".
    case checking
    /// "Downloading messages…", with "completed of total" when the total is known (> 0).
    case downloading(completed: Int, total: Int)
    /// "Up to date": a check the user asked for found nothing new (`mvp-offline-refresh-*`
    /// boards, last screen).
    case upToDate
    /// "Offline messages unavailable": no eligible relay.
    case unavailable(lastUpdated: Date?)
    /// "Couldn't finish downloading": the relay stopped responding or refused.
    case interrupted(InboxSyncFailure, lastUpdated: Date?)
    /// "Relay not responding": relays are known, but none answered; the app checks again by
    /// itself at `retryAt`.
    case unreachable(retryAt: Date, lastUpdated: Date?)
    /// "Offline messages unavailable" while Try again looks for the chosen relay, never heard:
    /// the callout stays, with "Checking…" in place of Try again.
    case lookingForRelay(lastUpdated: Date?)
    /// "Offline messages unavailable": the chosen relay did not answer the lookup that ended at
    /// `at`.
    case relayNotFound(at: Date, lastUpdated: Date?)

    /// How long a check runs before "Checking for messages…" appears.
    public static let checkingDelay: TimeInterval = 0.4
    /// What VoiceOver says, once, when a check the user asked for found nothing new.
    public static let upToDateAnnouncement = "Up to date."

    /// The line for a state of the check at `now`.
    ///
    /// - Parameters:
    ///   - progress: The state of the latest check.
    ///   - lastSuccess: When a check last completed, in this or an earlier launch; shown only
    ///     under a failure, as "Last updated at 09:39".
    ///   - now: The current time.
    public static func make(progress: InboxSyncProgress, lastSuccess: Date?, now: Date) -> InboxSyncLine {
        switch progress {
        case .idle:
            return .none
        case .checking(let since):
            return now.timeIntervalSince(since) >= checkingDelay ? .checking : .none
        case .downloading(let completed, let total, _):
            return .downloading(completed: completed, total: total)
        case .finished:
            return .none
        case .failed(.noRelay):
            return .unavailable(lastUpdated: lastSuccess)
        case .failed(let failure):
            return .interrupted(failure, lastUpdated: lastSuccess)
        case .relayUnreachable(let retryAt):
            return .unreachable(retryAt: retryAt, lastUpdated: lastSuccess)
        case .lookingForRelay:
            return .lookingForRelay(lastUpdated: lastSuccess)
        case .relayNotFound(let at):
            return .relayNotFound(at: at, lastUpdated: lastSuccess)
        }
    }

    /// The headline when the known relays do not answer.
    public static let unreachableTitle = "Relay not responding"

    /// The explanation when the known relays do not answer: when the app checks again.
    ///
    /// - Parameters:
    ///   - retryAt: The time of the next automatic check.
    ///   - now: The current time.
    public static func unreachableDetail(retryAt: Date, now: Date) -> String {
        let when = retryAt <= now
            ? "Checking again shortly."
            : "Checking again at \(retryAt.formatted(date: .omitted, time: .shortened))."
        return "No relay answered. \(when) You can still chat directly."
    }

    /// "12 new messages in 3 chats", "1 new message in 1 chat".
    public static func summaryText(messages: Int, chats: Int) -> String {
        let messageWord = messages == 1 ? "message" : "messages"
        let chatWord = chats == 1 ? "chat" : "chats"
        return "\(messages) new \(messageWord) in \(chats) \(chatWord)"
    }

    /// The explanation while Try again looks for a relay never heard.
    public static let lookingDetail = "Looking for the relay through your connected servers… You can still chat directly."

    /// What VoiceOver says when the lookup of a relay never heard found nothing.
    public static let relayNotFoundAnnouncement = "Still waiting for a path."

    /// The explanation when the chosen relay did not answer the lookup that ended at `at`.
    ///
    /// - Parameter name: The relay's name ("Relay · 11e205"), or nil for "The relay".
    public static func relayNotFoundDetail(name: String?, at: Date) -> String {
        "\(name ?? "The relay") didn’t answer at \(at.formatted(date: .omitted, time: .shortened))."
            + " It may be offline, or the address may be wrong. You can still chat directly."
    }

    /// The headline of a failed check.
    public static func failureTitle(_ failure: InboxSyncFailure) -> String {
        switch failure {
        case .noRelay, .relayNotFound: return "Offline messages unavailable"
        case .unreachable: return unreachableTitle
        case .interrupted, .refused: return "Couldn’t finish downloading"
        }
    }

    /// The explanation of a failed check.
    public static func failureDetail(_ failure: InboxSyncFailure) -> String {
        switch failure {
        case .noRelay:
            return "No relay is available. You can still chat directly."
        case .unreachable:
            return "No relay answered. You can still chat directly."
        case .interrupted:
            return "The relay stopped responding. Downloaded messages are safe on this device."
        case .refused:
            return "The relay declined to share messages with this identity. Downloaded messages are safe on this device."
        case .relayNotFound:
            return "The relay didn’t answer. It may be offline, or the address may be wrong. You can still chat directly."
        }
    }

    /// The main text of the line at `now`, or nil for `.none`.
    public func title(now: Date) -> String? {
        switch self {
        case .none:
            return nil
        case .checking:
            return "Checking for messages…"
        case .downloading:
            return "Downloading messages…"
        case .upToDate:
            return "Up to date"
        case .unavailable, .lookingForRelay:
            return Self.failureTitle(.noRelay)
        case .relayNotFound:
            return Self.failureTitle(.relayNotFound)
        case .interrupted(let failure, _):
            return Self.failureTitle(failure)
        case .unreachable:
            return Self.unreachableTitle
        }
    }

    /// The explanation under the headline of a failure, or nil.
    public var detail: String? {
        detail(now: Date())
    }

    /// The explanation under the headline of a failure at `now`, or nil.
    public func detail(now: Date) -> String? {
        switch self {
        case .unavailable:
            return Self.failureDetail(.noRelay)
        case .interrupted(let failure, _):
            return Self.failureDetail(failure)
        case .unreachable(let retryAt, _):
            return Self.unreachableDetail(retryAt: retryAt, now: now)
        case .lookingForRelay:
            return Self.lookingDetail
        case .relayNotFound(let at, _):
            return Self.relayNotFoundDetail(name: nil, at: at)
        default:
            return nil
        }
    }

    /// "8 of 12" while downloading a known total, or nil. It counts whole messages only.
    public var countText: String? {
        guard case .downloading(let completed, let total) = self, total > 0 else { return nil }
        return "\(min(completed, total)) of \(total)"
    }

    /// Whether the line is a failure with Try again.
    public var isProblem: Bool {
        switch self {
        case .unavailable, .interrupted, .unreachable, .lookingForRelay, .relayNotFound: return true
        default: return false
        }
    }

    /// Whether the callout's Try again is busy ("Checking…"): the lookup of the chosen relay runs.
    public var isBusy: Bool {
        if case .lookingForRelay = self { return true }
        return false
    }

    /// When the last successful check happened, for "Last updated at 09:39" under a failure.
    public var lastUpdated: Date? {
        switch self {
        case .unavailable(let date), .interrupted(_, let date), .unreachable(_, let date), .lookingForRelay(let date),
             .relayNotFound(_, let date):
            return date
        default: return nil
        }
    }
}
