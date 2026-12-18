// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// Find a new path on the Delivery path screen (RM-082): one manual lookup per contact at a
/// time, shared by every screen, so leaving and reopening the screen never starts a second one.
///
/// A lookup asks the engine once (`DeliveryPathInspecting.lookUpPath(for:)`), which applies its
/// own path request gate and pacing, then reads the engine's path table until a fresh path for
/// the same contact and identity shows up or the answer timeout passes. Only a path learned or
/// renewed after the request counts: a path that was already cached proves nothing. A timeout
/// leaves any unexpired path alone. The start and the result are announced to VoiceOver once
/// each. Another lookup is possible from the engine's next eligible time. A contact blocked
/// while its lookup runs is dropped, and the late result ignored.
@MainActor
@Observable
public final class DeliveryPathFinder {
    /// How a finished lookup ended.
    public enum Outcome: Equatable, Sendable {
        /// A fresh path for the contact arrived.
        case found
        /// No fresh path arrived before the answer timeout.
        case noAnswer
    }

    /// The lookup of one contact.
    public struct Lookup: Equatable, Sendable {
        /// Whether the lookup waits for an answer.
        public var isLooking: Bool
        /// Paths learned or renewed from this time on answer the lookup (engine clock).
        public var since: Date
        /// How the lookup ended; nil while it runs.
        public var outcome: Outcome?
        /// When the engine allows another lookup.
        public var eligibleAt: Date
        /// The contact's identity when the lookup started, if known.
        var identityHash: Data?
    }

    /// How long a lookup waits for an answer (`Transport.PATH_REQUEST_TIMEOUT` of the reference).
    nonisolated public static let defaultAnswerTimeout: TimeInterval = 15

    /// The app model whose engine is asked.
    let messenger: MessengerModel
    /// How long a lookup waits for an answer.
    public var answerTimeout: TimeInterval
    /// How often the path table is read while a lookup waits (a local read, no traffic).
    let pollInterval: TimeInterval
    /// The lookups, by contact.
    public private(set) var lookups: [Data: Lookup] = [:]

    /// Creates a finder.
    ///
    /// - Parameters:
    ///   - messenger: The app model whose engine is asked.
    ///   - answerTimeout: How long a lookup waits for an answer.
    ///   - pollInterval: How often the path table is read while waiting.
    public init(messenger: MessengerModel, answerTimeout: TimeInterval = DeliveryPathFinder.defaultAnswerTimeout, pollInterval: TimeInterval = 1) {
        self.messenger = messenger
        self.answerTimeout = answerTimeout
        self.pollInterval = max(0.01, pollInterval)
    }

    /// The finder of an app model, created on first use. Every screen shares it.
    public static func shared(for messenger: MessengerModel) -> DeliveryPathFinder {
        let key = ObjectIdentifier(messenger)
        if let finder = finders[key] {
            return finder
        }
        let finder = DeliveryPathFinder(messenger: messenger)
        finders[key] = finder
        return finder
    }

    /// The finders created so far, by app model.
    private static var finders: [ObjectIdentifier: DeliveryPathFinder] = [:]

    /// The lookup of a contact, unless the contact is blocked.
    public func lookup(for destination: Data) -> Lookup? {
        guard !messenger.isBlocked(destination) else { return nil }
        return lookups[destination]
    }

    /// Whether Find a new path is possible for a contact at `now` (engine clock): not blocked,
    /// no lookup running, and the engine's next eligible time reached.
    public func canLookUp(_ destination: Data, at now: Date) -> Bool {
        guard !messenger.isBlocked(destination) else { return false }
        guard let lookup = lookups[destination] else { return true }
        return !lookup.isLooking && now >= lookup.eligibleAt
    }

    /// Find a new path for a contact, on request of the user. Does nothing while a lookup of the
    /// contact runs, before the engine allows another, for a blocked contact, and when the
    /// engine cannot look up paths or is not connected.
    public func findPath(to destination: Data) async {
        guard canLookUp(destination, at: messenger.now()) else { return }
        guard messenger.isEngineRunning, let engine = messenger.engine as? any DeliveryPathInspecting else { return }
        let identity = messenger.peer(destination).identityHash
        // Taken before the engine is asked, so a second tap meanwhile is coalesced.
        lookups[destination] = Lookup(
            isLooking: true, since: messenger.now(), outcome: nil, eligibleAt: .distantFuture, identityHash: identity
        )
        let start = await engine.lookUpPath(for: destination)
        let since: Date
        let eligibleAt: Date
        switch start {
        case .sent(let at, let eligible), .pending(let at, let eligible):
            since = at
            eligibleAt = eligible
        case .notConnected, .unavailable:
            lookups[destination] = nil
            return
        }
        guard !messenger.isBlocked(destination) else {
            lookups[destination] = nil
            return
        }
        lookups[destination] = Lookup(isLooking: true, since: since, outcome: nil, eligibleAt: eligibleAt, identityHash: identity)
        messenger.announce("Looking for a path…")
        // Measured on a monotonic clock: the wait never depends on clock changes.
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(Int64(answerTimeout * 1000)))
        var stillValid = false
        repeat {
            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
            guard !messenger.isBlocked(destination), lookups[destination]?.since == since else {
                // Blocked meanwhile: the result is ignored.
                lookups[destination] = nil
                return
            }
            let report = await engine.deliveryPathReport(to: destination)
            if case .known(let path) = report.path {
                stillValid = true
                if path.timestamp >= since, identityMatches(destination, recorded: identity) {
                    finish(destination, .found)
                    messenger.announce("Path found. \(DeliveryPathRoute.countText(path.hops)).")
                    return
                }
            } else {
                stillValid = false
            }
        } while clock.now < deadline
        finish(destination, .noAnswer)
        messenger.announce(stillValid ? "No answer. Your current path is still valid." : "No answer. Try again later.")
    }

    /// Forgets the lookup of a contact, for example when it is blocked.
    public func forget(_ destination: Data) {
        lookups[destination] = nil
    }

    /// Ends the running lookup of a contact with `outcome`.
    private func finish(_ destination: Data, _ outcome: Outcome) {
        guard var lookup = lookups[destination] else { return }
        lookup.isLooking = false
        lookup.outcome = outcome
        lookups[destination] = lookup
    }

    /// Whether the contact still has the identity it had when the lookup started (when both
    /// are known).
    private func identityMatches(_ destination: Data, recorded: Data?) -> Bool {
        guard let recorded, let current = messenger.peer(destination).identityHash else { return true }
        return recorded == current
    }
}
