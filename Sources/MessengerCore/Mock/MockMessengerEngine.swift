// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// A messaging engine that never touches the network, for tests and simulator screenshots.
///
/// It records every call. In the `.recording` behavior it emits only what a test passes to
/// `emit(_:)`. In the `.demo` behavior it also plays a small scripted network: it connects,
/// reports a few peers and messages, moves sent messages through their states, and echoes them.
public final class MockMessengerEngine: DisplayNameUpdating, ContactReachabilityReporting, DeliveryPathInspecting, RelayChoosing, ContactPathPreparing,
    LastHeardRestoring, @unchecked Sendable {
    /// How the mock reacts to calls.
    public enum Behavior: Sendable {
        /// Records calls; emits only what `emit(_:)` is given.
        case recording
        /// Records calls and plays a scripted network (see the type documentation).
        case demo
    }

    /// A call the app made.
    public enum Call: Equatable, Sendable {
        /// `start(servers:displayName:knownPeers:)`, with the first server's endpoint (see
        /// `startedServers` for all of them).
        case start(endpoint: NodeEndpoint, displayName: String, knownPeerCount: Int)
        /// `updateServers(_:)`.
        case updateServers([ServerEndpoint])
        /// `stop()`.
        case stop
        /// `announce()`.
        case announce
        /// `setDisplayName(_:)`.
        case setDisplayName(String)
        /// `send(id:to:content:sentAt:retryUntil:)`.
        case send(id: UUID, to: Data, content: String)
        /// `send(id:to:content:attachments:directOnly:sentAt:retryUntil:)` and its `resume`.
        case sendAttachments(id: UUID, to: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool)
        /// `stopSending(id:)`.
        case stopSending(UUID)
        /// `checkForMessages()`.
        case checkForMessages
        /// `setProfilePhotoMarker(since:)`.
        case setProfilePhotoMarker(Date?)
        /// `setRelayChoice(_:previous:)`.
        case setRelayChoice(RelayPreference, previous: PreviousRelayCollection?)
        /// `sendProfileMessage(id:to:payload:issuedAt:retryUntil:)`.
        case sendProfile(id: UUID, to: Data, payload: ProfilePayload)
        /// `setPersonalStatusMarker(since:)`.
        case setPersonalStatusMarker(Date?)
        /// `setAnnouncedStatus(_:)`.
        case setAnnouncedStatus(AnnouncedStatus)
        /// `sendStatusMessage(id:to:payload:issuedAt:retryUntil:)`.
        case sendStatus(id: UUID, to: Data, payload: StatusPayload)
        /// `setBlockedDestinations(_:)`.
        case setBlockedDestinations(Set<Data>)
        /// `send(id:to:content:attachments:directOnly:reply:sentAt:retryUntil:lastAttemptAt:)`.
        case sendReply(id: UUID, to: Data, content: String, reply: OutgoingReply)
        /// `send(id:to:content:contact:sentAt:retryUntil:lastAttemptAt:)`.
        case sendContact(id: UUID, to: Data, content: String, contact: SharedContact, resumed: Bool)
        /// `sendReaction(id:to:target:change:issuedAt:retryUntil:)`.
        case sendReaction(id: UUID, to: Data, target: Data, change: ReactionChange)
        /// `lookUpPath(for:)`.
        case lookUpPath(Data)
        /// `restoreMessagesAwaitingKey(_:)`, with the hashes of the messages.
        case restoreMessagesAwaitingKey([Data])
        /// `forgetMessagesAwaitingKey(from:)`.
        case forgetMessagesAwaitingKey(Set<Data>)
        /// `forgetRoutes(to:)`.
        case forgetRoutes(Set<Data>)
        /// `restoreRelayCopies(_:)`, with the ids of the messages.
        case restoreRelayCopies([UUID])
    }

    /// How the mock answers `lookUpPath(for:)` for a destination (`setPathLookup(_:for:)`).
    public enum PathLookupBehavior: Sendable {
        /// Takes the request; after `delay` seconds the path is reported as `path`, learned then.
        case answer(KnownDeliveryPath, after: TimeInterval)
        /// Takes the request and never answers.
        case silent
        /// Returns this start and never answers.
        case start(PathLookupStart)
    }

    /// What one call of `prepareContactPaths(recent:open:)` named.
    public struct ContactPathNeeds: Equatable, Sendable {
        /// The contacts to ask about after a connect.
        public let recent: [Data]
        /// The contact whose conversation is on screen.
        public let open: Data?
    }

    /// Our own destination hash.
    public let ownDestination: Data
    /// Largest message text, in UTF-8 bytes.
    public let maximumContentLength: Int
    /// How the mock reacts to calls.
    public let behavior: Behavior
    /// The connection story the demo network plays (demo behavior only).
    public let scenario: DemoScenario

    private let lock = NSLock()
    private var recordedCalls: [Call] = []
    private var startCount = 0
    private var latestServers: [ServerEndpoint] = []
    /// Ids of the messages already handed to `send`, so that a second send is a retry.
    private var sentIDs: Set<UUID> = []
    /// Number of `checkForMessages()` calls so far.
    private var checkCount = 0
    /// Whether the checks asked by the app keep running without an end (`holdChecks()`).
    private var holdsChecks = false
    /// The relay the demo network currently offers; set from the scenario at the first start.
    private var currentRelay: RelaySelection?
    /// Until when a check asked by the app is merged into the engine's own check after the
    /// first connect, as a real engine keeps one check in flight.
    private var mergeChecksUntil = Date.distantPast
    /// The contacts with an open direct link (`setDirectLink(_:isOpen:)`).
    private var directLinks: Set<Data> = []
    /// The cached paths `deliveryPath(to:)` reports (`setPath(_:for:)`); others have none.
    private var paths: [Data: DeliveryPathLookup] = [:]
    /// The full path reports (`setPathReport(_:for:)`); others derive from `paths`.
    private var pathReports: [Data: DeliveryPathReport] = [:]
    /// How `lookUpPath(for:)` answers, by destination; a silent request by default.
    private var pathLookups: [Data: PathLookupBehavior] = [:]
    /// The contacts of each `prepareContactPaths(recent:open:)`, in order.
    private var pathNeeds: [ContactPathNeeds] = []
    /// The times given with the latest `restoreLastHeard(_:)`.
    private var lastHeardTimes: [Data: Date] = [:]
    /// The path request gate the mock reports, in seconds.
    public var pathRequestGate: TimeInterval = 45
    /// How long `stopSending(id:)` takes: the real engine answers after a moment. Nil for at once.
    public var stopDelay: Duration?
    private let stream: AsyncStream<MessengerEvent>
    private let continuation: AsyncStream<MessengerEvent>.Continuation

    /// Creates a mock engine.
    ///
    /// - Parameters:
    ///   - ownDestination: The destination hash to report as ours.
    ///   - maximumContentLength: The limit to report for message text.
    ///   - behavior: Whether to play the scripted network.
    ///   - scenario: The connection story of the demo network.
    public init(
        ownDestination: Data,
        maximumContentLength: Int = MessageLimits.maximumContentLength,
        behavior: Behavior = .recording,
        scenario: DemoScenario = .normal
    ) {
        self.ownDestination = ownDestination
        self.maximumContentLength = maximumContentLength
        self.behavior = behavior
        self.scenario = scenario
        currentRelay = scenario.automaticRelay(prefersMagHopInboxes: true)
        (stream, continuation) = AsyncStream.makeStream(of: MessengerEvent.self)
    }

    /// Creates a mock engine for an identity, reporting its `lxmf.delivery` destination as ours.
    public convenience init(
        identity: Identity,
        maximumContentLength: Int = MessageLimits.maximumContentLength,
        behavior: Behavior = .recording,
        scenario: DemoScenario = .normal
    ) {
        self.init(
            ownDestination: identity.destinationHash(for: .lxmfDelivery),
            maximumContentLength: maximumContentLength,
            behavior: behavior,
            scenario: scenario
        )
    }

    deinit {
        continuation.finish()
    }

    /// Every call made so far, in order.
    public var calls: [Call] {
        lock.withLock { recordedCalls }
    }

    /// What each `prepareContactPaths(recent:open:)` named, in order. Not in `calls`: the app hands
    /// the list over whenever it may have changed.
    public var contactPathNeeds: [ContactPathNeeds] {
        lock.withLock { pathNeeds }
    }

    /// Records the contacts whose paths the engine may ask for (see `ContactPathPreparing`).
    public func prepareContactPaths(recent: [Data], open: Data?) async {
        lock.withLock { pathNeeds.append(ContactPathNeeds(recent: recent, open: open)) }
    }

    /// The times given with the latest `restoreLastHeard(_:)`. Not in `calls`: it comes before every
    /// `start`.
    public var restoredLastHeard: [Data: Date] {
        lock.withLock { lastHeardTimes }
    }

    /// Records when the persisted contacts were last heard (see `LastHeardRestoring`).
    public func restoreLastHeard(_ times: [Data: Date]) async {
        lock.withLock { lastHeardTimes = times }
    }

    /// The stream of events.
    public func events() -> AsyncStream<MessengerEvent> {
        stream
    }

    /// Emits an event, as the real engine would.
    public func emit(_ event: MessengerEvent) {
        continuation.yield(event)
    }

    /// Opens or closes the direct link to a contact, and reports the change as the real engine
    /// does: once per change.
    public func setDirectLink(_ destination: Data, isOpen: Bool) {
        let changed = lock.withLock {
            isOpen ? directLinks.insert(destination).inserted : directLinks.remove(destination) != nil
        }
        if changed {
            emit(.directLink(destination: destination, isOpen: isOpen))
        }
    }

    /// Sets what `deliveryPath(to:)` reports for a destination; nil removes the cached path.
    public func setPath(_ lookup: DeliveryPathLookup?, for destination: Data) {
        lock.withLock { paths[destination] = lookup }
    }

    /// Sets the full report `deliveryPathReport(to:)` gives for a destination; nil derives it
    /// from `setPath(_:for:)` again.
    public func setPathReport(_ report: DeliveryPathReport?, for destination: Data) {
        lock.withLock { pathReports[destination] = report }
    }

    /// Sets how `lookUpPath(for:)` answers for a destination.
    public func setPathLookup(_ behavior: PathLookupBehavior, for destination: Data) {
        lock.withLock { pathLookups[destination] = behavior }
    }

    /// The report set with `setPathReport(_:for:)`, else one derived from `setPath(_:for:)`: a
    /// known path through the first server, learned four minutes ago, expiring in a week. An
    /// open direct link measures 240 ms.
    public func deliveryPathReport(to destination: Data) async -> DeliveryPathReport {
        lock.withLock {
            if let report = pathReports[destination] {
                return report
            }
            let isOpen = directLinks.contains(destination)
            let roundTrip: TimeInterval? = isOpen ? 0.24 : nil
            switch paths[destination] ?? .noPath {
            case .directLink(let hops):
                return DeliveryPathReport(path: .noPath, linkRoundTrip: roundTrip, linkHops: isOpen ? .some(hops) : nil)
            case .known(let hops):
                let learned = Date().addingTimeInterval(-240)
                let path = KnownDeliveryPath(
                    hops: hops, server: latestServers.first, timestamp: learned,
                    expires: learned.addingTimeInterval(PathTable.defaultPathTimeout)
                )
                return DeliveryPathReport(path: .known(path), linkRoundTrip: roundTrip, linkHops: isOpen ? .some(hops) : nil)
            case .noPath:
                return DeliveryPathReport(path: .noPath, linkRoundTrip: roundTrip, linkHops: isOpen ? .some(nil) : nil)
            case .unavailable:
                return .unavailable
            }
        }
    }

    /// Records the call and answers as set with `setPathLookup(_:for:)`.
    public func lookUpPath(for destination: Data) async -> PathLookupStart {
        record(.lookUpPath(destination))
        let now = Date()
        let (behavior, gate) = lock.withLock { (pathLookups[destination] ?? .silent, pathRequestGate) }
        let sent = PathLookupStart.sent(at: now, eligibleAt: now.addingTimeInterval(gate))
        switch behavior {
        case .silent:
            return sent
        case .start(let start):
            return start
        case .answer(let path, let delay):
            later(delay) { engine in
                var fresh = path
                fresh.timestamp = Date()
                fresh.expires = fresh.timestamp.addingTimeInterval(PathTable.defaultPathTimeout)
                if let hops = fresh.hops {
                    engine.setPath(.known(hops: hops), for: destination)
                }
                let roundTrip = engine.lock.withLock { engine.pathReports[destination]?.linkRoundTrip }
                engine.setPathReport(DeliveryPathReport(path: .known(fresh), linkRoundTrip: roundTrip), for: destination)
            }
            return sent
        }
    }

    /// The contacts with an open direct link.
    public func openDirectLinks() async -> Set<Data> {
        lock.withLock { directLinks }
    }

    /// The path of the report set with `setPathReport(_:for:)`, else the path set with
    /// `setPath(_:for:)`, or `.noPath`; `.directLink` while a direct link is open, as the real
    /// engine reports it.
    public func deliveryPath(to destination: Data) async -> DeliveryPathLookup {
        lock.withLock {
            let lookup: DeliveryPathLookup
            switch pathReports[destination]?.path {
            case .known(let path)?: lookup = .known(hops: path.hops)
            case .expired?, .noPath?, .notConnected?: lookup = .noPath
            case .unavailable?: lookup = .unavailable
            case nil: lookup = paths[destination] ?? .noPath
            }
            guard directLinks.contains(destination) else { return lookup }
            switch lookup {
            case .known(let hops), .directLink(let hops): return .directLink(hops: hops)
            case .noPath, .unavailable: return .directLink(hops: nil)
            }
        }
    }

    /// The servers of the latest `start(servers:...)` or `updateServers(_:)`.
    public var startedServers: [ServerEndpoint] {
        lock.withLock { latestServers }
    }

    /// Records the call; in demo mode, connects and plays the scripted peers and messages.
    ///
    /// The first start follows the scenario (see `DemoScenario`); later starts, such as
    /// "Retry now", connect normally (an offline scenario keeps its peers and relay). With
    /// several servers the demo also reports one status per server: the first connects, the
    /// second connects a second later, and the others stay unreachable.
    public func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {
        lock.withLock { latestServers = servers }
        let endpoint = servers.first?.endpoint ?? NodeEndpoint(host: "", port: 0)
        record(.start(endpoint: endpoint, displayName: displayName, knownPeerCount: knownPeers.count))
        guard behavior == .demo else { return }
        // Started for the radio alone.
        guard !servers.isEmpty else { return emit(.connection(.disconnected)) }
        let isFirstStart = lock.withLock {
            startCount += 1
            return startCount == 1
        }
        playServerStatuses(servers, failure: isFirstStart ? scenario.firstFailure : nil)
        emit(.connection(.connecting))
        if isFirstStart {
            lock.withLock { mergeChecksUntil = Date().addingTimeInterval(Self.firstCheckDuration) }
        }
        if self.scenario.usesOfflineNetwork {
            later(0.4) { engine in
                engine.emit(.connection(.connected))
                engine.playOfflineNetwork(isFirstStart: isFirstStart)
            }
            return
        }
        let scenario = isFirstStart ? scenario : .normal
        switch scenario {
        case .lost:
            later(0.4) { engine in
                engine.emit(.connection(.connected))
                engine.playDemoNetwork(quiet: false)
            }
            later(1.5) { engine in
                engine.emit(.connection(.waitingToReconnect(
                    retryAt: Date().addingTimeInterval(45),
                    reason: "No data from the node for 30 s"
                )))
            }
        case .unreachable, .radioSend:
            later(0.4) { engine in
                engine.emit(.connection(.waitingToReconnect(
                    retryAt: Date().addingTimeInterval(600),
                    reason: DemoScenario.unreachable.firstFailure ?? ""
                )))
            }
        case .localNetworkDenied:
            later(0.4) { engine in
                engine.emit(.connection(.waitingToReconnect(
                    retryAt: Date().addingTimeInterval(600),
                    reason: DemoScenario.localNetworkDenied.firstFailure ?? ""
                )))
            }
        default:
            later(0.4) { engine in
                engine.emit(.connection(.connected))
                engine.playDemoNetwork(quiet: scenario == .quiet || scenario == .peerSearchQuiet)
            }
        }
    }

    /// Records the call; in demo mode, reports the statuses of the new servers.
    public func updateServers(_ servers: [ServerEndpoint]) async {
        lock.withLock { latestServers = servers }
        record(.updateServers(servers))
        guard behavior == .demo else { return }
        if servers.isEmpty { emit(.connection(.disconnected)) }
        playServerStatuses(servers)
        if !servers.isEmpty, scenario.firstFailure != nil {
            // The first failure is over with the server that had it.
            later(0.4) { engine in engine.emit(.connection(.connected)) }
        }
    }

    /// Plays one status per server (demo behavior): the first connects with the combined
    /// status, the second a second later, the others stay unreachable. In the `servers`
    /// scenario the second keeps closing the connection and the third connects.
    ///
    /// - Parameter failure: Why no server connects, when the scenario starts with a failure.
    private func playServerStatuses(_ servers: [ServerEndpoint], failure: String? = nil) {
        for (index, server) in servers.enumerated() {
            emit(.serverStatus(id: server.id, .connecting))
            switch index {
            case _ where failure != nil:
                later(0.4) { engine in
                    engine.emit(.serverStatus(id: server.id, .waitingToReconnect(
                        retryAt: Date().addingTimeInterval(600), reason: failure ?? ""
                    )))
                }
            case 1 where scenario.hasBoardServers:
                later(0.4) { engine in
                    engine.emit(.serverStatus(id: server.id, .connected))
                    engine.emit(.serverStatus(id: server.id, .waitingToReconnect(
                        retryAt: Date().addingTimeInterval(480), reason: ConnectionStatus.refusedReason
                    )))
                }
            case 2 where scenario.hasBoardServers:
                later(1.4) { engine in engine.emit(.serverStatus(id: server.id, .connected)) }
            case 0:
                later(0.4) { engine in engine.emit(.serverStatus(id: server.id, .connected)) }
            case 1:
                later(1.4) { engine in engine.emit(.serverStatus(id: server.id, .connected)) }
            default:
                later(0.4) { engine in
                    engine.emit(.serverStatus(id: server.id, .waitingToReconnect(
                        retryAt: Date().addingTimeInterval(600), reason: "Connection timed out after 10 seconds"
                    )))
                }
            }
        }
    }

    /// Reports that the announce of `destination` was heard at `at` through each server the
    /// demo connects (the first two, see `playServerStatuses(_:)`), as the engine does for
    /// every server an announce arrives on.
    private func emitHeard(_ destination: Data, at: Date) {
        for server in lock.withLock({ latestServers }).prefix(2) {
            emit(.heard(destination: destination, server: server.id, at: at))
        }
    }

    /// Records the call; in demo mode, reports the disconnection.
    public func stop() async {
        record(.stop)
        // Links die with the connection; the app clears its own state on the stop.
        lock.withLock { directLinks = [] }
        guard behavior == .demo else { return }
        emit(.connection(.disconnected))
    }

    /// Records the call. The demo network has nothing to stop: its scripted states simply end.
    public func stopSending(id: UUID) async {
        record(.stopSending(id))
        if let stopDelay { try? await Task.sleep(for: stopDelay) }
    }

    /// Records the call.
    public func announce() async {
        record(.announce)
    }

    /// Records the call.
    public func setDisplayName(_ displayName: String) async {
        record(.setDisplayName(displayName))
    }

    /// Records the call; in demo mode, moves the message through scripted states.
    ///
    /// The texts of `DemoNetwork.scriptedDeliveries` stop at their listed state. Otherwise text
    /// containing "fail" fails, text containing "wait" stays waiting for a path, and anything
    /// else is sent, delivered, and echoed back by the recipient.
    public func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {
        record(.send(id: id, to: destination, content: content))
        let isRetry = lock.withLock { !sentIDs.insert(id).inserted }
        emit(.outbound(id: id, status: .queued))
        guard behavior == .demo else { return }
        let lowered = content.lowercased()
        if isRetry {
            playOfflineRetry(id: id)
        } else if scenario.sendsOfflineMessage, content == DemoNetwork.offlineOutgoing {
            playOfflineDelivery(id: id, to: destination)
        } else if let final = DemoNetwork.scriptedDeliveries[content] {
            switch final {
            case .queued:
                break
            case .waitingForPath:
                later(0.6) { $0.emit(.outbound(id: id, status: .waitingForPath)) }
            case .sent:
                later(0.5) { $0.emitSent(id, to: destination) }
            case .delivered:
                later(0.5) { $0.emitSent(id, to: destination) }
                later(1.0) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
            case .failed(let reason):
                later(0.6) { $0.emit(.outbound(id: id, status: .waitingForPath)) }
                later(1.4) { $0.emit(.outbound(id: id, status: .failed(reason: reason))) }
            case .preparing, .sendingToRelay, .storedForDelivery, .storageUnconfirmed, .relayFailed, .retrying:
                later(0.5) { $0.emit(.outbound(id: id, status: final)) }
            }
        } else if lowered.contains("fail") {
            later(0.6) { $0.emit(.outbound(id: id, status: .waitingForPath)) }
            later(1.4) { $0.emit(.outbound(id: id, status: .failed(reason: "No path to the recipient."))) }
        } else if lowered.contains("wait") {
            later(0.6) { $0.emit(.outbound(id: id, status: .waitingForPath)) }
        } else {
            later(0.5) { $0.emitSent(id, to: destination) }
            later(1.2) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
            later(1.8) { engine in
                engine.emit(.received(InboundMessage(
                    messageHash: Data(UUID().uuidString.utf8).prefix(32),
                    source: destination,
                    sentAt: Date(),
                    receivedAt: Date(),
                    title: "",
                    content: "Echo: \(content)",
                    signature: .valid
                )))
            }
        }
    }

    /// Reports a transmission: over the direct link when one is open to the recipient, else as
    /// one packet, then the sent status.
    private func emitSent(_ id: UUID, to destination: Data) {
        let linked = lock.withLock { directLinks.contains(destination) }
        // The hash of the built message, so a reply or a reaction can name it.
        emit(.outboundMessage(id: id, messageHash: Self.demoHash(for: id), requestsReceipt: false))
        emit(.outboundRoute(id: id, route: linked ? .direct : .opportunistic))
        emit(.outbound(id: id, status: .sent(at: Date())))
    }

    /// The LXMF hash the demo gives the message `id`: 32 bytes derived from the id, the same on
    /// every attempt.
    static func demoHash(for id: UUID) -> Data {
        withUnsafeBytes(of: id.uuid) { Data($0) + Data($0) }
    }

    /// How long after the first start a check asked by the app joins the engine's own first
    /// check instead of starting another one.
    static let firstCheckDuration: TimeInterval = 6

    /// Makes every later check asked by the app report Checking and never end, for screenshots
    /// of a running check (`--screen refresh-checking`).
    public func holdChecks() {
        lock.withLock { holdsChecks = true }
    }

    /// Records the call; in demo mode, checks the relay for messages.
    ///
    /// During the first `firstCheckDuration` seconds after the first start the call joins the
    /// engine's own check after connecting, and does nothing else.
    ///
    /// After a failed check of the scenario the first retry succeeds: `off-sync-none` finds a
    /// relay and is up to date, `off-sync-fail` downloads the four missing messages of two
    /// chats. Any other check finishes at once with nothing new, or fails when there is no relay.
    public func checkForMessages() async {
        record(.checkForMessages)
        guard behavior == .demo else { return }
        let count: Int? = lock.withLock {
            // The app's check on becoming active at launch joins the engine's own first check.
            guard Date() >= mergeChecksUntil else { return nil }
            checkCount += 1
            return checkCount
        }
        guard let count else { return }
        if lock.withLock({ holdsChecks }) {
            emit(.inboxSync(.checking))
            return
        }
        switch (scenario, count) {
        case (.offSyncNone, 1):
            setRelay(DemoNetwork.northRidge)
            emit(.inboxSync(.checking))
            later(0.9) { $0.emit(.inboxSync(.finished(at: Date(), downloaded: 0))) }
        case (.offSyncFail, 1):
            let remaining = DemoNetwork.offlineBatch.filter { !$0.isInPartialDownload }
            emit(.inboxSync(.checking))
            later(0.6) { $0.emit(.inboxSync(.downloading(completed: 0, total: remaining.count))) }
            later(1.4) { engine in
                engine.receive(remaining)
                engine.emit(.inboxSync(.downloading(completed: remaining.count, total: remaining.count)))
                engine.emit(.inboxSync(.finished(at: Date(), downloaded: remaining.count)))
            }
        default:
            playQuickCheck()
        }
    }

    /// Records a call.
    func record(_ call: Call) {
        lock.withLock { recordedCalls.append(call) }
    }

    /// Runs `action` after `seconds`, unless the engine is gone by then.
    func later(_ seconds: Double, _ action: @escaping @Sendable (MockMessengerEngine) -> Void) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self else { return }
            action(self)
        }
    }

    /// Records the owner's choice of relay; in demo mode, reports the chosen relay as the
    /// selection when the demo network knows it, none when it does not, and the scenario's
    /// automatic relay in Automatic (see `RelayChoosing`); none in Off.
    public func setRelayChoice(_ preference: RelayPreference, previous: PreviousRelayCollection?) async {
        record(.setRelayChoice(preference, previous: previous))
        guard behavior == .demo else { return }
        switch preference {
        case .off:
            setRelay(nil)
        case .automatic(let prefersMagHopInboxes):
            setRelay(scenario.automaticRelay(prefersMagHopInboxes: prefersMagHopInboxes))
        case .specific(let destination):
            setRelay(DemoNetwork.relayDirectory.first { $0.destination == destination }?.selection)
        }
    }

    /// Changes the relay the demo network offers and reports it.
    private func setRelay(_ relay: RelaySelection?) {
        lock.withLock { currentRelay = relay }
        emit(.relay(relay))
    }

    /// A check that finishes at once with nothing new (faster than the 400 ms after which the
    /// app shows it), or fails at once when the network offers no relay. With an address no
    /// relay announced (`off-relay-pending`), it looks for the relay for 4 seconds and finds none.
    private func playQuickCheck() {
        let relay = lock.withLock { currentRelay }
        if relay == nil, scenario == .offRelayPending {
            // Try again on an address no relay announced: the path is looked for, and none comes.
            emit(.inboxSync(.lookingForRelay(until: Date().addingTimeInterval(4))))
            later(4) { $0.emit(.inboxSync(.failed(.relayNotFound))) }
            return
        }
        emit(.inboxSync(.checking))
        if scenario == .offRelayQuiet {
            later(0.6) { $0.emit(.inboxSync(.relayUnreachable(retryAt: Date().addingTimeInterval(8 * 60)))) }
        } else if relay == nil {
            later(0.6) { $0.emit(.inboxSync(.failed(.noRelay))) }
        } else {
            later(0.2) { $0.emit(.inboxSync(.finished(at: Date(), downloaded: 0))) }
        }
    }

    /// Reports `items` of the offline batch as messages downloaded from the relay now.
    private func receive(_ items: [DemoNetwork.OfflineItem]) {
        let now = Date()
        for item in items {
            emit(.received(item.inboundMessage(now: now, route: .propagated, receivedAt: now)))
        }
    }

    /// The offline network of the `off-…` and `composer` scenarios (`mvp-offline-*` boards):
    /// Alice and Zoë active, Ridge station heard earlier, the scenario's relay, and the
    /// scenario's check for messages on the relay.
    ///
    /// A later start, such as Retry now, only reconnects and checks quickly.
    private func playOfflineNetwork(isFirstStart: Bool) {
        let now = Date()
        for peer in DemoNetwork.offlinePeers {
            emit(.peer(peer.announcement(now: now)))
            emitHeard(peer.destination, at: now.addingTimeInterval(-peer.heardSecondsAgo))
        }
        let relay = lock.withLock { currentRelay }
        emit(.relay(relay))
        let batch = DemoNetwork.offlineBatch
        guard isFirstStart else {
            playQuickCheck()
            return
        }
        switch scenario {
        case .offCheck:
            emit(.inboxSync(.checking))
        case .offBatch:
            emit(.inboxSync(.checking))
            later(0.8) { $0.emit(.inboxSync(.downloading(completed: 0, total: batch.count))) }
            later(1.6) { $0.emit(.inboxSync(.downloading(completed: 8, total: batch.count))) }
            later(1.8) { $0.emit(.inboxSync(.transferring(completed: 8, total: batch.count, batch: 4, fraction: 0.7))) }
        case .offBatchOne:
            emit(.inboxSync(.checking))
            later(0.8) { $0.emit(.inboxSync(.downloading(completed: 0, total: 1))) }
            later(1.2) { $0.emit(.inboxSync(.transferring(completed: 0, total: 1, batch: 1, fraction: 0))) }
            later(2.0) { $0.emit(.inboxSync(.transferring(completed: 0, total: 1, batch: 1, fraction: 0.42))) }
        case .offDone, .offUpdated:
            let finishedAt = scenario == .offUpdated ? now.addingTimeInterval(-120) : nil
            emit(.inboxSync(.checking))
            later(0.6) { $0.emit(.inboxSync(.downloading(completed: 0, total: batch.count))) }
            later(1.0) { $0.emit(.inboxSync(.downloading(completed: 4, total: batch.count))) }
            later(1.4) { $0.emit(.inboxSync(.downloading(completed: 8, total: batch.count))) }
            later(1.8) { engine in
                engine.receive(batch)
                engine.emit(.inboxSync(.downloading(completed: batch.count, total: batch.count)))
                engine.emit(.inboxSync(.finished(at: finishedAt ?? Date(), downloaded: batch.count)))
            }
        case .offSyncFail:
            let partial = batch.filter(\.isInPartialDownload)
            emit(.inboxSync(.checking))
            later(0.6) { $0.emit(.inboxSync(.downloading(completed: 0, total: batch.count))) }
            later(1.2) { engine in
                engine.receive(partial)
                engine.emit(.inboxSync(.downloading(completed: partial.count, total: batch.count)))
            }
            later(1.8) { $0.emit(.inboxSync(.failed(.interrupted))) }
        case .offLate, .offInfo, .offReceived, .offOvernight:
            let items = DemoNetwork.lateItems(for: scenario, now: now)
            emit(.inboxSync(.checking))
            later(0.2) { engine in
                for item in items {
                    engine.emit(.received(item))
                }
                engine.emit(.inboxSync(.finished(at: Date(), downloaded: items.count)))
            }
        default:
            playQuickCheck()
        }
    }

    /// The first delivery of the scenario's outgoing message (`mvp-offline-send-*` and the send
    /// failures of `mvp-offline-recovery-*`): a direct attempt, then the relay.
    private func playOfflineDelivery(id: UUID, to destination: Data) {
        let node = DemoNetwork.northRidge.destination
        if let receipts = scenario.receiptStory {
            // The message as a receipt-capable engine builds it: its hash and its request.
            let hash = Self.demoHash(for: id)
            emit(.outboundMessage(id: id, messageHash: hash, requestsReceipt: receipts != .notRequested))
            if receipts == .pending {
                // Alice's app asked for receipts before, so her support is known.
                emit(.received(InboundMessage(
                    messageHash: Data(repeating: 0x5C, count: 32), source: destination,
                    sentAt: Date().addingTimeInterval(-600), receivedAt: Date().addingTimeInterval(-590), title: "",
                    content: "I’ll be there by noon.", signature: .valid, route: .direct, requestsDeliveryReceipt: true
                )))
            }
            later(0.5) { $0.emit(.outboundSchedule(id: id, .reachingRecipient)) }
            later(1.5) { engine in
                engine.emit(.outbound(id: id, status: .sendingToRelay(node: node)))
                engine.emit(.outboundSchedule(id: id, .trying))
            }
            later(2.3) { $0.emit(.outbound(id: id, status: .storedForDelivery(at: Date(), node: node))) }
            if receipts == .confirmed {
                later(4.0) { engine in
                    engine.emit(.deliveryReceipt(IncomingDeliveryReceipt(
                        source: destination, messageHashes: [hash], receivedAt: Date(), route: .propagated
                    )))
                }
            }
            return
        }
        if let story = scenario.retryStory {
            playRetry(story, id: id)
            return
        }
        guard scenario != .offQueued else { return }
        if scenario == .offWaitingLink {
            emit(.outboundSchedule(id: id, .waitingForLink))
            return
        }
        if scenario == .offQuick {
            emit(.outboundSchedule(id: id, .reachingRecipient))
            later(1.2) { engine in
                engine.emit(.outbound(id: id, status: .sent(at: Date())))
                engine.emit(.outboundSchedule(id: id, .trying))
            }
            later(1.8) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
            return
        }
        if scenario == .offDirectLong {
            emit(.peer(PeerAnnouncement(
                destination: destination, displayName: "Alexandria Montgomery-Featherstone of Upper Ridge Station",
                identityHash: Data(repeating: destination[0], count: 16), heardAt: Date(), hops: 1,
                rawPacket: Data("mock-announce".utf8) + destination
            )))
        }
        later(0.5) { $0.emit(.outboundSchedule(id: id, .reachingRecipient)) }
        switch scenario {
        case .offDirect, .offDirectLong:
            return
        case .offWaitingPath:
            later(1.5) { engine in
                engine.emit(.outbound(id: id, status: .waitingForPath))
                engine.emit(.outboundSchedule(id: id, .scheduled(at: Date().addingTimeInterval(4 * 60))))
            }
            return
        case .offNoRelay:
            later(1.5) { $0.emit(.outbound(id: id, status: .relayFailed(.noRelay))) }
            return
        default:
            break
        }
        later(1.5) { engine in
            engine.emit(.outbound(id: id, status: .preparing))
            engine.emit(.outboundSchedule(id: id, .trying))
        }
        guard scenario != .offPrepare else { return }
        later(2.3) { $0.emit(.outbound(id: id, status: .sendingToRelay(node: node))) }
        switch scenario {
        case .offStored:
            later(3.2) { $0.emit(.outbound(id: id, status: .storedForDelivery(at: Date(), node: node))) }
        case .offProof:
            later(3.2) { $0.emit(.outbound(id: id, status: .storedForDelivery(at: Date(), node: node))) }
            later(5.0) { $0.emit(.outbound(id: id, status: .delivered(at: Date()))) }
        case .offUnconfirmed:
            later(3.2) { $0.emit(.outbound(id: id, status: .storageUnconfirmed(node: node))) }
        case .offDeclined:
            later(3.2) { $0.emit(.outbound(id: id, status: .relayFailed(.declined))) }
        default:
            break
        }
    }

    /// Stops a delivery where `story` says, and reports what the engine does next.
    private func playRetry(_ story: DemoRetryStory, id: UUID) {
        later(0.4) { $0.emit(.outboundAttempt(id: id, at: Date())) }
        if story != .relay {
            later(0.5) { $0.emit(.outboundTransfer(id: id, .progress(TransferProgress(completed: 12_000, total: 36_215)))) }
            later(1.5) { $0.emit(.outboundTransfer(id: id, .interrupted)) }
        }
        later(1.5) { engine in
            switch story {
            case .now:
                engine.emit(.outboundSchedule(id: id, .trying))
            case .scheduled, .relay:
                engine.emit(.outbound(id: id, status: .retrying(.unreachable)))
                engine.emit(.outboundSchedule(id: id, .scheduled(at: Date().addingTimeInterval(4 * 60))))
            case .offline:
                engine.emit(.connection(.waitingToReconnect(
                    retryAt: Date().addingTimeInterval(45), reason: "No data from the node for 30 s"
                )))
                engine.emit(.outboundSchedule(id: id, .waitingForConnection))
            }
        }
    }

    /// Try again after a failed offline delivery: a relay is found (when there was none), the
    /// same message is uploaded and stored.
    private func playOfflineRetry(id: UUID) {
        if lock.withLock({ currentRelay }) == nil {
            setRelay(DemoNetwork.northRidge)
        }
        let node = DemoNetwork.northRidge.destination
        later(0.6) { $0.emit(.outbound(id: id, status: .sendingToRelay(node: node))) }
        later(1.6) { $0.emit(.outbound(id: id, status: .storedForDelivery(at: Date(), node: node))) }
    }

    /// Reports the scripted peers and the messages waiting for us. A quiet network has no
    /// recent peers (the latest announce is 47 minutes old) and no messages.
    private func playDemoNetwork(quiet: Bool) {
        let now = Date()
        for peer in scenario.people {
            let age = quiet ? peer.heardSecondsAgo + 47 * 60 - 30 : peer.heardSecondsAgo
            emit(.peer(DemoNetwork.announcement(of: peer, heardAt: now.addingTimeInterval(-age))))
            emitHeard(peer.destination, at: now.addingTimeInterval(-age))
        }
        emit(.relay(lock.withLock { currentRelay }))
        playQuickCheck()
        // Maya of the App Store pictures (`tools/mac-store-shots`) has a cached path.
        if quiet { setPath(.known(hops: 1), for: DemoReferences.maya) }
        guard !quiet else { return }
        let alice = DemoNetwork.peers[0].destination
        // Recently heard peers have a cached path; the others do not.
        for peer in DemoNetwork.peers where peer.heardSecondsAgo < 3600 {
            setPath(.known(hops: peer.hops), for: peer.destination)
        }
        if scenario == .contactLink {
            later(0.6) { $0.setDirectLink(alice, isOpen: true) }
        }
        if scenario == .attachments {
            later(0.6) { engine in
                engine.setDirectLink(alice, isOpen: true)
                for message in DemoAttachments.inbound(from: alice, now: Date()) {
                    engine.emit(.received(message))
                }
                engine.emit(.inboundTransfer(InboundTransfer(
                    id: Data(repeating: 0xD1, count: 16), sender: alice,
                    state: .refused(size: 31_400_000, limit: EngineConfiguration().maximumIncomingResourceSize)
                )))
            }
        }
        if let photo = DemoAttachments.shapeSample(for: scenario, from: alice, now: Date()) {
            later(0.6) { engine in
                engine.emit(.received(photo))
            }
        }
        if scenario == .unread {
            // All arrive now, as from a relay, with send times over the last four minutes, so
            // they can interleave with messages read earlier.
            later(0.6) { engine in
                for (index, text) in DemoNetwork.unreadTexts.enumerated() {
                    let sentAt = Date().addingTimeInterval(Double(index - DemoNetwork.unreadTexts.count) * 20)
                    engine.emit(.received(InboundMessage(
                        messageHash: DemoNetwork.messageHash("unread-\(index)"),
                        source: alice,
                        sentAt: sentAt,
                        receivedAt: Date(),
                        title: "",
                        content: text,
                        signature: .valid
                    )))
                }
            }
            // One more message while the chat may be open, new on every launch, for the live count.
            later(6) { engine in
                engine.emit(.received(InboundMessage(
                    messageHash: DemoNetwork.messageHash("late-\(Int(Date().timeIntervalSince1970))"),
                    source: alice,
                    sentAt: Date(),
                    receivedAt: Date(),
                    title: "",
                    content: DemoNetwork.unreadLateText,
                    signature: .valid
                )))
            }
        }
        emitDemoProfilePhotos(now: now)
        emitDemoStatuses(now: now)
        emit(.received(InboundMessage(
            messageHash: Data(repeating: 0xA1, count: 32),
            source: alice,
            sentAt: now.addingTimeInterval(-300),
            receivedAt: now.addingTimeInterval(-290),
            title: "",
            content: "Hi! Are you on the mesh yet?",
            signature: .valid
        )))
        emit(.received(InboundMessage(
            messageHash: Data(repeating: 0xA2, count: 32),
            source: alice,
            sentAt: now.addingTimeInterval(-120),
            receivedAt: now.addingTimeInterval(-110),
            title: "",
            content: "Message from my second device.",
            signature: .unknownSender
        )))
        let mallory = DemoNetwork.peers[3].destination
        emit(.received(InboundMessage(
            messageHash: Data(repeating: 0xB1, count: 32),
            source: mallory,
            sentAt: now.addingTimeInterval(-60),
            receivedAt: now.addingTimeInterval(-55),
            title: "",
            content: "Trust me, I am Alice.",
            signature: .invalid
        )))
    }
}

/// How the mock's outgoing message goes on after its first attempt failed.
enum DemoRetryStory {
    /// Its transfer was interrupted and starts again now.
    case now
    /// Its transfer was interrupted; the next attempt has a time.
    case scheduled
    /// Its transfer was interrupted; the server connection is gone.
    case offline
    /// No relay answered; the next attempt has a time.
    case relay
}

/// The story the mock's demo network plays, for screenshots of every state.
///
/// The first five are connection stories with the usual demo peers. The `off-…` scenarios play
/// the offline-delivery boards (`mvp-offline-*`) with Alice, Zoë and Ridge station, and
/// `composer` the conversation of the composer boards (`mvp-draft-*`).
public enum DemoScenario: String, Sendable, CaseIterable {
    /// Connects and stays connected.
    case normal
    /// Connects, but no peer announced in the last 30 minutes and no message arrives.
    case quiet
    /// Connects, then the connection drops ("connection lost", retrying).
    case lost
    /// Never connects: the server does not respond ("first attempt failed").
    case unreachable
    /// Never connects: iOS denies local network access.
    case localNetworkDenied = "denied"

    /// Sending: nothing happens yet (Queued).
    case offQueued = "off-queued"
    /// Sending: the direct attempt keeps running (Trying to reach Alice…).
    case offDirect = "off-direct"
    /// Sending: the same attempt to a contact with a long name.
    case offDirectLong = "off-direct-long"
    /// Sending: the contact answers after 1.2 seconds (Sent, then Delivered).
    case offQuick = "off-quick"
    /// Sending: the direct attempt ended without a path; the next one is four minutes away.
    case offWaitingPath = "off-waiting-path"
    /// Sending: every link of the engine is in use.
    case offWaitingLink = "off-waiting-link"
    /// Sending: the anti-spam stamp is still being prepared after a second.
    case offPrepare = "off-prepare"
    /// Sending: the message is being uploaded to the relay.
    case offUpload = "off-upload"
    /// Sending: the relay accepted the message (Stored for delivery).
    case offStored = "off-stored"
    /// Sending: stored on the relay, then a delivery proof from the recipient (Delivered).
    case offProof = "off-proof"
    /// Sending fails: no relay is available (Not delivered, Try again finds one).
    case offNoRelay = "off-no-relay"
    /// Sending: stored on the relay, then a delivery receipt from Alice's app (Delivered).
    case offReceipt = "off-receipt"
    /// Sending: stored on the relay, receipt requested from a contact seen to support them.
    case offReceiptPending = "off-receipt-pending"
    /// Sending: stored on the relay, receipt requested, support not seen yet.
    case offReceiptUnknown = "off-receipt-unknown"
    /// Sending: stored on the relay while Send delivery receipts was off (none requested).
    case offReceiptOff = "off-receipt-off"
    /// Sending fails: the relay stopped responding before confirming storage.
    case offUnconfirmed = "off-unconfirmed"
    /// Sending fails: the relay declined the message.
    case offDeclined = "off-declined"

    /// Sending: the transfer was interrupted and is being tried again now.
    case offInterruptedNow = "off-interrupted-now"
    /// Sending: the transfer was interrupted; the next attempt is four minutes away.
    case offInterruptedWait = "off-interrupted-wait"
    /// Sending: the transfer was interrupted because the server connection dropped.
    case offInterruptedOffline = "off-interrupted-offline"
    /// Message info of the message of `offInterruptedWait`, with its next attempt.
    case offInterruptedInfo = "off-interrupted-info"
    /// Sending: no relay answered; the next attempt is four minutes away.
    case offRetryWait = "off-retry-wait"

    /// Chats: the check for messages keeps running (Checking for messages…).
    case offCheck = "off-check"
    /// Chats: 8 of 12 messages downloaded.
    case offBatch = "off-batch"
    /// Chats: a single large message at 42% (0 of 1, with its ring).
    case offBatchOne = "off-batch-one"
    /// Chats: 12 new messages in 3 chats.
    case offDone = "off-done"
    /// Chats: the same batch, completed two minutes ago (the result is over).
    case offUpdated = "off-updated"
    /// Chats: no relay for the check (Offline messages unavailable; Try again finds one).
    case offSyncNone = "off-sync-none"
    /// Chats: the download stopped after 8 of 12 (Try again adds 4 messages in 2 chats).
    case offSyncFail = "off-sync-fail"

    /// Alice's conversation with two messages that waited on the relay.
    case offLate = "off-late"
    /// Message info of the first late message.
    case offInfo = "off-info"
    /// Message info of a message whose sender time is unusable (labelled Received).
    case offReceived = "off-received"
    /// Message info of a message sent before midnight and received today.
    case offOvernight = "off-overnight"
    /// Alice's conversation with a message still waiting for her identity and one that can no
    /// longer be verified (`mvp-signature`).
    case offUnverified = "off-unverified"
    /// Message info of the message that can no longer be verified (`mvp-signatureInfo`).
    case offUnverifiedInfo = "off-unverified-info"
    /// Connection with a named relay (Via North Ridge).
    case offRoute = "off-route"
    /// Connection with an unnamed relay (Via an automatic relay).
    case offAutoRoute = "off-auto-route"
    /// Connection without an eligible relay (Not available).
    case offNoRoute = "off-no-route"
    /// Alice's conversation of the composer boards, for drafts of every size.
    case composer
    /// The three servers of the boards with the four people of the active peer boards.
    case activePeers = "active-peers"
    /// Those servers with the 34 people of the search boards (`PeerSearchBoard`).
    case peerSearch = "peer-search"
    /// The same with nobody heard in the last 30 minutes.
    case peerSearchQuiet = "peer-search-quiet"
    /// The usual demo network where the people of the Contacts boards were heard
    /// (`SavedContactBoard`).
    case savedContacts = "saved-contacts"
    /// No server answers and no message leaves, for the boards about our radio (`RadioSendBoard`).
    case radioSend = "radio-send"
    /// The usual demo network with a direct link open to Alice (`mvp-contact-links-*`).
    case contactLink = "contact-link"
    /// Alice's conversation of the attachment boards: received photo, file and Codec2 voice
    /// note, an incoming message refused for its size, and a relay with a 256 KB limit.
    case attachments
    /// Alice's conversation with a received square photo and its caption (RM-084).
    case photoSquare = "photo-square"
    /// Alice's conversation with our 4:1 panorama and its caption (RM-084).
    case photoPanorama = "photo-panorama"
    /// Alice's conversation with a received 1:3 tall screenshot and its caption (RM-084).
    case photoTall = "photo-tall"
    /// The usual demo network, plus twelve new messages from Alice that stay unread in Chats, for
    /// opening a long conversation at its first unread message, and one more six seconds after
    /// launch (new on every launch) for the live count while reading.
    case unread
    /// The usual demo network with the three servers of the server boards (`mvp-svList`,
    /// `mvp-netMixed`): two connected and one that keeps closing the connection.
    case servers
    /// Offline delivery in Automatic with five heard relays and the MagHop inbox in use
    /// (`mvp-offline-relay-*`).
    case offRelays = "off-relays"
    /// The same with Prefer MagHop inboxes off, and North Ridge in use.
    case offRelaysAny = "off-relays-any"
    /// The same with the MagHop inbox preferred but not heard, and North Ridge in use.
    case offRelaysFallback = "off-relays-fallback"
    /// Offline delivery with Relay selection Off.
    case offRelaysOff = "off-relays-off"
    /// Choose a relay before any relay was heard (`mvp-offline-switch-*`, last screen).
    case offRelaysNone = "off-relays-none"
    /// Offline delivery with Home Relay chosen and North Ridge collected for 24 hours.
    case offRelaySpecific = "off-relay-specific"
    /// Offline delivery with an address chosen that no relay announced (Not heard yet).
    case offRelayPending = "off-relay-pending"
    /// Offline delivery with Home Relay chosen and not answering (Relay not responding).
    case offRelayQuiet = "off-relay-quiet"

    /// The reason the first connection fails with, nil for a scenario that connects.
    var firstFailure: String? {
        switch self {
        case .unreachable, .radioSend: "Connection timed out after 10 seconds"
        case .localNetworkDenied: "Host unreachable: DNS lookup failed (error -65570)"
        default: nil
        }
    }

    /// Whether the scenario plays the offline network (Alice, Zoë, Ridge station) instead of
    /// the usual demo peers.
    public var usesOfflineNetwork: Bool {
        rawValue.hasPrefix("off-") || self == .composer
    }

    /// Whether the scenario sends `DemoNetwork.offlineOutgoing` to Alice and plays its delivery.
    public var sendsOfflineMessage: Bool {
        switch self {
        case .offQueued, .offDirect, .offDirectLong, .offQuick, .offWaitingPath, .offWaitingLink,
             .offPrepare, .offUpload, .offStored, .offProof, .offNoRelay, .offUnconfirmed, .offDeclined,
             .offReceipt, .offReceiptPending, .offReceiptUnknown, .offReceiptOff,
             .offInterruptedNow, .offInterruptedWait, .offInterruptedOffline, .offInterruptedInfo, .offRetryWait:
            return true
        default:
            return false
        }
    }

    /// Whether the scenario runs on the three servers of the server boards
    /// (`DemoNetwork.boardServers`).
    public var hasBoardServers: Bool {
        switch self {
        case .servers, .activePeers, .peerSearch, .peerSearchQuiet: return true
        default: return false
        }
    }

    /// The people of the scenario's network.
    var people: [DemoNetwork.Peer] {
        switch self {
        case .activePeers: return DemoNetwork.boardPeers
        case .peerSearch, .peerSearchQuiet: return DemoNetwork.searchPeers
        case .savedContacts: return DemoNetwork.peers + DemoNetwork.savedPeers
        default: return DemoNetwork.peers
        }
    }

    /// Whether the scenario is shown in Alice's conversation.
    public var opensConversation: Bool {
        switch self {
        case .offLate, .offInfo, .offReceived, .offOvernight, .offUnverified, .offUnverifiedInfo, .composer, .attachments,
             .photoSquare, .photoPanorama, .photoTall:
            return true
        default:
            return sendsOfflineMessage
        }
    }

    /// How the scenario's offline message is tried again, if its delivery stops.
    var retryStory: DemoRetryStory? {
        switch self {
        case .offInterruptedNow: return .now
        case .offInterruptedWait, .offInterruptedInfo: return .scheduled
        case .offInterruptedOffline: return .offline
        case .offRetryWait: return .relay
        default: return nil
        }
    }

    /// Whether the scenario is shown on the Message info screen of the first late message, or
    /// of the message it sends.
    public var opensMessageInfo: Bool {
        switch self {
        case .offInfo, .offReceived, .offOvernight, .offUnverifiedInfo, .offInterruptedInfo: return true
        default: return false
        }
    }

    /// The delivery receipt story of the scenario's offline message, if it plays one.
    public var receiptStory: DemoReceiptStory? {
        switch self {
        case .offReceipt: return .confirmed
        case .offReceiptPending: return .pending
        case .offReceiptUnknown: return .unknownSupport
        case .offReceiptOff: return .notRequested
        default: return nil
        }
    }

    /// Whether the scenario is shown on the connection screen.
    public var opensConnection: Bool {
        switch self {
        case .offRoute, .offAutoRoute, .offNoRoute, .servers, .peerSearch, .peerSearchQuiet: return true
        default: return false
        }
    }

    /// The relay the network offers when the engine starts.
    public var relay: RelaySelection? {
        switch self {
        case .offNoRelay, .offSyncNone, .offNoRoute, .offRelaysNone:
            return nil
        case .offRelays, .offRelaysAny, .offRelaysFallback, .offRelaysOff, .offRelaySpecific, .offRelayPending, .offRelayQuiet:
            return DemoNetwork.relayDirectory[0].selection
        case .offAutoRoute:
            return RelaySelection(destination: DemoNetwork.northRidge.destination, name: nil, hops: 2)
        case .attachments:
            return RelaySelection(
                destination: DemoNetwork.northRidge.destination, name: DemoNetwork.northRidge.name, hops: DemoNetwork.northRidge.hops,
                transferLimit: 256, syncLimit: 10_240
            )
        default:
            return DemoNetwork.northRidge
        }
    }
}

/// How the offline message of a receipt scenario ends (`mvp-receipt-info-*`).
public enum DemoReceiptStory: Sendable {
    /// A delivery receipt confirms it.
    case confirmed
    /// It asked for a receipt from a contact seen to support them; none arrived yet.
    case pending
    /// It asked for a receipt; the contact was never seen to support them.
    case unknownSupport
    /// It was sent while Send delivery receipts was off.
    case notRequested
}

/// The scripted peers of the demo network.
public enum DemoNetwork {
    /// The name of the server that mock runs launched with `--display-name` use when none is
    /// saved.
    public static let serverName = "Demo Server"
    /// Where that server is: a documentation address (RFC 5737) that is never reached, since
    /// the mock engine does not connect.
    public static let serverEndpoint = NodeEndpoint(host: "192.0.2.10", port: AppSettings.defaultPort)
    /// The servers of the `servers` scenario, in the order of the boards.
    public static var boardServers: ServerList? {
        ServerList(servers: [
            ServerEntry(name: "North Ridge", host: "ridge.example"),
            ServerEntry(name: "Field Hub", host: "hub.example"),
            ServerEntry(name: "Lake Station", host: "lake.example"),
        ])
    }
    /// A placeholder host on the local network, for the screenshot of the same-network hint.
    public static let localServerHost = "node.local"

    /// The twelve messages from Alice of the `unread` scenario, oldest first.
    public static let unreadTexts = [
        "Back at the cabin now.",
        "The bridge on the lower trail is out.",
        "We took the ridge path instead.",
        "It adds about an hour.",
        "Bring the headlamps if you come tonight.",
        "Call me when you see this.",
        "The lake is perfectly still tonight.",
        "Zoë says the north shore is dry.",
        "We left the canoe by the dock.",
        "The key is under the blue bucket.",
        "There is soup on the stove.",
        "See you at the cabin.",
    ]
    /// The message of the `unread` scenario that arrives six seconds after launch.
    public static let unreadLateText = "I'm heading back down now."

    /// One scripted peer.
    public struct Peer: Sendable {
        /// Destination hash.
        public let destination: Data
        /// Display name, or nil for an unnamed peer.
        public let name: String?
        /// Hops to the peer.
        public let hops: Int
        /// How long ago the peer was heard.
        public let heardSecondsAgo: TimeInterval
    }

    /// Texts whose delivery stops at a given state, so a demo conversation shows each of the
    /// six states: delivered, sent, waiting for a path, queued, stored for delivery, and not
    /// delivered.
    public static let scriptedDeliveries: [String: OutboundStatus] = [
        "At the trailhead.": .delivered(at: Date(timeIntervalSince1970: 0)),
        "I have the map.": .sent(at: Date(timeIntervalSince1970: 0)),
        "Are you still on this route?": .waitingForPath,
        "I can send the coordinates.": .queued,
        "The key is in the lockbox.": .storedForDelivery(at: Date(timeIntervalSince1970: 0), node: northRidge.destination),
        "Trying the ridge again.": .failed(reason: "The recipient was not found: no announce within 60 s"),
    ]

    /// The announce of a demo peer, heard at a given time.
    public static func announcement(of peer: Peer, heardAt: Date) -> PeerAnnouncement {
        PeerAnnouncement(
            destination: peer.destination,
            displayName: peer.name,
            identityHash: Data(repeating: peer.destination[0], count: 16),
            heardAt: heardAt,
            hops: peer.hops,
            rawPacket: Data("mock-announce".utf8) + peer.destination,
            publicStatus: publicStatus(of: peer)
        )
    }

    /// The people of the active peer boards: new, saved, blocked, and without a name.
    public static let boardPeers: [Peer] = [
        Peer(destination: Data(hex: "f781cb3e604792d88043e5cb3bbaea30")!, name: "Nina Vale", hops: 1, heardSecondsAgo: 5 * 60 + 5),
        Peer(destination: Data(hex: "ee1475a82264881531d6b3ecfe264670")!, name: "Maya Chen", hops: 2, heardSecondsAgo: 11 * 60 + 5),
        Peer(destination: Data(hex: "78225647b68e2a04bca731ac7f2eb096")!, name: "Kai Brooks", hops: 2, heardSecondsAgo: 18 * 60 + 5),
        Peer(destination: Data(hex: "2ea9c0a0112233445566778899004cc3")!, name: nil, hops: 3, heardSecondsAgo: 26 * 60 + 5),
    ]

    /// The scripted peers; the first one is the usual chat partner.
    public static let peers: [Peer] = [
        Peer(destination: Data(hex: "a1c3e5f7091b2d3f41536577899bbdcf")!, name: "Alice", hops: 1, heardSecondsAgo: 30),
        Peer(destination: Data(hex: "b2d4f6081a2c3e4052647688aaccee01")!, name: "Bob's Pi", hops: 2, heardSecondsAgo: 600),
        Peer(destination: Data(hex: "c3e5071a2b3c4d5e6f708192a3b4c5d6")!, name: nil, hops: 3, heardSecondsAgo: 3600),
        Peer(destination: Data(hex: "d4f6182a3b4c5d6e7f8091a2b3c4d5e6")!, name: "Mallory", hops: 4, heardSecondsAgo: 7200),
        // A second "Alice" heard earlier, so Find by name shows how duplicates are told apart.
        Peer(destination: Data(hex: "260aa8b323a08ba6afec41262701077e")!, name: "Alice", hops: 0, heardSecondsAgo: 7800),
        Peer(destination: Data(hex: "e3d185ed67fd403da17679540299474e")!, name: "Zoë Åström 🛰️", hops: 7, heardSecondsAgo: 720),
        Peer(destination: Data(hex: "4101176bd3347ec61a00555ff661740b")!, name: "🧑🏽‍🚀 東京 • Northern Relay Observatory", hops: 2, heardSecondsAgo: 172_800),
    ]
}
#endif
