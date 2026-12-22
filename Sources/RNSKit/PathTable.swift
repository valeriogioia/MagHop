// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One known path: the interface on which the newest usable announce of a destination arrived.
///
/// The fields follow a row of `Transport.path_table` in the reference (RNS 1.6.2).
public struct PathEntry: Sendable, Equatable {
    /// The interface that heard the announce, and that packets to the destination go out on.
    public var interface: InterfaceID
    /// Hops to the destination, counted as the reference does: the announce's hop count plus
    /// one, so a peer behind one node is 2 hops away.
    public var hops: Int
    /// The transport node the announce came through, or the destination itself when it was
    /// heard directly (`IDX_PT_NEXT_HOP`).
    public var receivedFrom: Data
    /// When the path was learned or last confirmed.
    public var timestamp: Date
    /// When the path stops being used.
    public var expires: Date
    /// Random hashes of the announces heard for the destination, newest last, at most
    /// `PathTable.maximumRandomBlobs`.
    public var randomBlobs: [Data]
    /// When a packet last used the path, or nil when none did.
    public var lastUsed: Date?
    /// Whether the path answered recently, failed, or is untested.
    public var state: PathState
    /// The interface's connection number when the path was learned (see
    /// `InterfaceRouter.connectionNumber(of:)`). A path learned on an earlier connection may
    /// have been forgotten by a node that restarted in between.
    public var connection: Int

    /// The transport id to write into a packet that takes this path, or nil when the
    /// destination is one hop away and the packet goes out as a plain broadcast.
    public var nextHop: Data? {
        hops > 1 ? receivedFrom : nil
    }

    /// The latest emission time among the random hashes (`timebase_from_random_blobs`).
    public var timebase: UInt64 {
        randomBlobs.map(PathTable.emissionTimebase(of:)).max() ?? 0
    }
}

/// Whether a path is known to work (`Transport.STATE_*` of the reference).
public enum PathState: Sendable, Equatable {
    /// Nothing is known yet.
    case unknown
    /// A delivery over the path failed.
    case unresponsive
    /// A delivery over the path was proven.
    case responsive
}

/// What a received announce did to the path table.
public enum PathUpdate: Sendable, Equatable {
    /// No path was known: the announce created one.
    case added
    /// The announce replaced the known path.
    case replaced(previousInterface: InterfaceID, previousHops: Int, reason: PathReplacement)
    /// The known path stays.
    case kept(PathKeptReason)

    /// Whether the table now routes through the interface of the announce.
    public var changedPath: Bool {
        switch self {
        case .added, .replaced: return true
        case .kept: return false
        }
    }
}

/// Why an announce replaced a known path; each case is one branch of the reference.
public enum PathReplacement: Sendable, Equatable {
    /// A newer announce with no more hops.
    case newerEmission
    /// The known path had expired.
    case expired
    /// A newer announce, with more hops, while the known path was still valid.
    case newerEmissionMoreHops
    /// The same announce, while the known path was marked unresponsive.
    case unresponsivePath
    /// The same announce or a newer one, while the server of the known path was disconnected or
    /// had reconnected since. Not a rule of the reference (see `PathTable.routes`).
    case serverUnavailable
}

/// How one interface last heard a destination's announce: a path to fall back on when the
/// interface of the current one goes away.
public struct HeardRoute: Sendable, Equatable {
    /// Hops to the destination, counted as in `PathEntry.hops`.
    public var hops: Int
    /// The transport node the announce came through, or the destination itself.
    public var receivedFrom: Data
    /// When the announce was emitted (`PathTable.emissionTimebase(of:)`).
    public var emitted: UInt64
    /// When the announce was heard.
    public var heardAt: Date
    /// The interface's connection number when it was heard.
    public var connection: Int
}

/// Why an announce left the known path in place.
public enum PathKeptReason: Sendable, Equatable {
    /// The announce was already heard (its random hash is known).
    case alreadyHeard
    /// The announce is not newer than the known path.
    case notNewer
    /// The announce has more hops and is not newer than the valid known path.
    case moreHopsNotNewer
    /// The announce travelled more hops than allowed (`PATHFINDER_M`).
    case tooManyHops
    /// The random hash is not 10 bytes.
    case malformed
    /// The interface is not registered with the router.
    case unknownInterface
}

/// The path table: for every destination, the interface its newest usable announce came in on.
///
/// The replacement rules are those of `Transport.inbound` in the reference (RNS 1.6.2), for an
/// instance that does not do transport:
/// - a destination without a path takes the announce's path;
/// - an announce with no more hops replaces the path when its random hash is new and it was
///   emitted after every announce of the path;
/// - an announce with more hops replaces the path only when the path expired (and the random
///   hash is new), or when it was emitted later (and the random hash is new), or when it is
///   the same emission and the path was marked unresponsive.
///
/// Interface gravity (a 1.6 option that favors some interfaces) is not modelled: every TCP
/// server counts the same, so an equal announce on a second server never moves the path.
///
/// One addition to the reference: the table also remembers how every interface last heard each
/// destination (`routes`). The reference keeps one path, and drops the copies of an announce
/// that arrive on other interfaces; when the interface of that path goes away, a destination
/// that another server can reach would have no path until it announces again. The owner of the
/// table decides when to switch (`switchPath(to:through:)`).
///
/// Paths are dropped when they expire, when their interface is removed, when they were never
/// used for `unusedPathLinger` (if set), and when the table is over capacity (never-used paths
/// first, the ones expiring soonest first), as the reference does in `Transport.jobs`.
///
/// The type does no I/O and reads no clock: pass the time to every call.
public struct PathTable: Sendable, Equatable {
    /// Largest hop count of a usable path (`Transport.PATHFINDER_M`).
    public static let maximumHops = 128
    /// Random hashes kept per destination (`Transport.MAX_RANDOM_BLOBS`).
    public static let maximumRandomBlobs = 64
    /// How long a path lasts without being confirmed (`Transport.PATH_TIMEOUT`, one week).
    public static let defaultPathTimeout: TimeInterval = 60 * 60 * 24 * 7
    /// How long a never-used path lingers on an instance that does not do transport
    /// (`Transport.UNUSED_PATH_LINGER_LEAF`, 12 minutes).
    public static let referenceUnusedPathLinger: TimeInterval = 60 * 12

    /// Default largest number of paths kept: room for the 5000 peers the messenger keeps,
    /// its propagation nodes, and the other destinations a busy network
    /// announces, while keeping the memory bounded whatever the network sends.
    public static let defaultCapacity = 8192

    /// How long a path lasts without being confirmed.
    public var pathTimeout: TimeInterval
    /// How long a never-used path is kept, or nil to keep it until it expires.
    public var unusedPathLinger: TimeInterval?
    /// Largest number of paths kept.
    public let capacity: Int
    /// The paths, by destination hash.
    public private(set) var entries: [Data: PathEntry] = [:]
    /// How each interface last heard a destination, by destination hash. Announces older than
    /// the known path are not kept, so a replayed announce never becomes a route.
    public private(set) var routes: [Data: [InterfaceID: HeardRoute]] = [:]

    /// Creates an empty table.
    ///
    /// - Parameters:
    ///   - pathTimeout: Seconds a path lasts without being confirmed.
    ///   - unusedPathLinger: Seconds a never-used path is kept, or nil to keep it until it
    ///     expires. The reference uses 12 minutes on a leaf instance.
    ///   - capacity: Largest number of paths kept.
    public init(
        pathTimeout: TimeInterval = PathTable.defaultPathTimeout,
        unusedPathLinger: TimeInterval? = PathTable.referenceUnusedPathLinger,
        capacity: Int = PathTable.defaultCapacity
    ) {
        self.pathTimeout = pathTimeout
        self.unusedPathLinger = unusedPathLinger
        self.capacity = max(1, capacity)
    }

    /// Number of paths.
    public var count: Int {
        entries.count
    }

    /// The path to `destination`, unless it expired at `now`.
    public func path(to destination: Data, at now: Date) -> PathEntry? {
        guard let entry = entries[destination], now <= entry.expires else { return nil }
        return entry
    }

    /// Reads the emission time that the sender put in the last 5 bytes of an announce's
    /// random hash (`Transport.timebase_from_random_blob`); 0 when the hash is too short.
    public static func emissionTimebase(of randomBlob: Data) -> UInt64 {
        guard randomBlob.count >= Announce.randomHashLength else { return 0 }
        var value: UInt64 = 0
        let start = randomBlob.startIndex + 5
        for index in start ..< start + 5 {
            value = value << 8 | UInt64(randomBlob[index])
        }
        return value
    }

    /// Takes a valid announce of `destination` heard on `interface`.
    ///
    /// - Parameters:
    ///   - destination: The announced destination hash.
    ///   - randomHash: The announce's 10-byte random hash.
    ///   - announceHops: The hop count in the announce packet as received.
    ///   - receivedFrom: The transport id in the announce's header, or nil for a header without
    ///     one (the destination was heard directly).
    ///   - interface: The interface that received it.
    ///   - connection: The interface's current connection number.
    ///   - now: The time of reception.
    /// - Returns: What happened to the path.
    @discardableResult
    public mutating func learn(
        destination: Data,
        randomHash: Data,
        announceHops: Int,
        receivedFrom: Data?,
        on interface: InterfaceID,
        connection: Int,
        at now: Date
    ) -> PathUpdate {
        guard randomHash.count == Announce.randomHashLength else { return .kept(.malformed) }
        let hops = max(0, announceHops) + 1
        guard hops <= Self.maximumHops else { return .kept(.tooManyHops) }
        let emitted = Self.emissionTimebase(of: randomHash)
        if emitted >= entries[destination]?.timebase ?? 0 {
            routes[destination, default: [:]][interface] = HeardRoute(
                hops: hops, receivedFrom: receivedFrom ?? destination, emitted: emitted, heardAt: now, connection: connection
            )
        }

        var blobs: [Data] = []
        var replacement: PathReplacement?
        if let existing = entries[destination] {
            blobs = existing.randomBlobs
            let known = blobs.contains(randomHash)
            if hops <= existing.hops {
                guard !known, emitted > existing.timebase else {
                    return .kept(known ? .alreadyHeard : .notNewer)
                }
                replacement = .newerEmission
            } else {
                // The reference stops at the first random hash emitted no earlier than this one.
                var pathEmitted: UInt64 = 0
                for blob in blobs {
                    pathEmitted = max(pathEmitted, Self.emissionTimebase(of: blob))
                    if pathEmitted >= emitted { break }
                }
                if now >= existing.expires {
                    guard !known else { return .kept(.alreadyHeard) }
                    replacement = .expired
                } else if emitted > pathEmitted {
                    guard !known else { return .kept(.alreadyHeard) }
                    replacement = .newerEmissionMoreHops
                } else if emitted == pathEmitted, existing.state == .unresponsive {
                    replacement = .unresponsivePath
                } else {
                    return .kept(.moreHopsNotNewer)
                }
            }
        }

        if !blobs.contains(randomHash) {
            blobs.append(randomHash)
            if blobs.count > Self.maximumRandomBlobs {
                blobs.removeFirst(blobs.count - Self.maximumRandomBlobs)
            }
        }
        let previous = entries[destination]
        entries[destination] = PathEntry(
            interface: interface,
            hops: hops,
            receivedFrom: receivedFrom ?? destination,
            timestamp: now,
            expires: now.addingTimeInterval(pathTimeout),
            randomBlobs: blobs,
            lastUsed: previous?.lastUsed,
            state: .unknown,
            connection: connection
        )
        trimToCapacity(keeping: destination)
        if let previous, let replacement {
            return .replaced(previousInterface: previous.interface, previousHops: previous.hops, reason: replacement)
        }
        return .added
    }

    /// Moves the path to `destination` to the route heard on `interface`, untested. The random
    /// hashes stay, so the announces already heard are still recognised. Does nothing without
    /// a path or a route.
    public mutating func switchPath(to destination: Data, through interface: InterfaceID) {
        guard var entry = entries[destination], let route = routes[destination]?[interface] else { return }
        entry.interface = interface
        entry.hops = route.hops
        entry.receivedFrom = route.receivedFrom
        entry.timestamp = route.heardAt
        entry.expires = route.heardAt.addingTimeInterval(pathTimeout)
        entry.state = .unknown
        entry.connection = route.connection
        entries[destination] = entry
    }

    /// Notes that a packet used the path to `destination`.
    public mutating func markUsed(_ destination: Data, at now: Date) {
        entries[destination]?.lastUsed = now
    }

    /// Marks the path to `destination` as failed, so that the same announce heard on another
    /// interface may replace it (`Transport.mark_path_unresponsive`).
    public mutating func markUnresponsive(_ destination: Data) {
        entries[destination]?.state = .unresponsive
    }

    /// Confirms the path to `destination` after proven delivery: it is renewed and counts as
    /// used (`Transport.mark_path_responsive`).
    public mutating func markResponsive(_ destination: Data, at now: Date) {
        guard var entry = entries[destination] else { return }
        entry.timestamp = now
        entry.expires = now.addingTimeInterval(pathTimeout)
        entry.lastUsed = now
        entry.state = .responsive
        entries[destination] = entry
    }

    /// Makes the path to `destination` expire now (`Transport.expire_path`), so that the next
    /// announce replaces it whatever its hops.
    public mutating func expire(_ destination: Data) {
        guard var entry = entries[destination] else { return }
        entry.timestamp = .distantPast
        entry.expires = .distantPast
        entries[destination] = entry
    }

    /// Drops the path to `destination`.
    public mutating func remove(_ destination: Data) {
        entries.removeValue(forKey: destination)
    }

    /// Drops every path through `interface`, when its server is removed.
    public mutating func removePaths(through interface: InterfaceID) {
        entries = entries.filter { $0.value.interface != interface }
        routes = routes.compactMapValues { heard in
            let kept = heard.filter { $0.key != interface }
            return kept.isEmpty ? nil : kept
        }
    }

    /// Drops the paths that expired, those over the hop limit, and those never used within
    /// `unusedPathLinger`.
    public mutating func cull(at now: Date) {
        entries = entries.filter { _, entry in
            if now > entry.expires {
                return false
            }
            if entry.hops > Self.maximumHops {
                return false
            }
            if let linger = unusedPathLinger, entry.lastUsed == nil, now > entry.timestamp.addingTimeInterval(linger) {
                return false
            }
            return true
        }
        routes = routes.filter { entries[$0.key] != nil }
    }

    /// Whether `lhs` is dropped before `rhs` when the table is over capacity: never-used paths
    /// first, then those expiring soonest.
    private static func evictsBefore(_ lhs: PathEntry, _ rhs: PathEntry) -> Bool {
        let lhsUsed = lhs.lastUsed != nil
        let rhsUsed = rhs.lastUsed != nil
        if lhsUsed != rhsUsed {
            return !lhsUsed
        }
        return lhs.expires < rhs.expires
    }

    /// Drops paths over the capacity: never-used ones first, those expiring soonest first.
    ///
    /// A table one entry over (each new destination of a full table) drops its first victim
    /// found in one pass, without sorting every entry; a larger excess sorts once.
    private mutating func trimToCapacity(keeping protected: Data) {
        let excess = entries.count - capacity
        guard excess > 0 else { return }
        if excess == 1 {
            var victim: (key: Data, value: PathEntry)?
            for candidate in entries where candidate.key != protected {
                if let current = victim, !Self.evictsBefore(candidate.value, current.value) {
                    continue
                }
                victim = candidate
            }
            if let victim {
                entries.removeValue(forKey: victim.key)
                routes.removeValue(forKey: victim.key)
            }
            return
        }
        let victims = entries
            .filter { $0.key != protected }
            .sorted { Self.evictsBefore($0.value, $1.value) }
            .prefix(excess)
        for victim in victims {
            entries.removeValue(forKey: victim.key)
            routes.removeValue(forKey: victim.key)
        }
    }
}
