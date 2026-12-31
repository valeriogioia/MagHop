// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// A clock whose `sleep` advances virtual time at once, and runs the scripted actions that
/// fall due on the main actor. It can also end the waiting like an expiration handler would.
final class VirtualClock: BackgroundClock, @unchecked Sendable {
    /// The virtual start time.
    let start: Date
    private let lock = NSLock()
    private var current: Date
    private var script: [(at: TimeInterval, action: @MainActor @Sendable () -> Void)] = []
    /// Seconds after `start` from which `sleep` throws `CancellationError`; nil: never.
    var expireAfter: TimeInterval?

    /// Creates a clock at a fixed date.
    init(start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        self.start = start
        current = start
    }

    /// The virtual time.
    func now() -> Date {
        lock.withLock { current }
    }

    /// Seconds since `start`.
    var elapsed: TimeInterval {
        now().timeIntervalSince(start)
    }

    /// Runs `action` on the main actor once virtual time reaches `seconds` after `start`.
    func at(_ seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) {
        lock.withLock { script.append((seconds, action)) }
    }

    /// Advances virtual time by `seconds`, runs the due actions, and lets other tasks run.
    func sleep(seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        let (time, due): (TimeInterval, [@MainActor @Sendable () -> Void]) = lock.withLock {
            current = current.addingTimeInterval(seconds)
            let time = current.timeIntervalSince(start)
            let due = script.filter { $0.at <= time }.map(\.action)
            script.removeAll { $0.at <= time }
            return (time, due)
        }
        if let expireAfter, time >= expireAfter {
            throw CancellationError()
        }
        for action in due {
            await MainActor.run { action() }
        }
        await Task.yield()
    }
}

/// A host whose state follows a script over the virtual time since the engine was started.
@MainActor
final class ScriptedHost: BackgroundWorkHost {
    let clock: VirtualClock
    var canRunInBackground = true
    /// Seconds after the start at which the app returns to the foreground; nil: never.
    var foregroundAfter: TimeInterval?
    /// Seconds after the start at which the connection is up; nil: never.
    var connectAfter: TimeInterval? = 1
    /// Seconds after the start at which the attempt fails, and the engine's next retry.
    var failAfter: (TimeInterval, retryIn: TimeInterval)?
    /// The inbox state before the refresh.
    var initialInbox: InboxSyncProgress = .idle
    /// Inbox states and the seconds after the start from which they hold.
    var inboxTimeline: [(TimeInterval, InboxSyncProgress)] = []
    /// Seconds after the start until which an outgoing message is in flight; nil: none.
    var outboundUntil: TimeInterval?
    /// Seconds after the start until which the engine's sockets must stay open; nil: none.
    var holdUntil: TimeInterval?
    /// The calls received, in order.
    private(set) var calls: [String] = []
    /// The hold deadline the last start of background work was given.
    private(set) var heldUntil: Date?
    private var startedAt: Date?

    /// Creates a host on `clock`.
    init(clock: VirtualClock) {
        self.clock = clock
    }

    /// Seconds since the engine was started (zero before).
    private var elapsed: TimeInterval {
        startedAt.map { clock.now().timeIntervalSince($0) } ?? 0
    }

    /// Whether the app came back, per `foregroundAfter`.
    var isInForeground: Bool {
        foregroundAfter.map { startedAt != nil && elapsed >= $0 } ?? false
    }

    /// The connection, per `connectAfter` and `failAfter`.
    var connection: ConnectionStatus {
        guard startedAt != nil else { return .disconnected }
        if let connectAfter, elapsed >= connectAfter {
            return .connected
        }
        if let failure = failAfter, elapsed >= failure.0 {
            return .waitingToReconnect(retryAt: clock.now().addingTimeInterval(failure.retryIn), reason: "Timed out")
        }
        return .connecting
    }

    /// Whether relays are checked; false plays relay selection Off.
    var usesRelays = true

    /// Seconds after the start at which the check of the preferred MagHop inbox ends; nil: that
    /// inbox is not preferred.
    var preferredCheckEndsAfter: TimeInterval?

    /// Whether the preferred inbox still waits for its check, per `preferredCheckEndsAfter`.
    func awaitsPreferredInboxCheck(since start: Date) -> Bool {
        preferredCheckEndsAfter.map { elapsed < $0 } ?? false
    }

    /// The inbox state, per `inboxTimeline`.
    var inboxSync: InboxSyncProgress {
        guard startedAt != nil else { return initialInbox }
        return inboxTimeline.last { elapsed >= $0.0 }?.1 ?? initialInbox
    }

    /// Whether a message is in flight, per `outboundUntil`.
    func hasOutboundWorkInFlight(at now: Date) -> Bool {
        guard let outboundUntil, startedAt != nil else { return false }
        return elapsed < outboundUntil
    }

    /// Records the call and starts the script.
    func startEngineForBackgroundWork(restart: Bool, sessionsHeldUntil: Date?) async {
        calls.append("start(restart: \(restart))")
        heldUntil = sessionsHeldUntil
        startedAt = clock.now()
    }

    /// Records the call.
    func suspendEngineForBackground() async {
        calls.append("suspend")
    }

    /// Records the call.
    func saveNow() {
        calls.append("save")
    }

    /// The hold, per `holdUntil`, in virtual time.
    func connectionsHeldUntil() async -> Date? {
        guard let holdUntil, let startedAt else { return nil }
        let end = startedAt.addingTimeInterval(holdUntil)
        return end > clock.now() ? end : nil
    }

    /// Seconds on the clock since its start.
    var clockElapsed: TimeInterval { clock.elapsed }

    /// Starts the script without a refresh, for `SendOnClose`.
    func markStarted() {
        startedAt = clock.now()
    }
}

/// Records what the model asks the notification center to do.
@MainActor
final class RecordingNotifier: MessageNotifying {
    private(set) var delivered: [MessageNotification] = []
    private(set) var badges: [Int] = []
    private(set) var removed: [Data] = []
    private(set) var removedAll = 0
    private(set) var removedServerAlerts = 0

    /// Records the notification.
    func deliver(_ notification: MessageNotification) {
        delivered.append(notification)
    }

    /// Records the badge.
    func setBadgeCount(_ count: Int) {
        badges.append(count)
    }

    /// Records the removal.
    func removeDelivered(for peer: Data) {
        removed.append(peer)
    }

    /// Records the removal of every notification.
    func removeAllDelivered() {
        removedAll += 1
    }

    /// Records the removal of the server's alert.
    func removeServerAlert() {
        removedServerAlerts += 1
    }
}

/// Waits, letting other tasks run, until `condition` holds or five minutes passed, which only end a test
/// that hangs. In a complete run hundreds of tests share the main actor: a single turn on it was seen to
/// take 105 seconds, and what is waited for may need several.
@MainActor
func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(300)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}

/// Expects `condition` to hold within the deadline of `eventually`.
@MainActor
func expectEventually(sourceLocation: SourceLocation = #_sourceLocation, _ condition: @MainActor () -> Bool) async {
    let holds = await eventually(condition)
    #expect(holds, sourceLocation: sourceLocation)
}
