// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The connection button under the Chats title of the iPhone and iPad, with the refresh button
/// of the iPad, the result over the list and the recovery callout (design/README.md, Chats sync
/// on iPhone and iPad).
///
/// Phase, counts and deadlines are those of `ChatsSyncStatus`, shared with the Mac. This type
/// adds what differs on the narrow screens: the texts with one ellipsis character and a short
/// form, the result of an automatic check that brought messages, and a failure that keeps its
/// place while the next check runs, so that the chats do not move twice for every retry.
public struct MobileChatsSyncStatus: Equatable, Sendable {
    /// The complete status: "Connected, checking for messages…".
    public var label: String
    /// The status without "Connected", for a line too narrow for `label`: the green dot beside
    /// it says the rest. The same as `label` when nothing is checked.
    public var shortLabel: String
    /// Changes with the phase or the transport but not with the count: a new value fades the
    /// text, a new count replaces it in place.
    public var fadeKey: String
    /// The filled share of the ring, 0 to 1: how much of the message now arriving is here, in
    /// bytes (see `ChatsSyncStatus.progress`). Nil while that is unknown.
    public var progress: Double?
    /// Whether relays are used at all; without them there is no refresh button.
    public var usesRelays: Bool
    /// Whether the refresh button and ⌘R check for messages now.
    public var canCheck: Bool
    /// Whether the status shows a check, which a second request would only join.
    public var showsCheck: Bool
    /// The failure to recover from, or `.none`.
    public var recovery: InboxSyncLine
    /// What the latest check found, shown for `ChatsSyncStatus.resultDuration` over the list.
    public var result: String?
    /// When the status must be made again although no state changed; nil when it need not be.
    public var nextChange: Date?

    /// The complete status for VoiceOver, on focus: "Connected, receiving 0 of 1, current transfer
    /// 42 percent".
    public var spokenLabel: String {
        ChatsSyncStatus.spoken(label, progress: progress)
    }

    /// The status at `now`.
    ///
    /// - Parameters:
    ///   - status: The shared status of the check at `now`.
    ///   - check: The state of the latest check.
    ///   - batchSettledAt: When a check that brought messages completed on this connection.
    ///   - failure: The failure still to recover from (see `MessengerModel.inboxFailure`).
    ///   - lastSuccess: When a check last completed, shown under a failure.
    ///   - now: The current time.
    public static func make(
        status: ChatsSyncStatus, check: InboxSyncProgress, batchSettledAt: Date? = nil, failure: InboxSyncProgress? = nil,
        lastSuccess: Date? = nil, now: Date
    ) -> MobileChatsSyncStatus {
        var mobile = MobileChatsSyncStatus(
            label: status.label, shortLabel: status.label, fadeKey: status.label, progress: status.progress,
            usesRelays: status.phase != .off, canCheck: status.canCheck, showsCheck: false, recovery: .none,
            nextChange: status.nextChange
        )
        switch status.phase {
        case .off, .idle:
            break
        case .checking:
            mobile.label = "Connected, checking for messages…"
            mobile.shortLabel = "Checking for messages…"
            mobile.fadeKey = mobile.shortLabel
            mobile.showsCheck = true
        case .receiving(let completed, let total):
            mobile.label = "Connected, receiving \(completed) of \(total)"
            mobile.shortLabel = "Receiving \(completed) of \(total)"
            mobile.fadeKey = "Receiving"
            mobile.showsCheck = true
        }
        // Without a connection, or with relays off, there is nothing to try again.
        guard status.canCheck else { return mobile }
        if let failure {
            // The lookup of the chosen relay has its own words in the same callout.
            var shown = failure
            if case .lookingForRelay = check { shown = check }
            mobile.recovery = InboxSyncLine.make(progress: shown, lastSuccess: lastSuccess, now: now)
        }
        if !status.isActive {
            mobile.showResult(of: status, check: check, batchSettledAt: batchSettledAt, now: now)
        }
        return mobile
    }

    /// Shows what the check found: the messages of any check, and "Up to date" only after one the
    /// user asked for. A failure has its callout instead.
    private mutating func showResult(of status: ChatsSyncStatus, check: InboxSyncProgress, batchSettledAt: Date?, now: Date) {
        if status.problem == nil, let result = status.result {
            self.result = result
        } else if case .finished(_, let messages, let chats) = check, messages > 0, let batchSettledAt {
            let end = batchSettledAt.addingTimeInterval(ChatsSyncStatus.resultDuration)
            guard now < end else { return }
            result = InboxSyncLine.summaryText(messages: messages, chats: chats)
            nextChange = min(end, nextChange ?? end)
        }
    }
}

extension MessengerModel {
    /// The status under the Chats title of the iPhone and iPad at `now` (see
    /// `MobileChatsSyncStatus`).
    public func mobileChatsSyncStatus(now: Date) -> MobileChatsSyncStatus {
        MobileChatsSyncStatus.make(
            status: chatsSyncStatus(now: now), check: inboxSync, batchSettledAt: inboxBatchSettledAt, failure: inboxFailure,
            lastSuccess: lastInboxSyncAt, now: now
        )
    }
}
