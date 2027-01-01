// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// The contract between the messaging engine (network side) and the app (store,
// view models, screens). The engine implementation and the app are built in
// parallel against these declarations: change them only in agreement.

/// Where the engine connects: a Reticulum node reached over TCP.
public struct NodeEndpoint: Codable, Equatable, Hashable, Sendable {
    /// Host name or IP address of the node.
    public var host: String
    /// TCP port of the node.
    public var port: UInt16

    /// Creates an endpoint.
    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }
}

/// One server the engine connects to: a node reached over TCP, with the stable id of its
/// entry in the server list.
public struct ServerEndpoint: Codable, Equatable, Hashable, Sendable {
    /// The id of the server entry (`ServerEntry.id`). It stays the same when the address is
    /// edited, so that paths and announce bookkeeping survive the edit.
    public var id: UUID
    /// Where the server is.
    public var endpoint: NodeEndpoint

    /// Creates a server endpoint.
    public init(id: UUID, endpoint: NodeEndpoint) {
        self.id = id
        self.endpoint = endpoint
    }
}

/// State of the connection to the node.
public enum ConnectionStatus: Equatable, Sendable {
    /// Not started, or stopped by the app.
    case disconnected
    /// Opening the TCP connection.
    case connecting
    /// Connected and ready to send and receive.
    case connected
    /// The connection dropped or failed; the engine retries at `retryAt`.
    case waitingToReconnect(retryAt: Date, reason: String)

    /// The reason the engine reports while a server keeps closing the connection right after
    /// accepting it, without sending anything: it accepts TCP connections but refuses this
    /// client, for example because it blocks or limits its address. The engine then waits
    /// longer between attempts (`EngineConfiguration.refusedReconnectMaximumDelay`).
    public static let refusedReason = "The server keeps closing the connection right after accepting it"

    /// Whether a reconnect reason says that the server refuses the client (see `refusedReason`).
    public static func isRefusedReason(_ reason: String) -> Bool {
        reason.hasPrefix(refusedReason)
    }

    /// The reason the engine reports while a hub blocks this network's address: its
    /// connections ended at once, twice in a row, without a byte, the way a Python
    /// `BackboneInterface` treats an address it blocked for flapping. The engine leaves the hub
    /// alone until `retryAt` (`EngineConfiguration.hubBlockDuration`).
    public static let hubBlockedReason = "Blocked by the hub"

    /// The reason the engine reports for a public hub it refuses to connect to in a simulator
    /// build (`EngineConfiguration.refusesPublicHubs`).
    public static let publicHubsRefusedReason = "Public hubs are off in the simulator"

    /// The start of the reason the engine reports while it pauses a server itself after short
    /// sessions, to protect the user's address from the backbone's block (see
    /// `EngineConfiguration.shortSessionLimit`). It retries at `retryAt`.
    public static let pausedReason = "Paused to protect your network address"

    /// The reason the engine reports while a public hub waits, after a launch or a return to
    /// the foreground, to protect the short sessions the hub tolerates from the user's address
    /// (see `PublicHubDelay`). It connects at `retryAt`; this is a wait on purpose, not a failure.
    public static let publicHubDelayReason = "Waits a few seconds after opening the app to protect your network address."

    /// The reason the engine reports while a public hub waits because its previous session
    /// started moments ago (`EngineConfiguration.publicHubSessionSpacing`).
    public static let publicHubSpacingReason = "Waits a few seconds after the last connection to protect your network address."

    /// Whether a reconnect reason says that a public hub waits on purpose before connecting
    /// (`publicHubDelayReason` or `publicHubSpacingReason`).
    public static func isPublicHubDelayReason(_ reason: String) -> Bool {
        reason == publicHubDelayReason || reason == publicHubSpacingReason
    }

    /// Whether a reconnect reason says that the engine pauses the server (see `pausedReason`).
    public static func isPausedReason(_ reason: String) -> Bool {
        reason.hasPrefix(pausedReason)
    }

    /// Whether a reconnect reason says that the hub blocks this network (see `hubBlockedReason`).
    public static func isHubBlockedReason(_ reason: String) -> Bool {
        reason.hasPrefix(hubBlockedReason)
    }

    /// Whether the engine is waiting because the server keeps refusing the client.
    public var isRefusedByServer: Bool {
        if case .waitingToReconnect(_, let reason) = self {
            return Self.isRefusedReason(reason)
        }
        return false
    }
}

/// A peer heard on the network: the latest valid `lxmf.delivery` announce of one destination.
public struct PeerAnnouncement: Equatable, Sendable {
    /// The peer's `lxmf.delivery` destination hash (16 bytes). This is the peer's address.
    public var destination: Data
    /// Display name from the announce, if any.
    public var displayName: String?
    /// Hash of the peer's identity (16 bytes).
    public var identityHash: Data
    /// When the contact was heard: when a fresh announce was received. A stored one, as in the answer
    /// to a path request, counts from when the contact made it, as far as its clock can be trusted.
    public var heardAt: Date
    /// Hops to the peer as seen by the node (the announce's hop field plus one).
    public var hops: Int
    /// The complete announce packet as received. The app persists it and hands it
    /// back with `MessengerEngine.start`, so the peer can be messaged after a restart
    /// without waiting for a new announce.
    public var rawPacket: Data
    /// The public status extension the announce carries (see `PublicStatusExtension`).
    public var publicStatus: PublicStatusExtension
    /// When the contact made the announce, by its own clock.
    public var emittedAt: Date?

    /// Creates a peer announcement.
    public init(
        destination: Data, displayName: String?, identityHash: Data, heardAt: Date, hops: Int, rawPacket: Data,
        publicStatus: PublicStatusExtension = .absent, emittedAt: Date? = nil
    ) {
        self.destination = destination
        self.displayName = displayName
        self.identityHash = identityHash
        self.heardAt = heardAt
        self.hops = hops
        self.rawPacket = rawPacket
        self.publicStatus = publicStatus
        self.emittedAt = emittedAt
    }
}

/// Result of checking the sender's signature of a received message.
public enum MessageSignature: Equatable, Sendable {
    /// The signature matches the sender's key.
    case valid
    /// The signature does not match: the message must not be shown as authentic.
    case invalid
    /// The sender's key is not known yet; a `signatureUpdated` event may follow.
    case unknownSender
}

/// How a received message reached this device.
public enum DeliveryRoute: String, Codable, Equatable, Sendable {
    /// One packet sent straight to us (LXMF OPPORTUNISTIC).
    case opportunistic
    /// Over a link the sender opened to us (LXMF DIRECT), as one packet or a resource.
    case direct
    /// Stored on a propagation node while we were away, and downloaded from it (LXMF PROPAGATED).
    case propagated
}

/// A message received from a peer: text, attachments, or both.
public struct InboundMessage: Equatable, Sendable {
    /// LXMF message hash (32 bytes): unique id of the message, used to drop duplicates.
    public var messageHash: Data
    /// Sender's `lxmf.delivery` destination hash (16 bytes).
    public var source: Data
    /// Time the sender put in the message.
    public var sentAt: Date
    /// Time the engine received it.
    public var receivedAt: Date
    /// LXMF title, usually empty.
    public var title: String
    /// Text of the message.
    public var content: String
    /// Signature verdict at the time of receipt.
    public var signature: MessageSignature
    /// How the message reached us.
    public var route: DeliveryRoute
    /// Whether the message carries the marker "accepts delivery receipts" (see
    /// `DeliveryReceiptHandling`): its sender's app confirms receipts and asks for them.
    public var requestsDeliveryReceipt: Bool
    /// The photo, files and voice note of the message, read from its fields. Untrusted: the
    /// app checks each one before it previews it.
    public var attachments: LXMFAttachmentFields
    /// Attachment entries that were present but malformed, and were dropped.
    public var droppedAttachments: Int
    /// Whether the message carries the marker "supports profile photos" (see
    /// `ProfilePhotoHandling`): its sender's app exchanges private profile photos.
    public var supportsProfilePhotos: Bool
    /// Whether the message carries the marker "reads personal statuses" (see
    /// `PersonalStatusHandling`).
    public var supportsPersonalStatus: Bool
    /// The original this message answers, when it is a reply (`LXMFReply`). Untrusted: the app
    /// resolves it within the same conversation.
    public var reply: InboundReply?
    /// The contact card the message carries, when it has one (`LXMFContactCard`). Untrusted: the
    /// sender's signature proves nothing about the person.
    public var sharedContact: SharedContact?

    /// Creates an inbound message.
    public init(
        messageHash: Data,
        source: Data,
        sentAt: Date,
        receivedAt: Date,
        title: String,
        content: String,
        signature: MessageSignature,
        route: DeliveryRoute = .opportunistic,
        requestsDeliveryReceipt: Bool = false,
        attachments: LXMFAttachmentFields = LXMFAttachmentFields(),
        droppedAttachments: Int = 0,
        supportsProfilePhotos: Bool = false,
        supportsPersonalStatus: Bool = false,
        reply: InboundReply? = nil,
        sharedContact: SharedContact? = nil
    ) {
        self.messageHash = messageHash
        self.source = source
        self.sentAt = sentAt
        self.receivedAt = receivedAt
        self.title = title
        self.content = content
        self.signature = signature
        self.route = route
        self.requestsDeliveryReceipt = requestsDeliveryReceipt
        self.attachments = attachments
        self.droppedAttachments = droppedAttachments
        self.supportsProfilePhotos = supportsProfilePhotos
        self.supportsPersonalStatus = supportsPersonalStatus
        self.reply = reply
        self.sharedContact = sharedContact
    }
}

/// Why offline delivery through a propagation node (a relay) did not store a message.
public enum RelayFailure: String, Codable, Equatable, Sendable {
    /// No eligible propagation node was heard. The message is kept on this device.
    case noRelay
    /// The selected nodes did not answer: no link could be opened to any of them.
    case unreachable
    /// The node explicitly refused the message (for example its stamp).
    case declined
    /// No link to the recipient could be opened, for a message that may not go to a relay: the
    /// user chose Send directly, or no relay takes its size.
    case recipientUnreachable
}

/// What the engine does next for a message it is still trying to deliver.
public enum OutboundAttemptState: Equatable, Sendable {
    /// A direct attempt is under way: the engine asked the network for the recipient's path and
    /// its answer is still due, or a link to the recipient is opening. Reported when that work
    /// starts, and replaced by another state when it ends.
    case reachingRecipient
    /// Every link the engine may open is in use: the message waits for one to close.
    case waitingForLink
    /// Another step is under way: the message is being prepared, sent, or left on a relay.
    case trying
    /// The next attempt starts at this time, or earlier when the recipient or a relay is heard.
    case scheduled(at: Date)
    /// No server is connected: nothing is tried until one is.
    case waitingForConnection
    /// The same while our radio is on: this message cannot go by radio.
    case waitingForServer
    /// A text that our radio sent as often as it may, without an answer: it goes once more when its
    /// contact is heard by radio, or through a server that comes.
    case waitingForContact
    /// Our radio used up its airtime, and the message goes when it may send again. The time is
    /// given only when it is known for this message.
    case waitingForAirtime(until: Date?)
}

/// Delivery state of a message the app asked the engine to send.
public enum OutboundStatus: Equatable, Sendable {
    /// Accepted, waiting for the connection.
    case queued
    /// The recipient's key or path is not known yet; the engine asked the network for it.
    case waitingForPath
    /// Transmitted; waiting for the delivery proof.
    case sent(at: Date)
    /// The recipient proved delivery.
    case delivered(at: Date)
    /// Given up; `reason` is shown to the user.
    case failed(reason: String)
    /// Direct delivery failed and the anti-spam stamp for offline delivery is still being
    /// computed. Reported only when the work lasts longer than a moment (one second).
    case preparing
    /// The message is being uploaded to the propagation node `node` (its `lxmf.propagation` hash).
    case sendingToRelay(node: Data)
    /// The propagation node `node` accepted the message: it holds it until the recipient
    /// collects it. Only a later proof from the recipient's device makes it `.delivered`.
    case storedForDelivery(at: Date, node: Data)
    /// The link to the propagation node `node` dropped before the node confirmed storage.
    /// The message may or may not be stored; retrying sends the same message again.
    case storageUnconfirmed(node: Data)
    /// Offline delivery failed for a typed reason; retrying sends the same message again.
    case relayFailed(RelayFailure)
    /// The latest attempt failed for a typed reason, and the engine tries again by itself until
    /// the message's retry deadline (`MessengerEngine.send(id:to:content:sentAt:retryUntil:)`).
    case retrying(RelayFailure)
}

/// A propagation node (relay) heard on the network: the latest valid `lxmf.propagation`
/// announce of one destination.
public struct PropagationNodeAnnouncement: Equatable, Sendable {
    /// The node's `lxmf.propagation` destination hash (16 bytes).
    public var destination: Data
    /// The name the node announces, if any.
    public var name: String?
    /// When the announce was received.
    public var heardAt: Date
    /// Hops to the node (the announce's hop field plus one).
    public var hops: Int
    /// Stamp cost the node requires on deposited messages.
    public var stampCost: Double
    /// Whether the node accepts messages from clients.
    public var isEnabled: Bool
    /// The complete announce packet. The app persists it and hands it back with
    /// `MessengerEngine.start` among the known peers.
    public var rawPacket: Data
    /// The largest message the node stores, in kilobytes of 1000 bytes, as it announced it;
    /// nil when unknown.
    public var transferLimit: Int64?

    /// Creates a propagation node announcement.
    public init(
        destination: Data, name: String?, heardAt: Date, hops: Int, stampCost: Double, isEnabled: Bool, rawPacket: Data,
        transferLimit: Int64? = nil
    ) {
        self.destination = destination
        self.name = name
        self.heardAt = heardAt
        self.hops = hops
        self.stampCost = stampCost
        self.isEnabled = isEnabled
        self.rawPacket = rawPacket
        self.transferLimit = transferLimit
    }
}

/// The propagation node the engine selected automatically for offline delivery.
public struct RelaySelection: Equatable, Sendable {
    /// The node's `lxmf.propagation` destination hash.
    public var destination: Data
    /// The name the node announces, if any.
    public var name: String?
    /// Hops to the node.
    public var hops: Int
    /// The largest message the node stores and passes on, in kilobytes of 1000 bytes, as it
    /// announced it; nil when unknown.
    public var transferLimit: Int64?
    /// The largest incoming transfer the node accepts, in kilobytes, as it announced it; nil
    /// when unknown.
    public var syncLimit: Int64?

    /// Creates a selection.
    public init(destination: Data, name: String?, hops: Int, transferLimit: Int64? = nil, syncLimit: Int64? = nil) {
        self.destination = destination
        self.name = name
        self.hops = hops
        self.transferLimit = transferLimit
        self.syncLimit = syncLimit
    }
}

/// Why a check for messages waiting on the propagation node did not complete.
public enum InboxSyncFailure: String, Codable, Equatable, Sendable {
    /// No eligible propagation node was heard.
    case noRelay
    /// No link could be opened to the node.
    case unreachable
    /// The node stopped responding during the check or the download. Messages already
    /// downloaded are kept; the next check resumes with the missing ones.
    case interrupted
    /// The node refused to serve our identity.
    case refused
    /// The relay the owner chose was never heard, and the path request that Try again sent for
    /// it got no answer in time (`EngineConfiguration.pathTimeout`), or the address answered as
    /// a contact (`lxmf.delivery`), not as a relay. The engine keeps looking for it by itself.
    case relayNotFound
}

/// Progress of a check for messages stored on the propagation node while we were away.
public enum InboxSyncState: Equatable, Sendable {
    /// Asking the node which messages it holds for us.
    case checking
    /// The relay the owner chose was never heard: on request of the user, the engine asked the
    /// network for its path and waits for the answer until `until`. A path that arrives starts
    /// the check (`.checking`); none ends with `.failed(.relayNotFound)`.
    case lookingForRelay(until: Date)
    /// Downloading: `completed` of `total` messages so far.
    case downloading(completed: Int, total: Int)
    /// The response to the download request in flight is on its way: the node advertised it
    /// as a resource, and `fraction` of it (0 to 1) has arrived, 0 before its first part.
    /// `completed` and `total` count messages as in `.downloading`; `batch` is how many
    /// messages the request asked for (the node may send fewer). Reported at most every
    /// `EngineConfiguration.inboxProgressInterval`, so a single message or a batch that travels
    /// as one resource still shows how far it got.
    case transferring(completed: Int, total: Int, batch: Int, fraction: Double)
    /// The check completed at `at`; `downloaded` messages were new to the engine.
    case finished(at: Date, downloaded: Int)
    /// The check failed.
    case failed(InboxSyncFailure)
    /// Propagation nodes are known, but none answered (or all are backing off after recent
    /// failures). The engine checks again by itself at `retryAt`; a check the user asks for
    /// runs at once.
    case relayUnreachable(retryAt: Date)
}

/// Everything the engine reports to the app.
public enum MessengerEvent: Equatable, Sendable {
    /// The combined connection state changed: connected when any server is connected, else
    /// connecting when any is connecting, else waiting with the earliest retry, else
    /// disconnected.
    case connection(ConnectionStatus)
    /// The connection state of one server changed (`ServerEndpoint.id`).
    case serverStatus(id: UUID, ConnectionStatus)
    /// A valid announce of a peer or propagation node was heard through the server `server`,
    /// also when it was a copy of one already heard through another server. `at` is when the contact
    /// was heard: a copy and a stored announce do not count as heard now (`PeerAnnouncement.heardAt`).
    /// For a propagation node it is always the time of arrival.
    /// Our own radio has the route `RadioModel.route`.
    case heard(destination: Data, server: UUID, at: Date)
    /// A path to a contact arrived with a stored announce: the answer to a path request, or a copy
    /// that changed the path. It shows a route, not that the contact is there: the `.heard` event
    /// sent with it carries the time at which the contact was heard.
    case pathFound(destination: Data, at: Date)
    /// A peer announced itself (also sent for peers seeded at start).
    case peer(PeerAnnouncement)
    /// An announce that is older than the latest one of the peer has a public status, which the latest
    /// may lack: one by radio never has it. Only its status counts.
    case olderPublicStatus(PeerAnnouncement)
    /// An announce that clears our public status left (`AnnouncedStatus.cleared`).
    case statusClearAnnounced(at: Date)
    /// A message arrived. Duplicates are not reported twice in one run.
    case received(InboundMessage)
    /// The signature of an earlier message could be checked later.
    case signatureUpdated(messageHash: Data, signature: MessageSignature)
    /// A message sent with `send` changed state.
    case outbound(id: UUID, status: OutboundStatus)
    /// A propagation node announced itself (also sent for nodes seeded at start).
    case propagationNode(PropagationNodeAnnouncement)
    /// The automatically selected propagation node changed; nil when none is eligible.
    case relay(RelaySelection?)
    /// A check for messages waiting on the propagation node made progress.
    case inboxSync(InboxSyncState)
    /// The engine made an attempt to deliver a message sent with `send`: a path request, a
    /// transmission, a link to the recipient, or a deposit on a propagation node.
    case outboundAttempt(id: UUID, at: Date)
    /// What the engine does next for a message sent with `send` changed; nil when no attempt is
    /// under way or scheduled before the end of its retry window. Not reported when the message
    /// ends: its final `.outbound` status says so.
    case outboundSchedule(id: UUID, OutboundAttemptState?)
    /// What the engine remembers to pace itself across launches changed (an announce went out,
    /// a propagation node failed or answered, an automatic inbox check started). The app keeps
    /// the latest one and hands it back with `PacingPersisting.restorePacing(_:)`.
    case pacing(EnginePacing)
    /// An established, usable link to a contact's `lxmf.delivery` destination opened
    /// (`isOpen` true), or the last such link closed, went stale, or was lost with its server
    /// (`isOpen` false). Reported once per change; links to propagation nodes are not
    /// reported. The state is never persisted: after a relaunch every link is closed.
    case directLink(destination: Data, isOpen: Bool)
    /// A message sent with `send` was transmitted on `route`: `.direct` over a link to the
    /// recipient, `.opportunistic` as one packet. The latest transmission's route is the
    /// message's recorded route; a deposit on a propagation node is reported by its
    /// `.storedForDelivery` status instead.
    case outboundRoute(id: UUID, route: DeliveryRoute)
    /// The engine built the LXMF message for a message sent with `send`: its hash (the id the
    /// recipient's receipts name) and whether it carries the marker "accepts delivery receipts".
    /// Reported by engines that support `DeliveryReceiptHandling`.
    case outboundMessage(id: UUID, messageHash: Data, requestsReceipt: Bool)
    /// A peer confirmed that it received some of our messages, with a valid signature (see
    /// `DeliveryReceiptHandling`). Receipt messages are never reported as `.received`.
    case deliveryReceipt(IncomingDeliveryReceipt)
    /// The transfer of a message sent with attachments made progress or was interrupted.
    case outboundTransfer(id: UUID, OutboundTransferState)
    /// A message too large for one packet is arriving over a link, was refused for its size,
    /// or was interrupted.
    case inboundTransfer(InboundTransfer)
    /// A peer sent a profile message with a valid signature: its photo, an invalidation, or a
    /// request (see `ProfilePhotoHandling`). Profile messages are never reported as `.received`.
    case profileMessage(IncomingProfileMessage)
    /// A peer sent a personal status message with a valid signature: its status, a removal, or a
    /// request (see `PersonalStatusHandling`). Never reported as `.received`.
    case statusMessage(IncomingStatusMessage)
    /// The engine checked a relay or deposited on it, with this result (see `RelayChoosing`).
    case relayActivity(RelayActivity)
    /// A peer reacted to a message, changed or withdrew its reaction (see `MessageReferencing`).
    /// Reaction messages are never reported as `.received`; the signature may be checked later.
    case reaction(IncomingReaction)
    /// Messages started or stopped waiting for their sender's key (see `SenderKeyWaitPersisting`):
    /// the app saves the waiting ones so their signature is still checked after a relaunch.
    case messagesAwaitingKey(MessagesAwaitingKeyChange)
    /// Copies of messages started or stopped waiting for the MagHop inbox (see
    /// `RelayCopyPersisting`): the app saves the waiting ones.
    case relayCopies(RelayCopiesChange)
}

/// The messaging engine: one identity, one node connection, LXMF text messages, delivered
/// directly when the recipient is reachable and through a propagation node otherwise.
public protocol MessengerEngine: AnyObject, Sendable {
    /// Our own `lxmf.delivery` destination hash (16 bytes): the address peers write to.
    var ownDestination: Data { get }

    /// Largest message text, in UTF-8 bytes, that `send` accepts.
    var maximumContentLength: Int { get }

    /// The stream of events. Call once; the stream ends when the engine is deallocated.
    func events() -> AsyncStream<MessengerEvent>

    /// Connects to every server in `servers` at once and keeps each connection up
    /// (reconnecting each with its own backoff), announcing `displayName` on every connect
    /// and periodically. The servers are used together, like parallel Reticulum interfaces.
    /// `knownPeers` are announce packets persisted by the app (`PeerAnnouncement.rawPacket`
    /// and `PropagationNodeAnnouncement.rawPacket`); invalid ones are ignored. Calling it
    /// again restarts with the new values.
    func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async

    /// Brings a running engine in line with a new set of servers without a restart: connects
    /// the new ones, closes the removed ones, and reconnects one whose address changed. The
    /// others keep their connection, links, and paths. Does nothing when not started.
    func updateServers(_ servers: [ServerEndpoint]) async

    /// Closes the connection and stops reconnecting. Pending outbound messages whose retry
    /// window is still open are reported as `.queued` and forgotten: the app hands them to the
    /// engine again with `send` after the next `start`. Messages without a window fail.
    func stop() async

    /// Sends an announce now (for example after the display name changed).
    func announce() async

    /// Sends a text message to a peer's `lxmf.delivery` destination. Progress is reported
    /// with `.outbound(id:status:)` events, starting with `.queued`.
    ///
    /// `sentAt` is written into the message. Until `retryUntil` the engine keeps trying by
    /// itself: it asks for the recipient's path again and again with a growing delay, sends as
    /// soon as the recipient is heard, and deposits on a propagation node when it can. Failures
    /// on the way are reported as `.waitingForPath`, `.retrying` or `.storageUnconfirmed`; only
    /// at `retryUntil` does the message fail, with the latest reason. Nil uses the engine's
    /// default window from `sentAt`.
    ///
    /// Calling `send` again with the same `id`, text, and `sentAt` after the message failed or
    /// was stopped retries the same LXMF message (same message hash), so the recipient can drop
    /// duplicates; a message stored on a relay is never sent again. A call for a message the
    /// engine is still sending is ignored.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async

    /// Stops every further attempt for a message, at once and without reporting a status. Bytes
    /// already sent are not recalled: a later delivery proof is still reported.
    func stopSending(id: UUID) async

    /// Checks the selected propagation node for messages stored while we were away, now.
    /// Progress is reported with `.inboxSync` events. The engine also checks by itself after
    /// every connect.
    func checkForMessages() async
}

extension MessengerEngine {
    /// The server id used by the single-server `start(endpoint:displayName:knownPeers:)`.
    public static var singleServerID: UUID {
        UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    }

    /// Connects to one server only. See `start(servers:displayName:knownPeers:)`.
    public func start(endpoint: NodeEndpoint, displayName: String, knownPeers: [Data]) async {
        await start(
            servers: [ServerEndpoint(id: Self.singleServerID, endpoint: endpoint)], displayName: displayName, knownPeers: knownPeers
        )
    }

    /// Sends a text message written now, with the engine's default retry window. See
    /// `send(id:to:content:sentAt:retryUntil:)`.
    public func send(id: UUID, to destination: Data, content: String) async {
        await send(id: id, to: destination, content: content, sentAt: Date(), retryUntil: nil)
    }

    /// Sends a text message with the engine's default retry window from `sentAt`. See
    /// `send(id:to:content:sentAt:retryUntil:)`.
    public func send(id: UUID, to destination: Data, content: String, sentAt: Date) async {
        await send(id: id, to: destination, content: content, sentAt: sentAt, retryUntil: nil)
    }
}

/// The size limits of message text, in one place.
public enum MessageLimits {
    /// Largest message text, in UTF-8 bytes. It fits comfortably under the per-message limits
    /// of propagation nodes and the 1 MB resource limit of LXMF links.
    public static let maximumContentLength = 16_000
    /// Fraction of the limit from which the composer shows its length ring (12 800 of 16 000
    /// bytes).
    public static let lengthRingVisibleFraction = 0.8
    /// Fraction of the limit from which the length ring turns amber with an exclamation mark
    /// (15 200 of 16 000 bytes).
    public static let lengthRingWarningFraction = 0.95
}
