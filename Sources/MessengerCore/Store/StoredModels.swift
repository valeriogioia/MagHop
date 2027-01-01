// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A peer the app knows: heard through an announce, or the sender of a message.
public struct StoredPeer: Codable, Equatable, Identifiable, Sendable {
    /// The peer's `lxmf.delivery` destination hash (16 bytes): its address.
    public var destination: Data
    /// Display name from the latest announce, if any.
    public var displayName: String?
    /// Hash of the peer's identity, once an announce was heard.
    public var identityHash: Data?
    /// When the latest announce was received; nil when only a message was received.
    public var lastHeard: Date?
    /// Hops to the peer as of the latest announce.
    public var hops: Int?
    /// The latest announce packet, handed back to the engine at start.
    public var announcePacket: Data?
    /// Time of the latest message in the conversation; nil when there is no conversation.
    public var lastMessageAt: Date?
    /// Number of received messages not seen yet.
    public var unreadCount: Int

    /// Creates a peer.
    public init(
        destination: Data,
        displayName: String? = nil,
        identityHash: Data? = nil,
        lastHeard: Date? = nil,
        hops: Int? = nil,
        announcePacket: Data? = nil,
        lastMessageAt: Date? = nil,
        unreadCount: Int = 0
    ) {
        self.destination = destination
        self.displayName = displayName
        self.identityHash = identityHash
        self.lastHeard = lastHeard
        self.hops = hops
        self.announcePacket = announcePacket
        self.lastMessageAt = lastMessageAt
        self.unreadCount = unreadCount
    }

    /// The destination hash, which identifies the peer.
    public var id: Data {
        destination
    }

    /// Whether at least one message was sent to or received from the peer.
    public var hasConversation: Bool {
        lastMessageAt != nil
    }

    /// The display name without surrounding whitespace, or nil when it is missing or blank.
    public var trimmedName: String? {
        guard let name = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return nil
        }
        return name
    }
}

/// Persisted delivery state of an outbound message; mirrors `OutboundStatus`.
public enum DeliveryState: Codable, Equatable, Sendable {
    /// Accepted, waiting for the connection.
    case queued
    /// The recipient's key or path is not known yet.
    case waitingForPath
    /// Transmitted; waiting for the delivery proof.
    case sent(at: Date)
    /// The recipient proved delivery.
    case delivered(at: Date)
    /// Given up; `reason` is shown to the user.
    case failed(reason: String)
    /// The anti-spam stamp for offline delivery is being computed.
    case preparing
    /// Being uploaded to a propagation node.
    case sendingToRelay
    /// A propagation node accepted the message for later collection by the recipient.
    case storedForDelivery(at: Date)
    /// The link to the propagation node dropped before it confirmed storage.
    case storageUnconfirmed
    /// Offline delivery failed for a typed reason.
    case relayFailed(RelayFailure)
    /// The latest attempt failed for a typed reason; the engine tries again inside the window.
    case retrying(RelayFailure)
    /// The user stopped the attempts ("Stop sending"). Try again starts a new window.
    case stopped

    /// Creates the persisted form of an engine status.
    public init(_ status: OutboundStatus) {
        switch status {
        case .queued: self = .queued
        case .waitingForPath: self = .waitingForPath
        case .sent(let at): self = .sent(at: at)
        case .delivered(let at): self = .delivered(at: at)
        case .failed(let reason): self = .failed(reason: reason)
        case .preparing: self = .preparing
        case .sendingToRelay: self = .sendingToRelay
        case .storedForDelivery(let at, _): self = .storedForDelivery(at: at)
        case .storageUnconfirmed: self = .storageUnconfirmed
        case .relayFailed(let failure): self = .relayFailed(failure)
        case .retrying(let failure): self = .retrying(failure)
        }
    }

    /// Whether no later state can follow without a retry by the user (delivered, failed,
    /// storage unconfirmed, relay failure). A message stored on a relay is not final: a later
    /// proof from the recipient may still make it delivered.
    public var isFinal: Bool {
        switch self {
        case .delivered, .failed, .relayFailed, .stopped: return true
        case .queued, .waitingForPath, .sent, .preparing, .sendingToRelay, .storedForDelivery, .storageUnconfirmed, .retrying:
            return false
        }
    }

    /// Whether the engine may still be working on the message: it was not delivered, stored,
    /// stopped, or given up. Inside its retry window such a message is handed to the engine
    /// again after a relaunch.
    public var isInProgress: Bool {
        switch self {
        case .queued, .waitingForPath, .sent, .preparing, .sendingToRelay, .storageUnconfirmed, .retrying: return true
        case .delivered, .failed, .storedForDelivery, .relayFailed, .stopped: return false
        }
    }

    /// Whether the user may stop the attempts ("Stop sending"): the message is queued, waits
    /// for a path, is being prepared or uploaded, or waits to try again. A message that was
    /// sent and only awaits its proof has nothing to stop.
    public var isStoppable: Bool {
        switch self {
        case .queued, .waitingForPath, .preparing, .sendingToRelay, .storageUnconfirmed, .retrying: return true
        case .sent, .delivered, .failed, .storedForDelivery, .relayFailed, .stopped: return false
        }
    }

    /// Whether the user may send the message again ("Try again"): it failed, its window ended,
    /// or the user stopped it. Messages of earlier versions that ended with a relay failure or
    /// unconfirmed storage may be retried too.
    public var isRetryable: Bool {
        switch self {
        case .failed, .stopped, .relayFailed: return true
        default: return false
        }
    }

    /// Whether moving from this state to `next` is accepted.
    ///
    /// A delivered message stays delivered. A failed or stopped message only moves to stored or
    /// delivered, because later evidence of an earlier attempt still counts; Try again resets it
    /// with `MessengerStore.resetForRetry`. A message stored on a relay only moves to
    /// delivered: it is never sent again. Anything else may move freely, since the engine
    /// reports retries (for example sent, then waiting for a path again).
    public func accepts(_ next: DeliveryState) -> Bool {
        switch (self, next) {
        case (.delivered, _):
            return false
        case (.storedForDelivery, .delivered):
            return true
        case (.storedForDelivery, _):
            return false
        case (.failed, .delivered), (.failed, .storedForDelivery), (.stopped, .delivered), (.stopped, .storedForDelivery),
             (.relayFailed, .delivered), (.relayFailed, .storedForDelivery):
            return true
        case (.failed, _), (.stopped, _), (.relayFailed, _):
            return false
        default:
            return true
        }
    }
}

/// Persisted signature verdict of an inbound message; mirrors `MessageSignature`.
public enum SignatureState: String, Codable, Equatable, Sendable {
    /// The signature matches the sender's key.
    case valid
    /// The signature does not match: the message must not be shown as authentic.
    case invalid
    /// The sender's key is not known yet.
    case unknownSender

    /// Creates the persisted form of an engine verdict.
    public init(_ signature: MessageSignature) {
        switch signature {
        case .valid: self = .valid
        case .invalid: self = .invalid
        case .unknownSender: self = .unknownSender
        }
    }
}

/// One message of a conversation.
public struct StoredMessage: Codable, Equatable, Identifiable, Sendable {
    /// Whether the message was received or sent.
    public enum Direction: String, Codable, Sendable {
        /// Received from the peer.
        case inbound
        /// Sent by us.
        case outbound
    }

    /// Unique id. For outbound messages it is the id given to `MessengerEngine.send`.
    public var id: UUID
    /// The peer's destination hash.
    public var peer: Data
    /// Whether the message was received or sent.
    public var direction: Direction
    /// LXMF title, usually empty.
    public var title: String
    /// Text of the message.
    public var text: String
    /// Time of the message: when it was sent (our clock for outbound messages, the sender's
    /// clock for inbound ones), or when we received it when the sender's time is unusable
    /// (`usesReceiveTime`). Conversations are ordered by this time.
    public var date: Date
    /// Time the sender put in an inbound message (the sender's clock).
    public var senderDate: Date?
    /// Delivery state, for outbound messages.
    public var delivery: DeliveryState?
    /// Signature verdict, for inbound messages.
    public var signature: SignatureState?
    /// LXMF message hash, for inbound messages; used to drop duplicates.
    public var messageHash: Data?
    /// When this device received an inbound message. Nil for outbound messages and for
    /// messages stored by earlier versions, whose `date` is the receive time.
    public var receivedAt: Date?
    /// How an inbound message reached this device, or the route recorded for one of ours (its
    /// latest transmission, or `.propagated` once a relay stored it), when known.
    public var route: DeliveryRoute?
    /// True when `date` is the receive time because the sender's time was unusable.
    public var usesReceiveTime: Bool?
    /// When the current retry window of an outbound message started: its send time, or the
    /// time of the latest Try again. Nil for messages stored by earlier versions.
    public var retryStartedAt: Date?
    /// When the current retry window of an outbound message ends. Nil for messages stored by
    /// earlier versions, whose window is `retryWindow` from `date`.
    public var retryUntil: Date?
    /// When the engine last made an attempt for an outbound message; nil before the first.
    public var lastAttemptAt: Date?
    /// The LXMF hash of an outbound message, as the engine built it: the id the recipient's
    /// delivery receipts name. Nil until the engine reported it, and for earlier versions.
    public var outboundHash: Data?
    /// Whether an outbound message asked for a delivery receipt (it carries the marker), as
    /// decided when it was first built. Nil for messages of earlier versions, which did not.
    public var requestsReceipt: Bool?
    /// How the delivery of an outbound message was confirmed, once it was.
    public var confirmation: DeliveryConfirmation?
    /// When a relay confirmed storing an outbound message, kept after it is delivered.
    public var storedOnRelayAt: Date?
    /// The `lxmf.propagation` hash of the relay that stored an outbound message.
    public var storedOnRelay: Data?
    /// The photo, files and voice note of the message, in field order; nil for a text message.
    /// Their bytes live in the private attachment store.
    public var attachments: [StoredAttachment]?
    /// The exact packed size of a message with attachments, as sent or received.
    public var encodedSize: Int?
    /// The user confirmed Send directly for this outbound message: it never goes to a relay,
    /// also after Try again.
    public var sendsDirectly: Bool?
    /// What the user chose for this outbound message with attachments while our radio was the only way;
    /// nil before anything was asked. Without the choice of the radio it waits for a server.
    public var radioChoice: RadioChoice?
    /// Whether this outbound message waits for that choice, so that the end of its 24 hours can say why it
    /// was not sent. Nil otherwise.
    public var awaitsRadioChoice: Bool?
    /// Whether our radio sent this outbound text as often as it may without an answer, while no server was
    /// connected. It stays until a server sends the message or the user sends it again, so that the end of its
    /// 24 hours can say that only the radio tried it. Nil otherwise.
    public var isUnansweredByRadio: Bool?
    /// The original this message answers, when it is a reply: the reference we sent, or the one
    /// received (resolved within this conversation when shown). Nil for other messages and for
    /// messages of earlier versions.
    public var reply: StoredReply?
    /// The contact card of the message, sent or received; `text` holds its fallback text, or what
    /// the sender wrote. Nil for other messages and for messages of earlier versions, which
    /// ignore the key and show the text.
    public var sharedContact: SharedContact?
    /// The arrival time this message is ordered by in its conversation (arrival order): our
    /// creation time for one of ours; for a received message, the arrival of the first message
    /// of its batch (see `MessengerStore.batchGap`), so a batch keeps its messages together and
    /// orders them by sender time. Nil for messages stored by earlier versions until they are
    /// loaded again (see `orderingTime`).
    public var orderedAt: Date?
    /// True for a received message whose signature was not checked (`unknownSender`) and never
    /// can be: its bytes are no longer kept for the check (they expired, were dropped, or
    /// arrived before they were kept), so it no longer waits for the sender's identity. Nil
    /// for every other message.
    public var signatureCheckEnded: Bool?
    /// What is still to be prepared before one of our messages can leave, when it was sent before
    /// its photo or video was ready. Nil for every other message, and once it was given to the
    /// engine.
    public var preparation: PendingPreparation?

    /// Creates a message.
    public init(
        id: UUID = UUID(),
        peer: Data,
        direction: Direction,
        title: String = "",
        text: String,
        date: Date,
        senderDate: Date? = nil,
        delivery: DeliveryState? = nil,
        signature: SignatureState? = nil,
        messageHash: Data? = nil,
        receivedAt: Date? = nil,
        route: DeliveryRoute? = nil,
        usesReceiveTime: Bool? = nil
    ) {
        self.id = id
        self.peer = peer
        self.direction = direction
        self.title = title
        self.text = text
        self.date = date
        self.senderDate = senderDate
        self.delivery = delivery
        self.signature = signature
        self.messageHash = messageHash
        self.receivedAt = receivedAt
        self.route = route
        self.usesReceiveTime = usesReceiveTime
    }

    /// How long an outbound message keeps trying, from its send time or from Try again.
    public static let retryWindow: TimeInterval = 24 * 3600

    /// The end of the current retry window of an outbound message.
    public var retryDeadline: Date {
        retryUntil ?? date.addingTimeInterval(Self.retryWindow)
    }

    /// The start of the current retry window of an outbound message.
    public var retryWindowStart: Date {
        retryStartedAt ?? date
    }

    /// Whether the user may delete this message from this device (Delete message): one of ours
    /// that failed, whose window ended, or that the user stopped, the same messages that offer
    /// Try again. Deletion is local only and never recalls a transmission.
    public var isLocallyDeletable: Bool {
        direction == .outbound && (delivery ?? .queued).isRetryable
    }

    /// When the message reached this conversation on this device: the receive time of a
    /// received message, our send time for ours. A received message stored by an earlier
    /// version, without a receive time, uses `date`.
    public var arrivalDate: Date {
        receivedAt ?? date
    }

    /// The time this message is placed by in its conversation: `orderedAt`, or for a message
    /// stored by an earlier version its arrival (`arrivalDate`: the receive time when stored,
    /// otherwise the sender's time).
    public var orderingTime: Date {
        orderedAt ?? arrivalDate
    }

    /// Seconds an inbound message may arrive after it was sent before it counts as late.
    public static let lateArrivalThreshold: TimeInterval = 5 * 60

    /// Whether the message has attachments.
    public var hasAttachments: Bool {
        !(attachments ?? []).isEmpty
    }

    /// Whether the message has attachments whose local copies are still on this device.
    public var hasLocalAttachments: Bool {
        (attachments ?? []).contains { !$0.isRemoved }
    }

    /// Whether this inbound message arrived late: it was stored on a relay while we were away,
    /// or it arrived long after it was sent. A late message offers Message info.
    public var isLate: Bool {
        guard direction == .inbound, let receivedAt else { return false }
        if route == .propagated { return true }
        return receivedAt.timeIntervalSince(date) > Self.lateArrivalThreshold
    }
}

/// The reply reference stored with a message.
public struct StoredReply: Codable, Equatable, Hashable, Sendable {
    /// The full LXMF hash of the original; nil when a received reference was malformed, so the
    /// original is unavailable.
    public var messageHash: Data?
    /// The excerpt sent or received with the reference. Never shown in place of an unresolved
    /// original; kept so a retry rebuilds the same message.
    public var quote: String?

    /// Creates a reply reference.
    public init(messageHash: Data?, quote: String? = nil) {
        self.messageHash = messageHash
        self.quote = quote
    }

    /// The reference of a received message.
    init(_ inbound: InboundReply) {
        switch inbound {
        case .reference(let hash, let quote): self.init(messageHash: hash, quote: quote)
        case .malformed: self.init(messageHash: nil)
        }
    }

    /// The reference to hand to the engine again, for one of our messages.
    var outgoing: OutgoingReply? {
        messageHash.map { OutgoingReply(messageHash: $0, quote: quote) }
    }
}

/// A propagation node (relay) the app heard, persisted so that the engine knows it at the next
/// launch without waiting for its announce, which nodes send only every few hours.
public struct StoredRelay: Codable, Equatable, Identifiable, Sendable {
    /// The node's `lxmf.propagation` destination hash.
    public var destination: Data
    /// The name it announces, if any.
    public var name: String?
    /// When its latest announce was received.
    public var heardAt: Date
    /// Hops to the node.
    public var hops: Int
    /// The latest announce packet, handed back to the engine at start.
    public var announcePacket: Data
    /// The stamp cost it announced; nil in data from earlier versions.
    public var stampCost: Double?
    /// The largest message it stores, in kilobytes, as announced; nil when unknown.
    public var transferLimit: Int64?
    /// Whether it accepts messages from clients, as announced; nil when unknown.
    public var isEnabled: Bool?

    /// Creates a stored relay.
    public init(
        destination: Data, name: String?, heardAt: Date, hops: Int, announcePacket: Data,
        stampCost: Double? = nil, transferLimit: Int64? = nil, isEnabled: Bool? = nil
    ) {
        self.destination = destination
        self.name = name
        self.heardAt = heardAt
        self.hops = hops
        self.announcePacket = announcePacket
        self.stampCost = stampCost
        self.transferLimit = transferLimit
        self.isEnabled = isEnabled
    }

    /// The destination hash, which identifies the node.
    public var id: Data {
        destination
    }
}

/// Limits that keep the stored data bounded.
public struct StoreLimits: Equatable, Sendable {
    /// Most messages kept per conversation; the oldest are dropped first.
    public var messagesPerConversation: Int
    /// Most peers kept (5000 by default). Going over it evicts strangers (see
    /// `MessengerStore.isStranger(_:)`), least recently heard first, down to
    /// `peersAfterEviction`; contacts and conversations are never evicted.
    public var peers: Int
    /// How many peers are left after an eviction: down to 4000 of the 5000 by default, so
    /// that a busy network does not evict one stranger per announce. Never above `peers`.
    public var peersAfterEviction: Int
    /// Seconds after which a stranger that was not heard again is forgotten: one day by
    /// default (see `MessengerStore.pruneStrangers(now:)`).
    public var strangerRetention: TimeInterval
    /// Most inbound message hashes remembered to drop duplicates.
    public var seenMessageHashes: Int
    /// Most propagation nodes remembered; those heard least recently are dropped first.
    public var relays: Int

    /// Creates limits.
    public init(
        messagesPerConversation: Int = 1000,
        peers: Int = 5000,
        peersAfterEviction: Int = 4000,
        strangerRetention: TimeInterval = 86_400,
        seenMessageHashes: Int = 5000,
        relays: Int = 32
    ) {
        self.messagesPerConversation = max(1, messagesPerConversation)
        self.peers = max(1, peers)
        self.peersAfterEviction = min(max(1, peersAfterEviction), self.peers)
        self.strangerRetention = strangerRetention.isFinite ? max(0, strangerRetention) : 86_400
        self.seenMessageHashes = max(1, seenMessageHashes)
        self.relays = max(1, relays)
    }

    /// The limits used by the app.
    public static let standard = StoreLimits()
}

/// Peer list order: conversations first, most recent message first; then the other peers,
/// most recently heard first.
public enum PeerOrdering {
    /// Returns `peers` in display order.
    public static func sorted(_ peers: [StoredPeer]) -> [StoredPeer] {
        peers.sorted(by: precedes)
    }

    /// Whether `lhs` comes before `rhs` in display order.
    public static func precedes(_ lhs: StoredPeer, _ rhs: StoredPeer) -> Bool {
        switch (lhs.lastMessageAt, rhs.lastMessageAt) {
        case let (left?, right?) where left != right:
            return left > right
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        default:
            break
        }
        switch (lhs.lastHeard, rhs.lastHeard) {
        case let (left?, right?) where left != right:
            return left > right
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        default:
            return lhs.destination.lexicographicallyPrecedes(rhs.destination)
        }
    }
}
