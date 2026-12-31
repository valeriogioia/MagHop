// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The one status line under the Chats title of the Mac, with the state of the refresh control
/// beside the filters (design/macos/README.md, Chats sync on Mac). `MobileChatsSyncStatus` takes
/// its phase, counts and deadlines for the iPhone and iPad.
///
/// The line names the transport and, while connected, the check for messages: "Connected",
/// "Connected, checking for messages..." or "Connected, receiving 4 of 7". Nothing is inserted
/// between the filters and the chats, so the list never moves. A check the user asked for shows
/// at once; an automatic one only after `InboxSyncLine.checkingDelay`. A lost transport always
/// wins, and a failure of the relay alone leaves the line at "Connected": it is `problem`, for
/// the popover of the refresh control.
public struct ChatsSyncStatus: Equatable, Sendable {
    /// What the line and the refresh control show.
    public enum Phase: Equatable, Sendable {
        /// Relays are not used: nothing is checked and the refresh control is left out.
        case off
        /// No visible check.
        case idle
        /// A visible check without a reliable total.
        case checking
        /// Downloading `completed` of a known `total`.
        case receiving(completed: Int, total: Int)
    }

    /// What is known about a check the user asked for (the refresh button, ⌘R, Try again).
    public struct ManualCheck: Equatable, Sendable {
        /// Until when a request handed to the engine counts as running although the engine
        /// reported no step of it; nil without such a request.
        public var pendingUntil: Date?
        /// Whether the check in progress was asked for by the user, or joined by a request.
        public var ownsRunningCheck: Bool
        /// When the latest check of the user completed or failed; nil after any other step.
        public var settledAt: Date?

        /// Creates the facts of a manual check; none by default.
        public init(pendingUntil: Date? = nil, ownsRunningCheck: Bool = false, settledAt: Date? = nil) {
            self.pendingUntil = pendingUntil
            self.ownsRunningCheck = ownsRunningCheck
            self.settledAt = settledAt
        }
    }

    /// The complete text of the line, also its tooltip.
    public var label: String
    /// What the line and the refresh control show.
    public var phase: Phase
    /// The filled share of the ring, 0 to 1: how much of the message now arriving is here, in
    /// bytes, whatever the count of saved messages says. Nil while that is unknown.
    public var progress: Double?
    /// Whether a check runs or was asked for, also while it is still too short to show.
    public var isActive = false
    /// Whether the refresh control and ⌘R check for messages now (a repeated request joins the
    /// running check).
    public var canCheck: Bool
    /// The failure of the latest check, for the popover of the refresh control.
    public var problem: InboxSyncLine?
    /// The outcome of a check the user asked for, shown for `resultDuration` over the list.
    public var result: String?
    /// When the status must be made again although no state changed; nil when it need not be.
    public var nextChange: Date?

    /// How long the outcome of a manual check stays visible.
    public static let resultDuration: TimeInterval = 2.6
    /// What the line adds to the transport while a check has no reliable count. The three
    /// periods are literal, as in the design.
    static let checkingLabel = "Connected, checking for messages..."

    /// The line for VoiceOver, on focus: "Connected, receiving 0 of 1, current transfer 42 percent".
    public var spokenLabel: String {
        Self.spoken(label, progress: progress)
    }

    /// `label` with the progress of the current transfer, when known. The percent is rounded down,
    /// so 100 means that every byte arrived.
    static func spoken(_ label: String, progress: Double?) -> String {
        guard let progress else { return label }
        return "\(label), current transfer \(Int((progress * 100 + 1e-6).rounded(.down))) percent"
    }

    /// The status at `now`.
    ///
    /// - Parameters:
    ///   - transport: The combined connection of the servers.
    ///   - usesRelays: Whether relays are checked at all (false with relay selection Off).
    ///   - isByRadio: Whether our radio is the only connection now, which reaches no relay.
    ///   - check: The state of the latest check.
    ///   - isStale: Whether `check` was running when the transport was lost, so what it still
    ///     says about its progress no longer counts.
    ///   - manual: What is known about a check the user asked for.
    ///   - lastSuccess: When a check last completed, shown under a failure.
    ///   - now: The current time.
    public static func make(
        transport: ConnectionSummary, usesRelays: Bool, isByRadio: Bool = false, check: InboxSyncProgress, isStale: Bool = false,
        manual: ManualCheck = ManualCheck(), lastSuccess: Date? = nil, now: Date
    ) -> ChatsSyncStatus {
        let isConnected = transport == .connected
        var status = ChatsSyncStatus(
            label: transport.label, phase: usesRelays ? .idle : .off, canCheck: isConnected && usesRelays && !isByRadio
        )
        guard status.canCheck else { return status }

        if check.isActive, !isStale {
            status.isActive = true
            status.showRunning(check, isManual: manual.ownsRunningCheck, now: now)
        } else if let end = manual.pendingUntil, now < end {
            status.isActive = true
            status.show(.checking)
            status.nextChange = end
        } else {
            status.showSettled(check, manual: manual, lastSuccess: lastSuccess, now: now)
        }
        return status
    }

    /// Shows the step of a running check: its count when it is reliable, else that it checks,
    /// once an automatic check lasted `InboxSyncLine.checkingDelay`.
    private mutating func showRunning(_ check: InboxSyncProgress, isManual: Bool, now: Date) {
        switch check {
        case .downloading(let completed, let total, let transfer):
            guard total > 0, (0...total).contains(completed) else {
                show(.checking)
                return
            }
            show(.receiving(completed: completed, total: total))
            if completed < total, let transfer, (0...1).contains(transfer) {
                progress = transfer
            }
        case .checking(let since), .lookingForRelay(let since, _):
            let visibleAt = since.addingTimeInterval(InboxSyncLine.checkingDelay)
            if isManual || now >= visibleAt {
                show(.checking)
            } else {
                nextChange = visibleAt
            }
        case .idle, .finished, .failed, .relayUnreachable, .relayNotFound:
            break
        }
    }

    /// Keeps the transport label and offers what a check that ended left behind: a failure to
    /// inspect, and for a moment the outcome of a manual check.
    private mutating func showSettled(_ check: InboxSyncProgress, manual: ManualCheck, lastSuccess: Date?, now: Date) {
        let line = InboxSyncLine.make(progress: check, lastSuccess: lastSuccess, now: now)
        if line.isProblem {
            problem = line
            if case .unreachable(let retryAt, _) = line, retryAt > now {
                nextChange = retryAt
            }
        }
        guard let settledAt = manual.settledAt else { return }
        let end = settledAt.addingTimeInterval(Self.resultDuration)
        guard now < end else { return }
        if case .finished(_, let messages, let chats) = check {
            result = messages > 0 ? InboxSyncLine.summaryText(messages: messages, chats: chats) : InboxSyncLine.upToDate.title(now: now)
        } else {
            result = problem?.title(now: now)
        }
        nextChange = min(end, nextChange ?? end)
    }

    /// Takes a visible phase with its text.
    private mutating func show(_ phase: Phase) {
        self.phase = phase
        if case .receiving(let completed, let total) = phase {
            label = "Connected, receiving \(completed) of \(total)"
        } else {
            label = Self.checkingLabel
        }
    }
}

extension MessengerModel {
    /// The status line under the Chats title of the Mac at `now`, with the state of its refresh
    /// control (see `ChatsSyncStatus`).
    public func chatsSyncStatus(now: Date) -> ChatsSyncStatus {
        ChatsSyncStatus.make(
            transport: overallSummary, usesRelays: chatsSyncUsesRelays, isByRadio: radio?.canSend == true && connection != .connected,
            check: inboxSync,
            isStale: inboxSyncLostTransport, manual: manualInboxCheck, lastSuccess: lastInboxSyncAt, now: now
        )
    }

    /// Whether relays are checked at all: the only place where Chats decides it.
    private var chatsSyncUsesRelays: Bool {
        canUseRelays
    }
}
