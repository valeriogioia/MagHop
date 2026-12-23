// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Picks the propagation node the app deposits messages on and downloads them
/// from, automatically, from the `lxmf.propagation` announces it has heard.
///
/// The selector is a pure function of its inputs: it keeps no state, reads no
/// clock, and does no I/O. The caller remembers the heard nodes, the node in
/// use, and the failures (`FailureLog`), and asks again whenever one of them
/// changes.
///
/// ## The rule
///
/// A node is **eligible** when all of these hold:
///
/// 1. it announces that it accepts messages from clients (`isEnabled`);
/// 2. its stamp cost is at most `Configuration.maximumStampCost`, so that a
///    phone can afford the propagation stamp;
/// 3. it was heard within `Configuration.maximumAge`;
/// 4. when a message size is given, the node accepts a message of that size
///    (`LXMFPropagationNodeInfo.accepts(messageSize:)`);
/// 5. it is not backing off after a recent failure (`FailureLog`).
///
/// Eligible nodes are **ranked** by, in this order:
///
/// 1. freshness: nodes heard within `Configuration.freshnessWindow` come
///    before stale ones (heard earlier, but within `maximumAge`);
/// 2. fewest hops;
/// 3. lowest required stamp cost (on the 1/256 grid of `Stamp`);
/// 4. destination hash, in byte order, so that ties always break the same way.
///
/// The ranking does not use the time a node was last heard beyond the
/// freshness tier, so hearing announces again never reorders it.
///
/// **Hysteresis.** The node in use stays selected while it is eligible, unless
/// the best node is fresh and it is stale, or the best node is at least
/// `Configuration.switchHopMargin` hops closer. A node that changes from fresh
/// to stale, stops accepting messages, or fails, is replaced at once.
///
/// **Preferred node.** The caller may name one destination that comes first whenever it is
/// eligible, before the ranking and without hysteresis. While it is not (never heard, too
/// expensive, too small for the message, backing off), the rule above applies to the others,
/// and it takes over again as soon as it is eligible. Its back-off is shorter
/// (`Configuration.preferredFailureBackoff`), and the caller may replace it with a time of its
/// own (`FailureLog.setRetryTime`), for example when the connection comes back.
///
/// **Fallback.** When a deposit or a sync fails, record it in the `FailureLog`
/// and select again: the failed node backs off (`Configuration.failureBackoff`,
/// doubling with each consecutive failure up to `maximumFailureBackoff`) and the
/// next node of the ranking takes over. `ranked` is the complete fallback order.
/// A success clears the failures of a node. When every eligible node is backing
/// off, `select` returns nil and `nextRetry` says when one becomes available.
public struct PropagationNodeSelector: Sendable, Equatable {
    /// A propagation node the app has heard.
    public struct Candidate: Sendable, Equatable {
        /// Hash of the node's `lxmf.propagation` destination.
        public let destinationHash: Data
        /// Hops to the node, as in the path table.
        public let hops: Int
        /// When the latest announce of the node was heard.
        public let heardAt: Date
        /// What the node announced.
        public let node: LXMFPropagationNodeInfo

        /// Creates a candidate from stored values.
        public init(destinationHash: Data, hops: Int, heardAt: Date, node: LXMFPropagationNodeInfo) {
            self.destinationHash = Data(destinationHash)
            self.hops = hops
            self.heardAt = heardAt
            self.node = node
        }

        /// Creates a candidate from an announce heard at `heardAt`.
        public init(announce: LXMFPropagationAnnounce, heardAt: Date) {
            self.init(destinationHash: announce.destinationHash, hops: announce.pathHops, heardAt: heardAt, node: announce.node)
        }
    }

    /// The tunable parts of the rule.
    public struct Configuration: Sendable, Equatable {
        /// Nodes heard within this interval are fresh. LXMF nodes announce every
        /// 6 hours by default (`announce_interval = 360` in `lxmd`): two intervals
        /// plus an hour of slack, so one missed announce does not make a node stale.
        public var freshnessWindow: TimeInterval = 13 * 3600
        /// Nodes not heard for longer than this are ignored.
        public var maximumAge: TimeInterval = 7 * 24 * 3600
        /// Highest stamp cost the app is willing to compute. The default node
        /// cost of LXMF 1.3.2 is 22.5; each extra unit doubles the work.
        public var maximumStampCost: Double = 26
        /// Hops a better node must save before the node in use is replaced.
        public var switchHopMargin: Int = 2
        /// How long a node is avoided after its first failure.
        public var failureBackoff: TimeInterval = 5 * 60
        /// Longest a node is avoided after consecutive failures.
        public var maximumFailureBackoff: TimeInterval = 60 * 60
        /// How long the preferred node is avoided after its first failure. Short, since a relay
        /// that restarts is back within a minute, and longer than the 45 s in which transport
        /// nodes ignore a repeated path request.
        public var preferredFailureBackoff: TimeInterval = 60
        /// Longest the preferred node is avoided after consecutive failures, before the spread:
        /// at most 5 minutes with it, the interval of the periodic inbox check, so a node that
        /// stays away is not tried much more often than an ordinary check would.
        public var preferredMaximumFailureBackoff: TimeInterval = 4 * 60
        /// Largest part of the preferred node's back-off added to it, so that the many apps that
        /// share the node do not all come back at the same moment after it restarts.
        public var preferredBackoffSpread: Double = 0.25
        /// This app's share of `preferredBackoffSpread`, from 0 to 1. The caller sets it to a value
        /// that differs from app to app and stays the same in one.
        public var preferredBackoffShare: Double = 0

        /// Creates the default configuration.
        public init() {}
    }

    /// Failures of nodes, kept by the caller between selections.
    public struct FailureLog: Sendable, Equatable {
        /// Consecutive failures of one node.
        public struct Entry: Sendable, Equatable {
            /// Number of failures since the last success.
            public var count: Int
            /// Time of the latest failure.
            public var last: Date
        }

        /// Entries by destination hash.
        public private(set) var entries: [Data: Entry] = [:]
        /// Times set with `setRetryTime`, by destination hash.
        public private(set) var retryTimes: [Data: Date] = [:]

        /// Creates an empty log.
        public init() {}

        /// Records a failed deposit or sync on a node.
        public mutating func recordFailure(of destinationHash: Data, at time: Date) {
            let key = Data(destinationHash)
            var entry = entries[key] ?? Entry(count: 0, last: time)
            entry.count = min(entry.count + 1, 64)
            entry.last = max(entry.last, time)
            entries[key] = entry
            retryTimes[key] = nil
        }

        /// Sets when the node may be tried again while it is the preferred one, in place of the
        /// end of its back-off, until its next failure or success. The failures stay counted. It
        /// also keeps a node without failures away until then.
        public mutating func setRetryTime(of destinationHash: Data, to time: Date) {
            retryTimes[Data(destinationHash)] = time
        }

        /// Whether the node failed, or was kept away with `setRetryTime`, and did not succeed since.
        public func isUnproven(_ destinationHash: Data) -> Bool {
            let key = Data(destinationHash)
            return entries[key] != nil || retryTimes[key] != nil
        }

        /// Puts back a node's failures saved by an earlier run, unless this log already holds
        /// a later failure of that node. The count is kept within the log's bounds (1 to 64).
        public mutating func restore(_ destinationHash: Data, count: Int, last: Date) {
            let key = Data(destinationHash)
            guard count > 0, last.timeIntervalSince1970.isFinite else { return }
            if let current = entries[key], current.last >= last { return }
            entries[key] = Entry(count: min(count, 64), last: last)
        }

        /// Records a success: the node's failures are forgotten.
        public mutating func recordSuccess(of destinationHash: Data) {
            entries[Data(destinationHash)] = nil
            retryTimes[Data(destinationHash)] = nil
        }

        /// The end of the node's back-off, or nil when it has no failures. It follows from the
        /// count and the time of the failures, so a log saved under other parameters follows the
        /// current ones.
        ///
        /// - Parameter preferred: Destination hash of the preferred node, which has a rule of its own.
        public func backoffEnd(of destinationHash: Data, configuration: Configuration, preferred: Data? = nil) -> Date? {
            let isPreferred = preferred == destinationHash
            if isPreferred, let time = retryTimes[Data(destinationHash)] { return time }
            guard let entry = entries[Data(destinationHash)], entry.count > 0 else { return nil }
            let doublings = pow(2, Double(min(entry.count - 1, 30)))
            let delay: TimeInterval
            if isPreferred {
                let spread = 1 + max(configuration.preferredBackoffSpread, 0) * min(max(configuration.preferredBackoffShare, 0), 1)
                delay = min(configuration.preferredFailureBackoff * doublings, configuration.preferredMaximumFailureBackoff) * spread
            } else {
                delay = min(configuration.failureBackoff * doublings, configuration.maximumFailureBackoff)
            }
            return entry.last.addingTimeInterval(max(delay, 0))
        }
    }

    /// The rule's parameters.
    public var configuration: Configuration

    /// Creates a selector.
    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// The eligible nodes, best first: the order in which to try them.
    ///
    /// When the same destination appears more than once, its most recently heard entry counts.
    ///
    /// - Parameters:
    ///   - candidates: The heard nodes.
    ///   - now: The current time.
    ///   - messageSize: Size in bytes of the stamped message to deposit
    ///     (`LXMFPropagationDeposit.stampedData`), or nil when selecting for a sync.
    ///   - failures: Recent failures.
    ///   - preferred: Destination hash of the node that comes first when it is eligible.
    public func ranked(
        _ candidates: [Candidate],
        now: Date,
        messageSize: Int? = nil,
        failures: FailureLog = FailureLog(),
        preferred: Data? = nil
    ) -> [Candidate] {
        var order = latest(candidates)
            .filter {
                isEligible($0, now: now, messageSize: messageSize)
                    && !isBackingOff($0, now: now, failures: failures, preferred: preferred)
            }
            .sorted { rankKey($0, now: now) < rankKey($1, now: now) }
        if let preferred, let index = order.firstIndex(where: { $0.destinationHash == preferred }) {
            order.insert(order.remove(at: index), at: 0)
        }
        return order
    }

    /// The node to use now, with hysteresis around the node in use.
    ///
    /// - Parameters:
    ///   - candidates: The heard nodes.
    ///   - current: Destination hash of the node in use, if any.
    ///   - now: The current time.
    ///   - messageSize: Size in bytes of the stamped message to deposit, or nil for a sync.
    ///   - failures: Recent failures.
    ///   - preferred: Destination hash of the node to use whenever it is eligible.
    /// - Returns: The node to use, or nil when no node is eligible now.
    public func select(
        _ candidates: [Candidate],
        current: Data? = nil,
        now: Date,
        messageSize: Int? = nil,
        failures: FailureLog = FailureLog(),
        preferred: Data? = nil
    ) -> Candidate? {
        let order = ranked(candidates, now: now, messageSize: messageSize, failures: failures, preferred: preferred)
        guard let best = order.first else { return nil }
        if let preferred, best.destinationHash == preferred { return best }
        guard let current, let incumbent = order.first(where: { $0.destinationHash == current }) else { return best }
        if isFresh(best, now: now), !isFresh(incumbent, now: now) { return best }
        if incumbent.hops - best.hops >= max(configuration.switchHopMargin, 1) { return best }
        return incumbent
    }

    /// When the first node that is eligible but backing off becomes available,
    /// or nil when no node is backing off.
    public func nextRetry(
        _ candidates: [Candidate], now: Date, messageSize: Int? = nil, failures: FailureLog, preferred: Data? = nil
    ) -> Date? {
        latest(candidates)
            .filter { isEligible($0, now: now, messageSize: messageSize) }
            .compactMap { failures.backoffEnd(of: $0.destinationHash, configuration: configuration, preferred: preferred) }
            .filter { $0 > now }
            .min()
    }

    /// True when the node was heard within the freshness window.
    public func isFresh(_ candidate: Candidate, now: Date) -> Bool {
        age(candidate, now: now) <= configuration.freshnessWindow
    }

    /// True when the node meets every condition of the rule except the back-off.
    public func isEligible(_ candidate: Candidate, now: Date, messageSize: Int? = nil) -> Bool {
        let node = candidate.node
        guard node.isEnabled, candidate.hops >= 0, candidate.destinationHash.count == RNSHash.truncatedLength else { return false }
        guard node.requiredStampCost <= configuration.maximumStampCost else { return false }
        guard age(candidate, now: now) <= configuration.maximumAge else { return false }
        if let messageSize, !node.accepts(messageSize: messageSize) { return false }
        return true
    }

    /// True when the node is backing off after a failure.
    private func isBackingOff(_ candidate: Candidate, now: Date, failures: FailureLog, preferred: Data?) -> Bool {
        guard let end = failures.backoffEnd(
            of: candidate.destinationHash, configuration: configuration, preferred: preferred
        ) else { return false }
        return now < end
    }

    /// Seconds since the node was heard. An announce from the future counts as heard now.
    private func age(_ candidate: Candidate, now: Date) -> TimeInterval {
        max(now.timeIntervalSince(candidate.heardAt), 0)
    }

    /// The most recently heard entry of each destination.
    private func latest(_ candidates: [Candidate]) -> [Candidate] {
        var byHash: [Data: Candidate] = [:]
        for candidate in candidates {
            if let known = byHash[candidate.destinationHash], known.heardAt >= candidate.heardAt { continue }
            byHash[candidate.destinationHash] = candidate
        }
        return Array(byHash.values)
    }

    /// The sort key of the ranking.
    private func rankKey(_ candidate: Candidate, now: Date) -> RankKey {
        RankKey(
            stale: isFresh(candidate, now: now) ? 0 : 1,
            hops: candidate.hops,
            cost: Stamp.fixedPoint(cost: candidate.node.requiredStampCost),
            hash: [UInt8](candidate.destinationHash)
        )
    }

    /// Lexicographic sort key: tier, hops, cost, hash.
    private struct RankKey: Comparable {
        let stale: Int
        let hops: Int
        let cost: Int
        let hash: [UInt8]

        /// Compares the fields in order, the hash byte by byte.
        static func < (lhs: RankKey, rhs: RankKey) -> Bool {
            if lhs.stale != rhs.stale { return lhs.stale < rhs.stale }
            if lhs.hops != rhs.hops { return lhs.hops < rhs.hops }
            if lhs.cost != rhs.cost { return lhs.cost < rhs.cost }
            return lhs.hash.lexicographicallyPrecedes(rhs.hash)
        }
    }
}
