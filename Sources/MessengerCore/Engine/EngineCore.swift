// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
import RNSKit

/// The state and logic of `LXMFMessengerEngine`. Every piece of mutable state
/// is isolated to this actor; the connections, the timers, and the send queues
/// call back into it.
///
/// The engine connects to every server at once, each one a `TCPClientInterface` with its own
/// reconnect loop, and uses them together like parallel Reticulum interfaces: an
/// `InterfaceRouter` drops packets heard twice, keeps one path per destination, and decides
/// on which server a packet goes out.
///
/// A run starts with `start` and ends with `stop` (or the next `start`). Each
/// run has a number, and every task checks it after each suspension, so that a
/// task of an earlier run never acts on the current one.
actor EngineCore {
    /// One connection of the current run to one server, while it is up.
    struct Connection {
        /// Number of the connection, unique within the engine.
        let number: Int
        /// The server it belongs to.
        let server: InterfaceID
        /// The TCP interface.
        let interface: TCPClientInterface
        /// The input of the ordered send queue.
        let queue: SendQueue
        /// The task that writes the queue to the interface.
        let sender: Task<Void, Never>
        /// When the connection became ready, by the engine clock.
        let connectedAt: Date
        /// When the connection became ready, by the system clock that the
        /// interface statistics use.
        let wallConnectedAt: Date
        /// The address of this device it uses; nil when the device did not list that address
        /// (see `EngineCore+LostAddress`).
        var localAddress: String?
        /// The interface hash of the tunnel synthesis sent on this connection.
        let tunnelInterfaceHash: Data
        /// What the server said about itself in its tunnel synthesis, once it answered.
        var serverInfo: TunnelSynthesis.Info? = nil
        /// Whether the server's tunnel synthesis arrived (valid or not).
        var synthesisReceived = false
        /// The transport id of the server, proved by the signature of its tunnel synthesis; nil
        /// until a valid one arrived. A path whose next hop is this id goes through the server.
        var serverTransportID: Data? = nil
        /// Whether the server was told our path on this connection (`presentOwnPath`).
        var ownPathPresented = false
        /// When the server is told our path once more (`repeatOwnPath`); nil when it is not due.
        var ownPathRepeatAt: Date? = nil
    }

    /// What an announce that was queued but not written yet took from the pacing, to give it back
    /// when the write fails.
    struct AnnounceBooking {
        /// The number of the connection it was queued on.
        let connection: Int
        /// The server's key in `ownAnnounceTimes`, also for a server removed meanwhile.
        let key: String
        /// When the announce was queued.
        let time: Date
        /// Our announce time on the server before it.
        var previousTime: Date?
        /// `latestAnnounceEmission` before it.
        let previousEmission: Date?
        /// The rate records before it, by interface: the server's and the one shared by all.
        var previousRecords: [InterfaceID: AnnounceRateRecord]
        /// What it says about our status.
        let status: PublicStatusExtension
    }

    /// Stands for "no link" in `LinkLXMFReceiver`, for messages that arrived as
    /// single packets. No link has this id, so a link identity never resolves them.
    static let opportunisticLinkID = Data(count: RNSHash.truncatedLength)

    // MARK: Fixed

    let identity: Identity
    let ownDestination: Data
    let configuration: EngineConfiguration
    let maximumContentLength: Int
    /// Largest content that always fits one opportunistic packet.
    let opportunisticLimit: Int
    let now: @Sendable () -> Date
    let logHandler: (@Sendable (String) -> Void)?
    /// Receives every log line with its capture time, for the activity log; off when nil.
    let activityHandler: (@Sendable (ActivityCapture) -> Void)?
    let events: AsyncStream<MessengerEvent>.Continuation
    /// The transport identity of this engine: it signs the tunnel synthesis sent on every new
    /// connection. It is created with the engine and kept across its reconnects and runs, and
    /// it is separate from the user's LXMF identity, so it says nothing about the user.
    let transportIdentity: Identity
    /// Hash of `transportIdentity`: the transport id written into our path requests and used
    /// by the router to recognize packets in transport for us.
    let transportID: Data
    /// Tunnel syntheses sent by this engine, over every run (for tests and the log).
    var tunnelSynthesesSent = 0
    let clock: DateFormatter

    // MARK: Run

    /// The servers of the run, in the order of the app's list.
    var servers: [ServerEndpoint] = []
    var displayName = ""
    /// What our announces on the servers say about our status.
    var announcedStatus = AnnouncedStatus.none
    var running = false
    var runNumber = 0
    var connectionCount = 0
    /// Counts the connects of the run, on any server: a path request is sent at most once per
    /// message and connect.
    var transportEpoch = 0
    var connectionTasks: [InterfaceID: Task<Void, Never>] = [:]
    var tickTask: Task<Void, Never>?
    /// Asks for the missing parts of incoming resources between two ticks (`EngineCore+PartTimer`).
    var partTimer: Task<Void, Never>?
    /// The connections that are up, by server.
    var connections: [InterfaceID: Connection] = [:]
    /// The combined status reported with `.connection`.
    var status: ConnectionStatus = .disconnected
    /// The status of each server of the run.
    var statuses: [InterfaceID: ConnectionStatus] = [:]
    var backoffs: [InterfaceID: ReconnectBackoff] = [:]
    /// The refusals for want of local network access of each server. A return to the app and a change of
    /// the network give one attempt but keep the count, unlike the backoff.
    var denialWaits: [InterfaceID: LocalNetworkDenialWait] = [:]
    /// Connections in a row that each server closed right after accepting them, without
    /// sending a byte (see `EngineConfiguration.refusedConnectionWindow`).
    var refusedConnections: [InterfaceID: Int] = [:]
    /// When the latest attempt on each server started, on the engine's clock; a reconnect that
    /// ignores the backoff keeps `EngineConfiguration.reconnectMinimumGap` from it.
    var lastAttemptStarts: [InterfaceID: Date] = [:]
    /// Short sessions per host, as a Python backbone counts them (see `EnginePacing.ShortSessions`).
    var shortSessions: [String: EnginePacing.ShortSessions] = [:]
    /// The IP address each host last resolved to (see `EnginePacing.hostAddresses`).
    var hostAddresses: [String: String] = [:]
    /// Where the hub guard state is kept across launches (see `HubGuardPersisting`); nil keeps
    /// it in memory only.
    let hubGuard: (any HubGuardPersisting)?
    /// Whether the saved hub guard state was read (once, at the first start).
    var hubGuardLoaded = false
    /// Hosts and addresses blocked by a hub, with the end of the block.
    var hubBlocks: [String: Date] = [:]
    /// Hosts and addresses whose latest session ended like a blocked one, with the first in a row.
    var hubBlockSuspects: [String: Date] = [:]
    /// How many sessions in a row ended like a blocked one, per host and address.
    var hubBlockCounts: [String: Int] = [:]
    /// The saved record of every socket of this engine that is open, by its interface.
    var openSessions: [ObjectIdentifier: (interface: TCPClientInterface, record: HubGuardState.OpenSession)] = [:]
    /// Open-session records of other engines of this process, carried over unchanged.
    var foreignSessions: [HubGuardState.OpenSession] = []
    /// The task that refreshes `openSessions` every `sessionHeartbeatInterval`.
    var heartbeatTask: Task<Void, Never>?
    /// The hub guard state last handed to `hubGuard`.
    var savedHubGuard: HubGuardState?
    /// The scope of host names, from their resolved addresses.
    var hostScopes: [String: HubScope] = [:]
    /// When sockets to public hubs may open (see `PublicHubAccess`).
    var publicHubAccess: PublicHubAccess = .afterDelay
    /// When the current stay in the foreground began (`PublicHubAccess.afterDelay`); the delay
    /// of public hubs counts from it. Nil outside the foreground and before the first start.
    var foregroundVisitStart: Date?
    /// How long the latest stays in the foreground lasted, oldest first (see
    /// `PublicHubDelay.glanceFactor`).
    var foregroundVisits: [TimeInterval] = []
    /// When the last session to each public hub (by host key) started, for the spacing.
    var lastSessionStarts: [String: Date] = [:]
    /// Hosts whose delay the user skipped with "Retry now", until their next socket opens.
    var publicHubDelaySkips: Set<String> = []
    /// Hosts whose delay decision was logged in this stay in the foreground.
    var publicHubDecisionsLogged: Set<String> = []
    /// Hosts whose wait for the public-hub gate was logged in this run.
    var publicHubWaitsLogged: Set<String> = []
    /// Whether the refusal of public hubs in the simulator was logged.
    var publicHubRefusalLogged = false
    /// Hosts whose pause is waived for one attempt (see `EngineCore+PauseWaivers`).
    var pauseWaivers: [String: PauseWaiver] = [:]
    /// The latest network path signature; nil before the first.
    var networkSignature: String?
    /// The monitor of the network path.
    var pathMonitor: NWPathMonitor?
    /// The connections watched for a lost local address after a change of the network path.
    var addressWatch = AddressWatch()
    /// Reads the IP addresses of this device. Only tests change it.
    var deviceAddresses: @Sendable () -> Set<String> = { NetworkPathSignature.deviceAddresses() }
    /// Reads those of them that belong to a Wi-Fi or Ethernet interface. Only tests change it.
    var localNetworkAddresses: @Sendable () -> Set<String> = { NetworkPathSignature.localNetworkAddresses() }
    /// Every interface of this engine that may still be open: a closed one lingers until it is
    /// `minimumSessionDuration` old. `connectionsHeldUntil()` reads and prunes it.
    var recentInterfaces: [TCPClientInterface] = []
    /// The emission time written into our latest announce (see `nextAnnounceEmission`).
    var lastAnnounceEmission: Date?
    /// The emission time in our latest ordinary announce, also from earlier launches: the time
    /// that other nodes know (see `presentOwnPath`).
    var latestAnnounceEmission: Date?
    /// The emission time in the latest path response at a connect that did not carry the one of
    /// the latest announce (`presentOwnPath`), also from earlier launches.
    var latestPathEmission: Date?
    /// When the engine last answered a path request for our destination.
    var lastPathResponse: Date?
    /// The tags of the path requests for our destination seen recently, oldest first.
    var pathRequestTagsSeen: [Data] = []
    /// The next free path request slot of each connection, with the connection number it was
    /// booked on (see `takePathRequestSlot`).
    var pathRequestSlots: [InterfaceID: (connection: Int, next: Date)] = [:]
    /// When the latest path request left each connection ahead of those slots, with its number.
    var urgentPathRequests: [InterfaceID: (connection: Int, at: Date)] = [:]
    /// The paths the engine asks for on its own (see `EngineCore+ContactPaths`).
    var contactPaths = ContactPathState()
    /// Why the engine closed a server's connection itself, if it did.
    var closeReasons: [InterfaceID: String] = [:]
    /// Duplicate filter, paths, announce rates, and path request pacing of every server.
    var router: InterfaceRouter
    /// When the router was last culled.
    var lastRouterCull: Date?

    // MARK: Announces

    var announceStampValue: Data?
    var stampTask: Task<Void, Never>?
    var announceSchedules: [InterfaceID: AnnounceSchedule] = [:]
    /// The servers that should carry our announce as soon as possible.
    var announceWanted: Set<InterfaceID> = []
    /// Servers whose node would block our announce for its rate until then.
    var announceNotBefore: [InterfaceID: Date] = [:]

    // MARK: Protocol state

    /// The responder for links peers open to us, one per server: a link stays on the
    /// server its request came from.
    var responders: [InterfaceID: LinkResponder] = [:]
    /// The local block list (`BlockFiltering`): LXMF sources whose traffic is dropped before it
    /// is proved or reported, on every route.
    var refusedSources = LXMFSourceFilter()
    var receiver: LinkLXMFReceiver
    var peers: PeerTable
    /// When the contacts of the persisted announces were last heard, for the next `start`.
    var restoredLastHeard: [Data: Date] = [:]
    var reportedMessages = BoundedRecentSet<Data>(capacity: 8192)
    var receivedPackets = BoundedRecentSet<Data>(capacity: 1024)
    var outbound: [UUID: OutboundMessage] = [:]
    var outboundOrder: [UUID] = []
    var proofIndex: [Data: UUID] = [:]
    var pathRequests: [Data: Date] = [:]
    /// Senders of messages that wait for their key, and the path requests sent for them
    /// (`EngineCore+SenderKeys`).
    var senderKeyLookups: [Data: SenderKeyLookup] = [:]
    /// Hidden messages (receipts, profile photos, personal statuses) whose sender was unknown,
    /// by message hash, handled again once their signature is checked.
    var deliveriesAwaitingKey: [Data: DeliveryAwaitingKey] = [:]
    /// The messages waiting for their sender's key as last reported to the app
    /// (`syncMessagesAwaitingKey`), by message hash.
    var reportedAwaitingKey: Set<Data> = []
    /// The route each message waiting for its sender's key came by, by message hash.
    var awaitingKeyRoutes: [Data: DeliveryRoute] = [:]
    /// Answer times, silent contacts and direct copies (see `EngineCore+DirectAttempts`).
    var directAttempts = DirectAttemptState()
    /// The speed of files by route, and the routes chosen for them (`EngineCore+TransferRates`).
    var fileRoutes = FileRouteState()
    var preparationTasks: [UUID: Task<Void, Never>] = [:]
    /// The number of the latest transmission of any message (`OutboundMessage.latestCopy`).
    var copyCount = 0
    /// Messages that ended (stored, failed) recently, kept so that a retry by the app reuses
    /// their prepared deposits and never sends a stored message again.
    var retired: [UUID: OutboundMessage] = [:]
    var retiredOrder: [UUID] = []
    /// Incoming resources on links peers opened to us, by resource hash (see
    /// `EngineCore+Attachments.swift`).
    var incomingTransfers: [Data: IncomingTransferTracking] = [:]
    /// Proofs that may still arrive for transmissions of messages that went to a relay:
    /// truncated packet hash to message id, packet hash, and the recipient's key.
    var lateProofs: [Data: (id: UUID, packetHash: Data, publicKey: Data)] = [:]
    var lateProofOrder: [Data] = []
    /// Why the latest inbox check of this connection failed, if it did.
    var lastSyncFailure: InboxSyncFailure?
    /// When the next automatic inbox check runs after the known nodes did not answer.
    var syncRetryAt: Date?
    /// Only a new path to a relay tried in this check may advance its retry.
    var syncRetryNodes: Set<Data> = []

    // MARK: Links

    /// Links we opened, by link id. Every change reconciles the reported direct links
    /// (`EngineCore+Reachability.swift`).
    var links: [Data: OutboundLink] = [:] {
        didSet { reconcileDirectLinks() }
    }
    /// The contacts with an established direct link, as last reported to the app.
    var reportedDirectLinks: Set<Data> = []
    /// Links being opened (key stamp search), by purpose.
    var openingLinks: [OutboundLinkPurpose: OpeningLink] = [:]
    /// Pending path discovery for links. All users of a relay share one deadline.
    var linkPathWaits: [OutboundLinkPurpose: Date] = [:]
    /// Destinations whose links use the default MTU until a time, because large packets to them
    /// were lost (`largePacketsLost`).
    var defaultMTUDestinations: [Data: Date] = [:]
    /// What is known about large packets through each server (see `EngineCore+LargePackets`).
    var largePackets = LargePacketState()
    /// Until when the links peers open through a server get the default MTU, kept between
    /// connections (`LinkResponder.defaultMTUUntil`).
    var responderDefaultMTU: [InterfaceID: Date] = [:]
    /// The path request (by the time it was asked for, as in `pathRequests`) whose relay path
    /// wait last expired and was counted as a relay failure, by relay
    /// (`isFirstExpiryOfPathRequest(to:)`).
    var countedRelayPathRequests: [Data: Date] = [:]
    /// The latest tick and the links started again after a suspension (`noteSuspension`).
    var suspension = SuspensionState()
    /// The messages still to be left on the MagHop inbox (`EngineCore+RelayCopies`).
    var relayCopies = RelayCopyState()
    /// The requests to the notification service (`EngineCore+Notifier`).
    var notifier = NotifierState()
    /// The messages without an alert that the service hears about (`EngineCore+SilentMessages`).
    var silentMessages = SilentMessageState()

    // MARK: Relays and inbox checks

    /// Propagation nodes heard, by destination hash.
    var relays: [Data: RelayEntry] = [:]
    /// Recent failures of propagation nodes.
    var relayFailures = PropagationNodeSelector.FailureLog()
    /// The node selected for offline delivery and reported to the app.
    var selectedRelay: Data?
    /// Whether a selection was reported in this run (nil is a valid report).
    var relayReported = false
    /// The inbox check in progress.
    var inboxSync: InboxSyncRun?
    /// Whether an inbox check should run as soon as possible, and whether the user asked for it.
    var syncWanted = false
    var syncWantedByUser = false
    /// Whether the preferred relay became the selected one before it was checked on this
    /// connection, and its own check did not start yet (see `wantPreferredInboxCheckIfDue()`).
    var preferredInboxCheckWanted = false
    /// When a check of the preferred relay last completed.
    var preferredInboxCheckedAt: Date?
    /// When a check last turned to the preferred relay, whether or not it completed.
    var preferredInboxAttemptedAt: Date?
    /// When the engine last went from no connected server to one.
    var connectedSince: Date?
    /// Until when an automatic check waits for a node to be heard before reporting none.
    var relayDiscoveryDeadline: Date?
    /// The owner's choice of relay (see `EngineCore+RelayChoice`): Off, Automatic, or one node
    /// used strictly for deposits and inbox checks.
    var relayPreference: RelayPreference = .standard
    /// The previous relay checked for incoming messages only, until its deadline.
    var previousRelay: PreviousRelayCollection?
    /// The search for the chosen relay while it was never heard (see `ChosenRelayLookup`).
    var chosenRelayLookup = ChosenRelayLookup()
    /// When the latest automatic check started.
    var lastAutomaticSync: Date?
    /// When the last connected server was lost; nil while one is connected, and before the first.
    var disconnectedAt: Date?
    /// When the engine was last back after an absence (`EngineConfiguration.returnSyncInterval`).
    var returnedAt: Date?
    /// The absences that no lost connection shows at once (see `EngineCore+SilentReturn`).
    var silentAbsence = SilentAbsence()
    /// The system clock, by which the interfaces stamp what they receive. Only tests change it.
    var wallClock: @Sendable () -> Date = { Date() }
    /// Whether an inbox check was interrupted with messages left to download or not listed
    /// yet; saved with the pacing state, so it survives a stop and a relaunch. Cleared when a
    /// check completes.
    var inboxResumeWanted = false
    /// Messages downloaded by the interrupted checks a resumed check continues, for its
    /// reports (`InboxSyncRun.carried`). In memory only: after a relaunch the count starts
    /// again. Cleared when a check completes or ends without a resume.
    var inboxCarriedCompleted = 0
    /// Whether the check wanted since the latest connect resumes an interrupted one: it starts
    /// at once, without waiting for `automaticSyncInterval`. Taken by the next check that
    /// starts, so a check interrupted while connected waits for the next connect.
    var inboxResumeOnConnect = false
    /// When resumed checks failed while the engine was running and connected (see
    /// `EngineConfiguration.maximumInboxResumeFailures`). Failures while offline, suspended,
    /// or stopped are not counted.
    var inboxResumeFailures: [Date] = []
    /// Whether a downloaded message counts as held, to skip and to let the node delete, only
    /// once the app confirms it stored (`confirmInboxStored`); set by
    /// `requireInboxStorageConfirmation()`. Otherwise it counts as held once it is reported.
    var inboxWaitsForStorage = false
    /// Downloaded messages reported to the app and not confirmed stored yet: message hash to
    /// the transient IDs it came with. They are not asked for again in this run, and not
    /// reported to the node as `haves` until confirmed.
    var awaitingStorage: [Data: Set<Data>] = [:]
    /// The latest LXMF message `report` read on its main path: its hash, and whether it was
    /// reported as a new message (`.received`) rather than as one received already.
    var lastInboundReport: (hash: Data, reported: Bool)?
    /// The node the latest inbox check talked to, for confirmations that arrive after it ended.
    var lastInboxNode: Data?
    /// When the latest inbox check of any kind started or ended; the periodic check
    /// (`EngineConfiguration.inboxCheckInterval`) counts from it.
    var lastInboxActivity: Date?
    /// When our announce last went out on each server, by `EnginePacing.key(for:)`, also from
    /// earlier launches (`restorePacing`).
    var ownAnnounceTimes: [String: Date] = [:]
    /// When our path last went to each server as a path response, by the same key.
    var ownPathResponseTimes: [String: Date] = [:]
    /// Since when each server of the list has been without a connection: when the engine started
    /// connecting to it, or its connection ended.
    var serverLostAt: [InterfaceID: Date] = [:]
    /// The lost servers that were already looked at after `lostServerDelay`.
    var settledLostServers: Set<InterfaceID> = []
    /// The announces queued but not written yet, by server.
    var announceBookings: [InterfaceID: AnnounceBooking] = [:]
    /// The booking time of the latest announce that a server took.
    var announcesWrittenAt: Date?
    /// The latest announce written on each connection (see `EngineCore+UnheardAnnounces`).
    var writtenAnnounces: [InterfaceID: WrittenAnnounce] = [:]
    /// The time of the latest announce that counts as arrived although its connection ended.
    var announcesKeptAt: Date?
    /// When a server last gave back an announce that was lost with its connection, by server key.
    var announceReturns: [String: Date] = [:]
    /// The pacing state last reported with `MessengerEvent.pacing`.
    var reportedPacing: EnginePacing?
    /// The announce sent last, when, with which name and status, and on which servers: a server that
    /// connects shortly after gets the same packet (see `announceReuseWindow`), or one without a status
    /// when ours changed since.
    var recentAnnounce: (packet: Data, builtAt: Date, emitted: Date, displayName: String, status: PublicStatusExtension, sentOn: Set<InterfaceID>)?
    /// How long, in seconds, the latest announce is reused for servers that did not get it yet,
    /// so that servers connecting in different ticks carry one announce (one random hash), and
    /// a peer that hears it through two nodes sees one announce.
    static let announceReuseWindow: TimeInterval = 10
    /// Transient IDs of the messages downloaded from propagation nodes.
    var downloadedTransientIDs = BoundedRecentSet<Data>(capacity: 8192)
    /// Ids of messages whose `.preparing` report is due if their stamp is still running.
    var preparingReports: [UUID: Task<Void, Never>] = [:]
    /// The marker setting and the receipt messages (see `EngineCore+Receipts`).
    var receiptState = EngineReceiptState()
    /// Profile photo marker (see `EngineCore+Profile`).
    var profileState = EngineProfileState()
    /// Our own radio, when one is used (see `EngineCore+Radio`).
    var radio: EngineRadio?
    /// The latest radio, once it is gone: the next one goes on with what it did and heard.
    var earlierRadio: EngineRadio?
    /// The messages with files that the user chose to send by radio, with the settings of the radio then.
    var radioFiles: [UUID: RNodeSettings] = [:]
    /// Texts that a relay stored and nobody confirmed yet, for the radio.
    var storedTexts: [UUID: StoredText] = [:]
    /// The saved contacts and everybody the user wrote to, as the app told. By radio they get more of
    /// the airtime for confirmations than strangers.
    var knownContacts: Set<Data> = []
    /// When the engine was made, to tell what is new from what the app hands back after a restart.
    let createdAt: Date
    /// Radios used so far, to number them.
    var radioCount = 0
    /// Whether no radio may be used any more, see `retireRadio()`.
    var isRadioRetired = false
    /// The messages that the user sent again: they may go by radio at once.
    var renewedByUser: Set<UUID> = []

    /// Creates the core. See `LXMFMessengerEngine.init` for the parameters.
    init(
        identity: Identity,
        announceStamp: Data?,
        configuration: EngineConfiguration,
        maximumContentLength: Int,
        opportunisticLimit: Int,
        now: @escaping @Sendable () -> Date,
        log: (@Sendable (String) -> Void)?,
        activity: (@Sendable (ActivityCapture) -> Void)? = nil,
        hubGuard: (any HubGuardPersisting)? = nil,
        events: AsyncStream<MessengerEvent>.Continuation
    ) {
        self.hubGuard = hubGuard
        self.identity = identity
        ownDestination = identity.destinationHash(for: .lxmfDelivery)
        self.configuration = configuration
        self.maximumContentLength = maximumContentLength
        self.opportunisticLimit = opportunisticLimit
        self.now = now
        createdAt = now()
        logHandler = log
        activityHandler = activity
        self.events = events
        transportIdentity = Identity()
        transportID = transportIdentity.hash
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "HH:mm:ss.SSS"
        router = InterfaceRouter(configuration: .messenger, localTransportID: transportID)
        receiver = LinkLXMFReceiver(destinationHash: ownDestination)
        receiver.maximumPendingSize = configuration.maximumIncomingResourceSize
        peers = PeerTable(capacity: configuration.peerCapacity)
        if let announceStamp, Self.stampIsUsable(announceStamp, identity: identity) {
            announceStampValue = Data(announceStamp)
        }
    }

    /// The responder for links to our delivery destination: it receives messages as single
    /// link packets and as resources up to the configured size.
    static func makeResponder(identity: Identity, configuration: EngineConfiguration) -> LinkResponder {
        LinkResponder(
            identity: identity,
            linkCost: configuration.linkCost,
            maximumMTU: largestLinkMTU(configuration),
            rejectResources: false,
            maximumResourceSize: configuration.maximumIncomingResourceSize,
            largeResourceBudget: configuration.maximumLargeIncomingBytes
        )
    }

    /// Whether `stamp` is a destination stamp of the `lxmf.delivery`
    /// destination of `identity` that a default node accepts.
    static func stampIsUsable(_ stamp: Data, identity: Identity) -> Bool {
        guard stamp.count == Stamp.length else { return false }
        let material = AnnounceBuilder.stampMaterial(identity: identity, fullName: KnownAspect.lxmfDelivery.rawValue)
        return Stamp.isValid(stamp: Data(stamp), cost: Stamp.defaultDestinationCost, material: material)
    }

    /// A new reconnect backoff with the configured delays.
    func makeBackoff() -> ReconnectBackoff {
        ReconnectBackoff(
            initial: configuration.reconnectInitialDelay,
            maximum: configuration.reconnectMaximumDelay,
            jitter: configuration.reconnectJitter,
            schedule: configuration.reconnectSchedule
        )
    }

    /// The router's id of a server.
    static func interfaceID(_ server: ServerEndpoint) -> InterfaceID {
        InterfaceID(server.id.uuidString)
    }

    /// The app's id of a server, from the router's id.
    static func serverID(_ interface: InterfaceID) -> UUID? {
        UUID(uuidString: interface.rawValue)
    }

    /// The servers whose connection is up, in the order of the app's list.
    var onlineInterfaces: [InterfaceID] {
        servers.map(Self.interfaceID).filter { connections[$0] != nil }
    }

    /// Whether at least one server is connected.
    var isConnected: Bool {
        !connections.isEmpty
    }

    /// Whether `number` is a connection that is still up.
    func isLiveConnection(_ number: Int) -> Bool {
        number > 0 && connections.values.contains { $0.number == number }
    }

    /// The servers of a list without repeated ids, in order.
    static func uniqueServers(_ servers: [ServerEndpoint]) -> [ServerEndpoint] {
        var seen = Set<UUID>()
        return servers.filter { seen.insert($0.id).inserted }
    }

    // MARK: - Public operations

    /// The share of their interval by which the engine's periodic timers (the tick, the session
    /// heartbeat) may fire late, so that the system can coalesce them: a tenth, the least that
    /// Apple's energy guidelines recommend.
    static let periodicTimerTolerance = 0.1

    /// Starts a run on every server in `servers`, or restarts the current one with new values.
    func start(servers newServers: [ServerEndpoint], displayName: String, knownPeers: [Data]) {
        let previous = servers
        endTransport()
        loadHubGuardIfNeeded()
        startPathMonitorIfNeeded()
        if case .afterDelay = publicHubAccess, foregroundVisitStart == nil {
            beginForegroundVisit()
        }
        publicHubWaitsLogged = []
        running = true
        radio?.port.resume()
        runNumber += 1
        servers = Self.uniqueServers(newServers)
        self.displayName = displayName
        // A server whose address did not change keeps its reconnect delay and its count of
        // refused connections: the first attempt of the run goes out at once, but restarts
        // (foreground, background refresh) cannot reset a long wait to one second.
        let unchanged = Set(servers.filter { previous.contains($0) }.map(Self.interfaceID))
        backoffs = backoffs.filter { unchanged.contains($0.key) }
        denialWaits = denialWaits.filter { unchanged.contains($0.key) }
        refusedConnections = refusedConnections.filter { unchanged.contains($0.key) }
        let ids = servers.map(Self.interfaceID)
        for interface in router.interfaces where !ids.contains(interface) {
            router.removeInterface(interface)
        }
        for interface in ids {
            router.addInterface(interface)
        }
        for server in previous where !servers.contains(where: { $0.id == server.id }) {
            emit(.serverStatus(id: server.id, .disconnected))
        }
        let nodes = servers.map { "\($0.endpoint.host):\($0.endpoint.port)" }.joined(separator: ", ")
        log("Starting: node\(servers.count > 1 ? "s" : "") \(nodes), destination \(ownDestination.hex)"
            + ", link cost \(configuration.linkCost)")
        relayReported = false
        seed(knownPeers)
        updateRelaySelection()
        prepareAnnounceStamp()
        let run = runNumber
        let interval = configuration.tickInterval.isFinite ? max(0.01, configuration.tickInterval) : 1
        // A tolerance of a tenth of the interval lets macOS coalesce the tick with other
        // timers while the app is in the background. Every deadline the tick checks (proofs,
        // paths, links, the silence timeout, the periodic inbox check) is compared with the
        // clock, so a late tick only acts that much later, never skips a deadline.
        let tolerance = Duration.seconds(interval * Self.periodicTimerTolerance)
        suspension.lastTick = now()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval), tolerance: tolerance)
                guard let self, await self.tick(run: run) else { return }
            }
        }
        for server in servers {
            startConnection(to: server, run: run)
        }
        if servers.isEmpty {
            setStatus(.disconnected)
        }
    }

    /// Starts the connection loop of one server.
    ///
    /// - Parameter notBefore: When the first attempt may start; nil for now. Until then the
    ///   server reads as waiting to reconnect at that time, with `reason`.
    func startConnection(to server: ServerEndpoint, run: Int, notBefore: Date? = nil, reason: String? = nil) {
        // Out of reach until it connects, also when that never happens in this run.
        serverLostAt[Self.interfaceID(server)] = now()
        connectionTasks[Self.interfaceID(server)] = Task { [weak self] in
            if let notBefore, let self {
                await self.waitBeforeFirstAttempt(until: notBefore, reason: reason, server: server, run: run)
            }
            await self?.runConnection(run: run, server: server)
        }
    }

    /// Reports the wait before the first attempt of a restarted loop and sleeps until then.
    func waitBeforeFirstAttempt(until: Date, reason: String?, server: ServerEndpoint, run: Int) async {
        let wait = until.timeIntervalSince(now())
        guard wait > 0, isCurrent(run) else { return }
        setServerStatus(Self.interfaceID(server), .waitingToReconnect(retryAt: until, reason: reason ?? "Reconnecting"))
        try? await Task.sleep(for: .seconds(wait))
    }

    /// Brings the run in line with a new list of servers: connects the new ones, closes the
    /// removed ones, and reconnects one whose address changed. The others keep their
    /// connection, links, and paths. A new server whose host is paused or blocked gets one
    /// attempt (`grantUserAttemptIfPaused`). Before `start` it does nothing.
    func updateServers(_ newServers: [ServerEndpoint]) {
        guard running else { return }
        let updated = Self.uniqueServers(newServers)
        let previous = servers
        let run = runNumber
        servers = updated
        for old in previous {
            let replacement = updated.first { $0.id == old.id }
            if replacement == nil {
                log("Server \(old.endpoint.host):\(old.endpoint.port) removed")
                closeServer(Self.interfaceID(old), forget: true)
            } else if replacement?.endpoint != old.endpoint {
                log("Server \(old.endpoint.host):\(old.endpoint.port) changed its address")
                closeServer(Self.interfaceID(old), forget: false)
            }
        }
        for server in updated {
            let interface = Self.interfaceID(server)
            router.addInterface(interface)
            if connectionTasks[interface] == nil {
                log("Server \(server.endpoint.host):\(server.endpoint.port) added")
                // Added, re-added, turned on, or edited by the user: an explicit request, so a
                // paused host gets one attempt.
                grantUserAttemptIfPaused(server)
                startConnection(to: server, run: run)
            }
        }
        announceAfterServerLoss()
        updateAggregateStatus(forceReport: false)
    }

    /// Closes one server's connection and stops its loop. With `forget` its paths, announce
    /// records, and status go too (the server was removed); otherwise it is reconnected.
    func closeServer(_ interface: InterfaceID, forget: Bool) {
        connectionTasks.removeValue(forKey: interface)?.cancel()
        router.interfaceDisconnected(interface)
        if let current = connections.removeValue(forKey: interface) {
            current.queue.finish()
            current.interface.stop()
            noteConnectionEnded(current, closedByServer: false)
            announceWritten(on: interface, connection: current.number, failed: true)
            settleWrittenAnnounce(of: current, lost: false)
            dropLinks(onConnection: current.number, lost: false)
            requeueAfterConnectionLoss(current.number)
        }
        if let responder = responders[interface] {
            responderDefaultMTU[interface] = responder.defaultMTUUntil
        }
        responders[interface] = nil
        announceSchedules[interface] = nil
        announceWanted.remove(interface)
        closeReasons[interface] = nil
        backoffs[interface] = nil
        denialWaits[interface] = nil
        refusedConnections[interface] = nil
        serverLostAt[interface] = nil
        settledLostServers.remove(interface)
        if forget {
            router.removeInterface(interface)
            responderDefaultMTU[interface] = nil
            announceNotBefore[interface] = nil
            statuses[interface] = nil
            if let id = Self.serverID(interface) {
                emit(.serverStatus(id: id, .disconnected))
            }
        }
    }

    /// Until when the sockets of this engine must stay open to live `minimumSessionDuration`,
    /// by the system clock: the latest `TCPClientInterface.holdUntil` of the live connections
    /// and of the ones closed recently, which linger. Nil when none needs more time.
    func connectionsHeldUntil() -> Date? {
        recentInterfaces.removeAll { $0.holdUntil == nil }
        let live = connections.values.compactMap { $0.interface.holdUntil }
        return (live + recentInterfaces.compactMap(\.holdUntil)).max()
    }

    /// Ends the run: closes the links politely (LINKCLOSE), closes the connection, stops
    /// reconnecting, and settles the messages still in progress: those inside their retry
    /// window go back to the app as queued (it sends them again after the next start), the
    /// others fail. A `start` that comes while the links close wins: the new run goes on.
    func stop() async {
        let run = runNumber
        let wasRunning = running
        running = false
        // First of all: nothing leaves by radio any more, not even while the servers are told goodbye.
        pauseRadio()
        // Its link closes with the run; that is no failed attempt.
        endActiveRelayCopy()
        endNotifierRequests()
        // Where each message stands before the connections close (which gives back the
        // transmissions of the lost connection), so that `resume` goes on from there.
        let standing = outbound.mapValues { (phase: $0.phase, transmissions: $0.transmissions) }
        await closeLinksPolitely()
        // `start` ended the old run itself; what follows would close the new one.
        guard run == runNumber else { return }
        let stopped = servers
        endTransport()
        running = false
        runNumber += 1
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            if isWithinWindow(message) {
                log("MESSAGE \(id) set aside until the next start")
                outbound[id]?.paused = standing[id] ?? (message.phase, message.transmissions)
                reportAttemptState(id)
                finish(id, keep: true)
                emit(.outbound(id: id, status: .queued))
            } else {
                fail(id, reason: "The messenger was stopped before the message was delivered")
            }
        }
        directAttempts.copies = [:]
        directAttempts.repeats = [:]
        directAttempts.linkRequests = [:]
        endInboxSync(failure: .interrupted, resumable: true)
        if wasRunning {
            log("Stopped")
        }
        for server in stopped {
            emit(.serverStatus(id: server.id, .disconnected))
        }
        setStatus(.disconnected)
        emitPacingIfChanged()
    }

    /// Stops everything for good, when the engine is released.
    func shutdown() {
        stopRadio()
        endTransport()
        running = false
        runNumber += 1
        stampTask?.cancel()
        stampTask = nil
        endActiveRelayCopy()
        endNotifierRequests()
        useSilentService(nil)
        for task in preparationTasks.values {
            task.cancel()
        }
        preparationTasks = [:]
        for opening in openingLinks.values {
            opening.task.cancel()
        }
        openingLinks = [:]
        for task in preparingReports.values {
            task.cancel()
        }
        preparingReports = [:]
    }

    /// Sends our announce as soon as possible on every connected server, within each node's
    /// announce rate limit. Returns false when no server is connected (nothing is queued).
    @discardableResult
    func announceNow() -> Bool {
        radio?.announceWanted = true
        guard isConnected else {
            log("ANNOUNCE requested while not connected: it will be sent after the next connect")
            return false
        }
        announceWanted.formUnion(connections.keys)
        sendAnnounceIfReady()
        return true
    }

    /// Changes the display name of the following announces.
    func setDisplayName(_ name: String) {
        displayName = name
    }

    /// Sets what the following announces on the servers say about our status. The log never names the text.
    func setAnnouncedStatus(_ status: AnnouncedStatus) {
        guard announcedStatus != status else { return }
        announcedStatus = status
        switch status {
        case .none: log("STATUS our announces carry none")
        case .text: log("STATUS our next announces carry the public status")
        case .cleared: log("STATUS our next announces clear the public status")
        }
    }

    /// The stamp of our destination, once generated.
    func currentAnnounceStamp() -> Data? {
        announceStampValue
    }

    /// Accepts a message to send and starts its delivery. A message that ended earlier with the
    /// same id is retried: the same LXMF message goes to a relay again, unless a relay already
    /// stored it, which is reported again instead.
    ///
    /// - Parameters:
    ///   - id: The app's id of the message.
    ///   - destination: The recipient's `lxmf.delivery` hash.
    ///   - content: The text.
    ///   - sentAt: The time written into the message.
    ///   - retryUntil: The end of the retry window; nil for `deliveryWindow` from `sentAt`.
    ///   - pacedFrom: For a message resumed after a relaunch, its last attempt: the new message
    ///     waits for its retry delay after it (see `resumeWait`).
    ///   - attachments: The photo, files and voice note sent with the text.
    ///   - directOnly: Never deposit the message on a relay (the user confirmed Send directly).
    ///   - reply: The original this message answers (`LXMFReply` fields), or nil.
    ///   - contact: The contact card the message carries (`LXMFContactCard` fields), or nil.
    func send(
        id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?, pacedFrom: Date? = nil,
        attachments: LXMFAttachmentFields = LXMFAttachmentFields(), directOnly: Bool = false, reply: OutgoingReply? = nil,
        contact: SharedContact? = nil
    ) {
        guard outbound[id] == nil else {
            log("MESSAGE \(id) is already being sent; ignored")
            return
        }
        if let node = retired[id]?.storedOn {
            log("MESSAGE \(id) is already stored on a relay; not sent again")
            emit(.outbound(id: id, status: .storedForDelivery(at: now(), node: node)))
            return
        }
        emit(.outbound(id: id, status: .queued))
        let length = content.utf8.count
        guard destination.count == RNSHash.truncatedLength else {
            emit(.outbound(id: id, status: .failed(reason: "The address is not valid")))
            return
        }
        guard destination != ownDestination else {
            emit(.outbound(id: id, status: .failed(reason: "Messages to yourself are not supported")))
            return
        }
        guard length > 0 || !attachments.isEmpty else {
            emit(.outbound(id: id, status: .failed(reason: "The message is empty")))
            return
        }
        guard replyAcceptable(id, reply: reply), contactAcceptable(id, contact: contact, recipient: destination),
              attachmentsAcceptable(id, content: content, attachments: attachments, reply: reply) else { return }
        guard length <= maximumContentLength else {
            emit(.outbound(id: id, status: .failed(
                reason: "The message is too long (\(length) bytes; at most \(maximumContentLength))"
            )))
            return
        }
        knownContacts.insert(destination)
        let timestamp = sentAt.timeIntervalSince1970.isFinite ? sentAt.timeIntervalSince1970 : now().timeIntervalSince1970
        let windowStart = now()
        let deadline = retryUntil ?? Date(timeIntervalSince1970: timestamp).addingTimeInterval(max(0, configuration.deliveryWindow))
        if var earlier = retired.removeValue(forKey: id), earlier.destination == destination,
           earlier.message.content == Data(content.utf8), earlier.message.timestamp == timestamp,
           hasSameFields(earlier, attachments: attachments, reply: reply, contact: contact) {
            retiredOrder.removeAll { $0 == id }
            // The earlier message keeps the marker choice it was built with (and its hash).
            receiptState.overrides[id] = nil
            earlier.directOnly = directOnly
            earlier.reportedProgress = nil
            // A retry: the same message, its stamps and deposits, through a relay again. A
            // message that may not use a relay starts its direct attempts again.
            earlier.phase = .queued
            if relaysAreOff || directOnly {
                earlier.returnToDirect()
            } else {
                earlier.stage = earlier.stage == .relay || earlier.directLinkAttempts > 0 ? .relay : .direct
            }
            earlier.directSince = nil
            earlier.directSentAt = nil
            earlier.firstCopyAt = nil
            earlier.linkRequests = 0
            earlier.preparingAhead = nil
            earlier.unreachableNodes = []
            earlier.userRetry = true
            earlier.relayReported = false
            earlier.depositTransfer = nil
            earlier.depositLink = nil
            earlier.directTransfer = nil
            earlier.failedTransfers = [:]
            earlier.windowStart = windowStart
            earlier.deadline = deadline
            earlier.retryDelay = nil
            earlier.pathRetryDelay = nil
            earlier.pathRetryCount = 0
            earlier.lastRelayFailure = nil
            earlier.depositUnconfirmed = false
            earlier.waitingReported = false
            earlier.reportedAttempt = nil
            outbound[id] = earlier
            outboundOrder.append(id)
            log("MESSAGE \(id) retried (\(earlier.stage == .relay ? "through a relay" : "directly"))")
            advance(id)
            return
        }
        let message = withReceiptMarker(withProfileMarker(LXMFMessage(
            destinationHash: destination,
            sourceHash: ownDestination,
            timestamp: timestamp,
            content: content,
            fields: Self.contentFields(attachments: attachments, reply: reply, contact: contact)
        )), for: id)
        var entry = OutboundMessage(
            id: id, destination: Data(destination), message: message, windowStart: windowStart, deadline: deadline
        )
        entry.directOnly = directOnly
        entry.leavesRelayCopy = true
        entry.radioUse = .text
        entry.userRetry = retired[id] != nil
        if let wait = resumeWait(lastAttemptAt: pacedFrom, since: Date(timeIntervalSince1970: timestamp)) {
            entry.lastAttemptAt = pacedFrom
            entry.phase = .retryWait(until: min(wait, deadline))
            entry.resumesOnRoute = true
        }
        if pacedFrom != nil {
            // Repeated before the relaunch: that time does not start again.
            entry.firstCopyAt = Date(timeIntervalSince1970: timestamp)
        }
        outbound[id] = entry
        outboundOrder.append(id)
        log("MESSAGE \(id) queued for \(destination.hex) (\(length) B)" + (reply == nil ? "" : ", a reply") + (contact == nil ? "" : ", a contact card")
            + (entry.hasRetryWindow ? ", trying until \(clock.string(from: deadline))" : ""))
        advance(id)
    }

    /// Hands back a message that was in progress before `stop()` or before a relaunch, keeping
    /// its pacing, so that suspending and resuming the app (or relaunching it) does not send a
    /// path request and a transmission for every pending message each time.
    ///
    /// - A message set aside by `stop()` goes on from where it stood: waiting for its next
    ///   attempt, for a path, or for a delivery proof (its transmissions count again, and their
    ///   proofs are accepted); one that was in the middle of an attempt waits as below.
    /// - Any other message waits until its retry delay after `lastAttemptAt` has passed (see
    ///   `resumeWait`), or starts at once when it was never attempted.
    ///
    /// The recipient's announce or a propagation node that appears ends the wait early, as for
    /// any message waiting to retry. For a message too long for one packet the engine asks for the
    /// recipient's path, so that the answer ends it (`lookForRouteToResume`).
    func resume(
        id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?,
        attachments: LXMFAttachmentFields = LXMFAttachmentFields(), directOnly: Bool = false, reply: OutgoingReply? = nil,
        contact: SharedContact? = nil
    ) {
        guard outbound[id] == nil else {
            log("MESSAGE \(id) is already being sent; ignored")
            return
        }
        let timestamp = sentAt.timeIntervalSince1970.isFinite ? sentAt.timeIntervalSince1970 : now().timeIntervalSince1970
        guard var earlier = retired[id], earlier.storedOn == nil, earlier.destination == destination,
              earlier.message.content == Data(content.utf8), earlier.message.timestamp == timestamp,
              hasSameFields(earlier, attachments: attachments, reply: reply, contact: contact) else {
            // A new launch: the message as `send` makes it, paced by its last attempt. A message
            // a relay already stored is reported as stored by `send`.
            if retired[id]?.storedOn == nil {
                retired[id] = nil
                retiredOrder.removeAll { $0 == id }
            }
            send(
                id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil, pacedFrom: lastAttemptAt,
                attachments: attachments, directOnly: directOnly, reply: reply, contact: contact
            )
            return
        }
        earlier.directOnly = directOnly
        retired[id] = nil
        retiredOrder.removeAll { $0 == id }
        // The earlier message keeps the marker choice it was built with (and its hash).
        receiptState.overrides[id] = nil
        let standing = earlier.paused ?? (phase: .queued, transmissions: earlier.transmissions)
        earlier.paused = nil
        earlier.userRetry = false
        // The wait for a relay starts with the next copy: an answer to an earlier one may have
        // come while the engine was stopped.
        earlier.directSince = nil
        earlier.directSentAt = nil
        earlier.preparingAhead = nil
        if let retryUntil {
            earlier.deadline = retryUntil
        }
        if let lastAttemptAt, lastAttemptAt > (earlier.lastAttemptAt ?? .distantPast) {
            earlier.lastAttemptAt = lastAttemptAt
        }
        emit(.outbound(id: id, status: .queued))
        switch standing.phase {
        case .retryWait, .waitingForPath:
            earlier.phase = standing.phase
        case .awaitingProof:
            earlier.phase = standing.phase
            earlier.transmissions = standing.transmissions
            for hash in earlier.packetHashes {
                let key = Data(hash.prefix(RNSHash.truncatedLength))
                proofIndex[key] = id
                lateProofs[key] = nil
            }
            lateProofOrder.removeAll { proofIndex[$0] == id }
        default:
            earlier.phase = resumeWait(lastAttemptAt: earlier.lastAttemptAt, since: earlier.windowStart)
                .map { .retryWait(until: min($0, earlier.deadline)) } ?? .queued
            // A deposit that may be stored already is not sent directly as well.
            earlier.resumesOnRoute = !earlier.depositUnconfirmed
        }
        if relaysAreOff, earlier.stage == .relay {
            // Relay selection turned Off while the message was set aside.
            earlier.returnToDirect()
        }
        outbound[id] = earlier
        outboundOrder.append(id)
        if case .awaitingProof = earlier.phase {
            noteTextSent(id, at: now())
        }
        if case .waitingForPath = earlier.phase {
            emit(.outbound(id: id, status: .waitingForPath))
        }
        log("MESSAGE \(id) resumed: \(Self.describe(earlier.phase, clock: clock))")
        advance(id)
    }

    /// When a resumed message attempted at `lastAttemptAt` may be attempted again: after the
    /// time it has been trying (since `start`), at least `retryInterval` and at most
    /// `maximumRetryInterval`, which follows the doubling delays of a message that keeps
    /// trying while the app runs. Nil when it may go at once.
    func resumeWait(lastAttemptAt: Date?, since start: Date) -> Date? {
        guard let last = lastAttemptAt, last.timeIntervalSince1970.isFinite else { return nil }
        let minimum = max(configuration.retryInterval, 0)
        let maximum = max(configuration.maximumRetryInterval, minimum)
        let gap = min(max(last.timeIntervalSince(start), minimum), maximum)
        let until = last.addingTimeInterval(gap)
        return until > now() ? until : nil
    }

    /// A short description of a phase for the log.
    static func describe(_ phase: OutboundMessage.Phase, clock: DateFormatter) -> String {
        switch phase {
        case .retryWait(let until): return "next attempt at \(clock.string(from: until))"
        case .waitingForPath(let deadline): return "waiting for a path until \(clock.string(from: deadline))"
        case .awaitingProof(let deadline): return "waiting for a delivery proof until \(clock.string(from: deadline))"
        default: return "trying now"
        }
    }

    /// Stops every further attempt for a message. It is kept aside, so that proofs of its
    /// earlier transmissions still count and a retry reuses its stamps and deposits. What is
    /// being uploaded of it stops, and so does the copy a stored message still has to leave on the
    /// MagHop inbox.
    func stopSending(id: UUID) {
        // Also those of a message a relay stored: a receipt confirmed it, or it was deleted.
        directAttempts.copies[id] = nil
        directAttempts.repeats[id] = nil
        storedTexts[id] = nil
        dropRelayCopies([id], reason: "no longer needed")
        guard let message = outbound[id] else { return }
        log("MESSAGE \(id) stopped by the user")
        finish(id, keep: true)
        if case .directSending(let linkID) = message.phase {
            cancelDeposit(message.directTransfer?.transferID, on: linkID)
        } else {
            cancelDeposit(message.depositTransfer, on: message.depositLink)
        }
    }

    // MARK: - Connection

    /// Connects to one server, reads the connection until it ends, and reconnects with that
    /// server's own backoff, for as long as the run lasts and the server is in the list.
    func runConnection(run: Int, server: ServerEndpoint) async {
        let id = Self.interfaceID(server)
        while isCurrent(run), servers.contains(server) {
            await resolveScopeIfNeeded(of: server.endpoint)
            guard isCurrent(run), servers.contains(server) else { return }
            if let pause = connectionPause(for: server.endpoint) {
                await waitOutShortSessionPause(pause, server: id, run: run)
                continue
            }
            switch publicHubGate(for: server.endpoint) {
            case .open:
                // A skip of the delay ("Retry now") covers this one socket.
                publicHubDelaySkips.remove(EnginePacing.hostKey(for: server.endpoint))
            case .delay(let until, let reason):
                await waitOutPublicHubDelay(until: until, reason: reason, server: server)
                continue
            case .background:
                await waitForPublicHubGate(server: server)
                continue
            case .refused:
                await waitOutPublicHubRefusal(server: server)
                continue
            }
            connectionCount += 1
            let number = connectionCount
            let endpoint = server.endpoint
            lastAttemptStarts[id] = now()
            setServerStatus(id, .connecting)
            log("Connecting to \(endpoint.host):\(endpoint.port)")
            let interface = TCPClientInterface(
                host: endpoint.host, port: endpoint.port, keepaliveInterval: configuration.keepaliveInterval,
                minimumSessionDuration: configuration.minimumSessionDuration
            )
            recentInterfaces.removeAll { $0.holdUntil == nil }
            recentInterfaces.append(interface)
            let stream = interface.start()
            var reason = Self.serverClosedReason
            var connectedAt: Date?
            for await event in stream {
                guard isCurrent(run) else {
                    interface.stop()
                    break
                }
                switch event {
                case .state(.connected):
                    connectedAt = now()
                    lastSessionStarts[EnginePacing.hostKey(for: endpoint)] = connectedAt
                    beginSessionRecord(for: interface, endpoint: endpoint)
                    didConnect(interface: interface, number: number, server: server)
                case .state(.failed(let message)):
                    reason = message
                case .state(.disconnected), .state(.connecting):
                    break
                case .frame(let frame):
                    handle(frame: frame, from: id)
                }
            }
            interface.stop()
            guard isCurrent(run), servers.contains(server) else { return }
            let closedByEngine = closeReasons[id] != nil
            // Only a close the server sent counts against the server (short sessions, refusals,
            // block signs); a connection lost on our side is no session the server saw end.
            let closedByServer = !closedByEngine && Self.isServerClose(reason)
            if let closeReason = closeReasons.removeValue(forKey: id) {
                reason = closeReason
            }
            didDisconnect(server: id, number: number, reason: reason, closedByServer: closedByServer)
            if let connectedAt, !closedByEngine {
                // The socket is closed: the session is counted here, not at the next launch.
                endSessionRecord(for: interface)
                if closedByServer {
                    let lasted = now().timeIntervalSince(connectedAt)
                    noteSessionEnded(on: endpoint, address: interface.remoteAddress, lasted: lasted)
                    noteBlockSignature(
                        on: endpoint, address: interface.remoteAddress, lasted: lasted,
                        bytesReceived: interface.statistics.bytesReceived
                    )
                }
            }
            settleWaiver(
                on: endpoint, lasted: closedByServer ? connectedAt.map { now().timeIntervalSince($0) } : nil,
                closedByEngine: closedByEngine
            )
            var backoff = backoffs[id] ?? makeBackoff()
            if let connectedAt {
                let lasted = now().timeIntervalSince(connectedAt)
                if lasted >= configuration.stableConnectionDuration {
                    backoff.reset()
                    refusedConnections[id] = nil
                } else if closedByServer, lasted < configuration.refusedConnectionWindow,
                          interface.statistics.bytesReceived == 0 {
                    refusedConnections[id, default: 0] += 1
                } else {
                    refusedConnections[id] = nil
                }
            }
            let refused = refusedConnections[id] ?? 0
            let refusing = refused >= max(1, configuration.refusedConnectionThreshold)
            if refusing {
                reason = ConnectionStatus.refusedReason + " (\(refused) times in a row)"
            }
            // The status shows when the next socket really opens: a public hub also keeps its
            // spacing from the start of the previous session.
            var delay = max(
                backoff.nextDelay(ceiling: refusing ? configuration.refusedReconnectMaximumDelay : nil),
                publicHubSpacingWait(for: endpoint)
            )
            if let connectedAt, !closedByEngine, endedWhileAway(connectedAt: connectedAt, endpoint: endpoint) {
                // Nothing failed: the connection ended while the app slept. The wait stays for the
                // next one, which is judged on its own.
                delay = 0
                backoff.reset()
            }
            backoffs[id] = backoff
            delay = denialWaits[id, default: LocalNetworkDenialWait()].delay(after: reason, scheduled: delay)
            setServerStatus(id, .waitingToReconnect(retryAt: now().addingTimeInterval(delay), reason: reason))
            let ended = "Connection\(servers.count > 1 ? " to \(endpoint.host):\(endpoint.port)" : "") ended (\(reason))"
            log(denialWaits[id]?.isHolding == true
                ? "\(ended); waiting for local network access"
                : ended + String(format: "; reconnecting in %.1f s", delay))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    /// Whether `run` is the current run and it has not been stopped.
    func isCurrent(_ run: Int) -> Bool {
        running && run == runNumber && !Task.isCancelled
    }

    /// Sets up a new connection to a server: its send queue, its link responder, and its
    /// announce schedule, then resumes the messages that wait for a connection.
    func didConnect(interface: TCPClientInterface, number: Int, server: ServerEndpoint) {
        let id = Self.interfaceID(server)
        let queue = SendQueue()
        let sender = Task { [weak self] in
            while let batch = await queue.nextBatch() {
                let failures = await interface.send(packets: batch.map(\.raw))
                await self?.didWrite(batch, on: id, connection: number, errors: failures)
            }
        }
        let connectedAt = now()
        let first = connections.isEmpty
        let afterBreak = first && disconnectedAt.map { connectedAt.timeIntervalSince($0) >= configuration.returnAbsence } ?? true
        let silentReturn = takeSilentReturn(at: connectedAt, afterBreak: afterBreak)
        if afterBreak || silentReturn == .full {
            returnedAt = connectedAt
        }
        if first {
            connectedSince = connectedAt
            disconnectedAt = nil
            // The time without any connection does not count (`isLost`).
            settledLostServers = []
        }
        serverLostAt[id] = nil
        settledLostServers.remove(id)
        connections[id] = Connection(
            number: number, server: id, interface: interface, queue: queue, sender: sender,
            connectedAt: connectedAt, wallConnectedAt: wallClock(),
            localAddress: listedAddress(interface.localAddress),
            tunnelInterfaceHash: TunnelSynthesis.interfaceHash(host: server.endpoint.host, port: server.endpoint.port)
        )
        closeReasons[id] = nil
        noteAddress(interface.remoteAddress, of: server.endpoint)
        // First packet of every new TCP connection, and only there: a reference node counts a
        // second synthesis on one connection as a protocol violation.
        presentTunnel(on: id)
        presentOwnPath(on: id)
        transportEpoch += 1
        _ = router.interfaceConnected(id)
        // Path requests of an earlier connection may have died with it (or with the node).
        pathRequests = [:]
        var responder = Self.makeResponder(identity: identity, configuration: configuration)
        responder.refusedSources = refusedSources
        responder.defaultMTUUntil = [responderDefaultMTU[id], smallPacketsUntil(on: id)].compactMap { $0 }.max()
        responders[id] = responder
        announceSchedules[id] = AnnounceSchedule(
            interval: configuration.announceInterval > 0 ? configuration.announceInterval : nil,
            start: connectedAt,
            initialDelay: firstAnnounceDelay(on: id, connectedAt: connectedAt)
        )
        announceWanted.remove(id)
        setServerStatus(id, .connected)
        log(servers.count > 1 ? "Connected to \(server.endpoint.host):\(server.endpoint.port)" : "Connected")
        // Before the check below picks its relay: this server may lead to the preferred one.
        connectionReturnedForPreferredRelay()
        if silentReturn != .none {
            leaveSilentRoute(to: chosenRelay ?? selectedRelay, for: id, at: connectedAt)
        }
        // Check the relay for messages stored while we were away, once a node is known: on the
        // first connect of the run, when the selected node's server comes back, and when no
        // server was heard for a while.
        let relayServer = selectedRelay.flatMap { router.path(to: $0, at: connectedAt)?.interface }
        if inboxResumeWanted {
            // An interrupted check goes on at once (see `startInboxSyncIfWanted`).
            inboxResumeOnConnect = true
        }
        if !relaysAreOff, first || relayServer == id || silentReturn != .none || inboxResumeWanted {
            syncWanted = true
            relayDiscoveryDeadline = connectedAt.addingTimeInterval(configuration.relayDiscoveryWait)
        }
        // A new connection looks for a chosen relay never heard at once, and its automatic
        // path requests start again from the first delay.
        requestChosenRelayPathIfUnknown(restart: true)
        requestPreferredRelayPathIfUnknown()
        if let node = chosenRelay ?? selectedRelay, relays[node]?.routeFailure != nil,
           !router.hasFreshPath(to: node, at: connectedAt) {
            requestPath(for: node)
        }
        requestPreferredRelayPathIfMissing(at: connectedAt)
        for id in outboundOrder {
            advance(id)
        }
        startInboxSyncIfWanted()
    }

    /// Seconds between a connect and its first announce: `announceDelay`, or later when this
    /// server carried our announce less than `effectiveReconnectAnnounceGap` seconds ago (by
    /// default the periodic announce interval, 15 minutes), so that a connection that keeps
    /// dropping (or an app that is opened and closed often) does not send a burst of announces
    /// that the node would flood to the whole network. A server that never carried our
    /// announce gets it after `announceDelay`.
    ///
    /// The last announce on the server is the router's record of this run, or the time saved
    /// by an earlier launch (`restorePacing`), so a relaunch waits for the gap too.
    ///
    /// The gap does not hold after a change of server (`latestPathWentToLostServer`,
    /// `pathOutrunsAnnounce`).
    func firstAnnounceDelay(on id: InterfaceID, connectedAt: Date) -> TimeInterval {
        let delay = max(0, configuration.announceDelay)
        if latestPathWentToLostServer() || pathOutrunsAnnounce() { return delay }
        let gap = configuration.effectiveReconnectAnnounceGap
        let saved = servers.first { Self.interfaceID($0) == id }.flatMap { ownAnnounceTimes[EnginePacing.key(for: $0.endpoint)] }
        let recorded = router.announceRates.record(for: ownDestination, on: id)?.lastAccepted
        guard gap.isFinite, gap > 0, let last = [saved, recorded].compactMap({ $0 }).max() else { return delay }
        // A time in the future (a clock set back) counts as now.
        return max(delay, min(last, connectedAt).addingTimeInterval(gap).timeIntervalSince(connectedAt))
    }

    /// Whether a server of the list has been out of reach for `lostServerDelay` while another one
    /// was connected. The time without any connection does not count: after it, one server always
    /// returns first, and each such return would cost an announce.
    func isLost(_ id: InterfaceID, at time: Date) -> Bool {
        guard connections[id] == nil, let lost = serverLostAt[id], let connectedSince, isConnected else { return false }
        return time.timeIntervalSince(max(lost, connectedSince)) >= configuration.lostServerDelay
    }

    /// Announces on the servers that stay connected when one that was told our path last has been
    /// out of reach for a while, once per loss.
    func announceAfterLostServers(at time: Date) {
        let lost = serverLostAt.keys.filter { !settledLostServers.contains($0) && isLost($0, at: time) }
        guard !lost.isEmpty else { return }
        settledLostServers.formUnion(lost)
        announceAfterServerLoss()
    }

    /// Whether a server that is lost, removed from the list or out of reach (`isLost`), was told
    /// our path, by an announce or a path response, and none of the other servers carried an
    /// announce since. The nodes that chose the lost server then still send what is for us there,
    /// and so does that server itself, which forgot the way through the others when we told it
    /// our path. Path responses to the other servers do not count: they do not travel to other
    /// nodes, only an announce does. An announce that went to both counts: which of the two the
    /// nodes behind them chose is unknown here. False again once one of the others carried an
    /// announce, so a loss costs one announce, within the rate limit.
    ///
    /// A server that is only not connected yet does not count: of several servers, one always
    /// connects first, and every launch would announce.
    func latestPathWentToLostServer() -> Bool {
        let time = now()
        let current = Set(servers.filter { !isLost(Self.interfaceID($0), at: time) }.map { EnginePacing.key(for: $0.endpoint) })
        let told = [ownAnnounceTimes, ownPathResponseTimes].flatMap { times in
            times.filter { !current.contains($0.key) }.values
        }
        guard let lost = told.max() else { return false }
        return lost >= (ownAnnounceTimes.filter { current.contains($0.key) }.values.max() ?? .distantPast)
    }

    /// Whether a server was told our path with a later emission time than our latest announce,
    /// as the only server in the list then, and the list has several servers now: its path would
    /// win over the other servers' until our next announce, also when our connection there is
    /// gone. One announce settles it.
    func pathOutrunsAnnounce() -> Bool {
        if radioOutrunsAnnounce { return true }
        guard servers.count > 1, let path = latestPathEmission else { return false }
        return path > (latestAnnounceEmission ?? .distantPast)
    }

    /// Announces soon on the servers that stay connected when the one that was told our path
    /// last was removed or is out of reach (`latestPathWentToLostServer`).
    func announceAfterServerLoss() {
        guard latestPathWentToLostServer() else { return }
        for id in onlineInterfaces {
            announceSchedules[id] = AnnounceSchedule(
                interval: configuration.announceInterval > 0 ? configuration.announceInterval : nil,
                start: now(), initialDelay: max(0, configuration.announceDelay)
            )
        }
    }

    // MARK: - Pacing across launches

    /// The state that paces the engine across launches (see `EnginePacing`).
    func pacingSnapshot() -> EnginePacing {
        let announces = ownAnnounceTimes.sorted { $0.value > $1.value }.prefix(EnginePacing.maximumAnnounceRecords)
        let responses = ownPathResponseTimes.sorted { $0.value > $1.value }.prefix(EnginePacing.maximumAnnounceRecords)
        let backoffs = relayFailures.entries
            .map { EnginePacing.RelayBackoff(node: $0.key, failures: $0.value.count, lastFailure: $0.value.last) }
            .sorted { ($0.lastFailure, $0.node.hex) > ($1.lastFailure, $1.node.hex) }
            .prefix(EnginePacing.maximumRelayRecords)
        let short = shortSessions.sorted { ($0.value.last, $0.key) > ($1.value.last, $1.key) }
            .prefix(EnginePacing.maximumShortSessionRecords)
        // The hosts of the current servers first, then the others by name.
        let current = Set(servers.map { EnginePacing.hostKey(for: $0.endpoint) })
        let rank = { (host: String) in current.contains(host) ? 0 : 1 }
        let addresses = hostAddresses.sorted { (rank($0.key), $0.key) < (rank($1.key), $1.key) }
            .prefix(EnginePacing.maximumHostAddresses)
        let rates = router.announceRates
        return EnginePacing(
            identity: ownDestination,
            announces: Dictionary(uniqueKeysWithValues: announces.map { ($0.key, $0.value) }),
            pathResponses: Dictionary(uniqueKeysWithValues: responses.map { ($0.key, $0.value) }),
            announceEmission: latestAnnounceEmission,
            pathEmission: latestPathEmission,
            relayBackoffs: Array(backoffs),
            lastAutomaticInboxCheck: lastAutomaticSync,
            shortSessions: Dictionary(uniqueKeysWithValues: short.map { ($0.key, $0.value) }),
            hostAddresses: Dictionary(uniqueKeysWithValues: addresses.map { ($0.key, $0.value) }),
            announceRates: rates.records.isEmpty ? nil : rates,
            inboxResumeWanted: inboxResumeWanted,
            downloadedTransientIDs: downloadedTransientIDs.mostRecent(EnginePacing.maximumDownloadedTransientIDs),
            answerTimes: savedAnswerTimes(),
            smallPacketServers: savedSmallPacketServers(),
            transferRates: fileRoutes.rates.saved(day: TransferRates.day(of: now()))
        )
    }

    /// Reports the pacing state when it changed since the last report.
    func emitPacingIfChanged() {
        let current = pacingSnapshot()
        guard current != reportedPacing else { return }
        reportedPacing = current
        emit(.pacing(current))
    }

    /// Takes back the pacing state of an earlier launch: the announce and path times per server, the
    /// back-offs of propagation nodes, the latest automatic inbox check, the short sessions
    /// with the addresses of the hosts, the announce rate records, the downloaded transient IDs,
    /// and an interrupted inbox check to resume. State of another
    /// identity is ignored; what this engine already knows and is newer wins.
    func restorePacing(_ pacing: EnginePacing) {
        guard pacing.identity == ownDestination else {
            log("PACING of another identity ignored")
            return
        }
        let time = now()
        for (key, date) in pacing.announces where date.timeIntervalSince1970.isFinite {
            // A saved time in the future (a clock set back) counts as now.
            let saved = min(date, time)
            if saved > (ownAnnounceTimes[key] ?? .distantPast) {
                ownAnnounceTimes[key] = saved
            }
        }
        for (key, date) in pacing.pathResponses where date.timeIntervalSince1970.isFinite {
            ownPathResponseTimes[key] = max(ownPathResponseTimes[key] ?? .distantPast, min(date, time))
        }
        // Files from before the emission time was saved: the same announce may have gone to more
        // servers for `announceReuseWindow`, so this is never later than the real one.
        let emission = pacing.announceEmission ?? pacing.lastAnnounce?.addingTimeInterval(-Self.announceReuseWindow)
        if let emission, emission.timeIntervalSince1970.isFinite {
            let known = min(emission, time.addingTimeInterval(86_400))
            latestAnnounceEmission = max(latestAnnounceEmission ?? known, known)
        }
        if let emission = pacing.pathEmission, emission.timeIntervalSince1970.isFinite {
            let known = min(emission, time.addingTimeInterval(86_400))
            latestPathEmission = max(latestPathEmission ?? known, known)
        }
        // Our next announce must carry a later emission time than the saved ones, even when the
        // clock went back since (see `nextAnnounceEmission`); a day ahead at most.
        if let last = (Array(pacing.announces.values) + pacing.pathResponses.values + [pacing.announceEmission, pacing.pathEmission].compactMap { $0 }).max(), last.timeIntervalSince1970.isFinite {
            let emitted = min(last, time.addingTimeInterval(86_400))
            lastAnnounceEmission = max(lastAnnounceEmission ?? emitted, emitted)
        }
        for backoff in pacing.relayBackoffs where backoff.node.count == RNSHash.truncatedLength {
            relayFailures.restore(backoff.node, count: backoff.failures, last: min(backoff.lastFailure, time))
        }
        if let check = pacing.lastAutomaticInboxCheck, check.timeIntervalSince1970.isFinite,
           min(check, time) > (lastAutomaticSync ?? .distantPast) {
            lastAutomaticSync = min(check, time)
        }
        for (host, record) in pacing.shortSessions where record.last.timeIntervalSince1970.isFinite && record.count > 0 {
            let restored = EnginePacing.ShortSessions(count: min(record.count, 1000), last: min(record.last, time))
            if let known = shortSessions[host], known.last >= restored.last { continue }
            shortSessions[host] = restored
        }
        for (host, address) in pacing.hostAddresses where hostAddresses[host] == nil
            && host.count <= 255 && !address.isEmpty && address.count <= 64 {
            hostAddresses[host] = address
        }
        if let rates = pacing.announceRates {
            router.announceRates.merge(rates, at: time)
        }
        if pacing.inboxResumeWanted {
            inboxResumeWanted = true
        }
        restoreAnswerTimes(pacing.answerTimes, at: time)
        restoreSmallPacketServers(pacing.smallPacketServers, at: time)
        fileRoutes.rates.restore(pacing.transferRates, day: TransferRates.day(of: time))
        // Oldest first, so that the most recent stay the most recent; what this run downloaded
        // already is newer and stays in front.
        let known = downloadedTransientIDs.recentFirst
        let restored = pacing.downloadedTransientIDs.prefix(EnginePacing.maximumDownloadedTransientIDs)
            .filter { $0.count == LXMFPropagationSync.transientIDLength }
        var merged = BoundedRecentSet<Data>(capacity: downloadedTransientIDs.capacity)
        for transientID in restored.reversed() {
            merged.insert(transientID)
        }
        for transientID in known.reversed() {
            merged.insert(transientID)
        }
        downloadedTransientIDs = merged
        reportedPacing = pacingSnapshot()
        persistHubGuard()
        log("PACING restored: \(pacing.announces.count) announce times, \(pacing.relayBackoffs.count) relay back-offs, "
            + "\(restored.count) downloaded messages\(pacing.inboxResumeWanted ? ", an interrupted inbox check to resume" : "")")
    }

    /// Forgets a server's connection that ended. Its links die with it.
    ///
    /// - Parameter closedByServer: Whether the server ended it, and not the network or the engine.
    func didDisconnect(server id: InterfaceID, number: Int, reason: String, closedByServer: Bool = false) {
        guard let current = connections[id], current.number == number else { return }
        // Asked before the connection is forgotten: it tells whether its local address is missing.
        let networkGone = isNetworkGone(on: id)
        current.queue.finish()
        connections[id] = nil
        noteConnectionEnded(current, closedByServer: Self.isServerClose(reason))
        serverLostAt[id] = now()
        router.interfaceDisconnected(id)
        // What the links peers open through this server learned about large packets outlives the
        // connection, and so does a connection that ended on the first of them, unless something
        // else explains its end: a suspension, the network, or the engine itself.
        let wasSuspended = endedWithSuspension(connectedAt: current.connectedAt, at: now())
        let endedOnPackets = !wasSuspended && (closedByServer || Self.isBrokenPipe(reason))
        // A server that closes while we still write shows up as a close or as a broken pipe, by
        // chance. Without a network, neither tells anything about the server.
        if endedOnPackets, !networkGone, awaitsLargePackets(onConnection: number, of: id) {
            largePacketsEndedConnection(to: id)
        }
        responderDefaultMTU[id] = responders[id].flatMap {
            $0.awaitsLargePackets && endedOnPackets ? now().addingTimeInterval(LinkResponder.defaultMTUPeriod) : $0.defaultMTUUntil
        }
        responders[id] = nil
        announceSchedules[id] = nil
        announceWanted.remove(id)
        announceWritten(on: id, connection: number, failed: true)
        settleWrittenAnnounce(of: current, lost: !closedByServer)
        dropLinks(onConnection: number, lost: endedOnPackets)
        requeueAfterConnectionLoss(number)
    }

    /// Puts back in the queue the messages that were in progress on the
    /// connection `number`, which is gone. A transmission that got no proof on
    /// a connection that died does not count against the retry budget, and a
    /// message waiting for a path may ask again on the next connection: a node
    /// that restarted has lost both the packet and the path request. While another
    /// server is still connected, messages waiting for a path keep waiting there.
    func requeueAfterConnectionLoss(_ number: Int) {
        if connections.isEmpty {
            linkPathWaits.removeAll()
            disconnectedAt = disconnectedAt ?? now()
        }
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            switch message.phase {
            case .sending, .awaitingProof:
                guard message.transmissionConnection == number else { continue }
                outbound[id]?.transmissions = max(0, message.transmissions - 1)
                outbound[id]?.phase = .queued
                outbound[id]?.directSince = nil
            case .waitingForPath, .linking:
                guard connections.isEmpty else { continue }
                outbound[id]?.phase = .queued
            case .queued, .preparing, .depositPreparing, .directSending, .depositing, .retryWait:
                // Link phases were settled by `dropLinks`; stamp searches go on.
                break
            }
        }
        if !connections.isEmpty {
            for id in outboundOrder where outbound[id]?.phase == .queued {
                advance(id)
            }
        }
        reportAttemptStates()
    }

    /// Closes every connection and cancels the tasks of the run.
    func endTransport() {
        cancelContactPathRequest()
        for task in connectionTasks.values {
            task.cancel()
        }
        connectionTasks = [:]
        tickTask?.cancel()
        tickTask = nil
        partTimer?.cancel()
        partTimer = nil
        closeReasons = [:]
        let closing = connections
        connections = [:]
        for (id, current) in closing {
            current.queue.finish()
            current.interface.stop()
            router.interfaceDisconnected(id)
            announceWritten(on: id, connection: current.number, failed: true)
            settleWrittenAnnounce(of: current, lost: false)
        }
        if !closing.isEmpty {
            dropLinks(onConnection: nil, lost: false)
            for current in closing.values {
                requeueAfterConnectionLoss(current.number)
            }
        }
        responders = [:]
        announceSchedules = [:]
        serverLostAt = [:]
        settledLostServers = []
        announceWanted = []
        statuses = [:]
        linkPathWaits = [:]
    }

    /// Puts a packet in the send queues of the connections of `interfaces`. Returns false
    /// when none of them is connected.
    @discardableResult
    func enqueue(_ raw: Data, purpose: OutgoingPurpose, on interfaces: [InterfaceID]) -> Bool {
        var queued = false
        for id in interfaces {
            guard let connection = connections[id] else {
                // Only the links that others opened by radio name it here.
                if id == Self.radioInterface, sendOnRadio(raw) { queued = true }
                continue
            }
            if connection.queue.add(OutgoingPacket(raw: raw, purpose: purpose)) {
                queued = true
            }
        }
        return queued
    }

    /// Reacts to the packets of one write having been written, or not.
    func didWrite(
        _ packets: [OutgoingPacket], on server: InterfaceID, connection number: Int, errors: [TCPClientInterface.SendError?]
    ) {
        for (packet, error) in zip(packets, errors) {
            didWrite(packet, on: server, connection: number, error: error)
        }
    }

    /// Reacts to a packet having been written, or not.
    func didWrite(_ packet: OutgoingPacket, on server: InterfaceID, connection number: Int, error: (any Error)?) {
        switch packet.purpose {
        case .announce:
            announceWritten(on: server, connection: number, failed: error != nil)
            log(error.map { "ANNOUNCE NOT SENT: \($0)" } ?? "SENT >  ANNOUNCE  \(packet.raw.count) B")
        case .pathResponse:
            log(error.map { "ANNOUNCE NOT SENT: \($0)" }
                ?? "SENT >  ANNOUNCE  \(packet.raw.count) B, a path response for this server")
        case .pathRequest(let destination):
            log(error.map { "PATH REQUEST for \(destination.hex) NOT SENT: \($0)" }
                ?? "SENT >  PATH REQUEST for \(destination.hex)  \(packet.raw.count) B")
        case .deliveryProof:
            log(error.map { "PROOF NOT SENT: \($0)" } ?? "SENT >  DELIVERY PROOF  \(packet.raw.count) B")
        case .link(let label):
            log(error.map { "\(label) NOT SENT: \($0)" } ?? "SENT >  \(label)  \(packet.raw.count) B")
        case .linkMessage(let id, let linkID):
            let label = Self.label(ofLinkPacket: packet.raw)
            log(error.map { "\(label) NOT SENT: \($0)" } ?? "SENT >  \(label)  \(packet.raw.count) B")
            if error == nil {
                linkMessageWritten(id, linkID: linkID)
            }
        case .message(let id, let copy):
            if let copy {
                messageWritten(id, copy: copy, connection: number, error: error)
            }
        case .tunnelSynthesis:
            log(error.map { "TUNNEL SYNTHESIS NOT SENT: \($0)" }
                ?? "SENT >  TUNNEL SYNTHESIS as \(RNSKitInfo.implementationName) \(RNSKitInfo.version)  \(packet.raw.count) B")
        }
    }

    // MARK: - Timers

    /// Runs the timers once. Returns false when the run is over.
    func tick(run: Int) -> Bool {
        guard isCurrent(run) else { return false }
        let time = now()
        noteSuspension(at: time)
        closeIfSilent()
        closeWithoutAddress(at: time)
        verifyWaivedConnections()
        if isConnected {
            for id in onlineInterfaces where announceSchedules[id]?.takeDue(at: time) != nil {
                announceWanted.insert(id)
            }
            announceAfterLostServers(at: time)
            sendAnnounceIfReady()
            repeatOwnPath(at: time)
            for id in onlineInterfaces {
                if let output = responders[id]?.tick(at: time) {
                    apply(output, on: id)
                }
            }
            restartSuspendedLinks(at: time)
            tickLinks(at: time)
            advanceNotifierRequests()
            reportTransferProgress()
        }
        if lastRouterCull.map({ time.timeIntervalSince($0) >= 60 }) ?? true {
            lastRouterCull = time
            router.cull(at: time)
        }
        emitPacingIfChanged()
        for (purpose, until) in linkPathWaits where time >= until && isConnected {
            switch purpose {
            case .relay(let node):
                linkPathWaits[purpose] = nil
                relays[node]?.routeFailure = .missing
                let awaitsServer = holdPreferredRelayForServer(node, at: time)
                linkFailed(purpose, linkID: nil, established: false, reason: "no current path",
                           recordFailure: !awaitsServer && isFirstExpiryOfPathRequest(to: node))
            case .delivery(let destination):
                // Leave the expired deadline in place until linkRoute chooses its fallback.
                resumePathWaiters(for: destination)
                linkPathWaits[purpose] = nil
            case .notifier:
                linkPathWaits[purpose] = nil
            }
        }
        expirePreviousRelay(at: time)
        tickChosenRelayLookup(at: time)
        updateRelaySelection()
        startInboxSyncIfWanted()
        for hash in receiver.expirePending(at: time) {
            deliveriesAwaitingKey[hash] = nil
            log("Signature of message \(hash.hex) never checked: the sender's key did not arrive")
        }
        tickSenderKeyLookups(at: time)
        syncMessagesAwaitingKey()
        pathRequests = pathRequests.filter { time.timeIntervalSince($0.value) < max(configuration.pathTimeout, configuration.pathRequestGate) }
        tickSyncRetry(at: time)
        tickPeriodicInboxCheck(at: time)
        tickRelayCopies(at: time)
        pruneDirectAttempts(at: time)
        pruneFileRoutes(at: time)
        sendDirectCopies(at: time)
        sendRepeats(at: time)
        tickRadio(at: time)
        for id in outboundOrder where !isOnRadio(id) {
            continueOverLink(id)
            if goToRelayIfDue(id, at: time) { continue }
            guard let message = outbound[id] else { continue }
            if message.hasRetryWindow, time >= message.deadline {
                switch message.phase {
                case .queued, .waitingForPath, .retryWait:
                    // The window is over: give up with the latest reason.
                    fail(id, reason: expiryReason(message))
                    continue
                default:
                    break
                }
            }
            switch message.phase {
            case .queued:
                // Every wait has a phase of its own, and whatever puts a message back in the queue
                // sends it on at once. One that is still here with a server connected would stay.
                advance(id)
            case .retryWait(let until) where time >= until:
                retryNow(id, direct: false)
            case .waitingForPath(let deadline) where time >= deadline:
                if message.waitedForFreshRoute || peers.entry(for: message.destination) != nil {
                    // The recipient's key is known but it did not answer: try a relay.
                    goToRelay(id, reason: "no delivery confirmation, and the recipient did not announce again")
                } else if isWithinWindow(message) {
                    // Still unknown: ask the network again, less and less often.
                    askPathAgain(id)
                } else {
                    // Without the recipient's key the message cannot be sealed for a relay either.
                    fail(id, reason: String(format: "The recipient was not found: no announce within %.0f s", configuration.pathTimeout))
                }
            case .awaitingProof(let deadline) where time >= deadline && message.retriesOnAnnounce:
                sendAgainOnAnnounce(id)
            case .awaitingProof(let deadline) where time >= deadline:
                router.markPathUnresponsive(message.destination)
                if message.transmissions >= configuration.maximumTransmissions, hasRelayCandidates {
                    // Direct delivery failed: deposit on a relay instead of waiting.
                    goToRelay(id, reason: "no delivery confirmation after \(message.transmissions) attempts")
                } else if message.transmissions >= configuration.maximumTransmissions,
                   !message.transmittedOnFreshRoute, !message.waitedForFreshRoute, configuration.staleRouteWait > 0 {
                    // Every transmission used a route from before this connection.
                    // The node has probably forgotten it: wait for the recipient's
                    // next announce, then try again with a full budget.
                    log("MESSAGE \(id): no proof on the old route; waiting for the recipient to announce again")
                    outbound[id]?.waitedForFreshRoute = true
                    outbound[id]?.transmissions = 0
                    outbound[id]?.directSince = nil
                    outbound[id]?.phase = .waitingForPath(deadline: time.addingTimeInterval(configuration.staleRouteWait))
                    emit(.outbound(id: id, status: .waitingForPath))
                } else if message.transmissions >= configuration.maximumTransmissions {
                    goToRelay(id, reason: "no delivery confirmation after \(message.transmissions) attempts")
                } else {
                    outbound[id]?.phase = .queued
                    log("MESSAGE \(id): no proof in time, sending again")
                    if message.transmissions == 1 {
                        // The route may be gone although it looks fresh: the recipient's own
                        // connection may have changed. The node looks for it, or asks it.
                        outbound[id]?.awaitsNewRoute = requestPath(for: message.destination)
                    }
                    advance(id)
                }
            default:
                break
            }
        }
        askForContactPaths(at: time)
        reportAttemptStates(at: time)
        return true
    }

    /// Closes the connection when the node, which has shown that it sends
    /// keepalives, has sent nothing for `silenceTimeout` seconds. The
    /// connection loop then reconnects. Without this, a node that rebooted
    /// can leave the TCP connection open but dead for many minutes.
    func closeIfSilent() {
        let timeout = configuration.silenceTimeout
        guard timeout.isFinite, timeout > 0 else { return }
        for (id, current) in connections where closeReasons[id] == nil {
            let statistics = current.interface.statistics
            guard statistics.keepalivesReceived > 0 else { continue }
            let silence = silentTime(of: current)
            guard silence >= timeout else { continue }
            let reason = String(format: "No data from the node for %.0f s", silence)
            log("\(reason): closing the connection")
            closeReasons[id] = reason
            current.interface.stop()
        }
    }

    // MARK: - Announces

    /// Starts generating the stamp of our destination, once per engine.
    func prepareAnnounceStamp() {
        guard announceStampValue == nil, stampTask == nil, !configuration.sendsRequestsOnly else { return }
        let identity = identity
        let value = configuration.announceStampValue
        log("Generating the announce stamp")
        let started = now()
        stampTask = Task { [weak self] in
            do {
                let result = try await AnnounceBuilder.generateStamp(
                    identity: identity, fullName: KnownAspect.lxmfDelivery.rawValue, value: value
                )
                await self?.stampGenerated(result, started: started)
            } catch {
                await self?.stampFailed(error)
            }
        }
    }

    /// Keeps the new stamp and sends an announce that was waiting for it.
    func stampGenerated(_ result: Stamp.SearchResult, started: Date) {
        stampTask = nil
        guard Self.stampIsUsable(result.stamp, identity: identity) else {
            log(String(format: "Announce stamp too weak (value %.2f); generating again", result.value))
            if running {
                prepareAnnounceStamp()
            }
            return
        }
        announceStampValue = result.stamp
        log(String(format: "Announce stamp ready: value %.2f after %llu rounds, %.2f s",
                    result.value, result.rounds, now().timeIntervalSince(started)))
        for id in onlineInterfaces {
            presentOwnPath(on: id)
        }
        sendAnnounceIfReady()
    }

    /// Notes that the stamp search ended without a stamp.
    func stampFailed(_ error: any Error) {
        stampTask = nil
        log("Announce stamp not generated: \(error)")
    }

    /// Sends our announce on the connected servers that want one, once the stamp is ready.
    /// A server whose node would block the announce for its rate gets it when the node
    /// accepts one again. Every server gets the same announce (one random hash), so a peer
    /// that hears it through two nodes sees one announce.
    ///
    /// An announce that is due on one server goes out on the other connected ones too, as the
    /// same packet: on one alone it would be newer than what the others have, and they would
    /// send what is for us through that server, although we are connected to them. The others
    /// then follow its schedule, so that the servers do not announce in turns.
    func sendAnnounceIfReady() {
        guard !announceWanted.isEmpty, let stamp = announceStampValue, !configuration.sendsRequestsOnly else { return }
        let time = now()
        let ready = onlineInterfaces.filter { id in
            announceWanted.contains(id) && (announceNotBefore[id].map { time >= $0 } ?? true)
        }
        guard let due = ready.first else { return }
        // Servers that got the latest announce moments ago, when that one is sent again below.
        let served = recentAnnounce.flatMap { recent in
            isReusable(recent.builtAt, name: recent.displayName, at: time) && recent.sentOn.isDisjoint(with: ready)
                ? recent.sentOn : nil
        } ?? []
        let others = onlineInterfaces.filter { id in
            !ready.contains(id) && !served.contains(id) && router.announceRates.allows(ownDestination, on: id, at: time)
        }
        let shared = InterfaceRouter.sharedAnnounceInterface
        let records = Dictionary(uniqueKeysWithValues: (ready + others + [shared]).compactMap { id in
            router.announceRates.record(for: ownDestination, on: id).map { (id, $0) }
        })
        let plan = router.takeAnnounce(for: ownDestination, on: ready + others, at: time)
        for id in plan.send {
            if others.contains(id) {
                announceSchedules[id] = announceSchedules[due]
            }
            announceWanted.remove(id)
            announceNotBefore[id] = nil
        }
        for (id, date) in plan.deferred where ready.contains(id) {
            announceNotBefore[id] = date
            log("ANNOUNCE held for the node's rate limit until \(clock.string(from: date))")
        }
        guard !plan.send.isEmpty else { return }
        let name = displayName.isEmpty ? nil : displayName
        let previousEmission = latestAnnounceEmission
        do {
            let packet: Data
            let carried: PublicStatusExtension
            if var recent = recentAnnounce, isReusable(recent.builtAt, name: recent.displayName, at: time),
               recent.sentOn.isDisjoint(with: plan.send) {
                // The same announce as on the other servers moments ago. A status that changed since waits
                // for the next one: it must not make those servers announce again.
                if recent.status != .absent, recent.status != announcedStatus.element(at: time) {
                    recent.packet = try prepareAnnounce(name: name, stamp: stamp, emitted: recent.emitted, status: .absent).packet
                    recent.status = .absent
                }
                packet = recent.packet
                carried = recent.status
                recent.sentOn.formUnion(plan.send)
                recentAnnounce = recent
            } else {
                let emitted = nextAnnounceEmission(at: time)
                let announce = try prepareAnnounce(name: name, stamp: stamp, emitted: emitted, status: announcedStatus.element(at: time))
                packet = announce.packet
                carried = announce.announce.publicStatus
                latestAnnounceEmission = emitted
                recentAnnounce = (packet, time, emitted, displayName, carried, Set(plan.send))
            }
            enqueue(packet, purpose: .announce, on: plan.send)
            for id in plan.send {
                if let key = announceKey(of: id), let connection = connections[id] {
                    announceBookings[id] = AnnounceBooking(
                        connection: connection.number, key: key, time: time, previousTime: ownAnnounceTimes[key],
                        previousEmission: previousEmission,
                        previousRecords: records.filter { $0.key == id || $0.key == shared }, status: carried
                    )
                    ownAnnounceTimes[key] = time
                }
            }
            emitPacingIfChanged()
        } catch {
            log("ANNOUNCE cannot be built: \(error)")
        }
    }

    /// Our announce, checked. A status that cannot be announced is left out: it must never keep us from
    /// announcing.
    func prepareAnnounce(
        name: String?, stamp: Data, emitted: Date, pathResponse: Bool = false, status: PublicStatusExtension
    ) throws -> LXMFDeliveryAnnounce {
        /// The announce with `status`.
        func prepare(_ status: PublicStatusExtension) throws -> LXMFDeliveryAnnounce {
            try LXMFDeliveryAnnounce.prepare(
                identity: identity, displayName: name, stamp: stamp, linkCost: configuration.linkCost, emitted: emitted,
                pathResponse: pathResponse, publicStatus: status
            )
        }
        guard status != .absent else { return try prepare(.absent) }
        do {
            return try prepare(status)
        } catch {
            log("STATUS cannot be announced: \(error)")
            return try prepare(.absent)
        }
    }

    /// Whether an announce built at `builtAt` with the display name `name` still serves for more
    /// servers at `time` (see `announceReuseWindow`).
    func isReusable(_ builtAt: Date, name: String, at time: Date) -> Bool {
        name == displayName && (0 ..< Self.announceReuseWindow).contains(time.timeIntervalSince(builtAt))
    }

    /// The key of a server in `ownAnnounceTimes`; nil when it is no longer in the list.
    func announceKey(of id: InterfaceID) -> String? {
        servers.first { Self.interfaceID($0) == id }.map { EnginePacing.key(for: $0.endpoint) }
    }

    /// Settles the pacing of an announce that left the queue of the server `id`. One that could
    /// not be written reached nobody: the server's announce time and its rate record go back to
    /// what they were, so that the next connect announces when it would have, and so does the
    /// shared record unless another server took the same announce.
    ///
    /// An announce still in the queue when its connection ends counts as failed at once, so that
    /// a quick reconnect does not wait for the gap of an announce that never left. What the
    /// connection `number` reports later changes nothing: the booking is settled, or belongs to
    /// a newer connection.
    func announceWritten(on id: InterfaceID, connection number: Int, failed: Bool) {
        guard let booking = announceBookings[id], booking.connection == number else { return }
        announceBookings[id] = nil
        guard failed else {
            announcesWrittenAt = booking.time
            if booking.status == .cleared { emit(.statusClearAnnounced(at: booking.time)) }
            keepWritten(booking, on: id)
            return
        }
        let othersHaveIt = announcesWrittenAt == booking.time
            || announceBookings.values.contains { $0.time == booking.time }
        giveBack(booking, on: id, shared: !othersHaveIt)
    }

    /// Gives back what an announce that reached nobody on the server `id` took from the pacing: the
    /// server's announce time and its rate record, and with `shared` the record of all servers.
    func giveBack(_ booking: AnnounceBooking, on id: InterfaceID, shared: Bool) {
        if ownAnnounceTimes[booking.key] == booking.time {
            ownAnnounceTimes[booking.key] = booking.previousTime
        }
        var returned = [id]
        if shared {
            returned.append(InterfaceRouter.sharedAnnounceInterface)
            // Nobody has this announce: the time other nodes know is that of the one before.
            latestAnnounceEmission = booking.previousEmission
        }
        for interface in returned
            where router.announceRates.record(for: ownDestination, on: interface)?.lastAccepted == booking.time {
            router.announceRates.restore(booking.previousRecords[interface], for: ownDestination, on: interface)
        }
        emitPacingIfChanged()
    }

    // MARK: - Peers

    /// Adds the announces persisted by the app and reports the valid ones.
    func seed(_ packets: [Data]) {
        var accepted = 0
        let time = now()
        defer { restoredLastHeard = [:] }
        for raw in packets {
            guard let packet = try? Packet(raw: raw), packet.packetType == .announce else { continue }
            if learn(announce: packet, at: time, seeded: true) {
                accepted += 1
            }
        }
        if !packets.isEmpty {
            log("Seeded \(accepted) of \(packets.count) known peers")
        }
    }

    /// Takes a received announce. Returns true when it is a valid `lxmf.delivery`
    /// announce of a peer, a valid `lxmf.propagation` announce of a node, or one of the notification
    /// service in use.
    ///
    /// - Parameter interface: The server it was heard on; nil for a seeded announce.
    @discardableResult
    func learn(announce packet: Packet, at time: Date, seeded: Bool, from interface: InterfaceID? = nil) -> Bool {
        // The stamp cost declared in our tunnel synthesis (`requiredAnnounceCost`), as a node with
        // default settings requires it.
        guard let announce = try? Announce(packet: packet), announce.isValid,
              announce.stampSatisfies(cost: Self.requiredAnnounceCost) else { return false }
        guard announce.aspect == .lxmfPropagation || announce.aspect == .lxmfDelivery else {
            return learnNotifier(announce, packet: packet, from: interface, at: time)
        }
        guard announce.destinationHash != ownDestination else {
            log("ANNOUNCE <  our own announce, hops=\(packet.hops)")
            return false
        }
        if announce.aspect == .lxmfPropagation {
            return learnRelay(announce, packet: packet, at: time, seeded: seeded, from: interface)
        }
        guard let recipient = try? LXMFRecipient(announcePacket: packet) else { return false }
        if !seeded, announce.destinationHash == chosenRelay {
            chosenRelayAnnouncedAsContact(announce.destinationHash)
        }
        var pathChanged = false
        let storedAt = seeded ? nil : storedAnnounceTime(announce, packet: packet, at: time)
        if !seeded, let interface {
            pathChanged = notePath(packet: packet, announce: announce, on: interface, at: time, storedAt: storedAt)
        }
        let emittedAt = announce.emittedAt
        // Without a time from the app, a persisted announce was heard when it was emitted, as far as
        // we can tell.
        let heardAt = seeded ? min(restoredLastHeard[announce.destinationHash] ?? emittedAt ?? time, time) : storedAt ?? time
        let entry = PeerEntry(
            announcement: PeerAnnouncement(
                destination: announce.destinationHash,
                displayName: announce.displayName,
                identityHash: announce.identityHash,
                heardAt: heardAt,
                hops: recipient.pathHops,
                rawPacket: packet.raw,
                publicStatus: announce.publicStatus,
                emittedAt: emittedAt
            ),
            recipient: recipient,
            randomHash: announce.randomHash,
            emittedAt: emittedAt,
            learnedAt: seeded ? heardAt : time,
            heardOnConnection: seeded ? 0 : (interface.flatMap { connections[$0]?.number } ?? 0),
            linkCost: announce.destinationStamp?.linkCost
        )
        let known = peers.entry(for: announce.destinationHash)
        let (remembered, updates) = receiver.remember(announce, at: time)
        if remembered {
            senderKeyArrived(announce.destinationHash)
        }
        let isNew = peers.offer(entry) == .updated
        if isNew {
            if !seeded {
                log("ANNOUNCE <  name=\(announce.displayName.map { "\"\($0)\"" } ?? "-")  dest=\(announce.destinationHash.hex)"
                    + "  hops=\(recipient.pathHops)")
            }
            emit(.peer(entry.announcement))
        } else if !seeded, announce.publicStatus != .absent, known?.randomHash != announce.randomHash {
            reportOlderStatus(of: entry)
        }
        // After the peer: the app knows the sender's name when its messages turn verified, and
        // anything it sends back on the verdict (a photo request, a receipt) finds the route.
        report(updates)
        if !seeded {
            let isLater = known?.emittedAt.map { earlier in emittedAt.map { $0 > earlier } ?? false } ?? true
            routeRefreshed(announce.destinationHash, news: RouteNews(
                isNewer: isNew && isLater, changesRoute: isNew || pathChanged,
                isFirstHere: !(known.map { isLiveConnection($0.heardOnConnection) } ?? false)
            ))
        }
        return true
    }

    /// Reports the public status of an announce that is older than the latest one of its contact: that
    /// one may have come by radio, without a status. It counts from when it was made.
    func reportOlderStatus(of entry: PeerEntry) {
        var announcement = entry.announcement
        if let emittedAt = entry.emittedAt { announcement.heardAt = min(announcement.heardAt, emittedAt) }
        emit(.olderPublicStatus(announcement))
    }

    /// Records the path of a valid announce heard on a server, reports where it was heard,
    /// and resumes links that waited for the path. Returns whether the path changed.
    ///
    /// - Parameter storedAt: For an announce of a contact that is no sign that it is there now, when
    ///   the contact was heard (`storedAnnounceTime`).
    @discardableResult
    func notePath(packet: Packet, announce: Announce, on interface: InterfaceID, at time: Date, storedAt: Date? = nil) -> Bool {
        let update = router.learnPath(from: packet, announce: announce, on: interface, at: time)
        if update.changedPath, servers.count > 1 {
            log("PATH to \(announce.destinationHash.hex) through \(interface), \(packet.hops + 1) hops")
        }
        if let id = Self.serverID(interface) {
            emit(.heard(destination: announce.destinationHash, server: id, at: storedAt ?? time))
            if storedAt != nil, update.changedPath || packet.context == AnnounceBuilder.pathResponseContext {
                emit(.pathFound(destination: announce.destinationHash, at: time))
            }
        }
        let destination = announce.destinationHash
        let purpose: OutboundLinkPurpose = announce.aspect == .lxmfPropagation ? .relay(destination) : .delivery(destination)
        if router.hasFreshPath(to: destination, at: time), linkPathWaits.removeValue(forKey: purpose) != nil {
            resumePathWaiters(for: destination)
        }
        return update.changedPath
    }

    /// Resumes all pending sends and the inbox check that share this destination.
    func resumePathWaiters(for destination: Data) {
        if notifier.services.contains(destination) { advanceNotifierRequests() }
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            switch message.phase {
            case .linking where message.destination == destination:
                outbound[id]?.phase = .queued
                advance(id)
            case .depositing(let node) where node == destination && message.depositTransfer == nil:
                outbound[id]?.phase = .queued
                advance(id)
            default:
                break
            }
        }
        if let run = inboxSync, run.node == destination, run.phase == .linking, openingLinks[.relay(destination)] == nil,
           !links.values.contains(where: { $0.purpose == .relay(destination) }) {
            openInboxLink()
        }
    }

    /// Resumes the messages to a destination whose announce was just heard on a live connection:
    ///
    /// - those waiting for a path;
    /// - those waiting for their next attempt, unless the announce only repeats a known one;
    /// - those waiting for an answer, when the recipient made the announce after the last one known
    ///   (`RouteNews.isNewer`): it is there now, and what was sent before may be lost. They go again
    ///   at once, but not before the latest copy had `proofGrace` for its proof, also when their
    ///   transmissions are used up. A link request without an answer is replaced in the same way;
    /// - those whose latest transmission used a route from before this connection (it was probably
    ///   dropped by a node that had forgotten the path), or that asked for a new route and got one:
    ///   once, after `freshRouteGrace`.
    ///
    /// One announce sends at most one copy of a message. `takeAnnounceRetry` limits how many
    /// announces do.
    func routeRefreshed(_ destination: Data, news: RouteNews) {
        let retries = mayRetry(on: news, to: destination) && takeAnnounceRetry(for: destination)
        refreshDirectCopies(to: destination, news: news, retries: retries && news.isNewer)
        let time = now()
        if retries, news.isNewer {
            replaceUnansweredLink(to: destination, at: time)
        }
        for id in outboundOrder {
            guard let message = outbound[id], message.destination == destination else { continue }
            switch message.phase {
            case .waitingForPath:
                outbound[id]?.phase = .queued
                advance(id)
            case .retryWait where retries:
                // The recipient is back: try the direct way again at once.
                retryNow(id, direct: true)
            case .awaitingProof(let deadline) where retries && news.isNewer:
                let retry = max(time, (message.directSentAt ?? time).addingTimeInterval(proofGrace(for: destination)))
                log("MESSAGE \(id): the recipient announced again; without a proof, sending again"
                    + (retry > time ? " at \(clock.string(from: retry))" : " now"))
                outbound[id]?.retriesOnAnnounce = true
                outbound[id]?.phase = .awaitingProof(deadline: min(deadline, retry))
                if retry <= time {
                    sendAgainOnAnnounce(id)
                }
            case .awaitingProof(let deadline) where (!message.transmittedOnFreshRoute || (message.awaitsNewRoute && news.changesRoute))
                && message.transmissions < configuration.maximumTransmissions:
                // The node may well have known the path: give the proof a few
                // seconds, then send again on the fresh route instead of
                // waiting for the whole proof timeout.
                let retry = min(deadline, time.addingTimeInterval(configuration.freshRouteGrace))
                log("MESSAGE \(id): the recipient was heard again; without a proof by then, sending again on the fresh route")
                outbound[id]?.transmittedOnFreshRoute = true
                outbound[id]?.awaitsNewRoute = false
                outbound[id]?.phase = .awaitingProof(deadline: retry)
            default:
                break
            }
        }
    }

    /// Sends a message again because its recipient made a new announce. The route is the new one,
    /// so it is neither marked as failed nor asked for.
    func sendAgainOnAnnounce(_ id: UUID) {
        guard outbound[id] != nil else { return }
        outbound[id]?.retriesOnAnnounce = false
        outbound[id]?.awaitsNewRoute = false
        outbound[id]?.phase = .queued
        advance(id)
    }

    /// Asks once per connection for the path to the recipient of a long message (a photo, a file)
    /// that was resumed and waits for its retry delay. The answer, or an announce, ends the wait
    /// (`routeRefreshed`); without a route the delay stays, so that opening the app again and again
    /// opens no links to contacts that are away.
    func lookForRouteToResume(_ id: UUID) {
        guard let message = outbound[id], message.resumesOnRoute, case .retryWait = message.phase, !fitsOnePacket(message),
              let peer = peers.entry(for: message.destination) else { return }
        if isLiveConnection(peer.heardOnConnection) {
            retryNow(id, direct: true)
            return
        }
        guard message.pathRequestConnection != transportEpoch else { return }
        outbound[id]?.pathRequestConnection = transportEpoch
        requestPath(for: message.destination)
    }

    // MARK: - Receiving

    /// Dispatches one de-framed packet received from a server. Malformed packets are
    /// dropped, and so are copies of packets already heard through any server.
    func handle(frame: Data, from interface: InterfaceID) {
        guard let packet = try? Packet(raw: frame) else {
            log("UNPARSEABLE frame of \(frame.count) B dropped")
            return
        }
        let time = now()
        switch router.filter(packet, on: interface, at: time) {
        case .accept, .acceptRepeatedAnnounce:
            break
        case .duplicate:
            if packet.packetType != .announce {
                log("DUPLICATE \(packet.packetType) packet for \(packet.destinationHash.hex) dropped")
            }
            return
        case .drop(let reason):
            log("DROPPED \(packet.packetType) packet for \(packet.destinationHash.hex): \(reason)")
            return
        }
        let addressedToResponder = responders[interface]?.isAddressed(packet) ?? false
        switch packet.packetType {
        case .announce:
            learn(announce: packet, at: time, seeded: false, from: interface)
        case .proof:
            if let id = proofIndex[packet.destinationHash] {
                deliveryProof(packet, for: id, at: time)
            } else if lateProofs[packet.destinationHash] != nil {
                lateDeliveryProof(packet, at: time)
            } else if isOutboundLinkPacket(packet) {
                receiveOnLink(packet, from: interface, at: time)
            } else if addressedToResponder, let output = responders[interface]?.receive(packet, at: time) {
                apply(output, on: interface)
            }
        case .data:
            if packet.destinationHash == TunnelSynthesis.controlDestinationHash {
                receiveTunnelSynthesis(packet, from: interface)
            } else if packet.destinationHash == PathRequest.controlDestinationHash {
                answerPathRequest(packet, from: interface)
            } else if packet.destinationHash == ownDestination {
                receiveOpportunistic(packet, from: interface, at: time)
            } else if isOutboundLinkPacket(packet) {
                receiveOnLink(packet, from: interface, at: time)
            } else if addressedToResponder {
                receiveOnResponder(packet, from: interface, at: time)
            }
        case .linkRequest:
            if addressedToResponder {
                log("LINKREQUEST <  for our destination, hops=\(packet.hops)")
                if let output = responders[interface]?.receive(packet, at: time) {
                    apply(output, on: interface)
                }
            }
        }
    }

    /// Opens a single-packet message for us, proves it on the server it came from, and
    /// delivers it.
    func receiveOpportunistic(_ packet: Packet, from interface: InterfaceID, at time: Date) {
        switch LXMFOpportunisticReceive.open(packet, identity: identity) {
        case .failure(let failure):
            log("DATA <  for our destination, \(packet.raw.count) B, not opened: \(failure)")
        case .success(let opened):
            // RNS.Transport drops a packet whose hash it has already seen, without proving it again.
            guard receivedPackets.insert(opened.packetHash) else {
                log("DATA <  duplicate packet \(opened.packetHash.hex) dropped")
                return
            }
            // A blocked source gets no proof: the block applies before the packet is accepted.
            if refusedSources.refuses(packed: opened.lxmfData) {
                logBlockedDrop("opportunistic message", source: LXMFSourceFilter.sourceHash(ofPacked: opened.lxmfData))
                return
            }
            log("DATA <  opportunistic message, \(packet.raw.count) B, packet \(opened.packetHash.hex)")
            // LXMRouter.delivery_packet proves the packet before it parses the message.
            if let proof = PacketProof.packet(provingPacketHash: opened.packetHash, identity: identity) {
                enqueue(proof, purpose: .deliveryProof, on: [interface])
            }
            deliver(opened.lxmfData, linkID: Self.opportunisticLinkID, linkIdentity: nil, route: .opportunistic, at: time)
        }
    }

    /// Unpacks, checks, and reports one LXMF message. Returns true when it was new and reported.
    /// `relay` is the propagation node it was downloaded from, if any.
    @discardableResult
    func deliver(
        _ data: Data, linkID: Data, linkIdentity: Data?, route: DeliveryRoute, relay: Data? = nil, at time: Date
    ) -> Bool {
        report(
            receiver.receive(plaintext: data, linkID: linkID, linkIdentityPublicKey: linkIdentity, at: time),
            route: route, relay: relay, at: time
        )
    }

    /// Reports one unpacked and checked LXMF message. Returns true when it was new and reported.
    /// `relay` is the propagation node it was downloaded from, if any.
    @discardableResult
    func report(
        _ result: Result<LinkLXMFDelivery, LXMFMessage.UnpackError>, route: DeliveryRoute, relay: Data? = nil, at time: Date
    ) -> Bool {
        let method = route.rawValue
        switch result {
        case .failure(let error):
            log("MESSAGE <  \(method): not an LXMF message: \(error)")
            return false
        case .success(let delivery):
            let message = delivery.message
            guard delivery.isForUs else {
                log("MESSAGE <  \(method): for another destination \(message.destinationHash.hex); dropped")
                dropFromAwaitingKey(delivery)
                return false
            }
            guard !reportedMessages.contains(message.hash) else {
                log("MESSAGE <  \(method): \(message.hash.hex) already received")
                lastInboundReport = (message.hash, false)
                return false
            }
            // Messages, receipts, profile and status messages from a blocked source are dropped
            // here, on every route (links, single packets, propagation node downloads), before
            // they are reported. Nothing is sent back.
            if refusedSources.refuses(source: message.sourceHash) {
                logBlockedDrop("\(method) message", source: message.sourceHash)
                dropFromAwaitingKey(delivery)
                return false
            }
            // A message from a sender we never heard: ask for its announce, which brings the
            // key that checks the signature.
            lookUpSenderKey(of: delivery, at: time)
            if delivery.isPendingVerification {
                awaitingKeyRoutes[message.hash] = route
            }
            defer { syncMessagesAwaitingKey() }
            if let reported = receiveDeliveryReceipt(delivery, route: route, at: time) {
                holdUntilVerified(delivery, route: route, at: time)
                return reported
            }
            if let reported = receiveProfileMessage(delivery, route: route, at: time) {
                holdUntilVerified(delivery, route: route, at: time)
                return reported
            }
            if let reported = receiveReaction(delivery, route: route, at: time) {
                return reported
            }
            let title = message.titleText
            let attachments = LXMFMessage.attachments(of: message)
            let contact = Self.receivedContact(message, attachments: attachments.fields)
            var content = message.contentText
            if let card = contact.card, content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // A card without its text gets one here, so that it is never an empty message.
                content = card.fallbackText
            }
            guard !(title.isEmpty && content.isEmpty && attachments.fields.isEmpty) else {
                log("MESSAGE <  \(method): \(message.hash.hex) carries no text and no attachments; ignored")
                return false
            }
            reportedMessages.insert(message.hash)
            lastInboundReport = (message.hash, true)
            let sentAt = message.timestamp.isFinite && abs(message.timestamp) < 1e11
                ? Date(timeIntervalSince1970: message.timestamp) : time
            let signature = Self.signature(delivery.signature)
            let via = relay.map { " via \($0.hex)" } ?? ""
            log("MESSAGE <  \(method)\(via) from \(message.sourceHash.hex), \(content.utf8.count) B, signature \(signature),"
                + " hash \(message.hash.hex)" + Self.attachmentSummary(attachments) + contact.summary)
            emit(.received(InboundMessage(
                messageHash: message.hash,
                source: message.sourceHash,
                sentAt: sentAt,
                receivedAt: time,
                title: title,
                content: content,
                signature: signature,
                route: route,
                requestsDeliveryReceipt: Self.requestsDeliveryReceipt(message),
                attachments: attachments.fields,
                droppedAttachments: attachments.droppedEntries,
                supportsProfilePhotos: Self.supportsProfilePhotos(message),
                supportsPersonalStatus: Self.supportsPersonalStatus(message),
                reply: InboundReply(LXMFReply.parse(fields: message.fields)),
                sharedContact: contact.card
            )))
            if route != .propagated, signature == .valid {
                contactIsThere(message.sourceHash, at: time)
            }
            return true
        }
    }

    /// Reports the late outcomes of signature checks, for messages that were reported.
    func report(_ updates: [LXMFSignatureUpdate]) {
        for update in updates where update.signature != .sourceUnknown && reportedMessages.contains(update.messageHash) {
            let signature = Self.signature(update.signature)
            log("Signature of message \(update.messageHash.hex) is now \(signature)")
            emit(.signatureUpdated(messageHash: update.messageHash, signature: signature))
            releaseHeldDelivery(for: update)
        }
        syncMessagesAwaitingKey()
    }

    /// Converts a signature verdict of RNSKit to the one of the contract.
    static func signature(_ status: LXMFSignatureStatus) -> MessageSignature {
        switch status {
        case .valid: return .valid
        case .invalid: return .invalid
        case .sourceUnknown: return .unknownSender
        }
    }

    /// Sends the packets of a server's link responder on that server and handles its events.
    func apply(_ output: LinkResponder.Output, on interface: InterfaceID) {
        trackIncomingTransfers(output, on: interface)
        noteFilesOffered(output, at: now())
        defer { watchIncomingParts() }
        for event in output.events {
            switch event {
            case .requestAccepted(let request, let value, let mtu):
                log(String(format: "LINK %@ accepted (key stamp %.2f, mtu %d)", request.linkID.hex, value, mtu))
            case .requestRejected(let request, let reason):
                log("LINK \(request?.linkID.hex ?? "-") refused: \(reason)")
            case .established(let linkID, let rtt):
                log(String(format: "LINK %@ established, rtt %.3f s", linkID.hex, rtt))
            case .data(let linkID, let plaintext, _, _):
                let linkIdentity = responders[interface]?.sessions[linkID]?.remoteIdentityPublicKey
                deliver(plaintext, linkID: linkID, linkIdentity: linkIdentity, route: .direct, at: now())
            case .duplicate(let linkID, let packetHash):
                log("LINK \(linkID.hex): duplicate packet \(packetHash.hex) dropped")
            case .resourceAdvertised(let linkID, let advertisement, let rejected):
                let size = advertisement?.dataSize.map { "\($0) B" } ?? "unknown size"
                log("LINK \(linkID.hex): resource offered (\(size))\(rejected ? ", rejected" : ", accepted")")
            case .keepalive:
                break
            case .identified(let linkID, let publicKey):
                log("LINK \(linkID.hex): sender identified as \(RNSHash.truncated(publicKey).hex)")
                report(receiver.linkIdentified(linkID: linkID, publicKey: publicKey, at: now()))
            case .stale(let linkID):
                log("LINK \(linkID.hex) stale")
            case .closed(let linkID, let reason):
                log("LINK \(linkID.hex) closed: \(reason)")
            case .dropped(let linkID, let reason):
                if reason == "data from a refused source" {
                    logBlockedDrop("link packet", source: nil)
                } else {
                    log("LINK \(linkID?.hex ?? "-"): packet dropped: \(reason)")
                }
            }
        }
        for transfer in output.transfers {
            switch transfer.event {
            case .resourceReceived(let resource):
                let session = responders[interface]?.sessions[transfer.linkID]
                let linkIdentity = session?.remoteIdentityPublicKey
                if let session, session.mtu > LinkRequest.defaultMTU, session.transfers.largePacketsProven {
                    noteLargePacketsCrossed(interface)
                }
                log("LINK \(transfer.linkID.hex): resource of \(resource.data.count) B received")
                let result = receiver.receive(resource: resource, linkID: transfer.linkID, linkIdentityPublicKey: linkIdentity, at: now())
                noteFileReceived(
                    try? result?.get(), bytes: min(resource.transferSize, resource.data.count), on: transfer.linkID, through: interface, at: now()
                )
                if let result {
                    report(result, route: .direct, at: now())
                }
            case .resourceFailed(let hash, _, let reason):
                log("LINK \(transfer.linkID.hex): resource \(hash.hex) failed: \(reason)")
            case .largePacketsLost:
                log("LINK \(transfer.linkID.hex): no large packet got through; links from peers use packets of"
                    + " \(LinkRequest.defaultMTU) B for \(Int(LinkResponder.defaultMTUPeriod)) s")
                if isNetworkGone(on: interface) {
                    responders[interface]?.defaultMTUUntil = smallPacketsUntil(on: interface)
                }
            case .dropped(let reason) where reason == "resource from a refused source":
                logBlockedDrop("link resource", source: nil)
            default:
                break
            }
        }
        for packet in output.packets {
            enqueue(packet, purpose: .link(Self.label(ofLinkPacket: packet)), on: [interface])
        }
    }

    /// A short label for a packet of the link protocol, for the log.
    static func label(ofLinkPacket raw: Data) -> String {
        guard let packet = try? Packet(raw: raw) else { return "LINK PACKET" }
        switch (packet.packetType, packet.context) {
        case (.proof, LinkPacket.Context.linkRequestProof): return "LINK PROOF"
        case (.proof, _): return "LINK PACKET PROOF"
        case (.data, LinkPacket.Context.keepalive): return "LINK KEEPALIVE ANSWER"
        case (.data, LinkPacket.Context.linkClose): return "LINKCLOSE"
        case (.data, LinkPacket.Context.resourceReceiverCancel): return "RESOURCE REJECT"
        default: return "LINK PACKET"
        }
    }

    // MARK: - Sending

    /// Moves a message forward as far as the current state allows. Nothing starts while the
    /// engine stops: closing its links then leaves their messages queued.
    func advance(_ id: UUID) {
        defer { reportAttemptState(id) }
        guard let message = outbound[id], running, canWrite || goesByRadio(message) else { return }
        switch message.phase {
        case .preparing, .sending, .awaitingProof, .waitingForPath, .linking, .directSending, .depositPreparing, .depositing,
             .retryWait:
            lookForRouteToResume(id)
            return
        case .queued:
            break
        }
        if goesByRadio(message) {
            advanceByRadio(id)
            return
        }
        leaveRadioToServers(id)
        if message.stage == .relay {
            if relaysAreOff {
                takeBackDeposit(id)
            } else {
                advanceRelay(id)
            }
            return
        }
        let current = transportEpoch
        if let peer = peers.entry(for: message.destination), !fitsOnePacket(message) {
            // Too long for one packet: over a link to the recipient.
            if message.directLinkAttempts >= max(1, configuration.directLinkAttempts) {
                if let reason = relayExcluded(message) {
                    waitForDirectLink(id, reason: reason)
                    return
                }
                goToRelay(id, reason: "\(message.directLinkAttempts) links to the recipient failed")
                return
            }
            let fresh = isLiveConnection(peer.heardOnConnection)
            if !fresh, message.pathRequestConnection != current {
                outbound[id]?.pathRequestConnection = current
                requestPath(for: message.destination)
            }
            advanceDirect(id, to: peer)
            return
        }
        if let peer = peers.entry(for: message.destination) {
            let fresh = isLiveConnection(peer.heardOnConnection)
            if !fresh, message.pathRequestConnection != current {
                // The route is from before this connection: the node may have
                // forgotten it. Send anyway, and ask once for a fresh path; its
                // announce triggers an immediate retransmission.
                outbound[id]?.pathRequestConnection = current
                requestPath(for: message.destination)
            }
            transmit(id, to: peer.recipient, freshRoute: fresh)
            return
        }
        let firstWait = configuration.pathRequestRetryTimes.first ?? configuration.pathTimeout
        outbound[id]?.phase = .waitingForPath(deadline: now().addingTimeInterval(firstWait))
        // One path request per message and connection; without an announce the message asks
        // again later (`askPathAgain`) while its window is open, and fails otherwise.
        let asks = message.pathRequestConnection != current
        if asks {
            outbound[id]?.pathRequestConnection = current
            requestPath(for: message.destination)
        }
        // The search is reported before the status, which would show for a moment without it.
        reportAttemptState(id)
        if !message.waitingReported {
            outbound[id]?.waitingReported = true
            emit(.outbound(id: id, status: .waitingForPath))
        }
        if asks {
            noteAttempt(id)
        }
    }

    /// Sends one stamped path request for `destination` on every connected server that has
    /// not carried one for it recently, unless one was sent within the path request gate.
    /// Returns whether a request was started, or the answer to one the engine sent on its own is
    /// still awaited (`EngineCore+ContactPaths`).
    @discardableResult
    func requestPath(for destination: Data) -> Bool {
        let time = now()
        if let last = pathRequests[destination], time.timeIntervalSince(last) < configuration.pathRequestGate {
            log("PATH REQUEST for \(destination.hex) already sent \(Int(time.timeIntervalSince(last))) s ago")
            return false
        }
        if let sentAt = contactPathRequest(to: destination, at: time) {
            log("PATH REQUEST for \(destination.hex) already sent \(Int(time.timeIntervalSince(sentAt))) s ago; waiting for its answer")
            return true
        }
        cancelContactPathRequest()
        // The engine paces path requests itself (per message, with a growing delay), so every
        // connected server gets this one; the router only records it.
        _ = router.takePathRequest(for: destination, at: time)
        let interfaces = onlineInterfaces
        guard !interfaces.isEmpty else {
            log("PATH REQUEST for \(destination.hex) not sent: not connected")
            return false
        }
        pathRequests[destination] = time
        var generator = SystemRandomNumberGenerator()
        let tag = Data((0 ..< RNSHash.truncatedLength).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        let transportID = transportID
        let run = runNumber
        contactPaths.otherStamps += 1
        Task { [weak self] in
            let result = try? await PathRequest.generateStamp(destinationHash: destination, tag: tag)
            await self?.pathStampEnded()
            guard let result else { return }
            await self?.sendPathRequest(
                destination: destination, tag: tag, transportID: transportID, stamp: result.stamp, run: run, on: interfaces
            )
        }
        return true
    }

    /// Notes that the search for the stamp of a path request ended.
    func pathStampEnded() {
        contactPaths.otherStamps -= 1
    }

    /// Queues a path request on `interfaces` once its stamp is ready.
    func sendPathRequest(destination: Data, tag: Data, transportID: Data, stamp: Data, run: Int, on interfaces: [InterfaceID]) {
        guard isCurrent(run) else { return }
        guard let packet = PathRequest.packet(destinationHash: destination, transportID: transportID, tag: tag, stamp: stamp) else {
            return
        }
        let time = now()
        var sent = false
        for id in interfaces {
            guard let connection = connections[id] else { continue }
            // The check for messages after a connect waits for nothing else.
            let isUrgent = inboxSync?.node == destination
            let wait = takePathRequestSlot(on: id, connection: connection, at: time, isUrgent: isUrgent)
            if wait <= 0 {
                if enqueue(packet, purpose: .pathRequest(destination), on: [id]) {
                    sent = true
                    pathRequestLeft(for: destination, at: time)
                }
                continue
            }
            sent = true
            let number = connection.number
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                await self?.sendPacedPathRequest(packet, destination: destination, run: run, on: id, connection: number)
            }
        }
        if !sent {
            log("PATH REQUEST for \(destination.hex) not sent: not connected")
        }
    }

    /// The seconds to wait before the next path request on the connection `id`, and books that
    /// slot. A node counts path requests per interface and limits them to 3 per second during
    /// the first 2 hours of a connection (8 afterwards; `ic_pr_burst_freq_new`); above that it
    /// stops searching on our behalf for a while. The engine spaces them by
    /// `pathRequestSpacing` and sends none in the first `pathRequestConnectDelay` of a
    /// connection, when the queued messages would otherwise ask all at once.
    ///
    /// - Parameter isUrgent: Whether the request leaves without that delay. The others booked their
    ///   slots after it, so it does not queue behind them, only behind another urgent one.
    func takePathRequestSlot(on id: InterfaceID, connection: Connection, at time: Date, isUrgent: Bool = false) -> TimeInterval {
        let earliest = connection.connectedAt.addingTimeInterval(configuration.pathRequestConnectDelay)
        if isUrgent {
            let last = urgentPathRequests[id].flatMap { $0.connection == connection.number ? $0.at : nil }
            let slot = max(time, last?.addingTimeInterval(configuration.pathRequestSpacing) ?? time)
            if slot.addingTimeInterval(configuration.pathRequestSpacing) <= earliest {
                urgentPathRequests[id] = (connection.number, slot)
                return slot.timeIntervalSince(time)
            }
        }
        let booked = pathRequestSlots[id].flatMap { $0.connection == connection.number ? $0.next : nil }
        let slot = max(time, earliest, booked ?? time)
        let gap = configuration.pathRequestSpacing + pathRequestDebt(on: id, connection: connection, at: slot)
        pathRequestSlots[id] = (connection.number, slot.addingTimeInterval(gap))
        return slot.timeIntervalSince(time)
    }

    /// Sends a path request whose paced slot came, if the run and the connection it was booked
    /// on are still the same.
    func sendPacedPathRequest(_ packet: Data, destination: Data, run: Int, on id: InterfaceID, connection number: Int) {
        guard isCurrent(run), connections[id]?.number == number else { return }
        if enqueue(packet, purpose: .pathRequest(destination), on: [id]) {
            pathRequestLeft(for: destination, at: now())
        }
    }

    /// Whether the relay path wait for `node` that just expired is the first to give up on the
    /// path request it waited for, and so the one that counts as a relay failure. Records it.
    ///
    /// A wait that starts within the path request gate sends no request of its own: a message
    /// that reaches the relay just after the inbox check's wait expired waits on the same
    /// request, and its expiry would otherwise count that one unanswered request a second time.
    /// Without a request on record (none could be sent), every expiry counts.
    func isFirstExpiryOfPathRequest(to node: Data) -> Bool {
        guard let askedAt = pathRequests[node] else { return true }
        guard countedRelayPathRequests[node] != askedAt else {
            log("PATH to \(node.hex) still missing: the same path request already counted as a failure")
            return false
        }
        countedRelayPathRequests[node] = askedAt
        return true
    }

    /// Restarts the path wait of the links to `destination` from the moment its path request
    /// leaves: a request held back by `pathRequestConnectDelay`, the spacing or its stamp still
    /// gives the node the full `linkPathWait` to answer, so a launch does not report a relay as
    /// unreachable before the node could reply.
    func pathRequestLeft(for destination: Data, at time: Date) {
        let until = time.addingTimeInterval(max(0, configuration.linkPathWait))
        for purpose in [OutboundLinkPurpose.relay(destination), .delivery(destination)] {
            guard let deadline = linkPathWaits[purpose], deadline < until else { continue }
            linkPathWaits[purpose] = until
        }
    }

    /// The recipient as seen through the server that knows its path, with that path's hops and
    /// next hop, and the servers to send on: the path's server, or every connected server
    /// when no path is known (the stored announce's route is then used as it is).
    func routed(_ recipient: LXMFRecipient) -> (recipient: LXMFRecipient, interfaces: [InterfaceID]) {
        let time = now()
        switch router.route(to: recipient.destinationHash, at: time) {
        case .path(let interface, _, _):
            guard let path = router.path(to: recipient.destinationHash, at: time) else { return (recipient, [interface]) }
            let viaPath = LXMFRecipient(
                destinationHash: recipient.destinationHash,
                publicKey: recipient.publicKey,
                ratchet: recipient.ratchet,
                stampCost: recipient.stampCost,
                displayName: recipient.displayName,
                pathHops: path.hops,
                receivedFrom: path.receivedFrom
            )
            return (viaPath, [interface])
        case .unknown:
            return (recipient, onlineInterfaces)
        }
    }

    /// Builds and queues one transmission of a message, after generating the
    /// message stamp when the recipient requires one. It goes out on the server that knows
    /// the recipient's path, with that path's next hop.
    func transmit(_ id: UUID, to storedRecipient: LXMFRecipient, freshRoute: Bool) {
        guard var message = outbound[id] else { return }
        let (recipient, interfaces) = routed(storedRecipient)
        if let cost = recipient.stampCost, message.stamp == nil || message.stampCost != cost {
            guard cost.isFinite, cost <= configuration.maximumMessageStampCost else {
                fail(id, reason: String(format: "The recipient requires too much work per message (stamp cost %.1f)", cost))
                return
            }
            prepareStamp(id, cost: cost)
            return
        }
        let built: LXMFOpportunisticDelivery
        do {
            built = try LXMFOpportunisticDelivery.build(
                message: message.message, signer: identity, recipient: recipient,
                stamp: recipient.stampCost == nil ? nil : message.stamp
            )
        } catch {
            fail(id, reason: "The message cannot be sent to this recipient: \(error)")
            return
        }
        message.transmissions += 1
        message.packetHashes.append(built.packetHash)
        message.recipientPublicKey = recipient.publicKey
        message.transmissionConnection = interfaces.first.flatMap { connections[$0]?.number }
        copyCount += 1
        let copy = copyCount
        message.latestCopy = copy
        message.copyWaitsOn = Set(interfaces.compactMap { connections[$0]?.number })
        message.transmittedOnFreshRoute = freshRoute
        message.phase = .sending
        outbound[id] = message
        proofIndex[Data(built.packetHash.prefix(RNSHash.truncatedLength))] = id
        let header = recipient.nextHop.map { "HEADER_2 via \($0.hex)" } ?? "HEADER_1"
        log("\(outboundLogPrefix(id))\(id) transmission \(message.transmissions) to \(recipient.destinationHash.hex), \(built.packet.count) B,"
            + " \(header), \(freshRoute ? "fresh" : "older") route, message \(built.packed.hash.hex), packet \(built.packetHash.hex)")
        if !enqueue(built.packet, purpose: .message(id, copy: copy), on: interfaces) {
            outbound[id]?.transmissions -= 1
            outbound[id]?.phase = .queued
        } else {
            noteAttempt(id)
        }
    }

    /// Generates the message stamp for `cost` in the background, then resumes the message.
    func prepareStamp(_ id: UUID, cost: Double) {
        guard let message = outbound[id] else { return }
        let messageID: Data
        do {
            messageID = try message.message.hash()
        } catch {
            fail(id, reason: "The message cannot be prepared: \(error)")
            return
        }
        cancelPreparationAhead(id)
        outbound[id]?.phase = .preparing
        log(String(format: "MESSAGE %@: generating a stamp of cost %.2f", id.uuidString, cost))
        preparationTasks[id] = Task { [weak self] in
            let result = try? await LXMFMessage.generateStamp(messageID: messageID, cost: cost)
            await self?.stampPrepared(id, cost: cost, stamp: result?.stamp)
        }
    }

    /// Resumes a message after its stamp search.
    func stampPrepared(_ id: UUID, cost: Double, stamp: Data?) {
        // A cancelled search must not end the one that replaced it, nor fail the message.
        guard !Task.isCancelled else { return }
        preparationTasks[id] = nil
        guard outbound[id]?.phase == .preparing else { return }
        guard let stamp else {
            fail(id, reason: "The message stamp could not be generated")
            return
        }
        outbound[id]?.stamp = stamp
        outbound[id]?.stampCost = cost
        outbound[id]?.phase = .queued
        advance(id)
    }

    /// Updates a message after the packet of its transmission `copy` was written on a connection, or
    /// failed to be. An earlier transmission says nothing about the message any more: the queue of a
    /// lost connection reports its packets when the message already left through another server.
    func messageWritten(_ id: UUID, copy: Int, connection number: Int, error: (any Error)?) {
        guard let message = outbound[id], message.phase == .sending, message.latestCopy == copy else { return }
        outbound[id]?.copyWaitsOn.remove(number)
        let time = now()
        if let error {
            switch error as? TCPClientInterface.SendError {
            case .notConnected?, .closed?:
                // The same packet may still leave through another server.
                guard outbound[id]?.copyWaitsOn.isEmpty == true else { return }
                // Nothing left: send again when the loss of the connection is noticed, on another
                // one or the next. `tick` looks after it otherwise.
                outbound[id]?.transmissions -= 1
                outbound[id]?.phase = .queued
                log("\(outboundLogPrefix(id))\(id) not written (\(error)); waiting for the connection")
                return
            case .packetTooLarge?, .invalidPacket?:
                fail(id, reason: "The message packet was refused: \(error)")
                return
            case .failed?, nil:
                // The node may have received it: wait for a proof as if it had, without calling it
                // Sent. The connection ends with this error, and the message goes again.
                log("\(outboundLogPrefix(id))\(id) write failed (\(error)); waiting for the connection")
            }
        }
        let wait = proofWait(for: message)
        outbound[id]?.phase = .awaitingProof(deadline: time.addingTimeInterval(wait))
        outbound[id]?.directSince = message.directSince ?? time
        outbound[id]?.directSentAt = time
        if let packetHash = message.packetHashes.last {
            noteCopy(packetHash, to: message.destination, on: answerRoute(to: message.destination, at: time), at: time)
        }
        noteTextSent(id, at: time)
        if error == nil { noteSentByServer(id) }
        noteOutboundRoute(id, .opportunistic)
        if !message.sentReported, error == nil {
            outbound[id]?.sentReported = true
            emit(.outbound(id: id, status: .sent(at: time)))
        }
    }

    /// Checks a proof addressed to one of our transmissions.
    func deliveryProof(_ packet: Packet, for id: UUID, at time: Date) {
        guard let message = outbound[id], let publicKey = message.recipientPublicKey,
              let packetHash = message.packetHashes.first(where: { $0.prefix(RNSHash.truncatedLength) == packet.destinationHash })
        else { return }
        let verdict = PacketProof.validate(packet, packetHash: packetHash, signerPublicKey: publicKey)
        switch verdict {
        case .validImplicit, .validExplicit:
            log("PROOF <  message \(id) delivered (\(verdict))")
            router.markPathResponsive(message.destination, at: time)
            let answerTime = noteAnswer(packetHash, at: time)
            let uploading = message.stage == .relay && !isDepositHandedOver(message)
            finish(id)
            if uploading {
                // The recipient has it: the rest of the upload is not needed.
                cancelDeposit(message.depositTransfer, on: message.depositLink)
            }
            emit(.outbound(id: id, status: .delivered(at: time)))
            contactIsThere(message.destination, answerTime: answerTime, at: time)
        default:
            log("PROOF <  for message \(id) refused: \(verdict)")
        }
    }

    /// Fails a message and forgets it.
    func fail(_ id: UUID, reason: String) {
        guard outbound[id] != nil else { return }
        log("MESSAGE \(id) failed: \(reason)")
        finish(id)
        emit(.outbound(id: id, status: .failed(reason: reason)))
    }

    /// Ends a message with a status that the app may retry (a relay failure or unconfirmed
    /// storage) and keeps it, so that a retry reuses its stamps and deposits.
    func retire(_ id: UUID, status: OutboundStatus) {
        guard outbound[id] != nil else { return }
        switch status {
        case .storedForDelivery(_, let node):
            log("MESSAGE \(id) stored for delivery on \(node.hex)")
        case .storageUnconfirmed(let node):
            log("MESSAGE \(id): storage on \(node.hex) unconfirmed")
        case .relayFailed(let failure):
            log("MESSAGE \(id): offline delivery failed (\(failure))")
        default:
            log("MESSAGE \(id): \(status)")
        }
        finish(id, keep: true)
        emit(.outbound(id: id, status: status))
    }

    /// Forgets a message that is delivered or failed. With `keep`, the message is retired:
    /// kept for a retry, and proofs of its earlier transmissions still count as delivery. One
    /// stored on a relay is never sent again, so only what identifies it is kept.
    func finish(_ id: UUID, keep: Bool = false) {
        guard let message = outbound.removeValue(forKey: id) else { return }
        outboundOrder.removeAll { $0 == id }
        radioFiles[id] = nil
        renewedByUser.remove(id)
        if keep, message.storedOn != nil {
            keepStoredText(message)
        } else {
            storedTexts[id] = nil
        }
        if !keep || message.storedOn == nil {
            directAttempts.copies[id] = nil
            directAttempts.repeats[id] = nil
        }
        for hash in message.packetHashes {
            let key = Data(hash.prefix(RNSHash.truncatedLength))
            proofIndex[key] = nil
            if keep, let publicKey = message.recipientPublicKey {
                lateProofs[key] = (id, hash, publicKey)
                lateProofOrder.append(key)
            }
        }
        // A repeated text has up to about 110 copies, or twice as many on two servers.
        if lateProofOrder.count > 1024 {
            for key in lateProofOrder.prefix(lateProofOrder.count - 1024) {
                lateProofs[key] = nil
            }
            lateProofOrder.removeFirst(lateProofOrder.count - 1024)
        }
        preparationTasks.removeValue(forKey: id)?.cancel()
        preparingReports.removeValue(forKey: id)?.cancel()
        if keep {
            var kept = message
            kept.phase = .queued
            if kept.storedOn != nil {
                kept.dropPayload()
            }
            retired[id] = kept
            retiredOrder.removeAll { $0 == id }
            retiredOrder.append(id)
            if retiredOrder.count > 64 {
                retired[retiredOrder.removeFirst()] = nil
            }
        }
    }

    /// Checks a proof of a transmission of a message that went to a relay meanwhile: the
    /// recipient got the direct copy after all.
    func lateDeliveryProof(_ packet: Packet, at time: Date) {
        guard let entry = lateProofs[packet.destinationHash] else { return }
        let verdict = PacketProof.validate(packet, packetHash: entry.packetHash, signerPublicKey: entry.publicKey)
        guard verdict == .validImplicit || verdict == .validExplicit else { return }
        let destination = outbound[entry.id]?.destination ?? retired[entry.id]?.destination
        let answerTime = noteAnswer(entry.packetHash, at: time)
        lateProofs = lateProofs.filter { $0.value.id != entry.id }
        directAttempts.copies[entry.id] = nil
        directAttempts.repeats[entry.id] = nil
        storedTexts[entry.id] = nil
        log("PROOF <  late proof: message \(entry.id) delivered")
        dropRelayCopies([entry.id], reason: "delivered")
        // Sent again meanwhile (Try again): the rest of an upload to a relay is not needed.
        let again = outbound[entry.id]
        let uploading = again.map { $0.stage == .relay && !isDepositHandedOver($0) } ?? false
        finish(entry.id)
        if uploading {
            cancelDeposit(again?.depositTransfer, on: again?.depositLink)
        }
        emit(.outbound(id: entry.id, status: .delivered(at: time)))
        if let destination {
            contactIsThere(destination, answerTime: answerTime, at: time)
        }
    }

    // MARK: - Events and log

    /// Reports one server's connection state, once per change, then the combined state.
    func setServerStatus(_ interface: InterfaceID, _ new: ConnectionStatus) {
        var changed = true
        if case .waitingToReconnect = new {
        } else if statuses[interface] == new {
            changed = false
        }
        statuses[interface] = new
        if changed, let id = Self.serverID(interface) {
            emit(.serverStatus(id: id, new))
        }
        if case .waitingToReconnect = new {
            updateAggregateStatus(forceReport: true)
        } else {
            updateAggregateStatus(forceReport: false)
        }
    }

    /// The combined state of the servers: connected when any is connected, else connecting
    /// when any is connecting, else waiting with the earliest retry (and the reason of the
    /// first such server in list order), else disconnected.
    func aggregateStatus() -> ConnectionStatus {
        let ordered = servers.compactMap { statuses[Self.interfaceID($0)] }
        if ordered.contains(.connected) { return .connected }
        if ordered.contains(.connecting) { return .connecting }
        var earliest: Date?
        var firstReason: String?
        for case .waitingToReconnect(let retryAt, let reason) in ordered {
            earliest = min(earliest ?? retryAt, retryAt)
            firstReason = firstReason ?? reason
        }
        if let earliest, let firstReason {
            return .waitingToReconnect(retryAt: earliest, reason: firstReason)
        }
        return .disconnected
    }

    /// Reports the combined state when it changed (or a new retry time, with `forceReport`).
    func updateAggregateStatus(forceReport: Bool) {
        guard running else { return }
        let new = aggregateStatus()
        if case .waitingToReconnect = new, forceReport {
            status = new
            emit(.connection(new))
            return
        }
        guard new != status else { return }
        status = new
        emit(.connection(new))
    }

    /// Reports a combined connection state, once per change.
    func setStatus(_ new: ConnectionStatus) {
        // A new retry time is always worth reporting; other states only when they change.
        if case .waitingToReconnect = new {
        } else if new == status {
            return
        }
        status = new
        emit(.connection(new))
    }

    /// Hands an event to the app.
    func emit(_ event: MessengerEvent) {
        if case .dropped = events.yield(event) {
            log("Event buffer full: the oldest event was dropped")
        }
    }

    /// Writes one log line when logging is on, and hands it to the activity log when one
    /// listens.
    func log(_ line: @autoclosure () -> String) {
        guard logHandler != nil || activityHandler != nil else { return }
        let time = now()
        let text = line()
        logHandler?("\(clock.string(from: time)) \(text)")
        activityHandler?(ActivityCapture(date: time, line: text))
    }
}
