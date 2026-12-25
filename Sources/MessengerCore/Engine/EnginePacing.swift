// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine needs to remember across launches to stay gentle with the servers: when it
/// last announced the identity on each server, which propagation nodes are backing off after
/// failures, and when it last checked for messages by itself.
///
/// The engine never touches storage: it reports this state with `MessengerEvent.pacing` and
/// takes it back with `PacingPersisting.restorePacing(_:)`. The app keeps it with the
/// identity's data, so it goes away with the identity.
public struct EnginePacing: Codable, Equatable, Sendable {
    /// The failures in a row of one propagation node, which set its back-off.
    public struct RelayBackoff: Codable, Equatable, Sendable {
        /// The node's `lxmf.propagation` destination hash.
        public var node: Data
        /// Failed deposits or checks since the node last answered.
        public var failures: Int
        /// When the latest failure happened.
        public var lastFailure: Date

        /// Creates a record.
        public init(node: Data, failures: Int, lastFailure: Date) {
            self.node = node
            self.failures = failures
            self.lastFailure = lastFailure
        }
    }

    /// The short sessions on one host, as a Python backbone counts them for our address.
    public struct ShortSessions: Codable, Equatable, Sendable {
        /// Sessions shorter than `EngineConfiguration.minimumSessionDuration` since the count
        /// last expired.
        public var count: Int
        /// When the latest one ended.
        public var last: Date

        /// Creates a record.
        public init(count: Int, last: Date) {
            self.count = count
            self.last = last
        }
    }

    /// How fast a contact answered on one route: it decides how often a text or a link request
    /// without an answer is repeated there (`EngineCore+Repeats`).
    public struct AnswerTime: Codable, Equatable, Sendable {
        /// The contact's `lxmf.delivery` destination hash.
        public var destination: Data
        /// The server the route goes through, by `key(for:)`.
        public var server: String
        /// Hops to the contact.
        public var hops: Int
        /// Seconds from a packet to its proof, the fastest lately, rounded up to a fifth.
        public var seconds: Double

        /// Creates a record.
        public init(destination: Data, server: String, hops: Int, seconds: Double) {
            self.destination = destination
            self.server = server
            self.hops = hops
            self.seconds = seconds
        }
    }

    /// How fast files to and from a contact travelled on one route (`TransferRates`).
    public struct TransferRate: Codable, Equatable, Sendable {
        /// The contact's `lxmf.delivery` destination hash.
        public var destination: Data
        /// The server the route goes through, by `key(for:)`.
        public var server: String
        /// Hops to the contact.
        public var hops: Int
        /// Bytes per second of files sent; nil when none was measured.
        public var sent: Int?
        /// The day of the latest file sent, as days since 1970.
        public var sentDay: Int?
        /// Bytes per second of files received; nil when none was measured.
        public var received: Int?
        /// The day of the latest file received.
        public var receivedDay: Int?
        /// The day a file first tried the route without a measured speed.
        public var triedDay: Int?

        /// Creates a record.
        public init(
            destination: Data, server: String, hops: Int, sent: Int? = nil, sentDay: Int? = nil, received: Int? = nil,
            receivedDay: Int? = nil, triedDay: Int? = nil
        ) {
            self.destination = destination
            self.server = server
            self.hops = hops
            self.sent = sent
            self.sentDay = sentDay
            self.received = received
            self.receivedDay = receivedDay
            self.triedDay = triedDay
        }

        /// The latest day in the record.
        var latestDay: Int { max(sentDay ?? .min, receivedDay ?? .min, triedDay ?? .min) }
    }

    /// The identity's `lxmf.delivery` destination hash: state of another identity is ignored.
    public var identity: Data
    /// When the engine last sent the identity's announce on each server, by `key(for:)` of the
    /// server's address.
    public var announces: [String: Date]
    /// When the engine last sent each server its path as a path response, by `key(for:)`: that
    /// server then leads to us itself, whatever announce came through another one before.
    public var pathResponses: [String: Date]
    /// The emission time in our latest ordinary announce, which can be earlier than the times in
    /// `announces` (one announce may go to several servers) or later (the clock went back). Nil
    /// when it is not known.
    public var announceEmission: Date?
    /// The emission time in the latest path response at a connect that was given a time of its
    /// own, as with a single server in the list; nil when none was.
    public var pathEmission: Date?
    /// Propagation nodes backing off after failures.
    public var relayBackoffs: [RelayBackoff]
    /// When the engine last started a check for messages by itself.
    public var lastAutomaticInboxCheck: Date?
    /// Short sessions per host, by `hostKey(for:)`, and per server IP address
    /// (`TCPClientInterface.remoteAddress`): a backbone counts them per address.
    public var shortSessions: [String: ShortSessions]
    /// The IP address each host (by `hostKey(for:)`) last resolved to, so that a pause of the
    /// address also holds back the host before it connects.
    public var hostAddresses: [String: String]
    /// Our copy of the announce rate records of the nodes (see `InterfaceRouter.takeAnnounce`):
    /// the nodes remember our announces across our relaunches. Nil when none was saved.
    public var announceRates: AnnounceRateTable?
    /// Whether an inbox check was interrupted (link or connection lost, app suspended, engine
    /// stopped) with messages left to download or not listed yet: the next connect resumes it
    /// at once instead of waiting for `EngineConfiguration.automaticSyncInterval`.
    public var inboxResumeWanted: Bool
    /// Transient IDs of the messages downloaded from propagation nodes, most recent first, at
    /// most `maximumDownloadedTransientIDs`: after a relaunch they are not asked for again,
    /// and they are reported as `haves` so that a node still holding them deletes them.
    public var downloadedTransientIDs: [Data]
    /// How fast the contacts answered lately, at most `maximumAnswerTimes`.
    public var answerTimes: [AnswerTime]
    /// Until when the links through a server use small packets, because large ones were lost there,
    /// by address (`key(for:)`), at most `maximumSmallPacketServers`.
    public var smallPacketServers: [String: Date]
    /// The speed of files by contact and route, at most `maximumTransferRates`.
    public var transferRates: [TransferRate]

    /// Creates the state.
    public init(
        identity: Data,
        announces: [String: Date] = [:],
        pathResponses: [String: Date] = [:],
        announceEmission: Date? = nil,
        pathEmission: Date? = nil,
        relayBackoffs: [RelayBackoff] = [],
        lastAutomaticInboxCheck: Date? = nil,
        shortSessions: [String: ShortSessions] = [:],
        hostAddresses: [String: String] = [:],
        announceRates: AnnounceRateTable? = nil,
        inboxResumeWanted: Bool = false,
        downloadedTransientIDs: [Data] = [],
        answerTimes: [AnswerTime] = [],
        smallPacketServers: [String: Date] = [:],
        transferRates: [TransferRate] = []
    ) {
        self.identity = identity
        self.announces = announces
        self.pathResponses = pathResponses
        self.announceEmission = announceEmission
        self.pathEmission = pathEmission
        self.relayBackoffs = relayBackoffs
        self.lastAutomaticInboxCheck = lastAutomaticInboxCheck
        self.shortSessions = shortSessions
        self.hostAddresses = hostAddresses
        self.announceRates = announceRates
        self.inboxResumeWanted = inboxResumeWanted
        self.downloadedTransientIDs = downloadedTransientIDs
        self.answerTimes = answerTimes
        self.smallPacketServers = smallPacketServers
        self.transferRates = transferRates
    }

    private enum CodingKeys: String, CodingKey {
        case identity, announces, relayBackoffs, lastAutomaticInboxCheck, shortSessions, hostAddresses, announceRates
        case inboxResumeWanted, downloadedTransientIDs, pathResponses, announceEmission, pathEmission, answerTimes
        /// Not `smallPacketServers`, the key of the test versions before 0.3.0: they also wrote servers whose
        /// packets only a suspension or a lost network had cost, and nothing tells these apart.
        case smallPacketServers = "serversLosingLargePackets"
        case transferRates
    }

    /// Decodes the state; files written before `shortSessions`, `hostAddresses`,
    /// `announceRates`, `inboxResumeWanted`, `downloadedTransientIDs`, `pathResponses`,
    /// `announceEmission`, `pathEmission`, `answerTimes`, `smallPacketServers`, or `transferRates`
    /// existed have none. The last two are dropped when they cannot be read: they only save time,
    /// and must not cost the rest.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identity = try container.decode(Data.self, forKey: .identity)
        announces = try container.decode([String: Date].self, forKey: .announces)
        relayBackoffs = try container.decode([RelayBackoff].self, forKey: .relayBackoffs)
        lastAutomaticInboxCheck = try container.decodeIfPresent(Date.self, forKey: .lastAutomaticInboxCheck)
        shortSessions = try container.decodeIfPresent([String: ShortSessions].self, forKey: .shortSessions) ?? [:]
        hostAddresses = try container.decodeIfPresent([String: String].self, forKey: .hostAddresses) ?? [:]
        announceRates = try container.decodeIfPresent(AnnounceRateTable.self, forKey: .announceRates)
        inboxResumeWanted = try container.decodeIfPresent(Bool.self, forKey: .inboxResumeWanted) ?? false
        downloadedTransientIDs = try container.decodeIfPresent([Data].self, forKey: .downloadedTransientIDs) ?? []
        pathResponses = try container.decodeIfPresent([String: Date].self, forKey: .pathResponses) ?? [:]
        announceEmission = try container.decodeIfPresent(Date.self, forKey: .announceEmission)
        pathEmission = try container.decodeIfPresent(Date.self, forKey: .pathEmission)
        answerTimes = try container.decodeIfPresent([AnswerTime].self, forKey: .answerTimes) ?? []
        smallPacketServers = (try? container.decodeIfPresent([String: Date].self, forKey: .smallPacketServers)) ?? [:]
        transferRates = (try? container.decodeIfPresent([TransferRate].self, forKey: .transferRates)) ?? []
    }

    /// The key of a server's host in `shortSessions`: a backbone blocks an address on every
    /// port it listens on, so the count is per host, in lowercase.
    public static func hostKey(for endpoint: NodeEndpoint) -> String {
        endpoint.host.lowercased()
    }

    /// The latest announce of the identity on any server; nil when it never announced.
    public var lastAnnounce: Date? {
        announces.values.max()
    }

    /// The key of a server's address in `announces`: the host in lowercase and the port.
    public static func key(for endpoint: NodeEndpoint) -> String {
        "\(endpoint.host.lowercased()):\(endpoint.port)"
    }

    /// Most servers kept in `announces` and in `pathResponses`; the oldest are dropped first.
    static let maximumAnnounceRecords = 32
    /// Most propagation nodes kept in `relayBackoffs`; the oldest failures are dropped first.
    static let maximumRelayRecords = 64
    /// Most hosts kept in `shortSessions`; the oldest are dropped first.
    static let maximumShortSessionRecords = 32
    /// Most hosts kept in `hostAddresses`.
    static let maximumHostAddresses = 32
    /// Most records kept in `answerTimes`; those of the contacts that answered longest ago are
    /// dropped first.
    static let maximumAnswerTimes = 64
    /// The longest answer taken back from a file, in seconds.
    static let maximumAnswerSeconds: Double = 3600
    /// Most servers kept in `smallPacketServers`; those that end first are dropped first.
    static let maximumSmallPacketServers = 32
    /// Most records kept in `transferRates`; the oldest are dropped first.
    static let maximumTransferRates = 128
    /// Most transient IDs kept in `downloadedTransientIDs`. 2048 IDs are 64 KB of hashes
    /// (about 90 KB in the JSON file), small enough to save after every batch, and cover a
    /// backlog far larger than a node keeps for one recipient between checks; the engine
    /// remembers more (8192) while it runs.
    public static let maximumDownloadedTransientIDs = 2048
}
