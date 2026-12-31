// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One Background App Refresh: connect, check the relay for messages, give pending outgoing
/// messages a chance, save, and stop, all inside the short time iOS grants (about 30 s).
///
/// The steps:
/// 1. Start the engine (again, when it ran before the app was suspended: its socket is
///    probably dead). Starting resumes the outgoing messages still inside their 24-hour window.
/// 2. Wait for the connection, up to `connectTimeout`. A node that refuses or times out ends
///    the refresh early.
/// 3. Wait for the inbox check the engine runs by itself after every connect. A check that
///    reports "relay unreachable" ends at once; when none starts within `inboxStartGrace`
///    (for example because one ran a moment ago), or relay selection is Off, there is nothing
///    to wait for. While Automatic prefers the MagHop inbox and that inbox was not checked in
///    this refresh, it gets `preferredInboxGrace` to be found: the first check may have gone to
///    another relay, heard first.
/// 4. Wait while outgoing messages are being attempted.
/// 5. Save, then stop the engine cleanly.
///
/// Waiting never goes past `budget` from the start, which leaves a safety margin before the
/// system's deadline. Cancelling the task that runs `run()` (the system's expiration handler
/// does) ends the waiting at once; saving and stopping still happen. When the app comes to the
/// foreground meanwhile, the refresh ends early and leaves the engine running for the screens.
@MainActor
public final class BackgroundRefresh {
    /// Timings of a refresh.
    public struct Configuration: Equatable, Sendable {
        /// Longest time spent waiting, from the start. iOS grants about 30 s; the rest is the
        /// margin for saving, stopping, and reporting completion.
        public var budget: TimeInterval = 25
        /// Extra time after `budget` that the refresh may keep the app awake while the stopped
        /// sockets reach their minimum session duration. The system grants about 30 s in all and
        /// ends the task (cancelling the wait) if this runs out.
        public var lingerAllowance: TimeInterval = 4
        /// Longest wait for the connection.
        public var connectTimeout: TimeInterval = 12
        /// How long after connecting an inbox check may take to start before the refresh stops
        /// waiting for one.
        public var inboxStartGrace: TimeInterval = 4
        /// How long after connecting the preferred MagHop inbox may take to be found and its check
        /// to start: its path request leaves 3 s after the connection, and the answer may take
        /// 5 s more.
        public var preferredInboxGrace: TimeInterval = 10
        /// How long after connecting the engine gets to pick up the resumed outgoing messages
        /// before they are judged.
        public var outboundSettleDelay: TimeInterval = 2
        /// Time between two looks at the state.
        public var pollInterval: TimeInterval = 0.25

        /// Creates the default configuration.
        public init() {}
    }

    /// How the inbox check of a refresh ended.
    public enum InboxResult: Equatable, Sendable {
        /// No check ran: not connected, or none started in time.
        case notRun
        /// The check completed; `newMessages` were saved.
        case finished(newMessages: Int)
        /// The check failed.
        case failed(InboxSyncFailure)
        /// No relay answered; the engine will check again later.
        case relayUnreachable
        /// The time ran out, or the system ended the refresh, while the check was running.
        case interrupted
    }

    /// What a refresh did.
    public struct Report: Equatable, Sendable {
        /// Whether the engine connected to the node.
        public var connected: Bool
        /// How the inbox check ended.
        public var inbox: InboxResult
        /// Whether outgoing messages were still being attempted when the refresh ended.
        public var outboundStillInFlight: Bool
        /// Whether the system ended the refresh (cancellation) or the budget ran out.
        public var expired: Bool
        /// Whether the app came to the foreground during the refresh.
        public var returnedToForeground: Bool
        /// Seconds from the start to the end of the waiting.
        public var duration: TimeInterval

        /// Creates a report.
        public init(
            connected: Bool,
            inbox: InboxResult,
            outboundStillInFlight: Bool,
            expired: Bool,
            returnedToForeground: Bool,
            duration: TimeInterval
        ) {
            self.connected = connected
            self.inbox = inbox
            self.outboundStillInFlight = outboundStillInFlight
            self.expired = expired
            self.returnedToForeground = returnedToForeground
            self.duration = duration
        }
    }

    /// The result of `run()`.
    public enum Outcome: Equatable, Sendable {
        /// Nothing to do: the settings are incomplete or the connection is turned off.
        case skipped
        /// The refresh ran.
        case completed(Report)

        /// The value for `BGTask.setTaskCompleted(success:)`: true when the refresh connected
        /// and ended by itself, also when no relay answered (that is the network's state, not
        /// a failure of the refresh), and when there was nothing to do.
        public var success: Bool {
            switch self {
            case .skipped:
                return true
            case .completed(let report):
                return report.connected && !report.expired
            }
        }
    }

    private let host: any BackgroundWorkHost
    private let clock: any BackgroundClock
    private let configuration: Configuration

    /// Creates a refresh.
    ///
    /// - Parameters:
    ///   - host: The app (the model) whose engine and store the refresh drives.
    ///   - clock: The time source; tests pass a virtual clock.
    ///   - configuration: The timings.
    public init(host: any BackgroundWorkHost, clock: any BackgroundClock = SystemBackgroundClock(), configuration: Configuration = Configuration()) {
        self.host = host
        self.clock = clock
        self.configuration = configuration
    }

    /// Runs the refresh once. See the type documentation for the steps and the timing.
    ///
    /// - Parameter restartEngine: Whether to start the engine again when it already runs: true
    ///   when the app was suspended (its connection is probably dead), false right after a
    ///   launch that already started it.
    public func run(restartEngine: Bool = true) async -> Outcome {
        guard host.canRefreshInBackground else { return .skipped }
        let start = clock.now()
        let deadline = start.addingTimeInterval(configuration.budget)
        let initialInbox = host.inboxSync
        // The task keeps the app awake up to `budget + lingerAllowance`, so a public hub reached
        // at once can live its minimum session duration; one reached later is skipped.
        await host.startEngineForBackgroundWork(
            restart: restartEngine,
            sessionsHeldUntil: start.addingTimeInterval(configuration.budget + configuration.lingerAllowance)
        )

        var expired = false
        var returned = false
        let connectedAt = await waitForConnection(start: start, deadline: deadline, expired: &expired, returned: &returned)

        var inbox = InboxResult.notRun
        var outboundInFlight = false
        if let connectedAt, !expired, !returned {
            (inbox, outboundInFlight) = await waitForWork(
                start: start, connectedAt: connectedAt, initialInbox: initialInbox, deadline: deadline,
                expired: &expired, returned: &returned
            )
        } else if connectedAt != nil {
            inbox = Self.result(of: host.inboxSync, initial: initialInbox, interrupted: true)
            outboundInFlight = host.hasOutboundWorkInFlight(at: clock.now())
        }
        let duration = clock.now().timeIntervalSince(start)

        host.saveNow()
        // The foreground screens keep the engine; otherwise it stops before the app is suspended.
        if !host.isInForeground {
            await host.suspendEngineForBackground()
            // The stopped sockets linger until they are `minimumSessionDuration` old; the task
            // stays open until then (or until the system ends it), so the app is not suspended
            // with a short session open.
            _ = await host.holdConnections(
                until: start.addingTimeInterval(configuration.budget + configuration.lingerAllowance),
                clock: clock, pollInterval: configuration.pollInterval
            )
        }
        return .completed(Report(
            connected: connectedAt != nil,
            inbox: inbox,
            outboundStillInFlight: outboundInFlight,
            expired: expired,
            returnedToForeground: returned,
            duration: duration
        ))
    }

    // MARK: - Private

    /// Waits until the engine is connected. Returns the time of the connection, or nil when it
    /// failed, timed out, the refresh expired, or the app came to the foreground.
    private func waitForConnection(start: Date, deadline: Date, expired: inout Bool, returned: inout Bool) async -> Date? {
        let connectDeadline = min(deadline, start.addingTimeInterval(configuration.connectTimeout))
        while true {
            let time = clock.now()
            switch host.connection {
            case .connected:
                return time
            case .waitingToReconnect(let retryAt, _):
                // The attempt failed; wait for the engine's next one only when it comes in time.
                if retryAt >= connectDeadline { return nil }
            case .connecting, .disconnected:
                break
            }
            if host.isInForeground {
                returned = true
                return nil
            }
            if time >= deadline {
                expired = true
                return nil
            }
            if time >= connectDeadline { return nil }
            guard await pause() else {
                expired = true
                return nil
            }
        }
    }

    /// Waits for the inbox check and the outgoing messages, until both are done or the time is
    /// up. Returns how the check ended and whether messages are still being attempted.
    private func waitForWork(
        start: Date,
        connectedAt: Date,
        initialInbox: InboxSyncProgress,
        deadline: Date,
        expired: inout Bool,
        returned: inout Bool
    ) async -> (InboxResult, Bool) {
        var sawCheck = false
        while true {
            let time = clock.now()
            let state = host.inboxSync
            if state.isActive {
                sawCheck = true
            }
            let awaitsPreferred = host.connection == .connected && host.awaitsPreferredInboxCheck(since: start)
                && time.timeIntervalSince(connectedAt) < configuration.preferredInboxGrace
            let inboxDone = !state.isActive && !awaitsPreferred
                && (!host.usesRelays || sawCheck || state != initialInbox || time.timeIntervalSince(connectedAt) >= configuration.inboxStartGrace)
            let settling = time.timeIntervalSince(connectedAt) < configuration.outboundSettleDelay
            let outbound = host.hasOutboundWorkInFlight(at: time)
            if inboxDone, !settling, !outbound || host.connection != .connected {
                return (Self.result(of: state, initial: initialInbox, interrupted: false), outbound)
            }
            if host.isInForeground {
                returned = true
                return (Self.result(of: state, initial: initialInbox, interrupted: false), outbound)
            }
            if time >= deadline {
                expired = true
                return (Self.result(of: state, initial: initialInbox, interrupted: true), outbound)
            }
            guard await pause() else {
                expired = true
                return (Self.result(of: host.inboxSync, initial: initialInbox, interrupted: true), host.hasOutboundWorkInFlight(at: clock.now()))
            }
        }
    }

    /// Waits one poll interval. Returns false when the task was cancelled.
    private func pause() async -> Bool {
        guard !Task.isCancelled else { return false }
        do {
            try await clock.sleep(seconds: configuration.pollInterval)
            return !Task.isCancelled
        } catch {
            return false
        }
    }

    /// The inbox result for the state at the end of the waiting.
    ///
    /// - Parameters:
    ///   - state: The state now.
    ///   - initial: The state before the refresh; an unchanged final state means no check ran.
    ///   - interrupted: Whether the waiting was cut short, so a running check is interrupted.
    private static func result(of state: InboxSyncProgress, initial: InboxSyncProgress, interrupted: Bool) -> InboxResult {
        switch state {
        case .checking, .downloading, .lookingForRelay:
            return interrupted ? .interrupted : .notRun
        case _ where state == initial:
            return .notRun
        case .idle:
            return .notRun
        case .finished(_, let newMessages, _):
            return .finished(newMessages: newMessages)
        case .failed(let failure):
            return .failed(failure)
        case .relayUnreachable:
            return .relayUnreachable
        case .relayNotFound:
            return .failed(.relayNotFound)
        }
    }
}
