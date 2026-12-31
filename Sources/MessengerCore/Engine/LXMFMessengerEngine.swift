// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The messaging engine of the app: one identity, TCP connections to one or more
/// Reticulum nodes used together, LXMF text messages.
///
/// It keeps the connection up (reconnecting with exponential backoff),
/// announces our `lxmf.delivery` destination after every connect and
/// periodically, collects the `lxmf.delivery` announces of peers, receives
/// messages over links (DIRECT) and as single packets (OPPORTUNISTIC), and
/// sends messages as single packets with delivery proofs and retries.
///
/// All state lives in one actor (`EngineCore`). Outgoing packets go through
/// one ordered queue per connection. Events go through one `AsyncStream`
/// with a bounded buffer.
///
/// The engine never touches storage: the app creates the identity, keeps it
/// in the Keychain, and persists peers and messages from the events.
public final class LXMFMessengerEngine: MessengerEngine {
    /// Our own `lxmf.delivery` destination hash (16 bytes).
    public let ownDestination: Data
    /// Largest message text, in UTF-8 bytes, that `send` accepts: what fits one
    /// opportunistic packet even when the recipient requires a message stamp.
    public let maximumContentLength: Int

    let core: EngineCore
    private let stream: AsyncStream<MessengerEvent>
    private let continuation: AsyncStream<MessengerEvent>.Continuation

    /// Creates an engine for `identity`. Nothing happens until `start`.
    ///
    /// - Parameters:
    ///   - identity: Our identity. It signs announces, messages, and proofs.
    ///   - announceStamp: The stamp of our `lxmf.delivery` destination from an
    ///     earlier run (`announceStamp()`), to skip generating it again. It is
    ///     checked; a stamp that does not belong to the identity or is too weak is ignored.
    ///   - configuration: Timings and limits.
    ///   - now: The clock used for timestamps and deadlines.
    ///   - logHandler: Receives one line per notable step, like the command-line
    ///     tools print. Off when nil.
    ///   - activityHandler: Receives the same lines with their capture time, for the
    ///     activity log (`ActivityLog.handler`). Off when nil.
    ///   - hubGuard: Where the engine keeps the record of its open sockets, short sessions and
    ///     hub blocks across launches (see `HubGuardPersisting`). In memory only when nil.
    public init(
        identity: Identity,
        announceStamp: Data? = nil,
        configuration: EngineConfiguration = EngineConfiguration(),
        now: @escaping @Sendable () -> Date = { Date() },
        logHandler: (@Sendable (String) -> Void)? = nil,
        activityHandler: (@Sendable (ActivityCapture) -> Void)? = nil,
        hubGuard: (any HubGuardPersisting)? = nil
    ) {
        ownDestination = identity.destinationHash(for: .lxmfDelivery)
        maximumContentLength = MessageLimits.maximumContentLength
        let (stream, continuation) = AsyncStream<MessengerEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(max(1, configuration.eventBufferLimit))
        )
        self.stream = stream
        self.continuation = continuation
        core = EngineCore(
            identity: identity,
            announceStamp: announceStamp,
            configuration: configuration,
            maximumContentLength: maximumContentLength,
            opportunisticLimit: Self.opportunisticContentLimit(),
            now: now,
            log: logHandler,
            activity: activityHandler,
            hubGuard: hubGuard,
            events: continuation
        )
    }

    deinit {
        continuation.finish()
        let core = core
        Task {
            await core.shutdown()
        }
    }

    /// The stream of events. Call once; the stream ends when the engine is deallocated.
    public func events() -> AsyncStream<MessengerEvent> {
        stream
    }

    /// Connects to every server at once and keeps each connection up, announcing
    /// `displayName`. `knownPeers` are announce packets persisted by the app.
    /// Calling it again restarts the connections with the new values; messages
    /// in progress are kept.
    public func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {
        await core.start(servers: servers, displayName: displayName, knownPeers: knownPeers)
    }

    /// Sets who gets the larger share of the airtime for confirmations by radio: the saved contacts and
    /// everybody the user wrote to. Whom the user writes to later is added by itself.
    func setKnownContacts(_ destinations: Set<Data>) async {
        await core.setKnownContacts(destinations)
    }

    /// Lets a message go by our radio although it carries files, also before it is sent, or no longer.
    /// Files that the user did not choose the radio for wait for a server.
    ///
    /// - Parameter settings: The settings of the radio that the user chose it with, or nil to take the
    ///   choice back. With slower ones the file waits again.
    func setRadioChoice(_ settings: RNodeSettings?, for id: UUID) async {
        await core.setRadioChoice(settings, for: id)
    }

    /// Connects new servers, closes removed ones, and reconnects one whose address changed,
    /// without touching the others.
    public func updateServers(_ servers: [ServerEndpoint]) async {
        await core.updateServers(servers)
    }

    /// Closes the connection and stops reconnecting. Pending messages inside their retry window
    /// are reported as queued and set aside for the next `send`; the others fail.
    public func stop() async {
        await core.stop()
    }

    /// Sends an announce now on every connected server, within each node's rate limit (for
    /// example after the display name changed, or when the user asks).
    public func announce() async {
        await core.announceNow()
    }

    /// Sends a text message to a peer's `lxmf.delivery` destination: directly when the
    /// recipient answers, through a propagation node otherwise, trying again until `retryUntil`
    /// (nil: `EngineConfiguration.deliveryWindow` from `sentAt`).
    public func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {
        await core.send(id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil)
    }

    /// Hands back a message that was in progress before a stop or a relaunch, keeping its
    /// retry pacing (see `PacingPersisting.resume`).
    public func resume(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?) async {
        await core.resume(
            id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil, lastAttemptAt: lastAttemptAt
        )
    }

    /// Largest packed message, attachments included, that `send` accepts (see `AttachmentSending`).
    public nonisolated var maximumMessageSize: Int {
        core.configuration.maximumOutgoingMessageSize
    }

    /// Sends a message with attachments (see `AttachmentSending`).
    public func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        sentAt: Date, retryUntil: Date?
    ) async {
        await core.send(
            id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil,
            attachments: attachments, directOnly: directOnly
        )
    }

    /// Hands back a message with attachments after a stop or a relaunch (see `AttachmentSending`).
    public func resume(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        await core.resume(
            id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil, lastAttemptAt: lastAttemptAt,
            attachments: attachments, directOnly: directOnly
        )
    }

    /// Takes back the pacing state of an earlier launch (see `PacingPersisting.restorePacing`).
    public func restorePacing(_ pacing: EnginePacing) async {
        await core.restorePacing(pacing)
    }

    /// From now on, a message downloaded from a propagation node counts as held only once
    /// `confirmInboxStored` names it (see `InboxStorageConfirming`).
    public func requireInboxStorageConfirmation() async {
        await core.requireInboxStorageConfirmation()
    }

    /// The app stored these downloaded messages durably: the node may delete them (see
    /// `InboxStorageConfirming`).
    public func confirmInboxStored(messageHashes: [Data]) async {
        await core.confirmInboxStored(messageHashes)
    }

    /// Gives every paused or blocked server one attempt now (see `PauseOverriding`).
    public func retryPausedServersNow() async {
        await core.retryPausedServersNow()
    }

    /// Gives one server one attempt now (see `PauseOverriding.retryServerNow(_:)`).
    public func retryServerNow(_ id: UUID) async -> Bool {
        await core.retryServerNow(id)
    }

    /// Gives one paused server one attempt (see `PauseOverriding.grantAttemptIfPaused(_:)`).
    public func grantAttemptIfPaused(_ id: UUID) async {
        await core.grantUserAttemptIfPaused(id: id)
    }

    /// Takes a new signature of the network path: a different one gives paused servers one
    /// careful attempt (see `EngineCore+PauseWaivers`). The engine watches the path itself
    /// (`EngineConfiguration.monitorsNetworkPath`); tests and apps with their own monitor call it.
    public func networkPathChanged(signature: String) async {
        await core.networkPathChanged(signature: signature)
    }

    /// Sets when sockets to public hubs may open (see `PublicHubPacing`).
    public func setPublicHubAccess(_ access: PublicHubAccess) async {
        await core.setPublicHubAccess(access)
    }

    /// Until when the engine's sockets must stay open (see `SessionHolding`).
    public func connectionsHeldUntil() async -> Date? {
        await core.connectionsHeldUntil()
    }

    /// The current pacing state (see `PacingPersisting.currentPacing`).
    public func currentPacing() async -> EnginePacing {
        await core.pacingSnapshot()
    }

    /// Asks every connected server for a path to `destination` (not part of the contract; the
    /// command-line driver uses it to learn a propagation node from its path response).
    public func requestPath(for destination: Data) async {
        await core.requestPath(for: destination)
    }

    /// The contacts with an established, usable direct link now (see
    /// `ContactReachabilityReporting.openDirectLinks`).
    public func openDirectLinks() async -> Set<Data> {
        await core.directLinkDestinations
    }

    /// The cached path to `destination`, read from the path table without any network traffic
    /// (see `ContactReachabilityReporting.deliveryPath(to:)`).
    public func deliveryPath(to destination: Data) async -> DeliveryPathLookup {
        await core.deliveryPathLookup(to: destination)
    }

    /// The current path to `destination` and the round-trip time of an open contact link (see
    /// `DeliveryPathInspecting.deliveryPathReport(to:)`).
    public func deliveryPathReport(to destination: Data) async -> DeliveryPathReport {
        await core.deliveryPathReport(to: destination)
    }

    /// Find a new path, asked by the user (see `DeliveryPathInspecting.lookUpPath(for:)`).
    public func lookUpPath(for destination: Data) async -> PathLookupStart {
        await core.lookUpPath(for: destination)
    }

    /// Stops every further attempt for a message.
    public func stopSending(id: UUID) async {
        await core.stopSending(id: id)
    }

    /// Checks the selected propagation node for messages stored while we were away, now.
    public func checkForMessages() async {
        await core.requestInboxSync(userInitiated: true)
    }

    /// Checks the selected propagation node for messages, at the automatic pace: as soon as
    /// `EngineConfiguration.automaticSyncInterval` has passed since the previous automatic check,
    /// and not on relays that are backing off after failures.
    public func checkForMessagesIfDue() async {
        await core.requestInboxSync(userInitiated: false)
    }

    /// Updates the display name used by the following announces, without reconnecting.
    /// Call `announce()` to send it at once.
    public func setDisplayName(_ displayName: String) async {
        await core.setDisplayName(displayName)
    }

    /// The stamp of our destination once it has been generated, or nil before.
    /// The app may store it next to the identity and pass it to `init` later.
    public func announceStamp() async -> Data? {
        await core.currentAnnounceStamp()
    }

    /// Largest content, in UTF-8 bytes, that fits one opportunistic packet in
    /// the worst case: HEADER_2, empty title and fields, and a message stamp.
    public static func opportunisticContentLimit() -> Int {
        let signer = Identity()
        let recipientIdentity = Identity()
        let recipient = LXMFRecipient(
            destinationHash: recipientIdentity.destinationHash(for: .lxmfDelivery),
            publicKey: recipientIdentity.publicKey,
            ratchet: nil,
            stampCost: 8,
            displayName: nil,
            pathHops: 2,
            receivedFrom: Data(repeating: 0xAB, count: RNSHash.truncatedLength)
        )
        let stamp = Data(repeating: 0, count: LXMFMessage.stampLength)
        var length = LXMFMessage.opportunisticMaxContent
        while length > 0 {
            let message = LXMFMessage(
                destinationHash: recipient.destinationHash,
                sourceHash: signer.destinationHash(for: .lxmfDelivery),
                content: String(repeating: "a", count: length)
            )
            if (try? LXMFOpportunisticDelivery.build(message: message, signer: signer, recipient: recipient, stamp: stamp)) != nil {
                return length
            }
            length -= 1
        }
        return 0
    }
}

extension LXMFMessengerEngine: NotifierRequesting {
    /// Sends one request to the notification service (see `NotifierRequesting.ask`). It waits for a
    /// connection, too.
    public func ask(_ request: NotifierRequest, of service: NotifierDestination, within limit: TimeInterval) async throws -> NotifierAnswer {
        try await core.askNotifier(request, of: service, within: limit)
    }

    /// Tells the service about the messages that need no alert (see `NotifierRequesting`).
    public func announceSilentMessages(to service: NotifierDestination?) async {
        await core.useSilentService(service)
    }
}
