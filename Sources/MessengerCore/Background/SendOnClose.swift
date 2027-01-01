// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Extra time when the app moves to the background while it still has work: an outgoing
/// message being attempted, a check for messages in progress, or the removal of a link of Instant
/// notifications.
///
/// The app asks the system for a background task (`beginBackgroundTask`) only when
/// `needsTime` is true, runs `run(until:)`, and ends the task as soon as it returns. The
/// routine returns when the work is done (and the connections have lived their minimum
/// session duration, see `BackgroundWorkHost.holdConnections`), at the deadline, when the task running it is
/// cancelled (the system's expiration handler), or when the app comes back to the
/// foreground. It saves before returning. The engine keeps running: if the system suspends
/// the app, the next activation or Background App Refresh reconnects.
@MainActor
public final class SendOnClose {
    /// Why the routine returned.
    public enum Outcome: Equatable, Sendable {
        /// There was no work when the app moved to the background.
        case nothingToDo
        /// The work finished in time.
        case finished
        /// The deadline came first.
        case deadlineReached
        /// The task was cancelled, usually by the system's expiration handler.
        case cancelled
        /// The app came back to the foreground.
        case returnedToForeground
    }

    /// The longest time the app keeps working after moving to the background. iOS grants about
    /// 30 s; the rest is the margin for saving and ending the task.
    public static let maximumDuration: TimeInterval = 25
    /// The margin kept before the system's own deadline.
    public static let safetyMargin: TimeInterval = 5

    private let host: any BackgroundWorkHost
    private let clock: any BackgroundClock
    private let pollInterval: TimeInterval

    /// Creates the routine.
    ///
    /// - Parameters:
    ///   - host: The app (the model) whose work is awaited.
    ///   - clock: The time source; tests pass a virtual clock.
    ///   - pollInterval: Time between two looks at the work.
    public init(host: any BackgroundWorkHost, clock: any BackgroundClock = SystemBackgroundClock(), pollInterval: TimeInterval = 0.25) {
        self.host = host
        self.clock = clock
        self.pollInterval = pollInterval
    }

    /// Whether there is work worth asking the system for extra time.
    public var needsTime: Bool {
        host.hasBackgroundWork(at: clock.now())
    }

    /// The deadline for the work, from the time the system still grants.
    ///
    /// - Parameter systemTimeRemaining: `UIApplication.backgroundTimeRemaining`; it is huge
    ///   (`.greatestFiniteMagnitude`) while the app is still in the foreground.
    public func deadline(systemTimeRemaining: TimeInterval) -> Date {
        let granted = systemTimeRemaining.isFinite ? systemTimeRemaining - Self.safetyMargin : Self.maximumDuration
        let duration = max(0, min(Self.maximumDuration, granted))
        return clock.now().addingTimeInterval(duration)
    }

    /// Waits until the work is done or `deadline`, then saves.
    public func run(until deadline: Date) async -> Outcome {
        guard needsTime else {
            host.saveNow()
            return .nothingToDo
        }
        let outcome = await wait(until: deadline)
        host.saveNow()
        if outcome == .finished {
            // The engine keeps running, but the system may end the suspended app: wait until its
            // sockets are old enough that closing them is not a flap.
            _ = await host.holdConnections(until: deadline, clock: clock, pollInterval: pollInterval)
        }
        return outcome
    }

    /// Waits for the work; see `run(until:)`.
    private func wait(until deadline: Date) async -> Outcome {
        while true {
            if host.isInForeground { return .returnedToForeground }
            if !host.hasBackgroundWork(at: clock.now()) { return .finished }
            if clock.now() >= deadline { return .deadlineReached }
            if Task.isCancelled { return .cancelled }
            do {
                try await clock.sleep(seconds: pollInterval)
            } catch {
                return .cancelled
            }
        }
    }
}
