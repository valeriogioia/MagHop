// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// Why a request over a link failed (`RNS.RequestReceipt.FAILED`).
public enum LinkRequestFailure: Sendable, Equatable {
    /// No response arrived in time.
    case timedOut
    /// The response is larger than the size allowed for it.
    case responseTooLarge(Int)
    /// The response resource, or the resource that carried the request, failed.
    case resourceFailed(ResourceFailure)
    /// The link closed before the response arrived.
    case linkClosed
}

/// The traffic of one established link that both of its ends handle the
/// same way: data packets and their proofs, requests and responses
/// (`RNS.Link.request`), and resources in both directions (`RNS.Resource`).
///
/// `LinkInitiator` and `LinkResponder` own one value of this type per active
/// link and pass it the packets they do not handle themselves. Like them it
/// does no I/O: every call returns the events and the packets to send.
public struct LinkTransfers: Sendable {
    /// Limits and policies.
    public struct Configuration: Sendable, Equatable {
        /// Whether resources that are not responses to our requests are
        /// accepted (`RNS.Link.ACCEPT_ALL`), or refused with RESOURCE_RCL (`ACCEPT_NONE`).
        public var acceptsResources: Bool
        /// Largest resource accepted, in bytes of data after decompression,
        /// metadata included. LXMF accepts delivery resources up to 1 000 000 bytes.
        /// A resource larger than `ResourceTransfer.maximumEfficientSize` arrives
        /// split into segments, and is refused at its first advertisement when
        /// its total size is above this limit. At most `ResourceTransfer.maximumSegmentedSize`.
        public var maximumResourceSize: Int
        /// Most resources received at the same time on the link.
        public var maximumIncomingResources: Int
        /// Most bytes of data, all together, of the incoming resources above
        /// `ResourceTransfer.largeSize` in transfer. The offer of another one that does not fit
        /// is left unanswered: the sender repeats it a limited number of times, and it starts
        /// if one ended by then. A refusal would tell an LXMF sender that the message is too
        /// large for good. Responses to our own requests are always accepted. One that stores
        /// no new part for `ResourceTransfer.largeStallTimeout` fails.
        public var largeResourceBudget: Int
        /// Most outgoing resources queued on the link.
        public var maximumOutgoingResources: Int
        /// Most requests waiting for a response.
        public var maximumPendingRequests: Int
        /// Whether data packets are proved (`RNS.Destination.PROVE_ALL`), as LXMF does on delivery links.
        public var provesDataPackets: Bool
        /// Shortest wait for the proof of a data packet, in seconds. The
        /// reference waits the RTT times 6, which is only milliseconds on a
        /// fast link; this keeps a little slack.
        public var minimumReceiptTimeout: TimeInterval
        /// Shortest wait, in seconds, for the advertisement of the next segment
        /// of a resource split into segments, once the previous one completed.
        /// The wait also covers the advertisement retries of the reference
        /// sender on the link's RTT; when it passes, the whole resource fails.
        public var minimumSegmentWait: TimeInterval
        /// Seconds the first packets longer than the default MTU may take to show that they
        /// arrive, on a link with a larger MTU (at least the link RTT times 6). After that the
        /// link reports `Event.largePacketsLost` and closes. A connection too slow for the first
        /// round of large parts in this time is better off with small ones too.
        public var largePacketTimeout: TimeInterval
        /// LXMF sources whose incoming resources are dropped unproved once complete (see
        /// `LXMFSourceFilter`). Responses to our own requests are never filtered.
        public var refusedSources: LXMFSourceFilter
        /// Whether incoming resources ask for lost parts as soon as the sender shows that it waits
        /// (`ResourceReceiver.asksAgainEarly`). For links by radio.
        public var asksAgainEarly: Bool

        /// Creates a configuration.
        public init(
            acceptsResources: Bool = true,
            maximumResourceSize: Int = 1_000_000,
            maximumIncomingResources: Int = 4,
            largeResourceBudget: Int = .max,
            maximumOutgoingResources: Int = 16,
            maximumPendingRequests: Int = 64,
            provesDataPackets: Bool = true,
            minimumReceiptTimeout: TimeInterval = 1,
            minimumSegmentWait: TimeInterval = 30,
            largePacketTimeout: TimeInterval = 8,
            refusedSources: LXMFSourceFilter = LXMFSourceFilter(),
            asksAgainEarly: Bool = false
        ) {
            self.acceptsResources = acceptsResources
            self.maximumResourceSize = max(0, min(maximumResourceSize, ResourceTransfer.maximumSegmentedSize))
            self.maximumIncomingResources = max(1, maximumIncomingResources)
            self.largeResourceBudget = max(0, largeResourceBudget)
            self.maximumOutgoingResources = max(1, maximumOutgoingResources)
            self.maximumPendingRequests = max(1, maximumPendingRequests)
            self.provesDataPackets = provesDataPackets
            self.minimumReceiptTimeout = max(0, minimumReceiptTimeout)
            self.minimumSegmentWait = max(0, minimumSegmentWait)
            self.largePacketTimeout = max(0, largePacketTimeout)
            self.refusedSources = refusedSources
            self.asksAgainEarly = asksAgainEarly
        }
    }

    /// Something that happened on the link.
    public enum Event: Sendable, Equatable {
        /// A data packet (context `none`) was decrypted. When `proved` is true, its proof is among the packets.
        case data(plaintext: Data, packetHash: Data, proved: Bool)
        /// A data packet that was already received. It is dropped and not proved again.
        case duplicate(packetHash: Data)
        /// The peer proved a data packet we sent.
        case packetDelivered(packetHash: Data)
        /// No proof arrived in time for a data packet we sent.
        case packetTimedOut(packetHash: Data)
        /// A response to one of our requests arrived.
        case response(requestID: Data, response: MsgPackValue, metadata: MsgPackValue?)
        /// One of our requests failed.
        case requestFailed(requestID: Data, LinkRequestFailure)
        /// The peer offered a resource. When `accepted` is false, it was refused with RESOURCE_RCL.
        /// A resource split into segments is reported at its first segment, and
        /// at a later segment only when that segment is refused.
        case resourceOffered(ResourceAdvertisement, accepted: Bool)
        /// More parts of an incoming resource arrived. For a resource split into
        /// segments, `hash` is the original hash and the counts are weighted
        /// over every segment as `Resource.get_progress` weighs them.
        case resourceProgress(hash: Data, received: Int, total: Int)
        /// An incoming resource is complete and checked; its proof is among the packets.
        case resourceReceived(ReceivedResource)
        /// An outgoing resource was advertised. A resource split into segments is
        /// reported once, at its first segment, with the size of the whole resource.
        case resourceAdvertised(hash: Data, dataSize: Int, parts: Int)
        /// The peer proved an outgoing resource: it has it. A resource split into
        /// segments is reported once the last segment is proved.
        case resourceSent(hash: Data)
        /// A resource transfer failed. `outgoing` tells its direction. A failed
        /// segment fails the whole resource, named by its original hash.
        case resourceFailed(hash: Data, outgoing: Bool, ResourceFailure)
        /// The link has an MTU above the default, and no packet longer than the default got
        /// through in time: a node on the way may pass the larger MTU on without being able to
        /// carry it. The link closes; the owner opens the next one with the default MTU.
        case largePacketsLost
        /// A packet was not used. Carries a readable reason.
        case dropped(String)
    }

    /// The result of one call.
    public struct Output: Sendable {
        /// What happened, in order.
        public var events: [Event] = []
        /// Raw packets to send, in order.
        public var packets: [Data] = []
        /// True when the link must be torn down, as the reference does after a corrupt resource.
        public var closeLink = false

        /// Creates an empty output.
        public init() {}

        /// Appends another output.
        mutating func append(_ other: Output) {
            events += other.events
            packets += other.packets
            closeLink = closeLink || other.closeLink
        }
    }

    /// Why something could not be sent.
    public enum SendError: Error, Sendable, Equatable {
        /// The plaintext does not fit one link packet. Carries its length and the MDU.
        case tooLarge(Int, mdu: Int)
        /// The request could not be encoded.
        case encodingFailed
        /// Too many requests or resources are pending.
        case tooManyPending
        /// The resource could not be prepared.
        case resource(ResourceSender.PreparationError)
    }

    /// A request waiting for its response (`RNS.RequestReceipt`).
    struct PendingRequest: Sendable {
        enum Phase: Sendable {
            /// Sent as a packet, or as a resource not yet proved.
            case sent
            /// Sent as a resource that the peer proved.
            case delivered
            /// The response arrives as a resource.
            case receiving
        }

        let requestID: Data
        var phase: Phase
        let timeout: TimeInterval
        var deadlineBase: Date
        let maximumResponseSize: Int
        /// Hash of the resource that carries the request, when it is sent as one.
        let resourceHash: Data?
        /// Hash of the resource that carries the response, once it started.
        var responseResourceHash: Data?
        /// Whether the device was suspended while the request waited: its answer may have come then.
        var wasSuspended = false
    }

    /// An incoming resource split into segments, joined as its segments complete.
    /// Each segment travels as a resource of its own; this keeps what the
    /// segments share and the data received so far, held in memory within the configured limit.
    struct IncomingSegments: Sendable {
        /// Hash of the first segment, which names the whole resource.
        let originalHash: Data
        /// Number of segments.
        let segmentCount: Int
        /// Size of the whole resource, metadata included.
        let totalSize: Int
        /// Flags of the first segment, without the compression flag, which each segment sets on its own.
        let flags: UInt8
        /// The request the resource carries or answers, if any.
        let requestID: Data?
        /// The size limit the first segment was accepted under.
        let limit: Int
        /// Index of the segment in transfer, or of the one expected next.
        var nextIndex = 1
        /// Hash of the segment in transfer, nil while waiting for the next advertisement.
        var activeHash: Data?
        /// Hashes of the segments completed and proved.
        var completedHashes: [Data] = []
        /// The data of the completed segments, without the metadata.
        var data = Data()
        /// The metadata of the first segment.
        var metadata: MsgPackValue?
        /// Bytes that crossed the link so far.
        var transferSize = 0
        /// Whether any segment travelled compressed.
        var wasCompressed = false
        /// When the last segment completed, while waiting for the next advertisement.
        var waitingSince: Date?
    }

    /// An outgoing resource split into segments: what the next segments are prepared from.
    struct OutgoingSegments: Sendable {
        /// The resource cut into segments.
        let segments: ResourceSegments
        /// The request the resource carries or answers, if any.
        let requestID: Data?
        /// Whether the resource answers `requestID`.
        let isResponse: Bool
        /// Whether the application flag is set.
        let applicationFlag: Bool
    }

    /// A data packet waiting for its proof (`RNS.PacketReceipt`).
    struct Receipt: Sendable {
        let packetHash: Data
        let deadline: Date
    }

    /// Plaintext of `Packet.data` packets past which `LinkTransfers` refuses them.
    public let mdu: Int
    /// The link MTU.
    public let mtu: Int
    /// Limits and policies.
    public var configuration: Configuration
    /// Round-trip time of the link, in seconds.
    public internal(set) var rtt: TimeInterval
    /// The link's cipher.
    let cipher: LinkCipher
    /// The Ed25519 private key that proves packets for us on this link (32-byte seed).
    private let signingKey: Data
    /// The peer's Ed25519 public key, which signs the proofs of our packets (32 bytes).
    private let peerSigningKey: Data
    /// Bytes of the link request and its proof (`RNS.Link.establishment_cost`).
    private let establishmentCost: Int
    /// Incoming resources, by hash.
    private var incoming: [Data: ResourceReceiver] = [:]
    /// Order in which the incoming resources started.
    private var incomingOrder: [Data] = []
    /// Outgoing resources, in the order they were queued.
    private var outgoing: [ResourceSender] = []
    /// Incoming resources split into segments, in the order they started.
    private var incomingSegments: [IncomingSegments] = []
    /// Outgoing resources split into segments, by original hash.
    private var outgoingSegments: [Data: OutgoingSegments] = [:]
    /// Requests waiting for a response.
    private var requests: [PendingRequest] = []
    /// Data packets waiting for their proof.
    private var receipts: [Receipt] = []
    /// Recent hashes of received data packets, oldest first.
    private var recentPacketHashes: [Data] = []
    /// Recent resource proofs we sent, by packet hash, for cache requests.
    private var sentProofs: [(hash: Data, packet: Data)] = []
    /// Original hashes of split resources dropped for a refused source, whose later segments
    /// are ignored without a reply.
    private var refusedResources: [Data] = []
    /// Window and rate of the last incoming transfer.
    private var lastWindow: Int?
    private var lastExpectedRate: Double?
    private var lastLosses = ResourceLossHistory()
    /// Whether packets longer than the default MTU are known to cross the link, or never needed.
    public private(set) var largePacketsProven: Bool
    /// Since when large packets we sent have shown no sign of arriving.
    private var largeOutgoingSince: Date?
    /// Since when large packets we asked for have not arrived.
    private var largeIncomingSince: Date?
    /// Whether nothing arrived on the link since the device was last suspended: the connection may
    /// have died meanwhile, so what goes unanswered says nothing about large packets.
    private var isSilentSinceSuspension = false

    /// Number of data packet hashes remembered to drop duplicates.
    static let rememberedPacketHashes = 256
    /// Number of resource proofs kept for cache requests.
    static let rememberedProofs = 16
    /// Number of receipts kept.
    static let maximumReceipts = 256

    /// Creates the traffic state of an established link.
    ///
    /// - Parameters:
    ///   - cipher: The link's cipher.
    ///   - mtu: The link MTU.
    ///   - rtt: The link RTT, in seconds.
    ///   - signingKey: The 32-byte Ed25519 seed that signs our proofs: the
    ///     identity's for the destination side, the link's own for the initiator.
    ///   - peerSigningKey: The peer's 32-byte Ed25519 public key that signs its proofs.
    ///   - establishmentCost: Bytes of the link request and its proof.
    ///   - configuration: Limits and policies.
    public init(
        cipher: LinkCipher,
        mtu: Int,
        rtt: TimeInterval,
        signingKey: Data,
        peerSigningKey: Data,
        establishmentCost: Int = 0,
        configuration: Configuration = Configuration()
    ) {
        self.cipher = cipher
        self.mtu = mtu
        mdu = LinkPacket.mdu(mtu: mtu)
        self.rtt = max(0, rtt)
        self.signingKey = Data(signingKey)
        self.peerSigningKey = Data(peerSigningKey)
        self.establishmentCost = establishmentCost
        self.configuration = configuration
        largePacketsProven = mtu <= LinkRequest.defaultMTU
    }

    /// The link id.
    public var linkID: Data { cipher.linkID }

    /// Hashes of the incoming resources in progress: the original hash of a resource split into segments.
    public var incomingResources: [Data] {
        incomingOrder.map { hash in incomingSegments.first { $0.activeHash == hash }?.originalHash ?? hash }
            + incomingSegments.filter { $0.activeHash == nil }.map(\.originalHash)
    }

    /// Hashes of the outgoing resources not finished yet, in queue order: the original hash of a resource split into segments.
    public var outgoingResources: [Data] { outgoing.filter { !$0.state.isFinished }.map(\.originalHash) }

    /// Ids of the requests waiting for a response.
    public var pendingRequests: [Data] { requests.map(\.requestID) }

    /// Progress of a resource in either direction, from 0 to 1, or nil when it
    /// is unknown. A resource split into segments is named by its original
    /// hash, and its progress counts every segment.
    public func progress(ofResource hash: Data) -> Double? {
        if let assembly = incomingSegments.first(where: { $0.originalHash == hash }) {
            let receiver = assembly.activeHash.flatMap { incoming[$0] }
            return ResourceTransfer.segmentedProgress(
                segmentIndex: assembly.nextIndex, segmentCount: assembly.segmentCount,
                processedParts: receiver?.receivedCount ?? 0, partCount: receiver?.partCount ?? 1,
                partSize: LinkPacket.resourcePartSize(mtu: mtu)
            ).progress
        }
        if let receiver = incoming[hash] { return receiver.progress }
        return (outgoing.first { $0.originalHash == hash && !$0.state.isFinished } ?? outgoing.first { $0.originalHash == hash })?.progress
    }

    // MARK: - Sending

    /// Sends a data packet (context `none`) and waits for its proof (`RNS.Packet.send` on a link).
    ///
    /// - Parameters:
    ///   - plaintext: At most `mdu` bytes.
    ///   - timeout: Seconds to wait for the proof; by default the RTT times 6, at least `minimumReceiptTimeout`.
    ///   - now: The current time.
    /// - Returns: The raw packet and its hash, which the `packetDelivered` event names.
    public mutating func send(_ plaintext: Data, timeout: TimeInterval? = nil, at now: Date) throws(SendError) -> (packet: Data, packetHash: Data) {
        guard plaintext.count <= mdu else { throw .tooLarge(plaintext.count, mdu: mdu) }
        let raw = cipher.encryptedPacket(context: LinkPacket.Context.none, plaintext: plaintext)
        let hash = Self.packetHash(raw)
        let wait = timeout ?? max(rtt * LinkSession.trafficTimeoutFactor, configuration.minimumReceiptTimeout)
        receipts.append(Receipt(packetHash: hash, deadline: now.addingTimeInterval(wait)))
        if receipts.count > Self.maximumReceipts {
            receipts.removeFirst(receipts.count - Self.maximumReceipts)
        }
        return (raw, hash)
    }

    /// Sends a request (`RNS.Link.request`): MessagePack `[timestamp, path hash, data]`,
    /// in one REQUEST packet when it fits the default MTU, otherwise as a resource. The
    /// reference fills a packet up to the MTU of the link; it takes a request either way, and a
    /// small packet does not depend on every node on the way carrying large ones.
    ///
    /// - Parameters:
    ///   - path: The request path, for example "/get".
    ///   - data: The request data.
    ///   - timeout: Seconds to wait for the response; by default the RTT
    ///     times 6 plus 11.25 s, as in the reference.
    ///   - maximumResponseSize: Largest response accepted, in bytes; by default `maximumResourceSize`.
    ///   - timestamp: The request time written into the request; by default `now`.
    ///   - iv: Initialization vector of a request sent as one packet; fixed only for test vectors.
    ///   - now: The current time.
    /// - Returns: The request id, which the `response` and `requestFailed` events name, and the packets to send.
    public mutating func request(
        path: String,
        data: MsgPackValue = .null,
        timeout: TimeInterval? = nil,
        maximumResponseSize: Int? = nil,
        timestamp: Double? = nil,
        iv: Data? = nil,
        at now: Date
    ) throws(SendError) -> (requestID: Data, output: Output) {
        guard requests.count < configuration.maximumPendingRequests else { throw .tooManyPending }
        let pathHash = RNSHash.truncated(Data(path.utf8))
        let value: MsgPackValue = .array([.double(timestamp ?? now.timeIntervalSince1970), .binary(pathHash), data])
        guard let packed = try? MsgPack.encode(value) else { throw .encodingFailed }
        let wait = timeout ?? rtt * LinkSession.trafficTimeoutFactor + ResourceTransfer.responseMaxGraceTime * 1.125
        let limit = maximumResponseSize ?? configuration.maximumResourceSize
        var output = Output()
        if packed.count <= min(mdu, LinkPacket.mdu(mtu: LinkRequest.defaultMTU)) {
            let raw = cipher.encryptedPacket(context: LinkPacket.Context.request, plaintext: packed, iv: iv)
            let requestID = Data(Self.packetHash(raw).prefix(RNSHash.truncatedLength))
            requests.append(PendingRequest(
                requestID: requestID, phase: .sent, timeout: wait, deadlineBase: now,
                maximumResponseSize: limit, resourceHash: nil
            ))
            output.packets.append(raw)
            return (requestID, output)
        }
        let requestID = RNSHash.truncated(packed)
        let started = try startResource(packed, requestID: requestID, isResponse: false, metadata: nil, timeout: wait, at: now)
        requests.append(PendingRequest(
            requestID: requestID, phase: .sent, timeout: wait, deadlineBase: now,
            maximumResponseSize: limit, resourceHash: started.hash
        ))
        return (requestID, started.output)
    }

    /// Sends data as a resource (`RNS.Resource`). It is advertised at once, or
    /// after the outgoing resources queued before it finish. Data larger than
    /// `ResourceTransfer.maximumEfficientSize` with the metadata is split into
    /// segments, sent one after the other as the reference sends them: each
    /// segment is advertised once the receiver proved the previous one.
    ///
    /// - Parameters:
    ///   - data: The data, 1 to `ResourceTransfer.maximumSegmentedSize` bytes with the metadata.
    ///   - metadata: Optional metadata.
    ///   - applicationFlag: Sets the application flag of the advertisement, as LXMF does for
    ///     messages deposited on a propagation node.
    ///   - now: The current time.
    /// - Returns: The resource hash (of the first segment, for a split resource),
    ///   which later events name, and the packets to send.
    public mutating func sendResource(
        _ data: Data,
        metadata: MsgPackValue? = nil,
        applicationFlag: Bool = false,
        at now: Date
    ) throws(SendError) -> (hash: Data, output: Output) {
        try startResource(data, requestID: nil, isResponse: false, metadata: metadata, applicationFlag: applicationFlag, timeout: nil, at: now)
    }

    /// Sends a prepared resource. Meant for test vectors, which fix its randomness.
    public mutating func sendResource(_ sender: ResourceSender, at now: Date) throws(SendError) -> Output {
        guard outgoing.filter({ !$0.state.isFinished }).count < configuration.maximumOutgoingResources else { throw .tooManyPending }
        outgoing.append(sender)
        return advanceQueue(at: now)
    }

    /// Prepares and queues a resource.
    private mutating func startResource(
        _ data: Data,
        requestID: Data?,
        isResponse: Bool,
        metadata: MsgPackValue?,
        applicationFlag: Bool = false,
        timeout: TimeInterval?,
        at now: Date
    ) throws(SendError) -> (hash: Data, output: Output) {
        guard outgoing.filter({ !$0.state.isFinished }).count < configuration.maximumOutgoingResources else { throw .tooManyPending }
        let sender: ResourceSender
        let segments: ResourceSegments
        do {
            segments = try ResourceSegments(data: data, metadata: metadata)
            sender = try ResourceSender(
                segment: 1, of: segments, originalHash: nil, cipher: cipher, mtu: mtu, linkRTT: rtt, requestID: requestID,
                isResponse: isResponse, applicationFlag: applicationFlag, timeout: timeout
            )
        } catch {
            throw .resource(error)
        }
        if segments.count > 1 {
            outgoingSegments[sender.hash] = OutgoingSegments(
                segments: segments, requestID: requestID, isResponse: isResponse, applicationFlag: applicationFlag
            )
        }
        outgoing.append(sender)
        return (sender.hash, advanceQueue(at: now))
    }

    /// Advertises the first queued resource when no other outgoing resource is
    /// active (`RNS.Link.ready_for_new_resource`), and forgets finished ones.
    private mutating func advanceQueue(at now: Date) -> Output {
        var output = Output()
        outgoing.removeAll { $0.state.isFinished }
        guard let first = outgoing.first, first.state == .queued else { return output }
        output.packets += outgoing[0].advertise(at: now)
        if first.segmentIndex == 1 {
            output.events.append(.resourceAdvertised(hash: first.hash, dataSize: first.dataSize, parts: first.partCount))
        }
        return output
    }

    /// Cancels an outgoing or incoming resource and tells the peer. A resource
    /// split into segments is named by its original hash.
    public mutating func cancelResource(_ hash: Data, at now: Date) -> Output {
        var output = Output()
        if let index = outgoing.firstIndex(where: { ($0.originalHash == hash || $0.hash == hash) && !$0.state.isFinished }) {
            let original = outgoing[index].originalHash
            if outgoing[index].state != .queued {
                // No sign of its large packets can come any more; the next resource waits anew.
                largeOutgoingSince = nil
            }
            output.packets += outgoing[index].cancel()
            outgoingSegments[original] = nil
            output.events.append(.resourceFailed(hash: original, outgoing: true, .cancelled))
            output.append(requestResourceFailed(original, .cancelled))
            output.append(advanceQueue(at: now))
        } else if let index = incomingSegments.firstIndex(where: { $0.originalHash == hash || $0.activeHash == hash }) {
            output.append(failSegments(at: index, reason: .cancelled, notify: true))
        } else if var receiver = incoming[hash] {
            output.packets += receiver.cancel()
            removeIncoming(hash)
            output.events.append(.resourceFailed(hash: hash, outgoing: false, .cancelled))
            output.append(responseResourceFailed(hash, .cancelled))
        }
        return output
    }

    // MARK: - Receiving

    /// Handles a packet of the link if it belongs to this layer: data
    /// (context `none`), REQUEST, RESPONSE, every resource context, cache
    /// requests, and proofs of data packets and resources.
    ///
    /// - Returns: The output, or nil when the packet is for the link state
    ///   machine itself (keepalives, RTT, identification, close).
    public mutating func handle(_ packet: Packet, at now: Date) -> Output? {
        var output = Output()
        isSilentSinceSuspension = false
        if !largePacketsProven, packet.raw.count > LinkRequest.defaultMTU {
            largePacketsArrive()
        }
        switch packet.packetType {
        case .data:
            switch packet.context {
            case LinkPacket.Context.none:
                handleData(packet, into: &output)
            case LinkPacket.Context.request:
                output.events.append(.dropped("requests are not served on this link"))
            case LinkPacket.Context.response:
                handleResponse(packet, at: now, into: &output)
            case LinkPacket.Context.resourceAdvertisement:
                handleAdvertisement(packet, at: now, into: &output)
            case LinkPacket.Context.resourceRequest:
                handlePartRequest(packet, at: now, into: &output)
            case LinkPacket.Context.resourceHashmapUpdate:
                handleHashmapUpdate(packet, at: now, into: &output)
            case LinkPacket.Context.resourceInitiatorCancel:
                handleSenderCancel(packet, into: &output)
            case LinkPacket.Context.resourceReceiverCancel:
                handleReceiverCancel(packet, at: now, into: &output)
            case LinkPacket.Context.resource:
                handlePart(packet, at: now, into: &output)
            case LinkPacket.Context.cacheRequest:
                if let cached = sentProofs.first(where: { $0.hash == packet.data })?.packet {
                    output.packets.append(cached)
                } else if incomingOrder.count == 1, let packets = incoming[incomingOrder[0]]?.handleProofQuery(at: now), !packets.isEmpty {
                    // The sender of a resource sent all of it and waits for a proof that we cannot give yet.
                    output.packets += packets
                } else {
                    output.events.append(.dropped("cache request for an unknown packet"))
                }
            default:
                return nil
            }
        case .proof:
            switch packet.context {
            case LinkPacket.Context.resourceProof:
                handleResourceProof(packet, at: now, into: &output)
            case LinkPacket.Context.none:
                handlePacketProof(packet, into: &output)
            default:
                return nil
            }
        default:
            return nil
        }
        return output
    }

    /// When an incoming resource next asks for missing parts, if none arrives before.
    public var nextPartDeadline: Date? {
        incoming.values.compactMap(\.deadline).min()
    }

    /// Runs the timers of receipts, requests, and resources.
    public mutating func tick(at now: Date) -> Output {
        var output = Output()
        let expired = receipts.filter { now >= $0.deadline }
        receipts.removeAll { now >= $0.deadline }
        output.events += expired.map { .packetTimedOut(packetHash: $0.packetHash) }

        for hash in incomingOrder {
            guard var receiver = incoming[hash] else { continue }
            let result: (packets: [Data], update: ResourceReceiver.Update)
            if Self.isStalled(receiver, at: now) {
                result = (receiver.cancel(reason: .timedOut), .failed(.timedOut))
            } else {
                result = receiver.tick(at: now)
            }
            incoming[hash] = receiver
            output.append(applyReceiver(result, hash: hash, at: now))
        }
        // A split resource is always a large one, so its wait is bounded whatever RTT the peer reported.
        let segmentWait = min(ResourceTransfer.largeStallTimeout, max(
            configuration.minimumSegmentWait,
            (rtt * LinkSession.trafficTimeoutFactor + ResourceTransfer.processingGrace) * Double(ResourceTransfer.maximumAdvertisementRetries + 1)
                + ResourceTransfer.senderGraceTime
        ))
        while let index = incomingSegments.firstIndex(where: { assembly in
            assembly.waitingSince.map { now >= $0.addingTimeInterval(segmentWait) } ?? false
        }) {
            output.append(failSegments(at: index, reason: .timedOut, notify: false))
        }

        var outgoingFailures: [(Data, ResourceFailure)] = []
        for index in outgoing.indices {
            let before = outgoing[index].state
            output.packets += outgoing[index].tick(at: now)
            if case .failed(let reason) = outgoing[index].state, before != outgoing[index].state {
                outgoingFailures.append((outgoing[index].originalHash, reason))
            }
        }
        for (hash, reason) in outgoingFailures {
            outgoingSegments[hash] = nil
            output.events.append(.resourceFailed(hash: hash, outgoing: true, reason))
            output.append(requestResourceFailed(hash, reason))
        }
        output.append(advanceQueue(at: now))

        var failed: [Data] = []
        var isAnswerLost = false
        for request in requests {
            switch request.phase {
            case .sent where request.resourceHash == nil, .delivered:
                if now >= request.deadlineBase.addingTimeInterval(request.timeout) {
                    failed.append(request.requestID)
                    isAnswerLost = isAnswerLost || !request.wasSuspended
                }
            case .sent, .receiving:
                break
            }
        }
        for requestID in failed {
            requests.removeAll { $0.requestID == requestID }
            output.events.append(.requestFailed(requestID: requestID, .timedOut))
        }
        // A response may come as one packet as long as the MTU of the link. One that was due while the
        // device was suspended, or on a link silent since then, may be missing for that alone.
        if !largePacketsProven, !isSilentSinceSuspension, isAnswerLost || largePacketsOverdue(at: now) {
            output.events.append(.largePacketsLost)
            output.closeLink = true
        }
        return output
    }

    /// Tells the link that packets of its outgoing resources still wait to be written: the
    /// waits for the receiver's answer start only once they have left.
    public mutating func noteSendBacklog(at now: Date) {
        for index in outgoing.indices {
            outgoing[index].noteSendBacklog(at: now)
        }
        if largeOutgoingSince != nil {
            largeOutgoingSince = now
        }
    }

    // MARK: - Large packets

    /// Forgets since when large packets have shown no sign of arriving, because the device was
    /// suspended: nothing was read meanwhile, and the end of the connection would say nothing
    /// about them. The next large ones on the link start the wait again. The requests that wait
    /// still fail in time, but prove nothing either.
    public mutating func noteSuspension() {
        largeOutgoingSince = nil
        largeIncomingSince = nil
        isSilentSinceSuspension = true
        for index in requests.indices {
            requests[index].wasSuspended = true
        }
    }

    /// Whether large packets were sent or asked for and none is known to have arrived yet. When
    /// the connection ends in this state, the packets may be what ended it: a small node can
    /// restart on a packet it has no memory for.
    public var awaitsLargePackets: Bool {
        largeOutgoingSince != nil || largeIncomingSince != nil
    }

    /// Records that packets longer than the default MTU cross the link.
    private mutating func largePacketsArrive() {
        largePacketsProven = true
        largeOutgoingSince = nil
        largeIncomingSince = nil
    }

    /// Whether large packets sent or asked for have shown no sign of arriving for
    /// `Configuration.largePacketTimeout`. Forgets the waits of transfers that are over.
    private mutating func largePacketsOverdue(at now: Date) -> Bool {
        if !outgoing.contains(where: { !$0.state.isFinished }) { largeOutgoingSince = nil }
        if incoming.isEmpty { largeIncomingSince = nil }
        guard let since = [largeOutgoingSince, largeIncomingSince].compactMap({ $0 }).min() else { return false }
        let wait = max(configuration.largePacketTimeout, rtt * LinkSession.trafficTimeoutFactor)
        return now >= since.addingTimeInterval(wait)
    }

    /// Notes that parts of an incoming resource were asked for, when they are large.
    private mutating func expectParts(of receiver: ResourceReceiver, at now: Date) {
        guard !largePacketsProven, largeIncomingSince == nil,
              receiver.advertisement.transferSize > LinkPacket.resourcePartSize(mtu: LinkRequest.defaultMTU) else { return }
        largeIncomingSince = now
    }

    /// Fails every transfer without sending anything, when the link closed.
    public mutating func linkClosed() -> Output {
        var output = Output()
        for hash in incomingOrder {
            _ = incoming[hash]?.cancel(reason: .linkClosed, notify: false)
            guard !incomingSegments.contains(where: { $0.activeHash == hash }) else { continue }
            output.events.append(.resourceFailed(hash: hash, outgoing: false, .linkClosed))
        }
        for assembly in incomingSegments {
            output.events.append(.resourceFailed(hash: assembly.originalHash, outgoing: false, .linkClosed))
        }
        incoming = [:]
        incomingOrder = []
        incomingSegments = []
        for index in outgoing.indices where !outgoing[index].state.isFinished {
            _ = outgoing[index].cancel(reason: .linkClosed, notify: false)
            output.events.append(.resourceFailed(hash: outgoing[index].originalHash, outgoing: true, .linkClosed))
        }
        outgoing = []
        outgoingSegments = [:]
        for request in requests {
            output.events.append(.requestFailed(requestID: request.requestID, .linkClosed))
        }
        requests = []
        receipts = []
        return output
    }

    // MARK: - Handlers

    /// A data packet: decrypt, drop duplicates, prove.
    private mutating func handleData(_ packet: Packet, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data) else {
            output.events.append(.dropped("data packet does not decrypt with the link key"))
            return
        }
        let hash = LinkPacket.packetHash(of: packet)
        guard !recentPacketHashes.contains(hash) else {
            output.events.append(.duplicate(packetHash: hash))
            return
        }
        recentPacketHashes.append(hash)
        if recentPacketHashes.count > Self.rememberedPacketHashes {
            recentPacketHashes.removeFirst(recentPacketHashes.count - Self.rememberedPacketHashes)
        }
        var proved = false
        if configuration.provesDataPackets, let signature = sign(hash) {
            // RNS.Link.prove_packet: explicit proof, packet hash then signature, not encrypted.
            output.packets.append(cipher.plainPacket(packetType: .proof, context: LinkPacket.Context.none, payload: hash + signature))
            proved = true
        }
        output.events.append(.data(plaintext: plaintext, packetHash: hash, proved: proved))
    }

    /// The proof of one of our data packets (`RNS.PacketReceipt.validate_link_proof`).
    private mutating func handlePacketProof(_ packet: Packet, into output: inout Output) {
        let data = packet.data
        guard data.count >= 32 + 64 else {
            output.events.append(.dropped("packet proof of \(data.count) bytes"))
            return
        }
        let hash = data.slice(0, 32)
        guard let index = receipts.firstIndex(where: { $0.packetHash == hash }) else {
            output.events.append(.dropped("proof of an unknown packet \(hash.hex)"))
            return
        }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: peerSigningKey),
              key.isValidSignature(data.slice(32, 64), for: hash) else {
            output.events.append(.dropped("packet proof with an invalid signature"))
            return
        }
        receipts.remove(at: index)
        output.events.append(.packetDelivered(packetHash: hash))
    }

    /// A response packet (`RNS.Link.handle_response`).
    private mutating func handleResponse(_ packet: Packet, at now: Date, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data) else {
            output.events.append(.dropped("response does not decrypt with the link key"))
            return
        }
        guard let items = (try? MsgPack.decode(plaintext))?.arrayValue, items.count == 2,
              let requestID = items[0].binaryValue else {
            output.events.append(.dropped("response is not [request id, data]"))
            return
        }
        guard let index = requests.firstIndex(where: { $0.requestID == requestID }) else {
            output.events.append(.dropped("response to an unknown request \(requestID.hex)"))
            return
        }
        let request = requests.remove(at: index)
        // The reference compares the packed response data, less two bytes, with the limit.
        let size = max(0, ((try? MsgPack.encode(items[1]))?.count ?? plaintext.count) - 2)
        guard size <= request.maximumResponseSize else {
            output.events.append(.requestFailed(requestID: requestID, .responseTooLarge(size)))
            return
        }
        output.events.append(.response(requestID: requestID, response: items[1], metadata: nil))
    }

    /// A resource advertisement (`RNS.Link` RESOURCE_ADV and `RNS.Resource.accept`).
    private mutating func handleAdvertisement(_ packet: Packet, at now: Date, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data) else {
            output.events.append(.dropped("resource advertisement does not decrypt with the link key"))
            return
        }
        let advertisement: ResourceAdvertisement
        do {
            advertisement = try ResourceAdvertisement(plaintext: plaintext)
        } catch {
            output.events.append(.dropped("resource advertisement: \(error)"))
            return
        }
        let hash = advertisement.hash
        if var receiver = incoming[hash] {
            // RNS.Resource.accept ignores an advertisement for a resource already in transfer. We ask
            // again by radio when the sender got no request yet.
            let packets = receiver.handleRepeatedAdvertisement(at: now)
            incoming[hash] = receiver
            guard packets.isEmpty else {
                output.packets += packets
                return
            }
            output.events.append(.dropped("advertisement of a resource already in transfer"))
            return
        }
        if advertisement.isSplit, refusedResources.contains(advertisement.originalHash) {
            output.events.append(.dropped("segment of a resource from a refused source"))
            return
        }
        if advertisement.isSplit, advertisement.segmentIndex > 1 {
            handleNextSegment(advertisement, at: now, into: &output)
            return
        }
        if advertisement.isSplit, incomingSegments.contains(where: { $0.originalHash == advertisement.originalHash }) {
            output.events.append(.dropped("advertisement of a segment already received"))
            return
        }

        var limit = configuration.maximumResourceSize
        var pendingIndex: Int?
        var refusal: ResourceFailure?
        if advertisement.isResponse, let requestID = advertisement.requestID {
            pendingIndex = requests.firstIndex { $0.requestID == requestID && $0.phase != .receiving }
            if let pendingIndex {
                limit = min(limit, requests[pendingIndex].maximumResponseSize)
            } else {
                refusal = .invalidAdvertisement("response to an unknown request")
            }
        } else if advertisement.isRequest {
            refusal = .invalidAdvertisement("requests are not served on this link")
        } else if !configuration.acceptsResources {
            refusal = .rejected
        }
        if refusal == nil, incomingTransferCount >= configuration.maximumIncomingResources {
            refusal = .tooManyTransfers
        }
        // A resource above the limit is refused below, for its size.
        if refusal == nil, pendingIndex == nil, advertisement.dataSize > ResourceTransfer.largeSize,
           advertisement.dataSize <= limit, advertisement.dataSize > configuration.largeResourceBudget - largeIncomingBytes {
            output.events.append(.dropped("offer of a resource of \(advertisement.dataSize) B: large resources are arriving already"))
            return
        }

        var receiver: ResourceReceiver?
        if refusal == nil {
            do {
                receiver = try ResourceReceiver(
                    advertisement: advertisement, cipher: cipher, mtu: mtu, linkRTT: rtt,
                    establishmentCost: establishmentCost, maximumSize: limit,
                    previousWindow: lastWindow, previousExpectedRate: lastExpectedRate, previousLosses: lastLosses,
                    asksAgainEarly: configuration.asksAgainEarly, at: now
                )
            } catch {
                refusal = error
            }
        }
        guard var receiver else {
            // RNS.Resource.reject: RESOURCE_RCL carrying the resource hash.
            output.packets.append(cipher.encryptedPacket(context: LinkPacket.Context.resourceReceiverCancel, plaintext: hash))
            output.events.append(.resourceOffered(advertisement, accepted: false))
            if let pendingIndex, let reason = refusal {
                let request = requests.remove(at: pendingIndex)
                let failure: LinkRequestFailure
                if case .tooLarge(let size) = reason { failure = .responseTooLarge(size) } else { failure = .resourceFailed(reason) }
                output.events.append(.requestFailed(requestID: request.requestID, failure))
            }
            return
        }
        if let pendingIndex {
            requests[pendingIndex].phase = .receiving
            requests[pendingIndex].responseResourceHash = hash
        }
        if advertisement.isSplit {
            incomingSegments.append(IncomingSegments(
                originalHash: hash,
                segmentCount: advertisement.segmentCount,
                totalSize: advertisement.dataSize,
                flags: advertisement.flags & ~ResourceAdvertisement.Flag.compressed,
                requestID: advertisement.requestID,
                limit: limit,
                activeHash: hash
            ))
        }
        output.events.append(.resourceOffered(advertisement, accepted: true))
        expectParts(of: receiver, at: now)
        output.packets += receiver.start(at: now)
        incoming[hash] = receiver
        incomingOrder.append(hash)
    }

    /// Whether an incoming large resource stored no new part for `ResourceTransfer.largeStallTimeout`.
    private static func isStalled(_ receiver: ResourceReceiver, at now: Date) -> Bool {
        receiver.advertisement.dataSize > ResourceTransfer.largeSize
            && now >= receiver.lastNewPartAt.addingTimeInterval(ResourceTransfer.largeStallTimeout)
    }

    /// Resources being received, a resource split into segments counting once between its segments.
    private var incomingTransferCount: Int {
        incoming.count + incomingSegments.filter { $0.activeHash == nil }.count
    }

    /// Bytes of data, all together, of the incoming resources above `ResourceTransfer.largeSize`
    /// in transfer, counted whole from their advertisement.
    public var largeIncomingBytes: Int {
        let whole = incoming.values.filter { !$0.advertisement.isSplit }.map(\.advertisement.dataSize)
        return (whole + incomingSegments.map(\.totalSize)).filter { $0 > ResourceTransfer.largeSize }.reduce(0, +)
    }

    /// The advertisement of a segment after the first of a split resource. It
    /// is accepted only when it follows the segments received so far: the
    /// next index, while no other segment is in transfer, with the size,
    /// segment count, flags, and request of the first segment. Anything else
    /// is refused, and fails the resource it claims to continue.
    private mutating func handleNextSegment(_ advertisement: ResourceAdvertisement, at now: Date, into output: inout Output) {
        let hash = advertisement.hash
        guard let index = incomingSegments.firstIndex(where: { $0.originalHash == advertisement.originalHash }) else {
            output.packets.append(cipher.encryptedPacket(context: LinkPacket.Context.resourceReceiverCancel, plaintext: hash))
            output.events.append(.resourceOffered(advertisement, accepted: false))
            return
        }
        let assembly = incomingSegments[index]
        if assembly.completedHashes.contains(hash) {
            output.events.append(.dropped("advertisement of a segment already received"))
            return
        }
        var receiver: ResourceReceiver?
        var failure = ResourceFailure.segmented
        if assembly.activeHash == nil, advertisement.segmentIndex == assembly.nextIndex,
           advertisement.segmentCount == assembly.segmentCount, advertisement.dataSize == assembly.totalSize,
           advertisement.flags & ~ResourceAdvertisement.Flag.compressed == assembly.flags,
           advertisement.requestID == assembly.requestID {
            do {
                receiver = try ResourceReceiver(
                    advertisement: advertisement, cipher: cipher, mtu: mtu, linkRTT: rtt,
                    establishmentCost: establishmentCost, maximumSize: assembly.limit,
                    previousWindow: lastWindow, previousExpectedRate: lastExpectedRate, previousLosses: lastLosses,
                    asksAgainEarly: configuration.asksAgainEarly, at: now
                )
            } catch {
                failure = error
            }
        }
        guard var receiver else {
            output.packets.append(cipher.encryptedPacket(context: LinkPacket.Context.resourceReceiverCancel, plaintext: hash))
            output.events.append(.resourceOffered(advertisement, accepted: false))
            output.append(failSegments(at: index, reason: failure, notify: true))
            return
        }
        // The wait for this advertisement counts as a wait for a new part.
        receiver.lastNewPartAt = assembly.waitingSince ?? now
        incomingSegments[index].activeHash = hash
        incomingSegments[index].waitingSince = nil
        output.packets += receiver.start(at: now)
        incoming[hash] = receiver
        incomingOrder.append(hash)
    }

    /// A part request for one of our resources (RESOURCE_REQ).
    private mutating func handlePartRequest(_ packet: Packet, at now: Date, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data), let flag = plaintext.first else {
            output.events.append(.dropped("resource request does not decrypt with the link key"))
            return
        }
        let offset = flag == ResourceTransfer.hashmapExhausted ? 1 + ResourceTransfer.mapHashLength : 1
        guard plaintext.count >= offset + ResourceTransfer.hashLength else {
            output.events.append(.dropped("resource request too short"))
            return
        }
        let hash = plaintext.slice(offset, ResourceTransfer.hashLength)
        guard let index = outgoing.firstIndex(where: { $0.hash == hash }) else {
            output.events.append(.dropped("request for an unknown resource \(hash.hex)"))
            return
        }
        let before = outgoing[index].state
        let sentBefore = outgoing[index].sentPartCount
        output.packets += outgoing[index].handleRequest(plaintext: plaintext, packetHash: LinkPacket.packetHash(of: packet), at: now)
        if !largePacketsProven, outgoing[index].hasLargeParts, outgoing[index].sentPartCount > sentBefore {
            if sentBefore > 0 {
                // A receiver asks for new parts only once the earlier ones arrived.
                largePacketsArrive()
            } else if largeOutgoingSince == nil {
                largeOutgoingSince = now
            }
        }
        if case .failed(let reason) = outgoing[index].state, before != outgoing[index].state {
            let original = outgoing[index].originalHash
            outgoingSegments[original] = nil
            output.events.append(.resourceFailed(hash: original, outgoing: true, reason))
            output.append(requestResourceFailed(original, reason))
            output.append(advanceQueue(at: now))
        }
    }

    /// A hashmap update for an incoming resource (RESOURCE_HMU).
    private mutating func handleHashmapUpdate(_ packet: Packet, at now: Date, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data), plaintext.count >= ResourceTransfer.hashLength else {
            output.events.append(.dropped("hashmap update does not decrypt with the link key"))
            return
        }
        let hash = plaintext.slice(0, ResourceTransfer.hashLength)
        guard var receiver = incoming[hash] else {
            output.events.append(.dropped("hashmap update for an unknown resource"))
            return
        }
        let result = receiver.handleHashmapUpdate(plaintext: plaintext, at: now)
        incoming[hash] = receiver
        output.append(applyReceiver(result, hash: hash, at: now))
    }

    /// The sender cancelled one of the resources we receive (RESOURCE_ICL).
    private mutating func handleSenderCancel(_ packet: Packet, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data), plaintext.count >= ResourceTransfer.hashLength else {
            output.events.append(.dropped("resource cancel does not decrypt with the link key"))
            return
        }
        let hash = plaintext.slice(0, ResourceTransfer.hashLength)
        if let index = incomingSegments.firstIndex(where: { $0.activeHash == hash }) {
            output.append(failSegments(at: index, reason: .cancelledBySender, notify: false))
            return
        }
        guard var receiver = incoming[hash] else { return }
        _ = receiver.cancel(reason: .cancelledBySender, notify: false)
        removeIncoming(hash)
        output.events.append(.resourceFailed(hash: hash, outgoing: false, .cancelledBySender))
        output.append(responseResourceFailed(hash, .cancelledBySender))
    }

    /// The receiver refused or cancelled one of our resources (RESOURCE_RCL).
    private mutating func handleReceiverCancel(_ packet: Packet, at now: Date, into output: inout Output) {
        guard let plaintext = cipher.decrypt(packet.data), plaintext.count >= ResourceTransfer.hashLength else {
            output.events.append(.dropped("resource reject does not decrypt with the link key"))
            return
        }
        let hash = plaintext.slice(0, ResourceTransfer.hashLength)
        guard let index = outgoing.firstIndex(where: { $0.hash == hash }), !outgoing[index].state.isFinished else { return }
        outgoing[index].handleReject()
        let original = outgoing[index].originalHash
        outgoingSegments[original] = nil
        output.events.append(.resourceFailed(hash: original, outgoing: true, .rejected))
        output.append(requestResourceFailed(original, .rejected))
        output.append(advanceQueue(at: now))
    }

    /// A part of an incoming resource (context RESOURCE). Like the reference,
    /// every incoming resource looks for it in its window.
    private mutating func handlePart(_ packet: Packet, at now: Date, into output: inout Output) {
        guard !incomingOrder.isEmpty else {
            output.events.append(.dropped("resource part without a resource in transfer"))
            return
        }
        for hash in incomingOrder {
            guard var receiver = incoming[hash] else { continue }
            let result = receiver.receivePart(packet.data, packetLength: packet.raw.count, at: now)
            incoming[hash] = receiver
            output.append(applyReceiver(result, hash: hash, at: now))
        }
    }

    /// The proof of one of our resources (RESOURCE_PRF).
    private mutating func handleResourceProof(_ packet: Packet, at now: Date, into output: inout Output) {
        guard packet.data.count >= ResourceTransfer.hashLength else {
            output.events.append(.dropped("resource proof too short"))
            return
        }
        let hash = packet.data.slice(0, ResourceTransfer.hashLength)
        guard let index = outgoing.firstIndex(where: { $0.hash == hash }) else {
            output.events.append(.dropped("proof of an unknown resource"))
            return
        }
        guard outgoing[index].handleProof(packet.data) else {
            output.events.append(.dropped("resource proof that does not match"))
            return
        }
        let proved = outgoing[index]
        if proved.hasLargeParts {
            largePacketsArrive()
        }
        let original = proved.originalHash
        if proved.segmentIndex < proved.segmentCount, let plan = outgoingSegments[original] {
            // Resource.validate_proof: the next segment is advertised once the previous one is proved.
            do {
                let next = try ResourceSender(
                    segment: proved.segmentIndex + 1, of: plan.segments, originalHash: original, cipher: cipher, mtu: mtu,
                    linkRTT: rtt, requestID: plan.requestID, isResponse: plan.isResponse, applicationFlag: plan.applicationFlag
                )
                outgoing.insert(next, at: 0)
            } catch {
                outgoingSegments[original] = nil
                output.events.append(.resourceFailed(hash: original, outgoing: true, .cancelled))
                output.append(requestResourceFailed(original, .cancelled))
            }
            output.append(advanceQueue(at: now))
            return
        }
        outgoingSegments[original] = nil
        output.events.append(.resourceSent(hash: original))
        if let request = requests.firstIndex(where: { $0.resourceHash == original }) {
            // RequestReceipt.request_resource_concluded: the response timeout starts now.
            requests[request].phase = .delivered
            requests[request].deadlineBase = now
        }
        output.append(advanceQueue(at: now))
    }

    // MARK: - Helpers

    /// Takes the result of a call on an incoming resource: its packets, and
    /// the proof of a completed resource, kept for cache requests.
    private mutating func applyReceiver(_ result: (packets: [Data], update: ResourceReceiver.Update), hash: Data, at now: Date) -> Output {
        if case .complete(let resource) = result.update, isRefused(resource, hash: hash) {
            return refuse(resource, hash: hash)
        }
        var output = Output()
        output.packets += result.packets
        if case .complete = result.update, let proof = result.packets.last {
            sentProofs.append((Self.packetHash(proof), proof))
            if sentProofs.count > Self.rememberedProofs {
                sentProofs.removeFirst(sentProofs.count - Self.rememberedProofs)
            }
        }
        if let index = incomingSegments.firstIndex(where: { $0.activeHash == hash }) {
            output.append(applySegment(result.update, hash: hash, at: index, now: now))
        } else {
            output.append(apply(result.update, hash: hash))
        }
        return output
    }

    /// Whether a completed resource comes from a refused LXMF source: a resource that is not a
    /// response or request, checked whole, or at its first segment when it is split (only the
    /// first segment starts with the LXMF destination and source).
    private func isRefused(_ resource: ReceivedResource, hash: Data) -> Bool {
        guard !configuration.refusedSources.isEmpty, !resource.isResponse, !resource.isRequest else { return false }
        if let assembly = incomingSegments.first(where: { $0.activeHash == hash }), assembly.nextIndex != 1 {
            return false
        }
        return configuration.refusedSources.refuses(packed: resource.data)
    }

    /// Drops a completed resource from a refused source without its proof (`ResourceReceiver`
    /// put the proof among its packets, which are discarded here) and without any other packet.
    /// A split resource is forgotten with every later segment; the sender's advertisements of
    /// those are then ignored silently.
    private mutating func refuse(_ resource: ReceivedResource, hash: Data) -> Output {
        var output = Output()
        if let receiver = incoming[hash] {
            lastWindow = receiver.window
            lastExpectedRate = receiver.expectedRate
            lastLosses = receiver.flow.losses
        }
        removeIncoming(hash)
        var reported = hash
        if let index = incomingSegments.firstIndex(where: { $0.activeHash == hash }) {
            reported = incomingSegments.remove(at: index).originalHash
            refusedResources.append(reported)
            if refusedResources.count > Self.rememberedProofs {
                refusedResources.removeFirst(refusedResources.count - Self.rememberedProofs)
            }
        }
        output.events.append(.dropped("resource from a refused source"))
        output.events.append(.resourceFailed(hash: reported, outgoing: false, .rejected))
        return output
    }

    /// Turns the update of one segment of a split resource into events: progress
    /// over every segment, the joined resource once the last segment completes,
    /// and the failure of the whole resource when a segment fails.
    private mutating func applySegment(_ update: ResourceReceiver.Update, hash: Data, at index: Int, now: Date) -> Output {
        var output = Output()
        let assembly = incomingSegments[index]
        switch update {
        case .none:
            break
        case .progress(let received, let total):
            let weighted = ResourceTransfer.segmentedProgress(
                segmentIndex: assembly.nextIndex, segmentCount: assembly.segmentCount,
                processedParts: received, partCount: total, partSize: LinkPacket.resourcePartSize(mtu: mtu)
            )
            output.events.append(.resourceProgress(hash: assembly.originalHash, received: Int(weighted.processed), total: Int(weighted.total)))
        case .complete(let segment):
            if let receiver = incoming[hash] {
                lastWindow = receiver.window
                lastExpectedRate = receiver.expectedRate
                lastLosses = receiver.flow.losses
            }
            removeIncoming(hash)
            var joined = assembly
            joined.data.append(segment.data)
            if assembly.nextIndex == 1 { joined.metadata = segment.metadata }
            joined.transferSize += segment.transferSize
            joined.wasCompressed = joined.wasCompressed || segment.wasCompressed
            joined.completedHashes.append(hash)
            joined.activeHash = nil
            guard assembly.nextIndex < assembly.segmentCount else {
                incomingSegments.remove(at: index)
                let resource = ReceivedResource(
                    hash: assembly.originalHash,
                    data: joined.data,
                    metadata: joined.metadata,
                    requestID: segment.requestID,
                    isRequest: segment.isRequest,
                    isResponse: segment.isResponse,
                    wasCompressed: joined.wasCompressed,
                    transferSize: joined.transferSize
                )
                output.append(deliver(resource))
                return output
            }
            joined.nextIndex += 1
            joined.waitingSince = now
            incomingSegments[index] = joined
            let weighted = ResourceTransfer.segmentedProgress(
                segmentIndex: joined.nextIndex, segmentCount: joined.segmentCount,
                processedParts: 0, partCount: 1, partSize: LinkPacket.resourcePartSize(mtu: mtu)
            )
            output.events.append(.resourceProgress(hash: assembly.originalHash, received: Int(weighted.processed), total: Int(weighted.total)))
        case .failed(let reason):
            output.append(failSegments(at: index, reason: reason, notify: false))
            if case .corrupt = reason {
                // RNS.Resource.cancel tears the link down after a corrupt resource.
                output.closeLink = true
            }
        }
        return output
    }

    /// Fails a resource split into segments: cancels the segment in transfer,
    /// with RESOURCE_RCL when `notify` is true, forgets the data received so
    /// far, and reports the failure under the original hash.
    private mutating func failSegments(at index: Int, reason: ResourceFailure, notify: Bool) -> Output {
        var output = Output()
        let assembly = incomingSegments.remove(at: index)
        if let active = assembly.activeHash {
            if var receiver = incoming[active] {
                output.packets += receiver.cancel(reason: reason, notify: notify)
            }
            removeIncoming(active)
        }
        output.events.append(.resourceFailed(hash: assembly.originalHash, outgoing: false, reason))
        output.append(responseResourceFailed(assembly.originalHash, reason))
        return output
    }

    /// Turns the update of an incoming resource into events, and finishes it when it is over.
    private mutating func apply(_ update: ResourceReceiver.Update, hash: Data) -> Output {
        var output = Output()
        switch update {
        case .none:
            break
        case .progress(let received, let total):
            output.events.append(.resourceProgress(hash: hash, received: received, total: total))
        case .complete(let resource):
            if let receiver = incoming[hash] {
                lastWindow = receiver.window
                lastExpectedRate = receiver.expectedRate
                lastLosses = receiver.flow.losses
            }
            removeIncoming(hash)
            output.append(deliver(resource))
        case .failed(let reason):
            removeIncoming(hash)
            output.events.append(.resourceFailed(hash: hash, outgoing: false, reason))
            output.append(responseResourceFailed(hash, reason))
            if case .corrupt = reason {
                // RNS.Resource.cancel tears the link down after a corrupt resource.
                output.closeLink = true
            }
        }
        return output
    }

    /// Reports a completed incoming resource; one that answers a request also completes the request.
    private mutating func deliver(_ resource: ReceivedResource) -> Output {
        var output = Output()
        if resource.isResponse, let requestID = resource.requestID,
           let index = requests.firstIndex(where: { $0.requestID == requestID && $0.responseResourceHash == resource.hash }) {
            requests.remove(at: index)
            if resource.metadata != nil {
                // A file response: the data is handed over as it is.
                output.events.append(.response(requestID: requestID, response: .binary(resource.data), metadata: resource.metadata))
            } else if let items = (try? MsgPack.decode(resource.data))?.arrayValue, items.count == 2,
                      items[0].binaryValue == requestID {
                output.events.append(.response(requestID: requestID, response: items[1], metadata: nil))
            } else {
                output.events.append(.requestFailed(requestID: requestID, .resourceFailed(.corrupt("the response is not [request id, data]"))))
            }
            output.events.append(.resourceReceived(resource))
            return output
        }
        output.events.append(.resourceReceived(resource))
        return output
    }

    /// Fails the request carried by an outgoing resource that failed.
    private mutating func requestResourceFailed(_ hash: Data, _ reason: ResourceFailure) -> Output {
        var output = Output()
        if let index = requests.firstIndex(where: { $0.resourceHash == hash && $0.phase == .sent }) {
            let request = requests.remove(at: index)
            output.events.append(.requestFailed(requestID: request.requestID, .resourceFailed(reason)))
        }
        return output
    }

    /// Fails the request whose response resource failed.
    private mutating func responseResourceFailed(_ hash: Data, _ reason: ResourceFailure) -> Output {
        var output = Output()
        if let index = requests.firstIndex(where: { $0.responseResourceHash == hash }) {
            let request = requests.remove(at: index)
            output.events.append(.requestFailed(requestID: request.requestID, .resourceFailed(reason)))
        }
        return output
    }

    /// Forgets an incoming resource.
    private mutating func removeIncoming(_ hash: Data) {
        incoming[hash] = nil
        incomingOrder.removeAll { $0 == hash }
    }

    /// Signs with our link signing key.
    private func sign(_ message: Data) -> Data? {
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: signingKey) else { return nil }
        return try? key.signature(for: message)
    }

    /// Full hash of a raw packet built here.
    static func packetHash(_ raw: Data) -> Data {
        guard let packet = try? Packet(raw: raw) else { return RNSHash.full(raw) }
        return LinkPacket.packetHash(of: packet)
    }
}
