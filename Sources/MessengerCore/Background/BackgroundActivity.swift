// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Something that keeps the system's power saving away while short, important network work runs:
/// App Nap on macOS (`ProcessActivityHolder`), the automatic screen lock on iPhone and iPad.
///
/// `BackgroundActivityPolicy` calls `begin` when the first piece of work starts and `end` when
/// the last one ends, so an implementation holds at most one activity at a time.
@MainActor
public protocol BackgroundActivityHolding: AnyObject {
    /// Starts holding the activity; `reason` names the work that started it.
    func begin(reason: String)

    /// Stops holding the activity.
    func end()
}

/// Decides, from the engine's events, when the app holds a background activity: only while an
/// outgoing message or attachment is being sent, an incoming attachment is arriving, the relay
/// inbox is being checked, or the connection is being opened again. Between those moments the
/// system may put the app to sleep (App Nap): the open connection still wakes it for every
/// frame that arrives, so a live message is received at once.
///
/// Each piece of work is counted on its own; the activity lasts until the last one ends. Every
/// piece also has a safety deadline (`safetyTimeout` after it began, renewed by transfer
/// progress), so a missed end event never keeps the activity for good. Work whose deadline
/// passed is ignored until it ends, so a long reconnect sequence holds the activity only for its
/// first `safetyTimeout` seconds.
///
/// That is `Scope.networkWork`, for the Mac. `Scope.cutOffByLock`, for the screen of an iPhone or
/// iPad, counts less: see `observeForLock(_:)`.
@MainActor
public final class BackgroundActivityPolicy {
    /// Which work holds the activity.
    public enum Scope: Sendable {
        /// Every short piece of network work, connecting and checking included.
        case networkWork
        /// Only work that the screen lock would cut off: a message being sent, a transfer in
        /// either direction, and the download of waiting messages. Nothing counts without a
        /// connection, nor while a message only waits.
        case cutOffByLock
    }

    /// One piece of work that holds the activity.
    public enum Work: Hashable, Sendable, CustomStringConvertible {
        /// The photo or the video of a message the user sent before it was ready. It needs no
        /// connection.
        case preparation(UUID)
        /// An outgoing message on its way: queued while connected, waiting for a path, waiting
        /// for its proof, being prepared or uploaded to a relay.
        case send(UUID)
        /// An outgoing message with attachments being transferred.
        case outboundTransfer(UUID)
        /// An incoming resource (a large message, usually with attachments).
        case inboundTransfer(Data)
        /// A relay inbox check.
        case inboxSync
        /// Opening the connection again after it dropped, or at start.
        case reconnect

        /// A short name for logs.
        public var description: String {
            switch self {
            case .preparation: "preparing an attachment"
            case .send: "sending a message"
            case .outboundTransfer: "sending an attachment"
            case .inboundTransfer: "receiving an attachment"
            case .inboxSync: "checking the relay inbox"
            case .reconnect: "reconnecting"
            }
        }
    }

    /// How long one piece of work may hold the activity without ending or making progress.
    public static let defaultSafetyTimeout: TimeInterval = 120
    /// With `Scope.cutOffByLock`, how long a message that left may hold the activity while its
    /// delivery proof is awaited: the time the engine gives one transmission
    /// (`EngineConfiguration.proofTimeout`), in which it also hands the message to a relay.
    public static let proofGrace: TimeInterval = 30

    private let holder: any BackgroundActivityHolding
    private let clock: any BackgroundClock
    private let safetyTimeout: TimeInterval
    /// Which work holds the activity.
    public let scope: Scope
    /// With `Scope.cutOffByLock`, whether the work an event reports may hold the activity.
    private let counts: (@MainActor (MessengerEvent) -> Bool)?
    private let log: (@MainActor (String) -> Void)?
    /// The work in progress and the deadline of each piece.
    private var deadlines: [Work: Date] = [:]
    /// Work whose deadline passed and that has not ended yet.
    private var expired: Set<Work> = []
    /// With `Scope.cutOffByLock`, the messages whose attempt failed and that the engine tries
    /// again by itself: only a transfer of theirs holds the activity.
    private var retried: Set<UUID> = []
    /// With `Scope.cutOffByLock`, the messages the app told the engine to stop sending: reports
    /// still on their way change nothing.
    private var stopped: Set<UUID> = []
    /// Whether the connection is up, so that a queued message counts as being sent.
    private var isConnected = false
    /// Whether the holder holds the activity.
    public private(set) var isHolding = false
    /// The task that ends work at its deadline.
    private var expiryTask: Task<Void, Never>?
    /// The deadline `expiryTask` waits for.
    private var expiryDeadline: Date?

    /// Creates a policy.
    ///
    /// - Parameters:
    ///   - holder: Holds the activity (`ProcessActivityHolder` on macOS).
    ///   - clock: The time source of the deadlines and the wait until the next one.
    ///   - safetyTimeout: How long one piece of work may hold the activity without ending or
    ///     making progress.
    ///   - scope: Which work holds the activity.
    ///   - log: Receives one line when the activity starts and when it ends.
    ///   - counts: With `Scope.cutOffByLock`, whether the work an `.outbound` or
    ///     `.inboundTransfer` event reports may hold the activity; nil counts all of it.
    public init(
        holder: any BackgroundActivityHolding,
        clock: any BackgroundClock = SystemBackgroundClock(),
        safetyTimeout: TimeInterval = BackgroundActivityPolicy.defaultSafetyTimeout,
        scope: Scope = .networkWork,
        log: (@MainActor (String) -> Void)? = nil,
        counts: (@MainActor (MessengerEvent) -> Bool)? = nil
    ) {
        self.holder = holder
        self.clock = clock
        self.safetyTimeout = safetyTimeout.isFinite ? max(1, safetyTimeout) : Self.defaultSafetyTimeout
        self.scope = scope
        self.counts = counts
        self.log = log
    }

    /// The work holding the activity now (expired work excluded).
    public var activeWork: Set<Work> {
        Set(deadlines.keys)
    }

    /// Applies one engine event: starts, renews or ends work.
    public func observe(_ event: MessengerEvent) {
        switch scope {
        case .networkWork: observeForNetworkWork(event)
        case .cutOffByLock: observeForLock(event)
        }
    }

    /// `observe(_:)` for `Scope.networkWork`.
    private func observeForNetworkWork(_ event: MessengerEvent) {
        switch event {
        case .connection(let status):
            switch status {
            case .connected:
                isConnected = true
                finish(.reconnect)
            case .disconnected:
                isConnected = false
                finish(.reconnect)
            case .connecting, .waitingToReconnect:
                isConnected = false
                start(.reconnect)
            }
        case .outbound(let id, let status):
            switch status {
            case .queued:
                if isConnected {
                    start(.send(id))
                }
            case .waitingForPath, .sent, .preparing, .sendingToRelay:
                start(.send(id))
            case .delivered, .failed, .storedForDelivery, .storageUnconfirmed, .relayFailed, .retrying:
                finish(.send(id))
                finish(.outboundTransfer(id))
            }
        case .outboundTransfer(let id, let state):
            switch state {
            case .progress:
                start(.outboundTransfer(id), renew: true)
            case .interrupted:
                finish(.outboundTransfer(id))
            }
        case .inboundTransfer(let transfer):
            switch transfer.state {
            case .receiving:
                start(.inboundTransfer(transfer.id), renew: true)
            case .refused, .interrupted, .cancelled, .completed:
                finish(.inboundTransfer(transfer.id))
            }
        case .inboxSync(let state):
            switch state {
            case .checking, .lookingForRelay:
                start(.inboxSync)
            case .downloading, .transferring:
                start(.inboxSync, renew: true)
            case .finished, .failed, .relayUnreachable:
                finish(.inboxSync)
            }
        default:
            break
        }
    }

    /// `observe(_:)` for `Scope.cutOffByLock`.
    ///
    /// - A message counts from the moment it is accepted while connected until it is delivered,
    ///   stored on a relay, or only waits: for a path, a free link, a connection or its next
    ///   attempt. Once it left, it counts for at most `proofGrace`, however often the engine
    ///   repeats it: a contact who is away never answers. After a failed attempt the engine goes
    ///   on by itself for up to a day, so later attempts count only while their bytes move.
    /// - A transfer counts while it makes progress, and the inbox only while messages download.
    /// - Without a connection nothing moves, so nothing of this counts. The preparation of a sent
    ///   photo or video, which the model reports itself, goes on.
    private func observeForLock(_ event: MessengerEvent) {
        switch event {
        case .connection(let status):
            isConnected = status == .connected
            if !isConnected {
                endNetworkWork()
            }
        case .outbound(let id, let status):
            observeForLock(id, status: status, counts: isConnected && counts?(event) ?? true)
        case .outboundSchedule(let id, let state):
            switch state {
            case .waitingForLink, .scheduled, .waitingForConnection, .waitingForServer, .waitingForContact, .waitingForAirtime, nil:
                finish(.send(id))
            case .reachingRecipient, .trying:
                break
            }
        case .outboundTransfer(let id, .progress) where isConnected && !stopped.contains(id):
            start(.outboundTransfer(id), renew: true)
        case .outboundTransfer(let id, _):
            finish(.outboundTransfer(id))
        case .inboundTransfer(let transfer):
            if case .receiving = transfer.state, isConnected, counts?(event) ?? true {
                start(.inboundTransfer(transfer.id), renew: true)
            } else {
                finish(.inboundTransfer(transfer.id))
            }
        case .inboxSync(.downloading) where isConnected, .inboxSync(.transferring) where isConnected:
            start(.inboxSync, renew: true)
        case .inboxSync:
            finish(.inboxSync)
        default:
            break
        }
    }

    /// Applies the status of a message for `Scope.cutOffByLock`; `counts` is whether it may start
    /// to hold the activity now.
    private func observeForLock(_ id: UUID, status: OutboundStatus, counts: Bool) {
        switch status {
        case .queued:
            guard counts else { return }
            // The user sent it, or sent it again.
            retried.remove(id)
            stopped.remove(id)
            start(.send(id))
        case .preparing, .sendingToRelay:
            guard counts, !retried.contains(id), !stopped.contains(id) else { return }
            start(.send(id), renew: true)
        case .sent:
            // Every part of it left; what is still due is the proof. The transfer ends second, so
            // that the activity goes on without a gap.
            if counts, !retried.contains(id), !stopped.contains(id) {
                start(.send(id), renew: true, for: min(Self.proofGrace, safetyTimeout))
            }
            finish(.outboundTransfer(id))
        case .waitingForPath:
            finish(.send(id))
            finish(.outboundTransfer(id))
        case .retrying, .storageUnconfirmed:
            retried.insert(id)
            finish(.send(id))
            finish(.outboundTransfer(id))
        case .delivered, .failed, .storedForDelivery, .relayFailed:
            retried.remove(id)
            finish(.send(id))
            finish(.outboundTransfer(id))
        }
    }

    /// Ends the work of a message the app told the engine to stop sending: the engine reports
    /// nothing more about it. Only for `Scope.cutOffByLock`.
    public func sendingStopped(_ id: UUID) {
        guard scope == .cutOffByLock else { return }
        stopped.insert(id)
        finish(.send(id))
        finish(.outboundTransfer(id))
    }

    /// Ends all work at once, for an engine that stops or is replaced and reports nothing more.
    public func endAll() {
        deadlines = [:]
        expired = []
        update()
    }

    /// Ends everything that needs a connection.
    private func endNetworkWork() {
        /// Whether `work` goes on without one.
        func isLocal(_ work: Work) -> Bool {
            if case .preparation = work { return true }
            return false
        }
        deadlines = deadlines.filter { isLocal($0.key) }
        expired = expired.filter(isLocal)
        update()
    }

    /// Starts `work` for the app's own reasons, outside the engine's events.
    public func begin(_ work: Work) {
        start(work)
    }

    /// Starts `work` again, or gives it more time, because it made progress.
    public func renew(_ work: Work) {
        start(work, renew: true)
    }

    /// Ends `work` started with `begin(_:)` or by an event.
    public func end(_ work: Work) {
        finish(work)
    }

    /// Ends the work whose deadline passed; the expiry task calls it, tests may call it directly.
    public func expireDue() {
        let time = clock.now()
        for (work, deadline) in deadlines where deadline <= time {
            deadlines[work] = nil
            expired.insert(work)
            switch scope {
            case .networkWork: log?("activity safety timeout: \(work) took more than \(Int(safetyTimeout)) s")
            case .cutOffByLock: log?("activity released: \(work) makes no progress")
            }
        }
        update()
    }

    /// Starts `work`, or renews its deadline when `renew` is set and it runs already. Expired
    /// work stays expired, unless `renew` shows that it is still making progress. The deadline is
    /// `duration` from now, `safetyTimeout` when nil.
    private func start(_ work: Work, renew: Bool = false, for duration: TimeInterval? = nil) {
        if expired.contains(work) {
            guard renew else { return }
            expired.remove(work)
        }
        if deadlines[work] == nil || renew {
            deadlines[work] = clock.now().addingTimeInterval(duration ?? safetyTimeout)
        }
        update()
    }

    /// Ends `work`, expired or not.
    private func finish(_ work: Work) {
        expired.remove(work)
        guard deadlines.removeValue(forKey: work) != nil else { return }
        update()
    }

    /// Begins or ends the activity to match the work in progress, and waits for the next
    /// deadline.
    private func update() {
        if deadlines.isEmpty {
            if isHolding {
                isHolding = false
                holder.end()
                log?("activity ended")
            }
        } else if !isHolding {
            isHolding = true
            let reason = deadlines.keys.map(\.description).sorted().joined(separator: ", ")
            holder.begin(reason: reason)
            log?("activity started: \(reason)")
        }
        scheduleExpiry()
    }

    /// Waits until the earliest deadline, then ends the work that is due.
    private func scheduleExpiry() {
        let next = deadlines.values.min()
        guard next != expiryDeadline else { return }
        expiryTask?.cancel()
        expiryDeadline = next
        guard let next else {
            expiryTask = nil
            return
        }
        let clock = clock
        expiryTask = Task { [weak self] in
            do {
                try await clock.sleep(seconds: next.timeIntervalSince(clock.now()))
            } catch {
                return
            }
            guard let self else { return }
            self.expiryDeadline = nil
            self.expireDue()
        }
    }
}

#if os(macOS)
/// Holds a `ProcessInfo` activity while the policy asks for one: macOS then leaves the app out
/// of App Nap and fires its timers on time.
///
/// The default options are `.userInitiatedAllowingIdleSystemSleep`: the work is what the user
/// expects to finish (their message, their attachment, their inbox), but it never keeps the Mac
/// awake. Idle system sleep only comes after minutes without input, every transfer resumes
/// within its retry window after wake, and the app checks for messages on wake, so keeping the
/// Mac awake (`.idleSystemSleepDisabled`) would cost battery for no message.
@MainActor
public final class ProcessActivityHolder: BackgroundActivityHolding {
    private let options: ProcessInfo.ActivityOptions
    private var token: (any NSObjectProtocol)?

    /// Creates a holder that begins activities with `options`.
    public init(options: ProcessInfo.ActivityOptions = .userInitiatedAllowingIdleSystemSleep) {
        self.options = options
    }

    /// Begins the activity unless it is held already.
    public func begin(reason: String) {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(options: options, reason: "MagHop: \(reason)")
    }

    /// Ends the activity when one is held.
    public func end() {
        guard let token else { return }
        ProcessInfo.processInfo.endActivity(token)
        self.token = nil
    }
}
#endif
