// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// When to send our announce: once after connecting, then again every
/// `interval` seconds, so that a node that restarted and forgot our path
/// learns it again from a fresh announce.
///
/// Each re-announce must be a new announce (new random hash and emission
/// time); the stamp can be reused because it depends only on the destination.
///
/// Rate limits of the reference (RNS 1.6.2, `Transport.inbound` with
/// `AnnounceRateTable.check_and_update`): a transport node applies, per
/// destination, `announce_rate_target` 3600 s, `announce_rate_grace` 5 and
/// `announce_rate_penalty` 0 by default. Every announce heard less than the
/// target after the last accepted one counts as a violation; after more than
/// the grace (the 7th announce within the hour) the node stops rebroadcasting
/// the announces of the destination until one hour after the last accepted
/// one. A rate-blocked announce still updates the next hop and hop count of
/// a path the node already has, but it does not create a missing path. Only
/// an interval of at least the target never trips the limit; shorter intervals
/// are rebroadcast at about one per hour once the grace is used up.
/// Ingress control (`Interface.should_ingress_limit`) holds announces of
/// unknown destinations only during bursts of several announces per second
/// on one interface, which one announce per destination never causes.
///
/// The type does no I/O and reads no clock: pass the time to every call.
public struct AnnounceSchedule: Sendable, Equatable {
    /// Why an interval was refused.
    public enum IntervalError: Error, Sendable, Equatable {
        /// The interval is negative, not finite, or between zero and `minimumInterval`.
        case belowMinimum(TimeInterval)
    }

    /// Which announce is due.
    public enum Due: Sendable, Equatable {
        /// The first announce after connecting.
        case initial
        /// A periodic re-announce. Carries its number, starting at 1.
        case periodic(Int)
    }

    /// Default seconds between re-announces.
    public static let defaultInterval: TimeInterval = 900
    /// Shortest interval accepted between re-announces.
    public static let minimumInterval: TimeInterval = 600
    /// Per-destination announce rate target of a reference transport node
    /// (`RNS.Interfaces.Interface.DEFAULT_AR_TARGET`).
    public static let referenceRateTarget: TimeInterval = 3600
    /// Announces allowed above the rate target before a reference node stops
    /// rebroadcasting (`DEFAULT_AR_GRACE`).
    public static let referenceRateGrace = 5

    /// Seconds between re-announces, or nil to announce once.
    public let interval: TimeInterval?
    /// When the next announce is due, or nil when no more announces are due.
    public private(set) var nextDue: Date?
    /// Number of periodic re-announces handed out so far.
    public private(set) var periodicCount = 0
    /// Whether the first announce was handed out.
    public private(set) var initialSent = false
    /// The longest time, in seconds, that a due announce can be ahead.
    private let longestWait: TimeInterval

    /// Checks an interval given by the user.
    ///
    /// - Parameter interval: Seconds between re-announces; 0 means announce once.
    /// - Returns: The interval, or nil for 0.
    /// - Throws: `IntervalError.belowMinimum` for a negative or non-finite
    ///   value, or for one between 0 and `minimumInterval`.
    public static func validated(interval: TimeInterval) throws(IntervalError) -> TimeInterval? {
        guard interval.isFinite, interval >= 0 else { throw .belowMinimum(interval) }
        if interval == 0 { return nil }
        guard interval >= minimumInterval else { throw .belowMinimum(interval) }
        return interval
    }

    /// Creates a schedule whose first announce is due `initialDelay` seconds after `start`.
    ///
    /// - Parameters:
    ///   - interval: Seconds between re-announces, already checked with
    ///     `validated(interval:)`, or nil to announce once.
    ///   - start: When the connection was established.
    ///   - initialDelay: Seconds between connecting and the first announce.
    public init(interval: TimeInterval?, start: Date, initialDelay: TimeInterval) {
        self.interval = interval
        longestWait = max(interval ?? 0, initialDelay, 0)
        nextDue = start.addingTimeInterval(max(0, initialDelay))
    }

    /// Returns the announce that is due at `now`, if any, and schedules the next one.
    ///
    /// At most one announce is handed out per call, even when the clock jumped
    /// over several intervals: the next one is then due `interval` seconds
    /// after `now`, so announces never come in a burst.
    ///
    /// When the clock was set back, the next announce comes at most one wait after `now`.
    public mutating func takeDue(at now: Date) -> Due? {
        nextDue = nextDue.map { min($0, now.addingTimeInterval(longestWait)) }
        guard let due = nextDue, now >= due else { return nil }
        let result: Due
        if !initialSent {
            initialSent = true
            result = .initial
        } else {
            periodicCount += 1
            result = .periodic(periodicCount)
        }
        if let interval {
            let following = due.addingTimeInterval(interval)
            nextDue = following > now ? following : now.addingTimeInterval(interval)
        } else {
            nextDue = nil
        }
        return result
    }
}
