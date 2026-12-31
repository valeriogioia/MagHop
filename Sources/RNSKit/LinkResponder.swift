// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// State of one link on the destination side (the responder), as `RNS.Link`
/// keeps it for a link that was requested by a remote initiator.
///
/// Values of this type are created and updated by `LinkResponder`.
public struct LinkSession: Sendable {
    public enum State: Sendable, Equatable {
        /// The proof was sent; the RTT packet of the initiator has not arrived yet (`RNS.Link.HANDSHAKE`).
        case handshake
        /// The RTT packet arrived (`RNS.Link.ACTIVE`).
        case active
        /// Nothing arrived for `staleTime`; the link closes unless something arrives soon (`RNS.Link.STALE`).
        case stale
    }

    /// Why a link closed (`RNS.Link.TIMEOUT`, `INITIATOR_CLOSED`, `DESTINATION_CLOSED`).
    public enum CloseReason: Sendable, Equatable {
        /// The handshake did not complete in time, or the link went stale.
        case timeout
        /// The initiator sent a valid LINKCLOSE packet.
        case initiatorClosed
        /// We closed the link.
        case destinationClosed
    }

    /// Longest keepalive interval, in seconds (`RNS.Link.KEEPALIVE_MAX`).
    public static let keepaliveMax: TimeInterval = 360
    /// Shortest keepalive interval, in seconds (`RNS.Link.KEEPALIVE_MIN`).
    public static let keepaliveMin: TimeInterval = 5
    /// RTT at which the keepalive interval reaches its maximum (`RNS.Link.KEEPALIVE_MAX_RTT`).
    public static let keepaliveMaxRTT: TimeInterval = 1.75
    /// Factor from keepalive interval to stale time (`RNS.Link.STALE_FACTOR`).
    public static let staleFactor: Double = 2
    /// Factor applied to the RTT before a stale link is closed (`RNS.Link.KEEPALIVE_TIMEOUT_FACTOR`).
    public static let keepaliveTimeoutFactor: Double = 4
    /// Grace period before a stale link is closed, in seconds (`RNS.Link.STALE_GRACE`).
    public static let staleGrace: TimeInterval = 5
    /// Establishment time allowed per hop, in seconds (`RNS.Reticulum.DEFAULT_PER_HOP_TIMEOUT`).
    public static let establishmentTimeoutPerHop: TimeInterval = 6
    /// Factor from RTT to traffic timeouts (`RNS.Link.TRAFFIC_TIMEOUT_FACTOR`).
    public static let trafficTimeoutFactor: Double = 6
    /// Number of packet hashes remembered per link to drop duplicates.
    static let rememberedPacketHashes = 256

    /// The link id.
    public let linkID: Data
    /// The request that opened the link.
    public let request: LinkRequest
    /// The MTU confirmed in the proof.
    public let mtu: Int
    /// Our ephemeral X25519 public key for this link.
    public let ephemeralPublicKey: Data
    /// When the request arrived.
    public let requestedAt: Date
    /// Seconds allowed for the handshake (`RNS.Link.validate_request`):
    /// 6 s per hop plus the longest keepalive interval.
    public let establishmentTimeout: TimeInterval
    /// Current state.
    public internal(set) var state: State = .handshake
    /// Round-trip time, known once the RTT packet arrived.
    public internal(set) var rtt: TimeInterval?
    /// When the link became active.
    public internal(set) var activatedAt: Date?
    /// When the last packet for the link arrived.
    public internal(set) var lastInbound: Date
    /// When we last sent a packet on the link.
    public internal(set) var lastOutbound: Date
    /// Keepalive interval derived from the RTT (`RNS.Link.__update_keepalive`).
    public internal(set) var keepaliveInterval: TimeInterval = LinkSession.keepaliveMax
    /// Public key of the initiator's identity, when it identified itself (LINKIDENTIFY).
    public internal(set) var remoteIdentityPublicKey: Data?
    /// When a stale link is closed.
    var staleDeadline: Date?
    /// Token keyed with the derived link key.
    let token: Token
    /// Responses, resources, and proofs of the link (see `LinkTransfers`).
    public internal(set) var transfers: LinkTransfers
    /// Recent packet hashes, oldest first, to drop duplicates as `RNS.Transport` does.
    var recentPacketHashes: [Data] = []

    /// Seconds without inbound traffic after which the link becomes stale.
    public var staleTime: TimeInterval {
        keepaliveInterval * Self.staleFactor
    }

    /// Encrypts a payload with the link key.
    func encrypt(_ plaintext: Data) -> Data {
        token.encrypt(plaintext)
    }

    /// Decrypts a payload with the link key. Returns nil when it does not authenticate.
    func decrypt(_ ciphertext: Data) -> Data? {
        try? token.decrypt(ciphertext)
    }

    /// Records a packet hash. Returns false when it was already seen.
    mutating func remember(packetHash: Data) -> Bool {
        guard !recentPacketHashes.contains(packetHash) else { return false }
        recentPacketHashes.append(packetHash)
        if recentPacketHashes.count > Self.rememberedPacketHashes {
            recentPacketHashes.removeFirst(recentPacketHashes.count - Self.rememberedPacketHashes)
        }
        return true
    }

    /// Sets the RTT and the keepalive interval that follows from it (`RNS.Link.__update_keepalive`).
    mutating func update(rtt: TimeInterval) {
        self.rtt = rtt
        let scaled = rtt * (Self.keepaliveMax / Self.keepaliveMaxRTT)
        keepaliveInterval = max(min(scaled, Self.keepaliveMax), Self.keepaliveMin)
    }
}

/// What a resource advertisement announces (`RNS.ResourceAdvertisement`), in
/// the short form of `LinkResponder.Event.resourceAdvertised`. The complete
/// advertisement is `ResourceAdvertisement`.
public struct LinkResourceAdvertisement: Sendable, Equatable {
    /// Resource hash ("h"), 32 bytes.
    public let hash: Data
    /// Bytes to transfer, after compression and encryption ("t").
    public let transferSize: Int?
    /// Size of the data once reassembled ("d").
    public let dataSize: Int?
    /// Number of parts ("n").
    public let partCount: Int?
    /// Resource flags ("f").
    public let flags: Int?

    /// Reads an advertisement from its MessagePack plaintext. Returns nil when
    /// it is not a map or carries no 32-byte hash.
    public init?(plaintext: Data) {
        guard let value = try? MsgPack.decode(plaintext), let pairs = value.mapValue else { return nil }
        /// Returns the value stored under a one-letter string key.
        func field(_ key: String) -> MsgPackValue? {
            pairs.first { $0.key.bytesValue == Data(key.utf8) }?.value
        }
        /// Returns the integer stored under a key, if it fits in `Int`.
        func integer(_ key: String) -> Int? {
            field(key)?.intValue.flatMap { Int(exactly: $0) }
        }
        guard let hash = field("h")?.binaryValue, hash.count == 32 else { return nil }
        self.hash = hash
        transferSize = integer("t")
        dataSize = integer("d")
        partCount = integer("n")
        flags = integer("f")
    }

    /// The short form of a complete advertisement.
    public init(_ advertisement: ResourceAdvertisement) {
        hash = advertisement.hash
        transferSize = advertisement.transferSize
        dataSize = advertisement.dataSize
        partCount = advertisement.partCount
        flags = Int(advertisement.flags)
    }
}

/// An event of the transfers layer (`LinkTransfers.Event`) on one link of a `LinkResponder`.
public struct LinkTransferEvent: Sendable, Equatable {
    /// The link.
    public let linkID: Data
    /// What happened.
    public let event: LinkTransfers.Event

    /// Creates an event.
    public init(linkID: Data, event: LinkTransfers.Event) {
        self.linkID = Data(linkID)
        self.event = event
    }
}

/// The destination side of Reticulum links for one of our destinations.
///
/// It answers link requests that carry a good enough key stamp with a link
/// proof, keeps the state of each link, decrypts what arrives on it, proves
/// data packets, answers keepalives, and closes links that time out. It does
/// no I/O: every call returns the events that happened and the raw packets to
/// send, in order. Feed it the packets that `isAddressed(_:)` accepts, and call
/// `tick(at:)` about once a second.
///
/// What it sends is only what the receiving side of the link protocol requires:
/// link proofs, packet proofs, keepalive answers, link close packets, and the
/// packets of incoming resources: part requests, the proof, or the reject of a
/// resource it does not accept. Resources are received only when
/// `rejectResources` is false; their events are in `Output.transfers`.
public struct LinkResponder: Sendable {
    /// Why a link request was refused.
    public enum RejectReason: Sendable, Equatable {
        /// The payload is not a link request. Carries a readable reason.
        case malformed(String)
        /// The key stamp is worth less than the announced link cost.
        case insufficientStamp(value: Double, required: Double)
        /// The link mode is not AES-256-CBC.
        case unsupportedMode(UInt8)
        /// The initiator's X25519 key is not usable.
        case invalidKey
        /// A link with this id already exists or existed.
        case duplicate
        /// `maximumLinks` links are open already.
        case tooManyLinks
    }

    /// Something that happened while handling a packet or a tick.
    public enum Event: Sendable, Equatable {
        /// A link request was accepted and the proof is among the packets to send.
        case requestAccepted(LinkRequest, stampValue: Double, mtu: Int)
        /// A link request was refused. Nothing is sent, as in the reference.
        case requestRejected(LinkRequest?, RejectReason)
        /// The RTT packet arrived: the link is active.
        case established(linkID: Data, rtt: TimeInterval)
        /// A data packet (context `none`) was decrypted. When `proved` is true,
        /// its proof is among the packets to send.
        case data(linkID: Data, plaintext: Data, packetHash: Data, proved: Bool)
        /// A data packet that was already received. It is dropped and not proved again.
        case duplicate(linkID: Data, packetHash: Data)
        /// The initiator offered a resource. When `rejected` is true, the
        /// reject is among the packets to send; otherwise the transfer started
        /// and its progress and outcome are reported in `Output.transfers`.
        case resourceAdvertised(linkID: Data, LinkResourceAdvertisement?, rejected: Bool)
        /// A keepalive arrived. When `answered` is true, the answer is among the packets to send.
        case keepalive(linkID: Data, answered: Bool)
        /// The initiator identified itself with a valid signature, for the first
        /// time on this link. Carries its 64-byte public key, which is also kept
        /// in `LinkSession.remoteIdentityPublicKey`.
        case identified(linkID: Data, publicKey: Data)
        /// Nothing arrived for the stale time. The link closes soon unless something arrives.
        case stale(linkID: Data)
        /// The link closed. When we closed it, a LINKCLOSE packet is among the packets to send.
        case closed(linkID: Data, LinkSession.CloseReason)
        /// A packet for the link was not used. Carries a readable reason.
        case dropped(linkID: Data?, reason: String)
    }

    /// The result of one call: events in order, and raw packets to send in order.
    public struct Output: Sendable {
        /// What happened.
        public var events: [Event] = []
        /// Raw packets to write to the interface, unframed.
        public var packets: [Data] = []
        /// Events of incoming resources and responses: progress, completed
        /// resources (`resourceReceived`), and failures.
        public var transfers: [LinkTransferEvent] = []

        /// Creates an empty output.
        public init() {}
    }

    /// Default number of links kept open at the same time.
    public static let defaultMaximumLinks = 32
    /// Most hops counted in the handshake timeout. The hop count of a link request is set by
    /// whoever sent it, so without a cap a request claiming 255 hops would hold a link slot
    /// for half an hour (6 s per hop plus the keepalive interval).
    public static let maximumHandshakeHops = 16
    /// Number of closed link ids remembered, to recognize late packets.
    static let rememberedClosedLinks = 64

    /// The identity that owns the destination.
    public let identity: Identity
    /// Hash of the destination that links are accepted for.
    public let destinationHash: Data
    /// Link cost announced by the destination: the value key stamps must reach.
    public let linkCost: Double
    /// Highest MTU confirmed to an initiator, at most `LinkRequest.maximumMTU`. The reference
    /// clamps the MTU to what the receiving interface supports; 500 bytes is what it confirms
    /// on an interface without MTU autoconfiguration. A change counts for the next links.
    public var maximumMTU: Int {
        didSet { maximumMTU = max(LinkRequest.minimumMTU, min(maximumMTU, LinkRequest.maximumMTU)) }
    }
    /// Whether data packets are proved, as `LXMF.LXMRouter.delivery_packet` does.
    public let proveDataPackets: Bool
    /// Whether resource advertisements are rejected (`RNS.Resource.reject`).
    /// When false, resources up to `maximumResourceSize` are received, as
    /// LXMF receives messages too large for one packet.
    public let rejectResources: Bool
    /// Largest resource received, in bytes of data after decompression.
    public let maximumResourceSize: Int
    /// Most bytes of data, all together over every link, of the incoming resources above
    /// `ResourceTransfer.largeSize` in transfer. The offer of another one that does not fit
    /// is left unanswered, and the sender repeats it. An owner of several responders lowers it
    /// by what the others are receiving (`largeIncomingBytes`), to share one budget.
    public var largeResourceBudget: Int
    /// Most links open at the same time.
    public let maximumLinks: Int
    /// Open links, by link id.
    public private(set) var sessions: [Data: LinkSession] = [:]
    /// LXMF sources whose data packets and resources are dropped unproved (see
    /// `LXMFSourceFilter`). A change applies to the open links at once.
    public var refusedSources = LXMFSourceFilter() {
        didSet {
            guard refusedSources != oldValue else { return }
            for linkID in Array(sessions.keys) {
                sessions[linkID]?.transfers.configuration.refusedSources = refusedSources
            }
        }
    }
    /// Whether a link asked for large packets and none is known to have arrived yet (see
    /// `LinkTransfers.awaitsLargePackets`).
    public var awaitsLargePackets: Bool {
        sessions.values.contains { $0.transfers.awaitsLargePackets }
    }
    /// Bytes of data, all together over every link, of the incoming resources above
    /// `ResourceTransfer.largeSize` in transfer.
    public var largeIncomingBytes: Int {
        sessions.values.reduce(0) { $0 + $1.transfers.largeIncomingBytes }
    }
    /// Until when new links get the default MTU, after large packets were lost on a link
    /// (`LinkTransfers.Event.largePacketsLost`). A request does not tell who sent it, so this
    /// holds for every new link of the responder.
    public var defaultMTUUntil: Date?
    /// Whether the resources of new links ask early for lost parts, see `LinkTransfers.Configuration`.
    public var asksAgainEarly = false
    /// Seconds new links get the default MTU after large packets were lost.
    public static let defaultMTUPeriod: TimeInterval = 600
    /// Ids of links that closed, oldest first.
    private var closedLinkIDs: [Data] = []

    /// Creates a responder for the destination `fullName` of `identity`.
    ///
    /// - Parameters:
    ///   - identity: The identity that owns the destination. It signs proofs.
    ///   - fullName: Full name of the destination, for example "lxmf.delivery".
    ///   - linkCost: The link cost that the destination announced. It must be
    ///     the cost in the announce that initiators saw, or they will stamp
    ///     their keys for another cost.
    ///   - maximumMTU: Highest MTU to confirm.
    ///   - proveDataPackets: Whether to prove data packets.
    ///   - rejectResources: Whether to reject resource advertisements. Pass
    ///     false to receive LXMF messages sent as resources, and handle `Output.transfers`.
    ///   - maximumResourceSize: Largest resource received, in bytes; LXMF
    ///     accepts delivery resources up to 1 000 000 bytes. A larger limit
    ///     admits resources split into segments, up to `ResourceTransfer.maximumSegmentedSize`.
    ///   - largeResourceBudget: Most bytes of the large resources in transfer, over every link.
    ///   - maximumLinks: Most links open at the same time.
    public init(
        identity: Identity,
        fullName: String = KnownAspect.lxmfDelivery.rawValue,
        linkCost: Double = Stamp.defaultLinkRequestCost,
        maximumMTU: Int = LinkRequest.defaultMTU,
        proveDataPackets: Bool = true,
        rejectResources: Bool = true,
        maximumResourceSize: Int = 1_000_000,
        largeResourceBudget: Int = .max,
        maximumLinks: Int = LinkResponder.defaultMaximumLinks
    ) {
        self.identity = identity
        destinationHash = identity.destinationHash(fullName: fullName)
        self.linkCost = linkCost
        self.maximumMTU = max(LinkRequest.minimumMTU, min(maximumMTU, LinkRequest.maximumMTU))
        self.proveDataPackets = proveDataPackets
        self.rejectResources = rejectResources
        self.maximumResourceSize = max(0, min(maximumResourceSize, ResourceTransfer.maximumSegmentedSize))
        self.largeResourceBudget = max(0, largeResourceBudget)
        self.maximumLinks = max(1, maximumLinks)
    }

    /// True when the packet is for this responder: a link request for our
    /// destination, or a packet addressed to one of our links, open or recently closed.
    public func isAddressed(_ packet: Packet) -> Bool {
        if packet.packetType == .linkRequest {
            return packet.destinationHash == destinationHash
        }
        guard packet.destinationType == .link else { return false }
        return sessions[packet.destinationHash] != nil || closedLinkIDs.contains(packet.destinationHash)
    }

    /// Handles one received packet.
    ///
    /// - Parameters:
    ///   - packet: The packet. Packets that `isAddressed(_:)` refuses give an empty output.
    ///   - now: The time of reception.
    /// - Returns: Events and packets to send.
    public mutating func receive(_ packet: Packet, at now: Date = Date()) -> Output {
        receive(packet, at: now, ephemeralKey: Curve25519.KeyAgreement.PrivateKey())
    }

    /// Handles one received packet, with a given ephemeral key for a link
    /// request. Meant for tests that compare with reference vectors.
    public mutating func receive(
        _ packet: Packet,
        at now: Date,
        ephemeralKey: Curve25519.KeyAgreement.PrivateKey
    ) -> Output {
        var output = Output()
        guard isAddressed(packet) else { return output }
        // RNS.Transport.packet_filter: a packet with a transport id is meant
        // for that transport node, not for an endpoint.
        if let transportID = packet.transportID {
            let linkID = packet.packetType == .linkRequest ? nil : packet.destinationHash
            output.events.append(.dropped(linkID: linkID, reason: "addressed to transport node \(transportID.hex)"))
            return output
        }
        if packet.packetType == .linkRequest {
            handleRequest(packet, at: now, ephemeralKey: ephemeralKey, into: &output)
        } else {
            handleLinkPacket(packet, at: now, into: &output)
        }
        return output
    }

    /// Runs the timers of every link (`RNS.Link.__watchdog_job`): closes links
    /// whose handshake timed out, marks links stale, and closes stale links.
    public mutating func tick(at now: Date = Date()) -> Output {
        var output = Output()
        for linkID in sessions.keys.sorted(by: { $0.hex < $1.hex }) {
            guard var session = sessions[linkID] else { continue }
            switch session.state {
            case .handshake:
                if now >= session.requestedAt.addingTimeInterval(session.establishmentTimeout) {
                    // The reference closes a link that never completed its handshake without sending anything.
                    forget(linkID)
                    output.events.append(.closed(linkID: linkID, .timeout))
                    continue
                }
            case .active:
                let lastInbound = max(session.lastInbound, session.activatedAt ?? .distantPast)
                if now >= lastInbound.addingTimeInterval(session.staleTime) {
                    session.state = .stale
                    let wait = (session.rtt ?? 0) * LinkSession.keepaliveTimeoutFactor + LinkSession.staleGrace
                    session.staleDeadline = now.addingTimeInterval(wait)
                    output.events.append(.stale(linkID: linkID))
                }
            case .stale:
                if let deadline = session.staleDeadline, now >= deadline {
                    output.packets.append(closePacket(for: session))
                    endTransfers(of: &session, into: &output)
                    forget(linkID)
                    output.events.append(.closed(linkID: linkID, .timeout))
                    continue
                }
            }
            if session.state != .handshake {
                let result = session.transfers.tick(at: now)
                absorb(result, linkID: linkID, session: &session, at: now, into: &output)
                if result.closeLink { continue }
            }
            sessions[linkID] = session
        }
        return output
    }

    /// When a resource that arrives on any link next asks for missing parts, if none arrives before.
    public var nextPartDeadline: Date? {
        sessions.values.compactMap(\.transfers.nextPartDeadline).min()
    }

    /// Tells every link that the device was suspended (see `LinkTransfers.noteSuspension`).
    public mutating func noteSuspension() {
        for linkID in Array(sessions.keys) {
            sessions[linkID]?.transfers.noteSuspension()
        }
    }

    /// Builds a data packet (context `none`) with `plaintext` on an established link, for
    /// example a signal an LXMF propagation node sends before it tears a link down. The packet
    /// is not tracked for a proof.
    ///
    /// - Returns: The raw packet, or nil when the link is not open and established.
    public mutating func send(_ plaintext: Data, on linkID: Data, at now: Date = Date()) -> Data? {
        guard var session = sessions[linkID], session.state != .handshake else { return nil }
        session.lastOutbound = now
        sessions[linkID] = session
        return LinkPacket.build(destination: linkID, packetType: .data, context: LinkPacket.Context.none, payload: session.encrypt(plaintext))
    }

    /// Closes one link and sends LINKCLOSE (`RNS.Link.teardown`).
    public mutating func close(linkID: Data, at now: Date = Date()) -> Output {
        var output = Output()
        guard var session = sessions[linkID] else { return output }
        output.packets.append(closePacket(for: session))
        endTransfers(of: &session, into: &output)
        forget(linkID)
        output.events.append(.closed(linkID: linkID, .destinationClosed))
        return output
    }

    /// Closes every open link and sends a LINKCLOSE for each.
    public mutating func closeAll(at now: Date = Date()) -> Output {
        var output = Output()
        for linkID in sessions.keys.sorted(by: { $0.hex < $1.hex }) {
            let closed = close(linkID: linkID, at: now)
            output.events += closed.events
            output.packets += closed.packets
            output.transfers += closed.transfers
        }
        return output
    }

    // MARK: - Link requests

    /// Validates a link request and, when it is acceptable, opens the link and
    /// sends the proof (`RNS.Link.validate_request`, `handshake`, `prove`).
    private mutating func handleRequest(
        _ packet: Packet,
        at now: Date,
        ephemeralKey: Curve25519.KeyAgreement.PrivateKey,
        into output: inout Output
    ) {
        let request: LinkRequest
        do {
            request = try LinkRequest(packet: packet)
        } catch {
            output.events.append(.requestRejected(nil, .malformed(String(describing: error))))
            return
        }
        guard sessions[request.linkID] == nil, !closedLinkIDs.contains(request.linkID) else {
            output.events.append(.requestRejected(request, .duplicate))
            return
        }
        if let asked = request.requestedMTU, asked < LinkRequest.minimumMTU {
            output.events.append(.requestRejected(request, .malformed("MTU of \(asked)")))
            return
        }
        let value = request.stampValue
        // RNS.Transport.LR_STAMPS_ENFORCED is on by default.
        guard request.stampSatisfies(cost: linkCost) else {
            output.events.append(.requestRejected(request, .insufficientStamp(value: value, required: linkCost)))
            return
        }
        guard request.mode == LinkRequest.modeAES256CBC else {
            output.events.append(.requestRejected(request, .unsupportedMode(request.mode)))
            return
        }
        if sessions.count >= maximumLinks {
            // Make room by dropping the oldest link still in its handshake, so that requests
            // that never complete cannot keep established peers out.
            guard let oldest = sessions.values.filter({ $0.state == .handshake }).min(by: { $0.requestedAt < $1.requestedAt }) else {
                output.events.append(.requestRejected(request, .tooManyLinks))
                return
            }
            forget(oldest.linkID)
            output.events.append(.closed(linkID: oldest.linkID, .timeout))
        }

        let ephemeralPublicKey = ephemeralKey.publicKey.rawRepresentation
        let limited = defaultMTUUntil.map { now < $0 } ?? false
        let mtu = min(
            request.requestedMTU ?? LinkRequest.defaultMTU,
            limited ? min(maximumMTU, LinkRequest.defaultMTU) : maximumMTU
        )
        let token: Token
        let cipher: LinkCipher
        let proof: Data
        do {
            let secret = try LinkHandshake.sharedSecret(ephemeralKey: ephemeralKey, peerPublicKey: request.encryptionPublicKey)
            let key = LinkHandshake.deriveKey(sharedSecret: secret, linkID: request.linkID)
            token = try Token(key: key)
            cipher = try LinkCipher(linkID: request.linkID, derivedKey: key)
            proof = try LinkHandshake.proofPacket(
                linkID: request.linkID,
                ephemeralPublicKey: ephemeralPublicKey,
                identity: identity,
                mtu: mtu,
                mode: request.mode
            )
        } catch {
            output.events.append(.requestRejected(request, .invalidKey))
            return
        }

        let hops = min(max(1, request.hops), Self.maximumHandshakeHops)
        let timeout = LinkSession.establishmentTimeoutPerHop * Double(hops) + LinkSession.keepaliveMax
        sessions[request.linkID] = LinkSession(
            linkID: request.linkID,
            request: request,
            mtu: mtu,
            ephemeralPublicKey: ephemeralPublicKey,
            requestedAt: now,
            establishmentTimeout: timeout,
            lastInbound: now,
            lastOutbound: now,
            token: token,
            transfers: LinkTransfers(
                cipher: cipher,
                mtu: mtu,
                rtt: 0,
                signingKey: Data(identity.privateKey.suffix(32)),
                peerSigningKey: request.signingPublicKey,
                establishmentCost: packet.raw.count + proof.count,
                configuration: LinkTransfers.Configuration(
                    acceptsResources: !rejectResources,
                    maximumResourceSize: maximumResourceSize,
                    provesDataPackets: proveDataPackets,
                    refusedSources: refusedSources,
                    asksAgainEarly: asksAgainEarly
                )
            )
        )
        output.events.append(.requestAccepted(request, stampValue: value, mtu: mtu))
        output.packets.append(proof)
    }

    // MARK: - Link packets

    /// Handles a packet addressed to a link (`RNS.Link.__receive`).
    private mutating func handleLinkPacket(_ packet: Packet, at now: Date, into output: inout Output) {
        let linkID = packet.destinationHash
        guard var session = sessions[linkID] else {
            output.events.append(.dropped(linkID: linkID, reason: "the link is closed"))
            return
        }
        session.lastInbound = now
        if session.state == .stale {
            session.state = .active
            session.staleDeadline = nil
        }
        defer {
            if sessions[linkID] != nil {
                sessions[linkID] = session
            }
        }

        guard packet.packetType == .data || packet.packetType == .proof else {
            output.events.append(.dropped(linkID: linkID, reason: "packet of type \(packet.packetType) with context 0x\(String(format: "%02x", packet.context)) not used by the receiving side"))
            return
        }
        if packet.packetType == .proof {
            guard session.state != .handshake, let result = session.transfers.handle(packet, at: now) else {
                output.events.append(.dropped(linkID: linkID, reason: "proof with context 0x\(String(format: "%02x", packet.context)) not used by the receiving side"))
                return
            }
            absorb(result, linkID: linkID, session: &session, at: now, into: &output)
            return
        }

        switch packet.context {
        case LinkPacket.Context.none:
            guard let plaintext = session.decrypt(packet.data) else {
                output.events.append(.dropped(linkID: linkID, reason: "data packet does not decrypt with the link key"))
                return
            }
            let packetHash = LinkPacket.packetHash(of: packet)
            guard session.remember(packetHash: packetHash) else {
                output.events.append(.duplicate(linkID: linkID, packetHash: packetHash))
                return
            }
            // A refused source gets no proof: the packet is dropped before it is accepted.
            if refusedSources.refuses(packed: plaintext) {
                output.events.append(.dropped(linkID: linkID, reason: "data from a refused source"))
                return
            }
            var proved = false
            if proveDataPackets, let proof = try? LinkHandshake.packetProof(linkID: linkID, packetHash: packetHash, identity: identity) {
                output.packets.append(proof)
                session.lastOutbound = now
                proved = true
            }
            output.events.append(.data(linkID: linkID, plaintext: plaintext, packetHash: packetHash, proved: proved))

        case LinkPacket.Context.roundTripTime:
            guard session.state == .handshake else {
                output.events.append(.dropped(linkID: linkID, reason: "RTT packet on a link that is already active"))
                return
            }
            guard let plaintext = session.decrypt(packet.data) else {
                output.events.append(.dropped(linkID: linkID, reason: "RTT packet does not decrypt with the link key"))
                return
            }
            guard let reported = (try? MsgPack.decode(plaintext))?.numberValue else {
                // RNS.Link.rtt_packet tears the link down when the RTT cannot be read.
                output.packets.append(closePacket(for: session))
                forget(linkID)
                output.events.append(.closed(linkID: linkID, .destinationClosed))
                return
            }
            let measured = max(0, now.timeIntervalSince(session.requestedAt))
            let rtt = reported.isFinite && reported >= 0 ? max(measured, min(reported, 86400)) : measured
            session.update(rtt: rtt)
            session.transfers.rtt = rtt
            session.state = .active
            session.activatedAt = now
            output.events.append(.established(linkID: linkID, rtt: rtt))

        case LinkPacket.Context.keepalive:
            guard packet.data == Data([LinkPacket.keepaliveRequest]) else {
                output.events.append(.dropped(linkID: linkID, reason: "keepalive with an unexpected payload"))
                return
            }
            // The responder answers only when it has sent nothing for a keepalive interval.
            var answered = false
            if now >= session.lastOutbound.addingTimeInterval(session.keepaliveInterval) {
                output.packets.append(LinkPacket.build(
                    destination: linkID,
                    packetType: .data,
                    context: LinkPacket.Context.keepalive,
                    payload: Data([LinkPacket.keepaliveResponse])
                ))
                session.lastOutbound = now
                answered = true
            }
            output.events.append(.keepalive(linkID: linkID, answered: answered))

        case LinkPacket.Context.linkClose:
            guard let plaintext = session.decrypt(packet.data), plaintext == linkID else {
                output.events.append(.dropped(linkID: linkID, reason: "LINKCLOSE that does not carry the link id"))
                return
            }
            endTransfers(of: &session, into: &output)
            forget(linkID)
            output.events.append(.closed(linkID: linkID, .initiatorClosed))

        case LinkPacket.Context.linkIdentify:
            guard let plaintext = session.decrypt(packet.data), plaintext.count == Identity.keyLength + 64 else {
                output.events.append(.dropped(linkID: linkID, reason: "LINKIDENTIFY that does not decrypt or has the wrong length"))
                return
            }
            let publicKey = plaintext.slice(0, Identity.keyLength)
            let signature = plaintext.slice(Identity.keyLength, 64)
            guard let signingKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey.suffix(from: 32)),
                  signingKey.isValidSignature(signature, for: linkID + publicKey) else {
                output.events.append(.dropped(linkID: linkID, reason: "LINKIDENTIFY with an invalid signature"))
                return
            }
            // RNS.Link keeps the first identity and calls remote_identified only once.
            guard session.remoteIdentityPublicKey == nil else {
                output.events.append(.dropped(linkID: linkID, reason: "LINKIDENTIFY on a link that is already identified (ignored)"))
                return
            }
            session.remoteIdentityPublicKey = publicKey
            output.events.append(.identified(linkID: linkID, publicKey: publicKey))

        default:
            // Responses, resources, and cache requests (RNS.Link.__receive, RNS.Resource).
            if packet.context == LinkPacket.Context.resourceAdvertisement {
                // This link may take what the large resources of the other links leave.
                let others = largeIncomingBytes - session.transfers.largeIncomingBytes
                session.transfers.configuration.largeResourceBudget = max(0, largeResourceBudget - others)
            }
            guard session.state != .handshake, let result = session.transfers.handle(packet, at: now) else {
                output.events.append(.dropped(linkID: linkID, reason: "context 0x\(String(format: "%02x", packet.context)) is not supported"))
                return
            }
            absorb(result, linkID: linkID, session: &session, at: now, into: &output)
        }
    }

    /// Adds the output of a link's transfers layer: its packets, the
    /// advertisements and drops as responder events, everything else as
    /// transfer events. Closes the link when the layer asks for it.
    private mutating func absorb(
        _ result: LinkTransfers.Output,
        linkID: Data,
        session: inout LinkSession,
        at now: Date,
        into output: inout Output
    ) {
        absorb(result, linkID: linkID, into: &output)
        if !result.packets.isEmpty {
            session.lastOutbound = now
        }
        if result.events.contains(.largePacketsLost) {
            defaultMTUUntil = now.addingTimeInterval(Self.defaultMTUPeriod)
        }
        if result.closeLink {
            // RNS.Resource.cancel tears the link down after a corrupt resource.
            output.packets.append(closePacket(for: session))
            endTransfers(of: &session, into: &output)
            forget(linkID)
            output.events.append(.closed(linkID: linkID, .destinationClosed))
        }
    }

    /// Adds the events and packets of a link's transfers layer.
    private func absorb(_ result: LinkTransfers.Output, linkID: Data, into output: inout Output) {
        output.packets += result.packets
        for event in result.events {
            switch event {
            case .dropped(let reason):
                output.events.append(.dropped(linkID: linkID, reason: reason))
            case .resourceOffered(let advertisement, let accepted):
                output.events.append(.resourceAdvertised(linkID: linkID, LinkResourceAdvertisement(advertisement), rejected: !accepted))
                output.transfers.append(LinkTransferEvent(linkID: linkID, event: event))
            default:
                output.transfers.append(LinkTransferEvent(linkID: linkID, event: event))
            }
        }
    }

    /// Fails the transfers of a link that closes.
    private func endTransfers(of session: inout LinkSession, into output: inout Output) {
        let result = session.transfers.linkClosed()
        output.transfers += result.events.map { LinkTransferEvent(linkID: session.linkID, event: $0) }
    }

    /// The LINKCLOSE packet of a link: the link id, encrypted with the link key (`RNS.Link.__teardown_packet`).
    private func closePacket(for session: LinkSession) -> Data {
        LinkPacket.build(
            destination: session.linkID,
            packetType: .data,
            context: LinkPacket.Context.linkClose,
            payload: session.encrypt(session.linkID)
        )
    }

    /// Removes a link and remembers its id, so that late packets are recognized.
    private mutating func forget(_ linkID: Data) {
        sessions[linkID] = nil
        closedLinkIDs.append(linkID)
        if closedLinkIDs.count > Self.rememberedClosedLinks {
            closedLinkIDs.removeFirst(closedLinkIDs.count - Self.rememberedClosedLinks)
        }
    }
}
