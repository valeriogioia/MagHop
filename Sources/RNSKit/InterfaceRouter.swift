// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Names one interface of an `InterfaceRouter`: in the app, one TCP server.
///
/// Use an identifier that stays the same across reconnections (the server's id, not a
/// connection number), so that paths and announce bookkeeping survive a reconnect.
public struct InterfaceID: Hashable, Sendable, Codable, Comparable, CustomStringConvertible, ExpressibleByStringLiteral {
    /// The identifier.
    public let rawValue: String

    /// Creates an identifier.
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// Creates an identifier from a literal, for tests.
    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    /// Decodes an identifier saved as a plain string.
    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    /// Encodes the identifier as a plain string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// The identifier.
    public var description: String {
        rawValue
    }

    /// Orders identifiers by their text.
    public static func < (lhs: InterfaceID, rhs: InterfaceID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What to do with a received packet.
public enum InboundVerdict: Sendable, Equatable {
    /// A new packet: process it.
    case accept
    /// A copy of an announce already heard, maybe on another interface. The reference lets
    /// these through so that the path table can compare interfaces; process it for paths and
    /// peers, but it is not a new announce.
    case acceptRepeatedAnnounce
    /// A copy of a packet already processed: drop it.
    case duplicate
    /// A packet that the reference drops: drop it.
    case drop(InboundDropReason)
}

/// Why a received packet is dropped.
public enum InboundDropReason: Sendable, Equatable {
    /// The interface is not registered or not online.
    case interfaceOffline
    /// The packet is in transport for another transport instance.
    case foreignTransport
    /// A PLAIN or GROUP packet that travelled more than one hop.
    case transportedPlainOrGroup
    /// An announce of a PLAIN or GROUP destination, which cannot be announced.
    case plainOrGroupAnnounce
}

/// Where an outbound packet goes.
public enum OutboundRoute: Sendable, Equatable {
    /// A known path: send on this interface, with this next hop in the header (nil for a
    /// plain broadcast header).
    case path(InterfaceID, hops: Int, nextHop: Data?)
    /// No usable path: the interfaces that are online. For announces and path requests this
    /// is the right answer; for data and link requests, ask for a path first.
    case unknown([InterfaceID])

    /// The interfaces the packet goes out on.
    public var interfaces: [InterfaceID] {
        switch self {
        case .path(let interface, _, _): return [interface]
        case .unknown(let interfaces): return interfaces
        }
    }
}

/// Which interfaces may carry our announce now, and when the others may.
public struct AnnouncePlan: Sendable, Equatable {
    /// Interfaces to send the announce on now. The plan was recorded for them.
    public var send: [InterfaceID]
    /// Interfaces whose node would rate-block the announce, with the earliest time it accepts one.
    public var deferred: [InterfaceID: Date]
}

/// Transport bookkeeping for several interfaces used at the same time, as other LXMF clients use
/// several Reticulum interfaces: no networking, only decisions.
///
/// It is modelled on `RNS/Transport.py` (RNS 1.6.2) for an instance that does not do transport:
/// - `filter(_:on:at:)`: the duplicate filter (`Transport.packet_filter` and the packet
///   hashlist), so a packet heard through two servers is processed once;
/// - `learnPath(...)`: the path table, one interface per destination, with the reference's
///   replacement rules (see `PathTable`);
/// - `route(to:at:)`: the interface of the path, or every online interface when the path is
///   unknown, as `Transport.outbound` broadcasts packets without a path;
/// - `takeAnnounce(for:on:at:)`: our announces, kept under each node's announce rate limit
///   (about 6 per hour per destination, see `AnnounceRateTable`);
/// - `takePathRequest(for:at:)`: path requests on every online interface, at most one per
///   interface every `minimumPathRequestInterval` (`Transport.PATH_REQUEST_MI`);
/// - `noteHeard` bookkeeping, for the destinations heard through each interface.
///
/// Links are not routed here: a link is bound to the interface that carried its proof, and
/// every packet of the link uses that interface (`Link.attached_interface`).
///
/// One deliberate difference: the reference transmits on a path's interface even while it is
/// offline; here a path whose interface is offline is not used, and the packet goes to the
/// online interfaces as for an unknown path.
///
/// The type does no I/O and reads no clock: pass the time to every call.
public struct InterfaceRouter: Sendable {
    /// Tunable values; the defaults are those of the reference where it has one.
    public struct Configuration: Sendable, Equatable {
        /// Largest number of packet hashes remembered by the duplicate filter.
        public var filterCapacity: Int
        /// Age after which the duplicate filter rotates, or nil to rotate by size only.
        public var filterGenerationLifetime: TimeInterval?
        /// How long a path lasts without being confirmed.
        public var pathTimeout: TimeInterval
        /// How long a never-used path is kept, or nil to keep it until it expires. The
        /// reference uses 12 minutes on a leaf instance; the messenger keeps paths until they
        /// expire, since it remembers its peers across launches anyway.
        public var unusedPathLinger: TimeInterval?
        /// Largest number of paths kept.
        public var pathCapacity: Int
        /// The announce rate limit assumed for every node.
        public var announceRateLimit: AnnounceRateLimit
        /// Shortest time between two path requests for one destination on one interface.
        public var minimumPathRequestInterval: TimeInterval
        /// Largest number of destinations whose announces are remembered per interface.
        public var heardCapacityPerInterface: Int

        /// Creates a configuration.
        public init(
            filterCapacity: Int = PacketHashFilter.defaultCapacity,
            filterGenerationLifetime: TimeInterval? = PacketHashFilter.defaultGenerationLifetime,
            pathTimeout: TimeInterval = PathTable.defaultPathTimeout,
            unusedPathLinger: TimeInterval? = PathTable.referenceUnusedPathLinger,
            pathCapacity: Int = PathTable.defaultCapacity,
            announceRateLimit: AnnounceRateLimit = .reference,
            minimumPathRequestInterval: TimeInterval = 20,
            heardCapacityPerInterface: Int = PathTable.defaultCapacity
        ) {
            self.filterCapacity = filterCapacity
            self.filterGenerationLifetime = filterGenerationLifetime
            self.pathTimeout = pathTimeout
            self.unusedPathLinger = unusedPathLinger
            self.pathCapacity = pathCapacity
            self.announceRateLimit = announceRateLimit
            self.minimumPathRequestInterval = minimumPathRequestInterval
            self.heardCapacityPerInterface = heardCapacityPerInterface
        }

        /// The values of the reference for a leaf instance.
        public static let reference = Configuration()

        /// The values for the messenger app: the reference's, except that paths are kept until
        /// they expire instead of 12 minutes when never used.
        public static let messenger = Configuration(unusedPathLinger: nil)
    }

    /// One interface as the router knows it.
    private struct InterfaceState: Sendable {
        /// Whether the interface is connected.
        var online: Bool
        /// Number of the current or latest connection, starting at 1; 0 before the first.
        var connection: Int
        /// When the order of registration places this interface.
        let order: Int
    }

    /// The values in use.
    public let configuration: Configuration
    /// Our transport id, written into our path requests; a packet in transport for any other
    /// id is dropped. Nil to skip that check.
    public let localTransportID: Data?

    /// The duplicate filter.
    public private(set) var packetFilter: PacketHashFilter
    /// The path table.
    public private(set) var paths: PathTable
    /// Our copy of each node's announce rate table. Settable so that it can be restored.
    public var announceRates: AnnounceRateTable

    private var interfaceStates: [InterfaceID: InterfaceState] = [:]
    private var registrations = 0
    /// When each destination's announce was last heard, per interface.
    private var heard: [InterfaceID: [Data: Date]] = [:]
    /// When a path request was last sent, per destination and interface.
    private var pathRequests: [Data: [InterfaceID: Date]] = [:]

    /// Creates a router with no interface.
    public init(configuration: Configuration = .messenger, localTransportID: Data? = nil) {
        self.configuration = configuration
        self.localTransportID = localTransportID
        packetFilter = PacketHashFilter(capacity: configuration.filterCapacity, generationLifetime: configuration.filterGenerationLifetime)
        paths = PathTable(
            pathTimeout: configuration.pathTimeout,
            unusedPathLinger: configuration.unusedPathLinger,
            capacity: configuration.pathCapacity
        )
        announceRates = AnnounceRateTable(limit: configuration.announceRateLimit)
    }

    // MARK: - Interfaces

    /// Registers an interface, offline. Registering it again changes nothing.
    public mutating func addInterface(_ interface: InterfaceID) {
        guard interfaceStates[interface] == nil else { return }
        registrations += 1
        interfaceStates[interface] = InterfaceState(online: false, connection: 0, order: registrations)
    }

    /// Forgets an interface, its paths, and what was heard and announced on it, when its
    /// server is removed. (The reference drops the paths of a detached interface.)
    public mutating func removeInterface(_ interface: InterfaceID) {
        interfaceStates.removeValue(forKey: interface)
        movePaths(awayFrom: interface)
        paths.removePaths(through: interface)
        announceRates.removeInterface(interface)
        heard.removeValue(forKey: interface)
        for destination in pathRequests.keys {
            pathRequests[destination]?.removeValue(forKey: interface)
        }
        pathRequests = pathRequests.filter { !$0.value.isEmpty }
    }

    /// Marks an interface connected, registering it if needed, and starts a new connection
    /// number for it. Returns that number.
    @discardableResult
    public mutating func interfaceConnected(_ interface: InterfaceID) -> Int {
        addInterface(interface)
        interfaceStates[interface]?.online = true
        interfaceStates[interface]?.connection += 1
        // Path requests sent on the previous connection may have died with it.
        for destination in pathRequests.keys {
            pathRequests[destination]?.removeValue(forKey: interface)
        }
        pathRequests = pathRequests.filter { !$0.value.isEmpty }
        return interfaceStates[interface]?.connection ?? 0
    }

    /// Marks an interface disconnected. Its paths move to the other online interfaces that heard
    /// the same destinations; the rest stay, for when it reconnects.
    public mutating func interfaceDisconnected(_ interface: InterfaceID) {
        interfaceStates[interface]?.online = false
        movePaths(awayFrom: interface)
    }

    /// Moves every path through `interface` to the best other interface that can carry it.
    private mutating func movePaths(awayFrom interface: InterfaceID) {
        for (destination, entry) in paths.entries where entry.interface == interface {
            if let other = bestRoute(to: destination, except: interface) {
                paths.switchPath(to: destination, through: other)
            }
        }
    }

    /// The online interface, other than `excluded`, that heard `destination` on its current
    /// connection: the latest announce first, then the fewest hops, then registration order.
    private func bestRoute(to destination: Data, except excluded: InterfaceID) -> InterfaceID? {
        guard let routes = paths.routes[destination] else { return nil }
        return routes
            .filter { $0.key != excluded && isOnline($0.key) && $0.value.connection == connectionNumber(of: $0.key) }
            .min { lhs, rhs in
                if lhs.value.emitted != rhs.value.emitted { return lhs.value.emitted > rhs.value.emitted }
                if lhs.value.hops != rhs.value.hops { return lhs.value.hops < rhs.value.hops }
                return (interfaceStates[lhs.key]?.order ?? 0) < (interfaceStates[rhs.key]?.order ?? 0)
            }?.key
    }

    /// Whether another online interface than the one of its path heard `destination` on its current
    /// connection, so that `markPathUnresponsive` would move the path there.
    public func hasOtherRoute(to destination: Data) -> Bool {
        otherRoute(to: destination) != nil
    }

    /// The interface to which `markPathUnresponsive` would move the path to `destination`, or nil.
    public func otherRoute(to destination: Data) -> InterfaceID? {
        guard let entry = paths.entries[destination] else { return nil }
        return bestRoute(to: destination, except: entry.interface)
    }

    /// Whether a route was heard on the present connection of an interface that is online.
    public func isCurrent(_ route: HeardRoute, on interface: InterfaceID) -> Bool {
        isOnline(interface) && route.connection == connectionNumber(of: interface)
    }

    /// The registered interfaces, in registration order.
    public var interfaces: [InterfaceID] {
        interfaceStates.sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    /// The connected interfaces, in registration order.
    public var onlineInterfaces: [InterfaceID] {
        interfaceStates.filter(\.value.online).sorted { $0.value.order < $1.value.order }.map(\.key)
    }

    /// Whether an interface is registered and connected.
    public func isOnline(_ interface: InterfaceID) -> Bool {
        interfaceStates[interface]?.online ?? false
    }

    /// The current or latest connection number of an interface; 0 before its first connection.
    public func connectionNumber(of interface: InterfaceID) -> Int {
        interfaceStates[interface]?.connection ?? 0
    }

    // MARK: - Inbound

    /// Decides whether a packet received on `interface` is new, and remembers it.
    ///
    /// Follows `Transport.packet_filter` of the reference, then the rule of `Transport.inbound`
    /// that remembers every hash except a link request proof's.
    public mutating func filter(_ packet: Packet, on interface: InterfaceID, at now: Date) -> InboundVerdict {
        guard isOnline(interface) else { return .drop(.interfaceOffline) }
        if let transportID = packet.transportID, packet.packetType != .announce,
           let localTransportID, transportID != localTransportID {
            return .drop(.foreignTransport)
        }
        let hash = LinkPacket.packetHash(of: packet)
        let alwaysAccepted = Self.contextsNeverFiltered.contains(packet.context) && packet.packetType != .announce
        var verdict: InboundVerdict?
        if alwaysAccepted {
            verdict = .accept
        } else if packet.destinationType == .plain || packet.destinationType == .group {
            if packet.packetType == .announce {
                return .drop(.plainOrGroupAnnounce)
            }
            if packet.hops > 1 {
                return .drop(.transportedPlainOrGroup)
            }
            verdict = .accept
        }
        if verdict == nil {
            if !packetFilter.contains(hash) {
                verdict = .accept
            } else if packet.packetType == .announce, packet.destinationType == .single {
                verdict = .acceptRepeatedAnnounce
            } else {
                return .duplicate
            }
        }
        let isLinkRequestProof = packet.packetType == .proof && packet.context == LinkPacket.Context.linkRequestProof
        if !isLinkRequestProof {
            packetFilter.insert(hash, at: now)
        }
        return verdict ?? .accept
    }

    /// Contexts that the reference never filters (`KEEPALIVE`, `RESOURCE_REQ`, `RESOURCE_PRF`,
    /// `RESOURCE`, `CACHE_REQUEST`, `CHANNEL`): they belong to links, which are bound to one
    /// interface, and may legitimately repeat.
    static let contextsNeverFiltered: Set<UInt8> = [
        LinkPacket.Context.keepalive,
        LinkPacket.Context.resourceRequest,
        LinkPacket.Context.resourceProof,
        LinkPacket.Context.resource,
        LinkPacket.Context.cacheRequest,
        LinkPacket.Context.channel,
    ]

    /// Takes a valid announce (signature and destination checked by the caller) heard on
    /// `interface`: notes that the destination was heard there and updates its path.
    ///
    /// - Parameters:
    ///   - packet: The announce packet as received.
    ///   - announce: The parsed announce of the same packet.
    ///   - interface: The interface that received it.
    ///   - now: The time of reception.
    @discardableResult
    public mutating func learnPath(from packet: Packet, announce: Announce, on interface: InterfaceID, at now: Date) -> PathUpdate {
        learnPath(
            destination: announce.destinationHash,
            randomHash: announce.randomHash,
            announceHops: packet.hops,
            receivedFrom: packet.transportID,
            on: interface,
            at: now
        )
    }

    /// Takes a valid announce of `destination` heard on `interface` (see `PathTable.learn`).
    ///
    /// When the known path cannot be used (its interface is offline, or reconnected since), an
    /// announce no older than it replaces it even if already heard: a node answers a path
    /// request with the destination's last announce, which is often the one we know.
    @discardableResult
    public mutating func learnPath(
        destination: Data,
        randomHash: Data,
        announceHops: Int,
        receivedFrom: Data?,
        on interface: InterfaceID,
        at now: Date
    ) -> PathUpdate {
        guard interfaceStates[interface] != nil else { return .kept(.unknownInterface) }
        noteHeard(destination, on: interface, at: now)
        let connection = connectionNumber(of: interface)
        let previous = paths.entries[destination]
        let update = paths.learn(
            destination: destination,
            randomHash: randomHash,
            announceHops: announceHops,
            receivedFrom: receivedFrom,
            on: interface,
            connection: connection,
            at: now
        )
        guard !update.changedPath, let previous, isOnline(interface),
              !isOnline(previous.interface) || previous.connection != connectionNumber(of: previous.interface),
              randomHash.count == Announce.randomHashLength, max(0, announceHops) < PathTable.maximumHops,
              PathTable.emissionTimebase(of: randomHash) >= previous.timebase else { return update }
        paths.switchPath(to: destination, through: interface)
        return .replaced(previousInterface: previous.interface, previousHops: previous.hops, reason: .serverUnavailable)
    }

    /// Notes that an announce of `destination` was heard on `interface`, whatever it did to
    /// the path.
    public mutating func noteHeard(_ destination: Data, on interface: InterfaceID, at now: Date) {
        var table = heard[interface] ?? [:]
        if table[destination] == nil, table.count >= max(1, configuration.heardCapacityPerInterface),
           let oldest = table.min(by: { $0.value < $1.value })?.key {
            table.removeValue(forKey: oldest)
        }
        table[destination] = max(now, table[destination] ?? .distantPast)
        heard[interface] = table
    }

    /// The destinations whose announce was heard on `interface` at or after `since`, most
    /// recent first.
    public func destinations(heardOn interface: InterfaceID, since: Date) -> [Data] {
        (heard[interface] ?? [:])
            .filter { $0.value >= since }
            .sorted { $0.value > $1.value }
            .map(\.key)
    }

    /// When an announce was last heard on `interface`, if any.
    public func lastAnnounceHeard(on interface: InterfaceID) -> Date? {
        heard[interface]?.values.max()
    }

    /// When an announce of `destination` was last heard on `interface`, if any.
    public func lastHeard(_ destination: Data, on interface: InterfaceID) -> Date? {
        heard[interface]?[destination]
    }

    // MARK: - Outbound

    /// Where a packet to `destination` goes: the path's interface when it is known and online,
    /// every online interface otherwise. Using a path marks it used.
    public mutating func route(to destination: Data, at now: Date) -> OutboundRoute {
        if let entry = paths.path(to: destination, at: now), isOnline(entry.interface) {
            paths.markUsed(destination, at: now)
            return .path(entry.interface, hops: entry.hops, nextHop: entry.nextHop)
        }
        return .unknown(onlineInterfaces)
    }

    /// The path to `destination`, if one is known and not expired, without marking it used.
    public func path(to destination: Data, at now: Date) -> PathEntry? {
        paths.path(to: destination, at: now)
    }

    /// Whether the path to `destination` was learned on the current connection of its
    /// interface. A path from an earlier connection may have been forgotten by a node that
    /// restarted in between; refresh it with a path request.
    public func hasFreshPath(to destination: Data, at now: Date) -> Bool {
        guard let entry = paths.path(to: destination, at: now), isOnline(entry.interface) else { return false }
        return entry.connection == connectionNumber(of: entry.interface)
    }

    /// Marks the path to `destination` as failed (`Transport.mark_path_unresponsive`), and moves
    /// it to another online interface that heard the destination, if any: the next attempt goes
    /// through a different server.
    public mutating func markPathUnresponsive(_ destination: Data) {
        paths.markUnresponsive(destination)
        if let entry = paths.entries[destination], let other = bestRoute(to: destination, except: entry.interface) {
            paths.switchPath(to: destination, through: other)
        }
    }

    /// Confirms the path to `destination` after proven delivery (`Transport.mark_path_responsive`).
    public mutating func markPathResponsive(_ destination: Data, at now: Date) {
        paths.markResponsive(destination, at: now)
    }

    /// Discards one path and its remembered announce hashes. Use this when a new
    /// connection must be able to learn the same signed announce through a different hop.
    package mutating func removePath(to destination: Data) {
        paths.remove(destination)
    }

    /// Makes the path to `destination` expire now (`Transport.expire_path`).
    public mutating func expirePath(_ destination: Data) {
        paths.expire(destination)
    }

    /// The online interfaces that may carry a path request for `destination` now: those where
    /// none was sent for it within `minimumPathRequestInterval`. Records the request on them.
    /// The reference sends a path request without an attached interface on every interface.
    public mutating func takePathRequest(for destination: Data, at now: Date) -> [InterfaceID] {
        var sent = pathRequests[destination] ?? [:]
        let due = onlineInterfaces.filter { interface in
            guard let last = sent[interface] else { return true }
            return now.timeIntervalSince(last) >= configuration.minimumPathRequestInterval || now < last
        }
        for interface in due {
            sent[interface] = now
        }
        pathRequests[destination] = sent.isEmpty ? nil : sent
        return due
    }

    /// The pseudo-interface of the announce rate record shared by every server (see
    /// `takeAnnounce`).
    public static let sharedAnnounceInterface = InterfaceID("announces on any server")

    /// Which online interfaces may carry an announce of our `destination` now, without the
    /// node behind them blocking it for its rate. Records the announce on those interfaces.
    ///
    /// - Parameters:
    ///   - destination: Our destination hash.
    ///   - interfaces: The interfaces to consider, or nil for every online interface (for
    ///     example only the one that just connected).
    ///   - now: The time of sending.
    public mutating func takeAnnounce(for destination: Data, on interfaces: [InterfaceID]? = nil, at now: Date) -> AnnouncePlan {
        let candidates = (interfaces ?? onlineInterfaces).filter { isOnline($0) }
        var plan = AnnouncePlan(send: [], deferred: [:])
        // Servers on the same backbone hear each announce through every node, and each node
        // counts it once per destination: the shared record keeps the total within one node's
        // limit, whatever the number of servers.
        let shared = Self.sharedAnnounceInterface
        guard candidates.isEmpty || announceRates.allows(destination, on: shared, at: now) else {
            let next = announceRates.nextAllowed(destination, on: shared, after: now)
            for interface in candidates {
                plan.deferred[interface] = max(next, announceRates.nextAllowed(destination, on: interface, after: now))
            }
            return plan
        }
        defer {
            if !plan.send.isEmpty {
                announceRates.recordAnnounce(destination, on: shared, at: now)
            }
        }
        for interface in candidates {
            if announceRates.allows(destination, on: interface, at: now) {
                announceRates.recordAnnounce(destination, on: interface, at: now)
                plan.send.append(interface)
            } else {
                plan.deferred[interface] = announceRates.nextAllowed(destination, on: interface, after: now)
            }
        }
        return plan
    }

    // MARK: - Housekeeping

    /// Drops expired paths, stale path request records, and old announce rate records.
    /// Call it about once a minute.
    public mutating func cull(at now: Date) {
        paths.cull(at: now)
        packetFilter.rotateIfNeeded(at: now)
        announceRates.cull(at: now)
        let interval = configuration.minimumPathRequestInterval
        pathRequests = pathRequests.compactMapValues { sent in
            let kept = sent.filter { now.timeIntervalSince($0.value) < interval && now >= $0.value }
            return kept.isEmpty ? nil : kept
        }
    }
}
