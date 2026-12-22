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
    /// Downloading `completed` of `total` messages; `fill` is the share of the bar, which also
    /// counts the batch in flight (`InboxDownloadFill`), or nil for `completed / total`.
    case downloading(completed: Int, total: Int, fill: Double? = nil)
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

/// The transient line under the Chats header (`mvp-offline-inbox-*` and
/// `mvp-offline-recovery-*` boards).
///
/// "Checking for messages…" appears only when the check lasts longer than `checkingDelay`.
/// A known total shows "Downloading messages…" with "8 of 12". A batch ends with one summary
/// ("12 new messages in 3 chats"), shown for `summaryDuration`; then the line disappears. There
/// is no last-update row, also after a check that found nothing. Failures show a callout with
/// Try again and, after an earlier success, "Last updated at 09:39".
public enum InboxSyncLine: Equatable, Sendable {
    /// Nothing to show: no check yet, a check that has not lasted `checkingDelay`, or a
    /// completed check whose summary is over (or that found nothing).
    case none
    /// "Checking for messages…".
    case checking
    /// "Downloading messages…", with "completed of total" when the total is known (> 0). The
    /// bar shows `fill` when given (see `InboxDownloadFill`), else `completed / total`.
    case downloading(completed: Int, total: Int, fill: Double? = nil)
    /// "12 new messages in 3 chats".
    case summary(messages: Int, chats: Int)
    /// "Up to date", with a checkmark: a check the user asked for found nothing new
    /// (`mvp-offline-refresh-*` boards, last screen).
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
    /// How long the summary of a batch stays before the line disappears.
    public static let summaryDuration: TimeInterval = 60
    /// How long "Up to date" stays after a check the user asked for found nothing new.
    public static let upToDateDuration: TimeInterval = 2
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
        case .downloading(let completed, let total, let fill):
            return .downloading(completed: completed, total: total, fill: fill)
        case .finished(let at, let messages, let chats):
            if messages > 0, now.timeIntervalSince(at) < summaryDuration {
                return .summary(messages: messages, chats: chats)
            }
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

    /// The summary of a completed batch, counting only its messages that are still unread:
    /// in each chat, at most the chat's current unread count. `.none` once all were read.
    ///
    /// - Parameters:
    ///   - batch: The messages the check saved, per conversation.
    ///   - unread: The current unread count of each conversation, as the chat rows show it.
    public static func unreadSummary(batch: [Data: Int], unread: [Data: Int]) -> InboxSyncLine {
        var messages = 0
        var chats = 0
        for (destination, saved) in batch {
            let stillUnread = min(max(saved, 0), unread[destination] ?? 0)
            guard stillUnread > 0 else { continue }
            messages += stillUnread
            chats += 1
        }
        return messages > 0 ? .summary(messages: messages, chats: chats) : .none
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
        case .summary(let messages, let chats):
            return Self.summaryText(messages: messages, chats: chats)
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

    /// "8 of 12" while downloading a known total, or nil. It counts whole messages only; the
    /// bar also moves while a batch is on its way.
    public var countText: String? {
        guard case .downloading(let completed, let total, _) = self, total > 0 else { return nil }
        return "\(min(completed, total)) of \(total)"
    }

    /// The fraction downloaded, for the progress bar, or nil when the total is unknown: the
    /// `fill` that counts the batch in flight, and never less than the messages completed.
    public var fraction: Double? {
        guard case .downloading(let completed, let total, let fill) = self, total > 0 else { return nil }
        let messages = Double(completed) / Double(total)
        return min(1, max(0, max(messages, fill ?? 0)))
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

/// The share of the progress bar under "Downloading messages…".
///
/// The count ("8 of 12") moves per message, but a response of the node travels as one resource:
/// a single message, or a batch of ten short ones, would otherwise jump from 0 to 100 % at its
/// end. The bar therefore adds the batch in flight: `(completed + batch share × fraction) /
/// total`, where the batch share is the messages the request asked for, at most those left.
/// A batch the node advertised but whose first part has not arrived yet shows a sliver
/// (`advertisedSliver` of the bar, at most its share), so the bar does not look stuck while the
/// link waits. Within a check the bar never goes back (`next`): not when the node sends fewer
/// messages than asked for, nor when the total grows.
public enum InboxDownloadFill {
    /// The share of the bar a batch shows once the node advertised it, before its first part.
    public static let advertisedSliver = 0.03

    /// The share of the bar for one report of the engine, or nil when the total is unknown.
    ///
    /// - Parameters:
    ///   - completed: Messages downloaded in the check.
    ///   - total: Messages to download in the check.
    ///   - batch: Messages the request in flight asked for.
    ///   - fraction: How much of the batch's response arrived, 0 to 1, or nil when no response
    ///     is on its way.
    public static func fill(completed: Int, total: Int, batch: Int, fraction: Double?) -> Double? {
        guard total > 0 else { return nil }
        let done = min(max(completed, 0), total)
        var value = Double(done) / Double(total)
        if let fraction {
            let share = Double(min(max(batch, 0), total - done)) / Double(total)
            let arrived = share * min(max(fraction, 0), 1)
            value += max(arrived, min(share, advertisedSliver))
        }
        return min(1, value)
    }

    /// The share of the bar after a report, never below `previous`, the share shown before it
    /// in the same check.
    ///
    /// - Parameters:
    ///   - previous: The share shown so far in this check, or nil at its first report.
    ///   - completed: Messages downloaded in the check.
    ///   - total: Messages to download in the check.
    ///   - batch: Messages the request in flight asked for.
    ///   - fraction: How much of the batch's response arrived, or nil.
    public static func next(previous: Double?, completed: Int, total: Int, batch: Int = 0, fraction: Double? = nil) -> Double? {
        guard let value = fill(completed: completed, total: total, batch: batch, fraction: fraction) else { return previous }
        return max(previous ?? 0, value)
    }
}
