// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A set that remembers the most recent `capacity` elements, forgetting the
/// oldest first. Used to drop duplicates without growing forever.
struct BoundedRecentSet<Element: Hashable & Sendable>: Sendable {
    /// Most elements remembered.
    let capacity: Int
    private var members: Set<Element> = []
    private var order: [Element] = []

    /// Creates an empty set that keeps at most `capacity` elements.
    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    /// Whether `element` is remembered.
    func contains(_ element: Element) -> Bool {
        members.contains(element)
    }

    /// Remembers `element`. Returns false when it was already remembered.
    @discardableResult
    mutating func insert(_ element: Element) -> Bool {
        guard members.insert(element).inserted else { return false }
        order.append(element)
        if order.count > capacity {
            let overflow = order.count - capacity
            for old in order.prefix(overflow) {
                members.remove(old)
            }
            order.removeFirst(overflow)
        }
        return true
    }

    /// The elements remembered, most recent first.
    var recentFirst: [Element] {
        order.reversed()
    }

    /// The `count` most recent elements, most recent first.
    func mostRecent(_ count: Int) -> [Element] {
        Array(order.suffix(max(0, count)).reversed())
    }
}

/// Delays between reconnect attempts: `initial` seconds times each step of `schedule` in turn
/// (1, 2, 5, 10, 30, 60 ... by default), up to `maximum`, each with a random jitter.
struct ReconnectBackoff: Sendable {
    /// The default steps, as multiples of `initial` (see `EngineConfiguration.reconnectSchedule`).
    static let defaultSchedule: [Double] = [1, 2, 5, 10, 30, 60, 120, 300]

    /// First delay, in seconds.
    let initial: TimeInterval
    /// Longest delay before jitter, in seconds.
    let maximum: TimeInterval
    /// Relative jitter, for example 0.2 for plus or minus 20 %.
    let jitter: Double
    /// The delays after failures in a row, as multiples of `initial`; the last one repeats.
    let schedule: [Double]
    /// Number of delays handed out since the last reset.
    private(set) var attempt = 0

    /// Creates a backoff from the engine configuration. Steps that are not finite and positive
    /// are dropped; with none left, `defaultSchedule` is used.
    init(initial: TimeInterval, maximum: TimeInterval, jitter: Double, schedule: [Double] = ReconnectBackoff.defaultSchedule) {
        self.initial = initial.isFinite ? max(0, initial) : 1
        self.maximum = maximum.isFinite ? max(self.initial, maximum) : 60
        self.jitter = jitter.isFinite ? min(max(0, jitter), 1) : 0
        let steps = schedule.prefix(64).filter { $0.isFinite && $0 > 0 }
        self.schedule = steps.isEmpty ? Self.defaultSchedule : Array(steps)
    }

    /// The delay before attempt number `attempt`, without jitter.
    ///
    /// - Parameter ceiling: A longer maximum to use instead of `maximum`, for a server that
    ///   keeps closing connections; nil for `maximum`.
    func baseDelay(forAttempt attempt: Int, ceiling: TimeInterval? = nil) -> TimeInterval {
        let step = schedule[min(max(0, attempt), schedule.count - 1)]
        let limit = ceiling.map { $0.isFinite ? max(maximum, $0) : maximum } ?? maximum
        return min(limit, initial * step)
    }

    /// Returns the next delay, with jitter, and counts the attempt.
    ///
    /// - Parameters:
    ///   - random: A number in `0...1` that picks the jitter; random when nil.
    ///   - ceiling: A longer maximum to use instead of `maximum`; nil for `maximum`.
    mutating func nextDelay(random: Double? = nil, ceiling: TimeInterval? = nil) -> TimeInterval {
        let base = baseDelay(forAttempt: attempt, ceiling: ceiling)
        attempt += 1
        let unit = min(max(random ?? Double.random(in: 0 ... 1), 0), 1)
        return max(0, base * (1 + jitter * (unit * 2 - 1)))
    }

    /// Starts again from the first delay, after a stable connection.
    mutating func reset() {
        attempt = 0
    }
}

/// How long a server waits after the system refused the connection for want of local network access.
///
/// Such an attempt never leaves the device, and waiting does not help: only the user can turn the
/// access on. The normal waits go on for the first `scheduledAttempts`, about two minutes, since the
/// system reports the same refusal while its question is still on screen. From then on the server is
/// left alone until something asks for one attempt: the app comes back, for example from the system's
/// settings, the network changes, or the user tries again.
struct LocalNetworkDenialWait: Sendable {
    /// How many refusals in a row keep the normal wait.
    static let scheduledAttempts = 6
    /// The wait after that, in seconds: a day, far beyond any return to the app.
    static let hold: TimeInterval = 24 * 60 * 60

    /// The refusals in a row.
    private(set) var count = 0

    /// Whether the server is left alone now.
    var isHolding: Bool { count > Self.scheduledAttempts }

    /// Counts how an attempt ended and returns the wait before the next one.
    ///
    /// - Parameters:
    ///   - reason: Why the attempt ended.
    ///   - scheduled: The wait of the normal schedule.
    mutating func delay(after reason: String, scheduled: TimeInterval) -> TimeInterval {
        count = ConnectionPhase.isLocalNetworkDenial(reason) ? count + 1 : 0
        return isHolding ? max(scheduled, Self.hold) : scheduled
    }
}

/// A peer as the engine keeps it: what the app sees, and what sending needs.
struct PeerEntry: Sendable {
    /// What is reported to the app.
    var announcement: PeerAnnouncement
    /// Keys, ratchet, stamp cost, and route, from the latest announce.
    var recipient: LXMFRecipient
    /// Random hash of the latest announce: copies of one announce share it.
    var randomHash: Data
    /// Emission time claimed by the latest announce.
    var emittedAt: Date?
    /// When we got the latest announce, however old it was: a full table drops the peer whose
    /// announce came longest ago, not one whose path was just asked for.
    var learnedAt: Date
    /// Number of the connection on which a copy of the announce was last heard,
    /// or 0 for an announce persisted by the app. A node that restarted has
    /// forgotten the paths it learned before, so a route heard on an earlier
    /// connection may no longer work.
    var heardOnConnection: Int
    /// Key stamp cost the peer requires on link requests, from its announce; nil when it
    /// announced none.
    var linkCost: Double?
}

/// The `lxmf.delivery` peers heard, by destination hash, bounded in size.
struct PeerTable: Sendable {
    /// What happened to an announce offered to the table.
    enum Outcome: Sendable, Equatable {
        /// The destination was not known, or its announce changed: report it.
        case updated
        /// A copy of the announce already kept, or an older one: nothing to report.
        case unchanged
    }

    /// Most peers kept.
    let capacity: Int
    /// Peers by destination hash.
    private(set) var entries: [Data: PeerEntry] = [:]

    /// Creates an empty table that keeps at most `capacity` peers.
    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    /// The entry of a destination, when its announce was heard.
    func entry(for destination: Data) -> PeerEntry? {
        entries[destination]
    }

    /// Offers a new entry. A copy of the announce already kept (same random
    /// hash) only refreshes the route and the connection it was heard on; an
    /// announce emitted before the kept one only refreshes the connection.
    /// Neither is reported. When the table is full, the peer learned longest ago makes room.
    mutating func offer(_ entry: PeerEntry) -> Outcome {
        let destination = entry.announcement.destination
        if var current = entries[destination] {
            if current.randomHash == entry.randomHash {
                current.recipient = entry.recipient
                current.heardOnConnection = max(current.heardOnConnection, entry.heardOnConnection)
                entries[destination] = current
                return .unchanged
            }
            if let old = current.emittedAt, let new = entry.emittedAt, new < old {
                current.heardOnConnection = max(current.heardOnConnection, entry.heardOnConnection)
                entries[destination] = current
                return .unchanged
            }
        } else if entries.count >= capacity,
                  let oldest = entries.values.min(by: { $0.learnedAt < $1.learnedAt }) {
            entries[oldest.announcement.destination] = nil
        }
        entries[destination] = entry
        return .updated
    }
}

/// What a valid announce of a contact, heard on a live connection, says about its route.
struct RouteNews: Sendable, Equatable {
    /// The contact made it after the latest one known, by the emission time it signed: it is there
    /// now. A repeated or replayed announce never is.
    let isNewer: Bool
    /// It was not known yet, or it changed the path.
    let changesRoute: Bool
    /// The contact was not heard on the present connections before.
    let isFirstHere: Bool
}

/// One message the app asked the engine to send, and where it stands.
///
/// A message first goes the direct way: one opportunistic packet when it fits and the
/// recipient is known, otherwise over a link to the recipient (DIRECT). Without an answer in
/// time, or when the direct attempts are used up, it goes to the relay stage: it is deposited on a
/// propagation node, while the direct attempts left go on (`EngineCore+DirectAttempts`).
struct OutboundMessage: Sendable {
    /// Where the message stands.
    enum Phase: Sendable, Equatable {
        /// Waiting for the connection, or for its turn after a timeout.
        case queued
        /// A path request was sent; waiting for the recipient's announce until `deadline`.
        case waitingForPath(deadline: Date)
        /// The message stamp the recipient requires is being generated.
        case preparing
        /// The packet is in the send queue.
        case sending
        /// The packet left; waiting for the delivery proof until `deadline`.
        case awaitingProof(deadline: Date)
        /// Waiting for a link to the recipient to be established.
        case linking
        /// Sent over the link `linkID`; waiting for the outcome of `directTransfer`.
        case directSending(linkID: Data)
        /// The propagation stamp for `node` is being generated.
        case depositPreparing(node: Data)
        /// Being deposited on `node`: waiting for the link, then for the node's confirmation of
        /// `depositTransfer`.
        case depositing(node: Data)
        /// The latest attempt failed; the next one starts at `until`, or earlier when the
        /// recipient announces or a propagation node becomes available.
        case retryWait(until: Date)
    }

    /// The way the message is trying to travel.
    enum Stage: Sendable, Equatable {
        /// Straight to the recipient, as a packet or over a link.
        case direct
        /// Through a propagation node.
        case relay
    }

    /// Identifier chosen by the app.
    let id: UUID
    /// The recipient's `lxmf.delivery` destination hash.
    let destination: Data
    /// The message, with its timestamp fixed at the first send, so that every
    /// transmission carries the same message hash. Without its content and fields once a
    /// node stored it (`dropPayload`).
    private(set) var message: LXMFMessage
    /// Bytes of the packed message without a stamp, once asked for (`EngineCore.packedSize(of:)`).
    var packedSize: Int?
    /// Where the message stands.
    var phase: Phase = .queued
    /// The way the message is trying to travel.
    var stage: Stage = .direct
    /// Transmissions handed to the node so far.
    var transmissions = 0
    /// Number of the connection on which a path request was sent for this
    /// message: at most one per connection.
    var pathRequestConnection: Int?
    /// Whether `.waitingForPath` was reported.
    var waitingReported = false
    /// Number of the connection the latest transmission went out on.
    var transmissionConnection: Int?
    /// The number of the latest transmission, unique within the engine: a transmission taken back
    /// with its connection leaves its place in `transmissions` to the next one.
    var latestCopy: Int?
    /// The connections in whose queues the latest transmission still waits to be written.
    var copyWaitsOn: Set<Int> = []
    /// Whether the latest transmission used a route heard on that same
    /// connection. When it did not, a fresh announce of the recipient triggers
    /// an immediate retransmission.
    var transmittedOnFreshRoute = false
    /// Whether the message already waited once for a fresh announce after its
    /// transmissions on an old route went unanswered.
    var waitedForFreshRoute = false
    /// Whether a path request went out because a transmission got no proof: a new answer then
    /// triggers an early retransmission, although the route looked fresh.
    var awaitsNewRoute = false
    /// Whether the end of the present wait for a proof comes from a new announce: the message then
    /// goes out again although its transmissions are used up (`EngineCore.routeRefreshed`).
    var retriesOnAnnounce = false
    /// Whether the message was resumed and waits for its retry delay, which a known route to the
    /// recipient ends (`EngineCore.lookForRouteToResume`).
    var resumesOnRoute = false
    /// When the first copy of the message left, or the first link request for it, or when it was sent
    /// for a message handed back after a relaunch: its repeats end by this time (`EngineCore+Repeats`,
    /// `EngineCore+LinkRepeats`). Nil before that.
    var firstCopyAt: Date?
    /// The repeated link requests while the message waited for a link (`EngineCore+LinkRepeats`).
    var linkRequests = 0
    /// Whether `.sent` was reported.
    var sentReported = false
    /// The message stamp, once generated for `stampCost`.
    var stamp: Data?
    /// The stamp cost `stamp` was generated for.
    var stampCost: Double?
    /// When the present direct attempts started: the first copy or link request that left. The
    /// wait for a relay counts from it (`EngineCore.goToRelayIfDue`). Nil when none runs.
    var directSince: Date?
    /// When the latest copy was written.
    var directSentAt: Date?
    /// The relay a deposit is, or was, prepared for while the message still waits for its
    /// recipient (`EngineCore.prepareDepositAhead`).
    var preparingAhead: Data?
    /// Packet hashes of every transmission: a proof of any of them is a delivery.
    var packetHashes: [Data] = []
    /// Public key of the recipient the packets were encrypted for: it signs the proof.
    var recipientPublicKey: Data?
    /// Links opened to the recipient for this message that failed to deliver it.
    var directLinkAttempts = 0
    /// How often an open link took the message back from the relay stage
    /// (`EngineCore.continueOverLink`): bounded, so that a link that opens but does not deliver
    /// cannot keep the message from a relay.
    var linkTakeBacks = 0
    /// The delivery over a link in progress.
    var directTransfer: LXMFDirectTransfer?
    /// The route of the latest delivery over a link.
    var transferRoute: LinkRoute?
    /// The deliveries over a link that stopped after some of the message left, by route.
    var failedTransfers: [FailedTransfers.Route: FailedTransfers] = [:]
    /// Propagation nodes left out of the current relay attempt: they could not be reached, or did
    /// not take the message (`refusedNodes`).
    var unreachableNodes: [Data] = []
    /// Nodes for which no deposit could be prepared, because of the message's size or because the
    /// node is disabled: nothing was sent to them. Only for the report (`relayFailure`), so an entry
    /// may outlive the attempt; it goes when the node is tried and does not answer.
    var refusedNodes: Set<Data> = []
    /// Deposits prepared for each node, so that a retry on the same node sends the same
    /// sealed message (same transient ID), which the node recognizes.
    var deposits: [Data: LXMFPropagationDeposit] = [:]
    /// The transient ID of the message as sealed for each node, known before its deposit is ready.
    var sealedIDs: [Data: Data] = [:]
    /// The deposit in flight: the packet hash or the resource hash the link events name.
    var depositTransfer: Data?
    /// The link the deposit in flight travels on.
    var depositLink: Data?
    /// Whether the user asked for this attempt (Try again): node back-offs are ignored.
    var userRetry = false
    /// Whether `.sendingToRelay` was reported for the current relay attempt.
    var relayReported = false
    /// The node the latest deposit went to: a retry prefers it, since it may hold the message.
    var lastNode: Data?
    /// The node that confirmed storing the message. Such a message is never sent again.
    var storedOn: Data?
    /// When the current retry window started: the send time, or the time of a retry by the user.
    var windowStart: Date
    /// When the engine gives up: the end of the retry window. When it is not after
    /// `windowStart`, the message has no window and fails at its first failure.
    var deadline: Date
    /// Delay before the next attempt after a failed one; it doubles up to the maximum.
    var retryDelay: TimeInterval?
    /// Delay before the next path request while the recipient is unknown; it doubles.
    var pathRetryDelay: TimeInterval?
    /// Path requests sent again for the recipient since the first one, for the schedule.
    var pathRetryCount = 0
    /// Why the latest relay attempt failed, for the reason given when the window ends.
    var lastRelayFailure: RelayFailure?
    /// Whether the latest deposit left without a confirmation from the node.
    var depositUnconfirmed = false
    /// When the engine last made an attempt for the message (`MessengerEvent.outboundAttempt`).
    var lastAttemptAt: Date?
    /// What was last reported as the engine's next step for the message
    /// (`MessengerEvent.outboundSchedule`); nil before the first report.
    var reportedAttempt: OutboundAttemptState?
    /// The phase and the transmission count the message had when `stop()` set it aside: a
    /// `resume` goes on from them instead of starting over. Nil for a message not set aside.
    var paused: (phase: Phase, transmissions: Int)?
    /// The user confirmed that the message goes directly only: it is never deposited on a
    /// relay, and waits for a link to the recipient until its deadline.
    var directOnly = false
    /// Whether a message that had to go to another relay is also left on the MagHop inbox
    /// (`keepRelayCopy`): chat messages only, not receipts, reactions, profile or status messages.
    var leavesRelayCopy = false
    /// Whether and how the message may go by our own radio.
    var radioUse = RadioUse.never
    /// Whether it clearly holds nothing to read, so that the notification service may hear that it
    /// needs no alert (`EngineCore+SilentMessages`).
    var needsNoAlert = false
    /// The latest transfer progress reported for the resource in flight, if any.
    var reportedProgress: TransferProgress?

    /// Why the current relay attempt failed when no node is left: `.unreachable` only when at least
    /// one of the nodes left out was tried and did not answer.
    var relayFailure: RelayFailure {
        unreachableNodes.allSatisfy(refusedNodes.contains) ? .noRelay : .unreachable
    }

    /// Whether the message keeps trying after a failure.
    var hasRetryWindow: Bool {
        deadline > windowStart
    }

    /// Frees the content, the fields and the prepared deposits of a message a node stored: it
    /// is never sent again, and each copy may take 25 MB.
    mutating func dropPayload() {
        deposits = [:]
        message = LXMFMessage(
            destinationHash: message.destinationHash, sourceHash: message.sourceHash, timestamp: message.timestamp, content: ""
        )
    }

    /// Takes the message back from the relay stage: it starts its direct attempts again, with a
    /// full budget. Its deadline, its hash and the deposits already prepared stay. A message stamp
    /// being generated goes on: the direct way needs it too.
    mutating func returnToDirect() {
        stage = .direct
        if phase != .preparing {
            phase = .queued
        }
        transmissions = 0
        directSince = nil
        directSentAt = nil
        preparingAhead = nil
        directLinkAttempts = 0
        waitedForFreshRoute = false
        awaitsNewRoute = false
        retriesOnAnnounce = false
        directTransfer = nil
        unreachableNodes = []
        depositTransfer = nil
        depositLink = nil
        userRetry = false
        relayReported = false
        retryDelay = nil
        lastRelayFailure = nil
        depositUnconfirmed = false
    }
}

/// What an outbound link is for.
enum OutboundLinkPurpose: Hashable, Sendable {
    /// Direct delivery to a peer's `lxmf.delivery` destination.
    case delivery(Data)
    /// Deposits and downloads on a propagation node's `lxmf.propagation` destination.
    case relay(Data)
    /// One request to the notification service, with a link of its own (`EngineCore+Notifier`).
    case notifier(Data, request: UUID)

    /// The destination hash the link goes to.
    var destination: Data {
        switch self {
        case .delivery(let hash), .relay(let hash), .notifier(let hash, _): return hash
        }
    }
}

/// A route belongs to one TCP connection, even if the server keeps its ID.
struct LinkRoute: Equatable, Sendable {
    let interface: InterfaceID
    let connection: Int
    let nextHop: Data?
    let hops: Int

    /// A change in the distance alone does not require another handshake.
    func usesSameTransport(as other: LinkRoute) -> Bool {
        interface == other.interface && connection == other.connection && nextHop == other.nextHop
    }
}

/// A key stamp search and the route it will use.
struct OpeningLink: Sendable {
    let route: LinkRoute
    /// Whether the route was chosen for a file (`EngineCore+TransferRates`).
    let isChosen: Bool
    let task: Task<Void, Never>
}

/// A link the engine opened, and what it is for.
struct OutboundLink: Sendable {
    /// What the link is for.
    let purpose: OutboundLinkPurpose
    /// The link.
    var initiator: LinkInitiator
    /// Every packet of the link goes to the same server.
    let route: LinkRoute
    var interface: InterfaceID { route.interface }
    var connection: Int { route.connection }
    /// The latest time something was sent or received on the link.
    var lastActivity: Date
    /// Whether we identified on the link (LINKIDENTIFY).
    var identified = false
    /// Whether the device was suspended while the link was opening (`noteSuspension`).
    var wasSuspended = false
    /// Whether its route was chosen for a file, instead of the ordinary one (`EngineCore+TransferRates`).
    var isChosen = false
}

/// The reason a new path can make an early retry useful.
enum RelayRouteFailure: Sendable {
    /// No current path arrived within `linkPathWait`.
    case missing
    /// The handshake on this route went unanswered.
    case unanswered(LinkRoute)
}

/// The second try of a relay after a handshake went unanswered (`relayLinkUnanswered`).
enum RelayRouteRetry: Equatable, Sendable {
    /// A path request left because of the failure; its answer allows one more link at once.
    case asked
    /// The answer came at `since`. When the next link fails too, the relay backs off again with
    /// the same number of failures.
    case granted(failures: Int, since: Date)
}

/// A propagation node as the engine keeps it.
struct RelayEntry: Sendable {
    /// What the node announced.
    var announce: LXMFPropagationAnnounce
    /// When its latest announce was heard.
    var heardAt: Date
    /// Key stamp cost the node requires on link requests, from its announce.
    var linkCost: Double?
    /// Copies of the signed announce share this hash. Only the router owns the live next hop.
    var randomHash: Data

    /// Set only for path discovery and unanswered handshakes, never for a refused deposit.
    var routeFailure: RelayRouteFailure?
    /// The second try after an unanswered handshake, while its path is asked for or it runs.
    var routeRetry: RelayRouteRetry?

    /// The node as a candidate of the selector.
    var candidate: PropagationNodeSelector.Candidate {
        PropagationNodeSelector.Candidate(announce: announce, heardAt: heardAt)
    }
}

/// A check for messages on a propagation node: list, download in batches, purge.
struct InboxSyncRun: Sendable {
    /// Where the check stands.
    enum Phase: Sendable, Equatable {
        /// Waiting for the link to the node.
        case linking
        /// Waiting for the list of our messages.
        case listing(requestID: Data)
        /// Waiting for a batch of messages, or for the final purge.
        case downloading(requestID: Data)
    }

    /// The `lxmf.propagation` destination hash of the node the check is trying now.
    var node: Data
    /// The nodes the check may try, in order.
    var order: [Data] = []
    /// The nodes that could not be reached in this check.
    var tried: [Data] = []
    /// Where the check stands.
    var phase: Phase = .linking
    /// The transient IDs the node listed.
    var listed: [Data] = []
    /// Messages to download in this check.
    var total = 0
    /// Messages downloaded so far in this check.
    var completed = 0
    /// Messages new to the engine in this check.
    var delivered = 0
    /// The transient IDs asked for by the request in flight.
    var pendingWants: [Data] = []
    /// Held messages already reported to the node as `haves` in this check.
    var acknowledged: Set<Data> = []
    /// Whether the request in flight uses the full transfer limit, after the node sent none
    /// of the messages asked for under the smaller one.
    var fullLimit = false
    /// Whether this check resumes one that was interrupted (`EngineCore.inboxResumeWanted`).
    var resumed = false
    /// Messages the interrupted checks before this resumed one downloaded
    /// (`EngineCore.inboxCarriedCompleted`): added to `completed` and `total` in the reports,
    /// so the count goes on from "8 of 12" instead of starting again at "0 of 4".
    var carried = 0
    /// The resource carrying the response to the download request in flight, once advertised.
    var transferResource: Data?
    /// When the progress of `transferResource` was last reported.
    var transferReportedAt: Date?
    /// The fraction of `transferResource` last reported.
    var transferReported = 0.0
    /// When the list in flight was asked for.
    var listRequestedAt: Date?
    /// Whether the app was suspended while the list was on its way: a missing answer then says
    /// nothing about the node.
    var listWasSuspended = false
    /// Whether the user asked for this check.
    let userInitiated: Bool
    /// Whether this is a quiet check of the previous relay during its collection window
    /// (`EngineCore+RelayChoice`): it reports nothing but `MessengerEvent.relayActivity`.
    var isPreviousRelay = false

    /// Creates a check that starts with the first node of `order`.
    init(node: Data, order: [Data], userInitiated: Bool) {
        self.node = node
        self.order = order
        self.userInitiated = userInitiated
    }
}

/// What an outgoing packet is, so that the engine can react when it has been written.
enum OutgoingPurpose: Sendable, Equatable {
    /// Our announce.
    case announce
    /// Our announce marked as a path response, for the server it goes to only.
    case pathResponse
    /// A path request for a destination.
    case pathRequest(Data)
    /// A copy of an outbound message, with its number (`OutboundMessage.latestCopy`); nil for a
    /// repeat, which changes nothing about the message once it is written.
    case message(UUID, copy: Int?)
    /// The proof of an opportunistic packet we received.
    case deliveryProof
    /// A packet of the link protocol (proofs, keepalive answers, closes, rejects).
    case link(String)
    /// The packet that carries an outbound message on the link with this id.
    case linkMessage(UUID, linkID: Data)
    /// Our signed tunnel synthesis, the first packet of a connection.
    case tunnelSynthesis
}

/// One packet waiting in the send queue of a connection.
struct OutgoingPacket: Sendable {
    /// The raw packet.
    let raw: Data
    /// What it is.
    let purpose: OutgoingPurpose
    /// The link whose resource the packet is a part or a hashmap update of, or nil. Such
    /// packets let the others pass (see `SendQueue`).
    let bulkLink: Data?

    /// Creates a packet and finds out whether it belongs to the parts of a resource.
    init(raw: Data, purpose: OutgoingPurpose) {
        self.raw = raw
        self.purpose = purpose
        if case .link = purpose, let packet = try? Packet(raw: raw), packet.packetType == .data, packet.destinationType == .link,
           packet.context == LinkPacket.Context.resource || packet.context == LinkPacket.Context.resourceHashmapUpdate {
            bulkLink = packet.destinationHash
        } else {
            bulkLink = nil
        }
    }
}
