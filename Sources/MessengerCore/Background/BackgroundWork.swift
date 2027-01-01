// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The time source of the background routines: the current time and a way to wait.
///
/// The app uses `SystemBackgroundClock`; tests pass a clock that advances virtual time, so the
/// timing budget of a routine is checked without waiting for it.
public protocol BackgroundClock: Sendable {
    /// The current time.
    func now() -> Date

    /// Waits `seconds`. Throws `CancellationError` when the waiting task is cancelled.
    func sleep(seconds: TimeInterval) async throws
}

/// The wall clock and `Task.sleep`.
public struct SystemBackgroundClock: BackgroundClock {
    /// Creates the clock.
    public init() {}

    /// The current time.
    public func now() -> Date {
        Date()
    }

    /// Waits `seconds` with `Task.sleep`; throws when the task is cancelled.
    public func sleep(seconds: TimeInterval) async throws {
        let nanoseconds = UInt64(max(0, seconds) * 1_000_000_000)
        try await Task.sleep(nanoseconds: nanoseconds)
    }
}

/// What the background routines (`BackgroundRefresh`, `SendOnClose`) need from the app: the
/// connection and inbox state, the outgoing work, and control over the engine and the store.
///
/// `MessengerModel` is the app's host; tests use a scripted one.
@MainActor
public protocol BackgroundWorkHost: AnyObject {
    /// Whether the settings are complete and the user did not turn the connection off.
    var canRunInBackground: Bool { get }

    /// Whether a refresh has a server to connect to. A radio alone has no relay to check.
    var canRefreshInBackground: Bool { get }
    /// Whether the app is in the foreground. Background work stops early when it comes back,
    /// and leaves the engine running for the screens.
    var isInForeground: Bool { get }
    /// The latest connection state reported by the engine.
    var connection: ConnectionStatus { get }
    /// Where the latest check for messages on a relay stands.
    var inboxSync: InboxSyncProgress { get }
    /// Whether relays are checked for messages: false with relay selection Off, when a refresh
    /// has no check to wait for.
    var usesRelays: Bool { get }

    /// Whether Automatic prefers the MagHop inbox and no check of that inbox ended since `start`.
    func awaitsPreferredInboxCheck(since start: Date) -> Bool

    /// Whether an outgoing message is being attempted at `now` (see
    /// `MessengerModel.hasOutboundWorkInFlight(at:)`).
    func hasOutboundWorkInFlight(at now: Date) -> Bool

    /// Whether MagHop's server is being asked to remove the link of Instant notifications.
    var isRemovingNotificationLink: Bool { get }

    /// Starts the engine for background work. With `restart` the engine is started again even
    /// when it runs, because its connection may have died while the app was suspended.
    /// `sessionsHeldUntil` is how long the background task keeps the app awake at most: public
    /// hubs connect only when a socket opened then can live its minimum session duration by
    /// that time (see `PublicHubAccess`); nil keeps them closed.
    func startEngineForBackgroundWork(restart: Bool, sessionsHeldUntil: Date?) async

    /// Stops the engine cleanly before the app is suspended, without changing the settings;
    /// the next activation of the app starts it again.
    func suspendEngineForBackground() async

    /// Writes pending changes now.
    func saveNow()

    /// Until when the engine's sockets must stay open to live their minimum session duration
    /// (see `SessionHolding`); nil when none needs more time.
    func connectionsHeldUntil() async -> Date?
}

extension BackgroundWorkHost {
    /// Keeps the caller (a background task) running until the engine's sockets have lived their
    /// minimum session duration, the app returns to the foreground, `deadline` passes, or the
    /// task is cancelled. Returns whether the sockets reached it.
    ///
    /// Without this wait the system may suspend or end the app while a socket younger than 20 s
    /// is open, and the node would count it as a flap.
    public func holdConnections(until deadline: Date, clock: any BackgroundClock, pollInterval: TimeInterval) async -> Bool {
        while true {
            guard let heldUntil = await connectionsHeldUntil() else { return true }
            let now = clock.now()
            if isInForeground || Task.isCancelled || now >= deadline { return false }
            let wait = min(heldUntil.timeIntervalSince(now), deadline.timeIntervalSince(now), pollInterval)
            do {
                try await clock.sleep(seconds: max(0.01, wait))
            } catch {
                return false
            }
        }
    }

    /// Whether a check for messages runs, an outgoing message is being attempted at `now`, or a link of
    /// Instant notifications is being removed: work worth asking the system for extra time when the app moves to the background.
    public func hasBackgroundWork(at now: Date) -> Bool {
        inboxSync.isActive || hasOutboundWorkInFlight(at: now) || isRemovingNotificationLink
    }
}

/// The app model drives the background routines (its members are in the "Background refresh
/// and notifications" part of `MessengerModel`).
extension MessengerModel: BackgroundWorkHost {}

extension BackgroundWorkHost {
    /// By default whatever can run can refresh.
    public var canRefreshInBackground: Bool { canRunInBackground }

    /// By default there are no Instant notifications.
    public var isRemovingNotificationLink: Bool { false }
}
