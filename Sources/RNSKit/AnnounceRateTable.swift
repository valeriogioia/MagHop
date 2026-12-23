// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The announce rate limit that a node applies to each destination, as set on its interface.
///
/// Values of the reference (RNS 1.6.2, `RNS.Interfaces.Interface`): `announce_rate_target`
/// 3600 s, `announce_rate_grace` 5, `announce_rate_penalty` 0. With these values a node
/// rebroadcasts up to 6 announces of one destination within an hour, then about one per hour.
public struct AnnounceRateLimit: Sendable, Equatable, Codable {
    /// Seconds that should pass between two announces of a destination.
    public var target: TimeInterval
    /// Announces allowed sooner than `target` before the node blocks the destination.
    public var grace: Int
    /// Extra seconds added to a block.
    public var penalty: TimeInterval

    /// Creates a limit.
    public init(target: TimeInterval, grace: Int, penalty: TimeInterval = 0) {
        self.target = max(0, target.isFinite ? target : 0)
        self.grace = max(0, grace)
        self.penalty = max(0, penalty.isFinite ? penalty : 0)
    }

    /// The default limit of a reference node, and of the nodes this app was tested with.
    public static let reference = AnnounceRateLimit(
        target: AnnounceSchedule.referenceRateTarget,
        grace: AnnounceSchedule.referenceRateGrace,
        penalty: 0
    )
}

/// What a node remembers about the announces of one destination
/// (one row of `RNS.Storage.AnnounceRateTable`).
public struct AnnounceRateRecord: Sendable, Equatable, Codable {
    /// When the node last accepted an announce of the destination.
    public var lastAccepted: Date
    /// Until when the node blocks the destination's announces.
    public var blockedUntil: Date
    /// Announces heard sooner than the target, not yet paid back.
    public var violations: Int

    /// Creates a record.
    public init(lastAccepted: Date, blockedUntil: Date = .distantPast, violations: Int = 0) {
        self.lastAccepted = lastAccepted
        self.blockedUntil = blockedUntil
        self.violations = max(0, violations)
    }

    /// The record after one more announce at `now`, and whether the node blocks that announce.
    /// It is compatible with the reference behaviour (`AnnounceRateTable.check_and_update`).
    public func checked(at now: Date, limit: AnnounceRateLimit) -> (record: AnnounceRateRecord, blocked: Bool) {
        var next = self
        guard now > blockedUntil else { return (next, true) }
        let interval = now.timeIntervalSince(lastAccepted)
        if interval < limit.target {
            next.violations += 1
        } else {
            next.violations = max(0, next.violations - 1)
        }
        if next.violations > limit.grace {
            next.blockedUntil = lastAccepted.addingTimeInterval(limit.target + limit.penalty)
            return (next, true)
        }
        next.lastAccepted = now
        return (next, false)
    }
}

/// Our copy of the announce rate table that each node keeps, one per interface, so that our
/// own announces never trip a node's rate limit.
///
/// A node counts every announce of a destination it hears on an interface. The app sends its
/// announces to several servers at once; each server is a different node with its own table,
/// so the bookkeeping is per interface and per destination.
///
/// The type does no I/O and reads no clock: pass the time to every call. It is `Codable`, so
/// the engine can keep it across launches (the nodes remember our announces across our
/// reconnections and restarts).
public struct AnnounceRateTable: Sendable, Equatable, Codable {
    /// The limit assumed for every node.
    public var limit: AnnounceRateLimit
    /// Largest number of destinations remembered per interface.
    public let capacityPerInterface: Int
    /// Records by interface, then by destination hash.
    public private(set) var records: [InterfaceID: [Data: AnnounceRateRecord]] = [:]

    /// Creates an empty table.
    public init(limit: AnnounceRateLimit = .reference, capacityPerInterface: Int = 64) {
        self.limit = limit
        self.capacityPerInterface = max(1, capacityPerInterface)
    }

    /// What the node behind `interface` remembers about `destination`, if anything.
    public func record(for destination: Data, on interface: InterfaceID) -> AnnounceRateRecord? {
        records[interface]?[destination]
    }

    /// Whether the node behind `interface` would accept an announce of `destination` at `now`.
    public func allows(_ destination: Data, on interface: InterfaceID, at now: Date) -> Bool {
        guard let record = record(for: destination, on: interface) else { return true }
        return !record.checked(at: now, limit: limit).blocked
    }

    /// The earliest time from `now` at which the node behind `interface` accepts an announce
    /// of `destination`.
    public func nextAllowed(_ destination: Data, on interface: InterfaceID, after now: Date) -> Date {
        guard let record = record(for: destination, on: interface) else { return now }
        if !record.checked(at: now, limit: limit).blocked {
            return now
        }
        // Waiting the target pays back one violation, which is enough unless the record is
        // already more than one over the grace (only a record restored from elsewhere is).
        var candidate = max(record.lastAccepted.addingTimeInterval(limit.target), record.blockedUntil.addingTimeInterval(0.001), now)
        if record.checked(at: candidate, limit: limit).blocked {
            candidate = max(candidate, record.blockedUntil).addingTimeInterval(limit.target)
        }
        return candidate
    }

    /// Records an announce of `destination` sent on `interface` at `now`, as the node will.
    ///
    /// - Returns: true when the node blocks this announce.
    @discardableResult
    public mutating func recordAnnounce(_ destination: Data, on interface: InterfaceID, at now: Date) -> Bool {
        var table = records[interface] ?? [:]
        let blocked: Bool
        if let record = table[destination] {
            let result = record.checked(at: now, limit: limit)
            table[destination] = result.record
            blocked = result.blocked
        } else {
            if table.count >= capacityPerInterface,
               let oldest = table.min(by: { $0.value.lastAccepted < $1.value.lastAccepted })?.key {
                table.removeValue(forKey: oldest)
            }
            table[destination] = AnnounceRateRecord(lastAccepted: now)
            blocked = false
        }
        records[interface] = table
        return blocked
    }

    /// Puts back what was recorded before an announce that never left; nil forgets the destination.
    public mutating func restore(_ record: AnnounceRateRecord?, for destination: Data, on interface: InterfaceID) {
        var table = records[interface] ?? [:]
        table[destination] = record
        records[interface] = table.isEmpty ? nil : table
    }

    /// Takes the records of `other` (saved by an earlier launch) where they are newer than
    /// ours: the nodes remember our announces across our restarts. Times that are not finite
    /// are skipped; a block longer than one our limit can produce, or more violations than
    /// one over the grace, is cut back, so a damaged file cannot silence us for long.
    public mutating func merge(_ other: AnnounceRateTable, at now: Date) {
        for (interface, table) in other.records {
            var mine = records[interface] ?? [:]
            for (destination, theirs) in table {
                guard theirs.lastAccepted.timeIntervalSince1970.isFinite,
                      theirs.blockedUntil.timeIntervalSince1970.isFinite else {
                    continue
                }
                // A saved time in the future (a clock set back) counts as now.
                let accepted = min(theirs.lastAccepted, now)
                let restored = AnnounceRateRecord(
                    lastAccepted: accepted,
                    blockedUntil: min(theirs.blockedUntil, accepted.addingTimeInterval(limit.target + limit.penalty)),
                    violations: max(0, min(theirs.violations, limit.grace + 1))
                )
                if let current = mine[destination], current.lastAccepted >= restored.lastAccepted {
                    continue
                }
                mine[destination] = restored
            }
            if mine.count > capacityPerInterface {
                let kept = mine.sorted { $0.value.lastAccepted > $1.value.lastAccepted }.prefix(capacityPerInterface)
                mine = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            records[interface] = mine.isEmpty ? nil : mine
        }
    }

    /// Forgets the records of an interface, for a server that was removed.
    public mutating func removeInterface(_ interface: InterfaceID) {
        records.removeValue(forKey: interface)
    }

    /// Forgets records that the node no longer keeps: those not updated for `retain` seconds
    /// and not blocked (`AnnounceRateTable.cull` with `Transport.RATE_TABLE_RETAIN`, 3600 s by
    /// default). The default here is twice the target: a node culls in small chunks, so a
    /// record may outlive the retention there, and keeping ours longer only makes us stricter.
    public mutating func cull(at now: Date, retain: TimeInterval? = nil) {
        let horizon = now.addingTimeInterval(-(retain ?? limit.target * 2))
        for (interface, table) in records {
            let kept = table.filter { $0.value.lastAccepted >= horizon || $0.value.blockedUntil > now }
            records[interface] = kept.isEmpty ? nil : kept
        }
    }
}
