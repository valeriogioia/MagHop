// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The sending side of one resource transfer over a link (`RNS.Resource`
/// created with data), as a state machine without I/O.
///
/// The data is prefixed with 4 random bytes, encrypted with the link key as
/// one token, and cut into parts of `LinkPacket.resourcePartSize(mtu:)` bytes.
/// The receiver asks for parts by their 4-byte map hashes; the sender answers
/// with the parts (context RESOURCE, not encrypted again) and, when the
/// receiver has used up the map hashes it knows, with a hashmap update. The
/// receiver proves the whole resource with SHA-256(data | resource hash).
///
/// Data is never compressed: the reference receives uncompressed resources
/// as well, and it spares the bzip2 encoder.
///
/// One value sends one segment. Data larger than `ResourceTransfer.maximumEfficientSize`
/// is cut by `ResourceSegments`, and `LinkTransfers` sends its segments one
/// after the other, each once the receiver proved the previous one, as the reference does.
public struct ResourceSender: Sendable {
    /// Where the transfer stands (`Resource.status`).
    public enum State: Sendable, Equatable {
        /// Waiting for another outgoing resource of the link to finish (`Resource.QUEUED`).
        case queued
        /// Advertised; no part request yet (`Resource.ADVERTISED`).
        case advertised
        /// Parts are being requested (`Resource.TRANSFERRING`).
        case transferring
        /// Every part was sent; waiting for the proof (`Resource.AWAITING_PROOF`).
        case awaitingProof
        /// The receiver proved the resource (`Resource.COMPLETE`).
        case complete
        /// The transfer failed.
        case failed(ResourceFailure)

        /// Whether the transfer is over.
        public var isFinished: Bool {
            switch self {
            case .complete, .failed: return true
            default: return false
            }
        }
    }

    /// Why a resource could not be prepared.
    public enum PreparationError: Error, Sendable, Equatable {
        /// The data is empty or larger than one segment.
        case invalidSize(Int)
        /// The metadata is larger than `ResourceTransfer.maximumMetadataSize` or cannot be encoded.
        case invalidMetadata
        /// No random hash gives map hashes without collisions.
        case hashmapCollision
    }

    /// Randomness drawn by the reference while preparing a resource. Fixed
    /// values reproduce its vectors; real transfers use `random()`.
    public struct Randomness: Sendable {
        /// The 4 random bytes in front of the data.
        public var prefix: Data
        /// Initialization vector of the token that encrypts the data.
        public var iv: Data
        /// Random hashes tried in turn until the map hashes do not collide, 4 bytes each.
        public var randomHashes: [Data]

        /// Creates fixed randomness.
        public init(prefix: Data, iv: Data, randomHashes: [Data]) {
            self.prefix = Data(prefix)
            self.iv = Data(iv)
            self.randomHashes = randomHashes.map { Data($0) }
        }

        /// Fresh random values.
        public static func random() -> Randomness {
            var generator = SystemRandomNumberGenerator()
            /// Returns `count` random bytes.
            func bytes(_ count: Int) -> Data {
                Data((0 ..< count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
            }
            return Randomness(
                prefix: bytes(ResourceTransfer.randomHashLength),
                iv: bytes(Token.ivLength),
                randomHashes: (0 ..< 8).map { _ in bytes(ResourceTransfer.randomHashLength) }
            )
        }
    }

    /// Hash of the resource (32 bytes).
    public let hash: Data
    /// The advertisement, with the first segment of the hashmap.
    public let advertisement: ResourceAdvertisement
    /// The request id the resource carries or answers, if any.
    public let requestID: Data?
    /// The proof the receiver must send: SHA-256(data | hash).
    public let expectedProof: Data
    /// Size of the data, metadata included: of the whole resource when it is split into segments.
    public let dataSize: Int
    /// Hash of the first segment, which names the whole resource when it is split into segments.
    public var originalHash: Data { advertisement.originalHash }
    /// Index of the segment this value sends, from 1.
    public var segmentIndex: Int { advertisement.segmentIndex }
    /// Number of segments of the resource.
    public var segmentCount: Int { advertisement.segmentCount }
    /// Number of parts.
    public var partCount: Int { parts.count }
    /// Current state.
    public private(set) var state: State = .queued
    /// Number of distinct parts sent at least once.
    public private(set) var sentPartCount = 0

    /// The encrypted data cut into parts.
    let parts: [Data]
    /// Map hash of every part.
    let mapHashes: [Data]
    /// Whether each part was sent.
    private var sent: [Bool]
    /// The link the resource travels on.
    private let cipher: LinkCipher
    /// Plaintext MDU of the link, for the advertisement.
    private let mdu: Int
    /// Size of a part on the link.
    private let partSize: Int
    /// Seconds to wait for the first request after advertising.
    private let timeout: TimeInterval
    /// Round-trip time of the link, used until the transfer measures its own.
    private let linkRTT: TimeInterval
    /// Round-trip time measured from the advertisement to the first request.
    private var rtt: TimeInterval?
    /// Retries left in the current state.
    private var retriesLeft = ResourceTransfer.maximumAdvertisementRetries
    /// When the advertisement was last sent.
    private var advertisedAt: Date = .distantPast
    /// When something last happened.
    private var lastActivity: Date = .distantPast
    /// When a part was last sent.
    private var lastPartSent: Date = .distantPast
    /// Lowest part index the receiver may still request (`receiver_min_consecutive_height`).
    private var receiverMinimumHeight = 0
    /// Packet hashes of the part requests already answered, to ignore repeats (`req_hashlist`).
    private var answeredRequests: [Data] = []

    /// Prepares a resource of one segment for sending.
    ///
    /// - Parameters:
    ///   - data: The data. One segment at most: 1 to `ResourceTransfer.maximumEfficientSize` bytes with the metadata.
    ///     Larger data goes through `ResourceSegments` and `init(segment:of:...)`.
    ///   - cipher: The link.
    ///   - mtu: The MTU of the link.
    ///   - linkRTT: The RTT of the link, in seconds.
    ///   - requestID: The request this resource carries or answers, or nil.
    ///   - isResponse: True when the resource answers `requestID`, false when it carries it.
    ///   - metadata: Optional metadata, packed with MessagePack in front of the data.
    ///   - applicationFlag: Sets the application flag of the advertisement (`app_flag`), which
    ///     LXMF sets on messages deposited on a propagation node.
    ///   - timeout: Seconds to wait for the receiver's first request; by default the link RTT times 6.
    ///   - randomness: The random values; fixed only for test vectors.
    /// - Throws: `PreparationError`.
    public init(
        data: Data,
        cipher: LinkCipher,
        mtu: Int = LinkRequest.defaultMTU,
        linkRTT: TimeInterval,
        requestID: Data? = nil,
        isResponse: Bool = false,
        metadata: MsgPackValue? = nil,
        applicationFlag: Bool = false,
        timeout: TimeInterval? = nil,
        randomness: Randomness = .random()
    ) throws(PreparationError) {
        let segments = try ResourceSegments(data: data, metadata: metadata)
        guard segments.count == 1 else { throw .invalidSize(segments.totalSize) }
        try self.init(
            segment: 1, of: segments, originalHash: nil, cipher: cipher, mtu: mtu, linkRTT: linkRTT,
            requestID: requestID, isResponse: isResponse, applicationFlag: applicationFlag,
            timeout: timeout, randomness: randomness
        )
    }

    /// Prepares one segment of a resource for sending (`Resource.__init__` with
    /// `segment_index`). Every segment is a resource of its own on the link,
    /// with its own hash, random hash, and proof; its advertisement carries the
    /// size of the whole resource ("d"), the segment index and count ("i",
    /// "l"), the split flag, and the hash of the first segment ("o").
    ///
    /// - Parameters:
    ///   - index: Index of the segment, from 1 to `segments.count`.
    ///   - segments: The resource cut into segments.
    ///   - originalHash: Hash of the first segment; nil for the first segment itself.
    ///   - cipher: The link.
    ///   - mtu: The MTU of the link.
    ///   - linkRTT: The RTT of the link, in seconds.
    ///   - requestID: The request this resource carries or answers, or nil.
    ///   - isResponse: True when the resource answers `requestID`, false when it carries it.
    ///   - applicationFlag: Sets the application flag of the advertisement.
    ///   - timeout: Seconds to wait for the receiver's first request; by default the link RTT times 6.
    ///   - randomness: The random values; fixed only for test vectors.
    /// - Throws: `PreparationError`.
    public init(
        segment index: Int,
        of segments: ResourceSegments,
        originalHash: Data?,
        cipher: LinkCipher,
        mtu: Int = LinkRequest.defaultMTU,
        linkRTT: TimeInterval,
        requestID: Data? = nil,
        isResponse: Bool = false,
        applicationFlag: Bool = false,
        timeout: TimeInterval? = nil,
        randomness: Randomness = .random()
    ) throws(PreparationError) {
        guard index >= 1, index <= segments.count, (index == 1) == (originalHash == nil) else {
            throw .invalidSize(segments.totalSize)
        }
        guard randomness.prefix.count == ResourceTransfer.randomHashLength, randomness.iv.count == Token.ivLength else {
            preconditionFailure("Resource randomness has the wrong length")
        }
        let payload = segments.payload(ofSegment: index)

        let encrypted = cipher.encrypt(randomness.prefix + payload, iv: randomness.iv)
        let partSize = LinkPacket.resourcePartSize(mtu: mtu)
        var parts: [Data] = []
        parts.reserveCapacity((encrypted.count + partSize - 1) / partSize)
        var offset = 0
        while offset < encrypted.count {
            let end = min(offset + partSize, encrypted.count)
            parts.append(Data(encrypted[(encrypted.startIndex + offset) ..< (encrypted.startIndex + end)]))
            offset = end
        }

        // Resource.__init__: draw random hashes until no map hash repeats within the collision guard.
        var chosen: (randomHash: Data, mapHashes: [Data])?
        for randomHash in randomness.randomHashes where randomHash.count == ResourceTransfer.randomHashLength {
            var mapHashes: [Data] = []
            mapHashes.reserveCapacity(parts.count)
            var recent = Set<Data>()
            var collision = false
            for part in parts {
                let mapHash = ResourceTransfer.mapHash(part: part, randomHash: randomHash)
                if recent.contains(mapHash) {
                    collision = true
                    break
                }
                mapHashes.append(mapHash)
                recent.insert(mapHash)
                if mapHashes.count > ResourceTransfer.collisionGuardSize {
                    recent.remove(mapHashes[mapHashes.count - 1 - ResourceTransfer.collisionGuardSize])
                }
            }
            if !collision {
                chosen = (randomHash, mapHashes)
                break
            }
        }
        guard let chosen else { throw .hashmapCollision }

        let hash = RNSHash.full(payload + chosen.randomHash)
        var flags = ResourceAdvertisement.Flag.encrypted
        if segments.hasMetadata { flags |= ResourceAdvertisement.Flag.metadata }
        if segments.count > 1 { flags |= ResourceAdvertisement.Flag.split }
        if requestID != nil { flags |= isResponse ? ResourceAdvertisement.Flag.response : ResourceAdvertisement.Flag.request }
        if applicationFlag { flags |= ResourceAdvertisement.Flag.application }
        let firstSegment = chosen.mapHashes.prefix(ResourceTransfer.hashmapMaximumLength).reduce(Data(), +)

        self.hash = hash
        self.requestID = requestID.map { Data($0) }
        expectedProof = RNSHash.full(payload + hash)
        dataSize = segments.totalSize
        self.parts = parts
        mapHashes = chosen.mapHashes
        sent = [Bool](repeating: false, count: parts.count)
        self.cipher = cipher
        mdu = LinkPacket.mdu(mtu: mtu)
        self.partSize = partSize
        self.linkRTT = max(0, linkRTT)
        self.timeout = timeout ?? max(0, linkRTT) * LinkSession.trafficTimeoutFactor
        advertisement = ResourceAdvertisement(
            transferSize: encrypted.count,
            dataSize: segments.totalSize,
            partCount: parts.count,
            hash: hash,
            randomHash: chosen.randomHash,
            originalHash: originalHash ?? hash,
            segmentIndex: index,
            segmentCount: segments.count,
            requestID: requestID,
            flags: flags,
            hashmap: firstSegment
        )
    }

    /// Sends the advertisement and starts the transfer (`Resource.__advertise_job`).
    ///
    /// - Returns: The advertisement packet.
    public mutating func advertise(at now: Date) -> [Data] {
        guard state == .queued else { return [] }
        state = .advertised
        retriesLeft = ResourceTransfer.maximumAdvertisementRetries
        advertisedAt = now
        lastActivity = now
        return [advertisementPacket()]
    }

    /// The encrypted advertisement packet.
    private func advertisementPacket() -> Data {
        cipher.encryptedPacket(context: LinkPacket.Context.resourceAdvertisement, plaintext: advertisement.pack(mdu: mdu))
    }

    /// Answers a part request of the receiver: sends the
    /// requested parts and, when asked, the next segment of the hashmap.
    ///
    /// - Parameters:
    ///   - plaintext: The decrypted RESOURCE_REQ payload. It must be for this resource.
    ///   - packetHash: Hash of the request packet, to ignore repeats.
    ///   - now: The time of reception.
    /// - Returns: Packets to send. A request that is not for this resource is
    ///   ignored. One that is out of sequence fails the transfer, and the
    ///   cancel packet (RESOURCE_ICL) is among the packets.
    public mutating func handleRequest(plaintext: Data, packetHash: Data, at now: Date) -> [Data] {
        guard state == .advertised || state == .transferring || state == .awaitingProof else { return [] }
        guard !answeredRequests.contains(packetHash) else { return [] }
        answeredRequests.append(packetHash)
        if answeredRequests.count > 256 { answeredRequests.removeFirst(answeredRequests.count - 256) }
        guard let request = PartRequest(plaintext), request.resourceHash == hash else { return [] }

        if rtt == nil {
            rtt = max(0, now.timeIntervalSince(advertisedAt))
        }
        // Any request puts the transfer back into the transferring state.
        state = .transferring
        retriesLeft = ResourceTransfer.maximumRetries

        var packets = sendParts(matching: request.mapHashes, at: now)
        if request.needsHashmap {
            guard let update = hashmapUpdate(for: request) else {
                return packets + cancel(reason: .sequencingError)
            }
            packets.append(update)
            lastActivity = now
        }

        if sentPartCount == parts.count {
            state = .awaitingProof
            retriesLeft = ResourceTransfer.proofRetries
        }
        return packets
    }

    /// A decoded RESOURCE_REQ payload.
    private struct PartRequest {
        /// The flag byte: hashmap not exhausted, exhausted, or empty.
        let flag: UInt8
        /// The last map hash the receiver knows, sent with the exhausted flag.
        let lastMapHash: Data?
        /// Hash of the resource the request is for.
        let resourceHash: Data
        /// Map hashes of the requested parts.
        let mapHashes: Set<Data>

        /// Whether the receiver asks for the next segment of the hashmap.
        var needsHashmap: Bool {
            flag == ResourceTransfer.hashmapExhausted || flag == ResourceTransfer.hashmapEmpty
        }

        /// Decodes a payload; returns nil when it is too short.
        init?(_ plaintext: Data) {
            let bytes = Data(plaintext)
            guard let flag = bytes.first else { return nil }
            let exhausted = flag == ResourceTransfer.hashmapExhausted
            let hashStart = exhausted ? 1 + ResourceTransfer.mapHashLength : 1
            let hashEnd = hashStart + ResourceTransfer.hashLength
            guard bytes.count >= hashEnd else { return nil }
            self.flag = flag
            lastMapHash = exhausted ? Data(bytes[1 ..< hashStart]) : nil
            resourceHash = Data(bytes[hashStart ..< hashEnd])
            let length = ResourceTransfer.mapHashLength
            let whole = (bytes.count - hashEnd) / length
            mapHashes = Set((0 ..< whole).map { Data(bytes[hashEnd + $0 * length ..< hashEnd + ($0 + 1) * length]) })
        }
    }

    /// Parts the receiver may still request: from its lowest possible height,
    /// over the span in which the sender guarantees unique map hashes.
    private var searchRange: Range<Int> {
        receiverMinimumHeight ..< max(receiverMinimumHeight, min(parts.count, receiverMinimumHeight + ResourceTransfer.collisionGuardSize))
    }

    /// The RESOURCE packets of the requested parts found in `searchRange`.
    private mutating func sendParts(matching wanted: Set<Data>, at now: Date) -> [Data] {
        var packets: [Data] = []
        for index in searchRange where wanted.contains(mapHashes[index]) {
            packets.append(cipher.plainPacket(context: LinkPacket.Context.resource, payload: parts[index]))
            if !sent[index] {
                sent[index] = true
                sentPartCount += 1
            }
            lastActivity = now
            lastPartSent = now
        }
        return packets
    }

    /// The RESOURCE_HMU packet that answers a request for more of the hashmap,
    /// or nil when the request is out of sequence.
    ///
    /// The receiver's position is the part after its last known map hash (or
    /// its lowest possible height when the advertisement carried no hashmap).
    /// It must sit on a segment boundary, and the update carries the segment
    /// that starts there. The lowest height the receiver may still request
    /// then moves up to one largest window behind that position.
    private mutating func hashmapUpdate(for request: PartRequest) -> Data? {
        let range = searchRange
        var position = range.lowerBound
        if let lastMapHash = request.lastMapHash {
            let found = range.first { mapHashes[$0] == lastMapHash }
            position = found.map { $0 + 1 } ?? range.upperBound
        }
        receiverMinimumHeight = max(position - 1 - ResourceTransfer.maximumWindowFast, 0)
        let segmentLength = ResourceTransfer.hashmapMaximumLength
        if request.lastMapHash != nil, position % segmentLength != 0 {
            return nil
        }
        let segment = position / segmentLength
        let start = segment * segmentLength
        let end = min(start + segmentLength, parts.count)
        guard start < end else { return nil }
        let hashmap = mapHashes[start ..< end].reduce(Data(), +)
        let update = (try? MsgPack.encode(.array([.int(Int64(segment)), .binary(hashmap)]))) ?? Data()
        return cipher.encryptedPacket(context: LinkPacket.Context.resourceHashmapUpdate, plaintext: hash + update)
    }

    /// Checks the proof of the receiver (`Resource.validate_proof`): the
    /// resource hash followed by SHA-256(data | hash). Returns true when it completes the transfer.
    public mutating func handleProof(_ data: Data) -> Bool {
        guard !state.isFinished, data.count == 2 * ResourceTransfer.hashLength,
              Data(data.prefix(ResourceTransfer.hashLength)) == hash,
              Data(data.suffix(ResourceTransfer.hashLength)) == expectedProof else { return false }
        state = .complete
        return true
    }

    /// Records that the receiver refused the resource (RESOURCE_RCL, `Resource._rejected`).
    public mutating func handleReject() {
        guard !state.isFinished else { return }
        state = .failed(.rejected)
    }

    /// Cancels the transfer (`Resource.cancel`).
    ///
    /// - Parameter notify: Whether to tell the receiver with RESOURCE_ICL.
    /// - Returns: The cancel packet, when one is sent.
    public mutating func cancel(reason: ResourceFailure = .cancelled, notify: Bool = true) -> [Data] {
        guard !state.isFinished else { return [] }
        let wasAdvertised = state != .queued
        state = .failed(reason)
        guard notify, wasAdvertised else { return [] }
        return [cipher.encryptedPacket(context: LinkPacket.Context.resourceInitiatorCancel, plaintext: hash)]
    }

    /// Runs the timers: resends the advertisement,
    /// asks for a lost proof with a cache request, and gives up when the
    /// retries are exhausted. A failure comes with the cancel packet.
    ///
    /// - Returns: Packets to send.
    public mutating func tick(at now: Date) -> [Data] {
        switch state {
        case .advertised:
            guard now >= advertisedAt.addingTimeInterval(timeout + ResourceTransfer.processingGrace) else { return [] }
            guard retriesLeft > 0 else { return cancel(reason: .timedOut) }
            retriesLeft -= 1
            advertisedAt = now
            lastActivity = now
            return [advertisementPacket()]
        case .transferring:
            guard now >= lastActivity.addingTimeInterval(receiverSilenceAllowance) else { return [] }
            return cancel(reason: .timedOut)
        case .awaitingProof:
            let wait = (rtt ?? linkRTT) * ResourceTransfer.proofTimeoutFactor + ResourceTransfer.senderGraceTime
            guard now >= lastPartSent.addingTimeInterval(wait) else { return [] }
            guard retriesLeft > 0 else { return cancel(reason: .timedOut) }
            retriesLeft -= 1
            lastPartSent = now
            // Ask the receiver to send its proof again (RNS.Transport.cache_request).
            let expected = cipher.plainPacket(packetType: .proof, context: LinkPacket.Context.resourceProof, payload: hash + expectedProof)
            guard let parsed = try? Packet(raw: expected) else { return [] }
            return [cipher.plainPacket(context: LinkPacket.Context.cacheRequest, payload: parsed.packetHash)]
        case .queued, .complete, .failed:
            return []
        }
    }

    /// Starts the waits of the transfer again, because parts it handed out are still waiting to
    /// be written. The reference writes each part before it goes on, so its waits start once
    /// the last part has left; on a slow connection a round of large parts takes longer to
    /// leave than the receiver may take to answer it.
    public mutating func noteSendBacklog(at now: Date) {
        guard state == .transferring || state == .awaitingProof else { return }
        lastActivity = max(lastActivity, now)
        lastPartSent = max(lastPartSent, now)
    }

    /// Whether the largest part needs a packet longer than the default MTU.
    var hasLargeParts: Bool {
        (parts.first?.count ?? 0) > LinkPacket.resourcePartSize(mtu: LinkRequest.defaultMTU)
    }

    /// Longest silence a receiver may leave between part requests before the
    /// transfer is given up, in seconds.
    ///
    /// A receiver may use all of its `n = ResourceTransfer.maximumRetries`
    /// retries. Allow each one a traffic timeout of the link
    /// (`rtt * LinkSession.trafficTimeoutFactor`) plus a back-off that grows by
    /// `perRetryDelay` per retry, so the back-offs add up to
    /// `perRetryDelay * n * (n + 1) / 2`, then add the sender's grace time.
    /// Python receivers wait within this allowance.
    private var receiverSilenceAllowance: TimeInterval {
        let retries = Double(ResourceTransfer.maximumRetries)
        let trafficTimeout = (rtt ?? linkRTT) * LinkSession.trafficTimeoutFactor
        let backoffs = ResourceTransfer.perRetryDelay * retries * (retries + 1) / 2
        return retries * trafficTimeout + backoffs + ResourceTransfer.senderGraceTime
    }

    /// Progress of the transfer, from 0 to 1 (`Resource.get_progress`): the share
    /// of parts sent, counted over every segment of a split resource.
    public var progress: Double {
        if state == .complete, segmentIndex == segmentCount { return 1 }
        guard segmentCount > 1 else {
            return parts.isEmpty ? 0 : Double(sentPartCount) / Double(parts.count)
        }
        let processed = state == .complete ? parts.count : sentPartCount
        return ResourceTransfer.segmentedProgress(
            segmentIndex: segmentIndex, segmentCount: segmentCount,
            processedParts: processed, partCount: parts.count, partSize: partSize
        ).progress
    }
}
