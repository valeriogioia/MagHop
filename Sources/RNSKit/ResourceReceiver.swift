// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A resource received completely and checked against its hash.
public struct ReceivedResource: Sendable, Equatable {
    /// Hash of the resource.
    public let hash: Data
    /// The data, without the metadata.
    public let data: Data
    /// The metadata, when the resource carried some.
    public let metadata: MsgPackValue?
    /// The request the resource carries or answers, if any.
    public let requestID: Data?
    /// Whether the resource carries a request.
    public let isRequest: Bool
    /// Whether the resource answers a request.
    public let isResponse: Bool
    /// Whether the data travelled compressed.
    public let wasCompressed: Bool
    /// Bytes that crossed the link (`transferSize` of the advertisement).
    public let transferSize: Int
}

/// The receiving side of one resource transfer over a link (`RNS.Resource.accept`),
/// as a state machine without I/O.
///
/// It asks for parts window by window (the window and the timeouts come from
/// `ResourceWindowController`), by their map hashes, asks for the next
/// segment of the hashmap when it runs out of map hashes, reassembles and
/// decrypts the data, decompresses it when it travelled compressed, checks it
/// against the resource hash, and proves it.
///
/// Everything that comes from the sender is untrusted: the sizes of the
/// advertisement are checked against `maximumSize` and against each other before
/// anything is allocated, parts are accepted only when their map hash is expected and
/// they fit the announced transfer size, and decompression stops at the announced data size.
public struct ResourceReceiver: Sendable {
    /// Where the transfer stands.
    public enum State: Sendable, Equatable {
        /// Parts are being requested (`Resource.TRANSFERRING`).
        case transferring
        /// Every part arrived, the data was checked and proved (`Resource.COMPLETE`).
        case complete
        /// The transfer failed.
        case failed(ResourceFailure)
    }

    /// What one received packet changed.
    public enum Update: Sendable, Equatable {
        /// Nothing visible changed.
        case none
        /// More parts arrived. Carries the parts received and the total.
        case progress(received: Int, total: Int)
        /// The resource is complete; its proof is among the packets.
        case complete(ReceivedResource)
        /// The transfer failed; any cancel packet is among the packets.
        case failed(ResourceFailure)
    }

    /// The advertisement that started the transfer.
    public let advertisement: ResourceAdvertisement
    /// Hash of the resource.
    public var hash: Data { advertisement.hash }
    /// Number of parts.
    public let partCount: Int
    /// Current state.
    public private(set) var state: State = .transferring
    /// Parts received so far.
    public private(set) var receivedCount = 0
    /// When the last new part was stored, or the transfer started. `LinkTransfers` sets an
    /// earlier time on a segment, so that the wait before its advertisement counts too.
    public internal(set) var lastNewPartAt: Date
    /// Window of parts requested at once, kept by the link for the next transfer.
    public var window: Int { flow.window }
    /// Estimated throughput in bits per second, kept by the link for the next transfer.
    public var expectedRate: Double? { flow.throughput.map { $0 * 8 } }
    /// The flow controller: window, RTT and throughput estimates, timeouts.
    public private(set) var flow: ResourceWindowController

    private let cipher: LinkCipher
    private let partSize: Int
    /// The RTT of the link, in seconds.
    private let linkRTT: TimeInterval
    /// Whether it asks for lost parts as soon as the sender shows that it waits, and not only after our own
    /// wait, as over a server: by radio a sender gives up before that.
    private let asksAgainEarly: Bool
    /// Largest data size of this resource or segment after decompression.
    private let maximumSize: Int
    private var parts: [Data?]
    private var hashmap: [Data?]
    private var hashmapHeight = 0
    private var consecutiveHeight = -1
    private var receivedBytes = 0
    /// Parts of the last request that have not arrived yet.
    private var outstandingParts = 0
    private var waitingForHashmap = false
    private var retriesLeft = ResourceTransfer.maximumRetries
    private var lastActivity: Date
    /// When the last request was sent.
    private var requestSentAt: Date?
    /// Whether a part answered the last request yet (the first one gives an RTT sample).
    private var roundAnswered = false
    /// Bytes of the parts received since the last request.
    private var roundBytes = 0
    /// Parts of the last request.
    private var roundParts = 0
    /// Its last part: a sender sends them in order.
    private var roundLastIndex: Int?
    /// Whether it repeats an earlier one, whose parts may still arrive.
    private var isRepeat = false
    /// Requests until the first part to arrive certainly answers the last one: after a repeat, a part of an
    /// earlier request may still come.
    private var doubtfulRounds = 0
    /// The silence before the last repeat, and the controller before it, until a part shows that the
    /// repeat came too early.
    private var latestLoss: (pause: TimeInterval, previous: ResourceWindowController)?
    /// When the first and the latest part since the last request arrived, and the bytes of the first.
    private var roundArrival: (first: Date, latest: Date, firstBytes: Int)?

    /// Accepts an advertisement, after checking it against the limits. The
    /// advertisement may offer one segment of a split resource; the segment is
    /// received like a resource of its own, and `LinkTransfers` joins the segments.
    ///
    /// - Parameters:
    ///   - advertisement: The advertisement.
    ///   - cipher: The link.
    ///   - mtu: The MTU of the link.
    ///   - linkRTT: The RTT of the link, in seconds.
    ///   - establishmentCost: Bytes of the link request and its proof, for the first rate estimate.
    ///   - maximumSize: Largest data size accepted, metadata included, after decompression.
    ///     It bounds the announced size, which in turn bounds what the resource, or each segment
    ///     of a split one, may transfer and decompress to.
    ///   - previousWindow: The window of the previous transfer on the link, if any.
    ///   - previousExpectedRate: The rate of the previous transfer on the link, if any.
    ///   - previousLosses: The losses of the previous transfers on the link.
    ///   - asksAgainEarly: Whether to ask for lost parts as soon as the sender shows that it waits.
    ///   - now: The time of reception.
    /// - Throws: `ResourceFailure` when the advertisement is refused.
    public init(
        advertisement: ResourceAdvertisement,
        cipher: LinkCipher,
        mtu: Int = LinkRequest.defaultMTU,
        linkRTT: TimeInterval,
        establishmentCost: Int = 0,
        maximumSize: Int,
        previousWindow: Int? = nil,
        previousExpectedRate: Double? = nil,
        previousLosses: ResourceLossHistory = ResourceLossHistory(),
        asksAgainEarly: Bool = false,
        at now: Date
    ) throws(ResourceFailure) {
        try advertisement.validateSegmentFields()
        // On a split resource "d" is the size of the whole resource, so the limit applies to the total.
        guard advertisement.dataSize <= maximumSize else { throw .tooLarge(advertisement.dataSize) }
        // The reference announces the exact size before compression, metadata included, and
        // compresses only when that makes the data smaller: honest data never exceeds it.
        let segmentLimit = advertisement.segmentDataSize
        // Prefix, padding, and the token add at most 4 + 16 + 48 bytes to the data.
        let overhead = ResourceTransfer.randomHashLength + Token.blockSize + Token.overhead
        guard advertisement.transferSize > 0, advertisement.transferSize <= segmentLimit + overhead else {
            throw .tooLarge(advertisement.transferSize)
        }
        let partSize = LinkPacket.resourcePartSize(mtu: mtu)
        let partCount = (advertisement.transferSize + partSize - 1) / partSize
        guard advertisement.partCount == partCount else {
            throw .invalidAdvertisement("\(advertisement.partCount) parts for \(advertisement.transferSize) bytes")
        }
        guard advertisement.hashmap.count / ResourceTransfer.mapHashLength <= min(partCount, ResourceTransfer.hashmapMaximumLength) else {
            throw .invalidAdvertisement("more map hashes than parts")
        }
        self.advertisement = advertisement
        self.cipher = cipher
        self.partSize = partSize
        self.linkRTT = linkRTT
        self.asksAgainEarly = asksAgainEarly
        self.partCount = partCount
        self.maximumSize = segmentLimit
        parts = [Data?](repeating: nil, count: partCount)
        hashmap = [Data?](repeating: nil, count: partCount)
        lastActivity = now
        lastNewPartAt = now
        // Start from the previous transfer's throughput, else from what the link establishment took.
        var seed = previousExpectedRate.map { $0 / 8 }
        if seed == nil, linkRTT > 0, establishmentCost > 0 {
            seed = Double(establishmentCost) / linkRTT
        }
        flow = ResourceWindowController(
            partSize: partSize, linkRTT: linkRTT, initialWindow: previousWindow, initialThroughput: seed, losses: previousLosses
        )
    }

    /// Starts the transfer (`Resource.hashmap_update(0, m)`): takes the map
    /// hashes of the advertisement and asks for the first window of parts.
    ///
    /// - Returns: The first part request.
    public mutating func start(at now: Date) -> [Data] {
        applyHashmap(segment: 0, hashes: advertisement.hashmap)
        return requestNext(at: now)
    }

    /// Asks for the first parts again when the sender repeats the advertisement: it does so only while no
    /// request reached it, and gives up after a few repeats, on a slow link before our own wait ends.
    /// The reference waits then, and loses the transfer. A request sent within the last round trip may
    /// still be on its way, so it is not repeated.
    ///
    /// - Returns: The part request, or nothing when parts arrived already or the request is recent.
    public mutating func handleRepeatedAdvertisement(at now: Date) -> [Data] {
        guard asksAgainEarly, state == .transferring, receivedCount == 0, let requestSentAt,
              now.timeIntervalSince(requestSentAt) >= linkRTT else { return [] }
        return repeatRequest(at: now)
    }

    /// Asks for the missing parts at once when the sender asks for our proof: it does so only after it
    /// sent every part, three times at most, and then it gives up. The query comes unencrypted, so it
    /// changes no window and uses no retry, and it counts only after a round trip of silence
    /// that is no shorter than the longest gap between two parts.
    ///
    /// - Returns: The part request, or nothing when parts may still be on their way.
    public mutating func handleProofQuery(at now: Date) -> [Data] {
        guard asksAgainEarly, state == .transferring,
              now.timeIntervalSince(lastActivity) >= max(linkRTT, flow.smoothedRTT, flow.longestGap) else { return [] }
        return repeatRequest(at: now)
    }

    /// Asks once more for what the last request did not bring.
    private mutating func repeatRequest(at now: Date) -> [Data] {
        waitingForHashmap = false
        let packets = requestNext(at: now)
        isRepeat = true
        doubtfulRounds = 2
        return packets
    }

    /// Takes a hashmap update (RESOURCE_HMU, `Resource.hashmap_update_packet`).
    ///
    /// - Parameters:
    ///   - plaintext: The decrypted payload: resource hash, then MessagePack `[segment, map hashes]`.
    ///   - now: The time of reception.
    /// - Returns: Packets to send and what changed.
    public mutating func handleHashmapUpdate(plaintext: Data, at now: Date) -> (packets: [Data], update: Update) {
        guard state == .transferring, waitingForHashmap,
              plaintext.count > ResourceTransfer.hashLength,
              Data(plaintext.prefix(ResourceTransfer.hashLength)) == hash else { return ([], .none) }
        guard let items = (try? MsgPack.decode(Data(plaintext.dropFirst(ResourceTransfer.hashLength))))?.arrayValue,
              items.count == 2, let segment = items[0].intValue, let hashes = items[1].binaryValue,
              segment >= 0, segment <= Int64(partCount / max(1, ResourceTransfer.hashmapMaximumLength) + 1),
              hashes.count % ResourceTransfer.mapHashLength == 0, !hashes.isEmpty,
              hashes.count / ResourceTransfer.mapHashLength <= ResourceTransfer.hashmapMaximumLength,
              Int(segment) * ResourceTransfer.hashmapMaximumLength + hashes.count / ResourceTransfer.mapHashLength <= partCount else {
            // Resource.hashmap_update cancels the transfer on an unusable update.
            return failing(.sequencingError)
        }
        lastActivity = now
        retriesLeft = ResourceTransfer.maximumRetries
        applyHashmap(segment: Int(segment), hashes: hashes)
        return (requestNext(at: now), .none)
    }

    /// Takes one part. The payload is matched with
    /// the expected map hashes of the current window; a part that matches none is ignored.
    ///
    /// - Parameters:
    ///   - payload: The packet data, as it arrived.
    ///   - packetLength: Length of the whole raw packet. Not used: the controller counts part bytes.
    ///   - now: The time of reception.
    /// - Returns: Packets to send (the next request, or the proof) and what changed.
    public mutating func receivePart(_ payload: Data, packetLength: Int, at now: Date) -> (packets: [Data], update: Update) {
        guard state == .transferring else { return ([], .none) }
        lastActivity = now
        retriesLeft = ResourceTransfer.maximumRetries
        let part = Data(payload)
        guard !part.isEmpty, part.count <= partSize else { return ([], .none) }
        guard store(part) else {
            noteRepeated(part)
            return ([], .none)
        }
        if !roundAnswered, let requestSentAt {
            roundAnswered = true
            let sample = now.timeIntervalSince(requestSentAt)
            // A part of an earlier request makes the time too short, never too long.
            if doubtfulRounds == 0 || sample > flow.smoothedRTT { flow.recordRTT(sample) }
        }
        lastNewPartAt = now
        noteArrival(bytes: part.count, at: now)
        if receivedCount == partCount {
            return assemble()
        }
        guard outstandingParts == 0 else {
            return ([], .progress(received: receivedCount, total: partCount))
        }
        // The round is complete: let the controller learn from it, then ask for the next window.
        recordArrivalRate()
        if let requestSentAt {
            // Late parts of the request before can fill a repeated round at once, which is no rate.
            flow.recordCompletedRound(bytes: isRepeat ? 0 : roundBytes, duration: now.timeIntervalSince(requestSentAt), parts: roundParts)
        }
        return (requestNext(at: now), .progress(received: receivedCount, total: partCount))
    }

    /// Learns the rhythm of the parts from one that arrived.
    private mutating func noteArrival(bytes: Int, at now: Date) {
        if let arrival = roundArrival {
            flow.recordGap(now.timeIntervalSince(arrival.latest))
            roundArrival = (arrival.first, now, arrival.firstBytes)
        } else {
            roundArrival = (now, now, bytes)
        }
    }

    /// Learns how fast the parts of the round that ends followed each other.
    private mutating func recordArrivalRate() {
        guard let arrival = roundArrival, !isRepeat else { return }
        flow.recordArrival(bytes: roundBytes - arrival.firstBytes, duration: arrival.latest.timeIntervalSince(arrival.first))
    }

    /// Notes a part that arrived a second time: it was asked for again too early. Only the parts of
    /// the last window are compared, and only the first one after a repeat counts.
    private mutating func noteRepeated(_ part: Data) {
        guard let latestLoss else { return }
        let mapHash = ResourceTransfer.mapHash(part: part, randomHash: advertisement.randomHash)
        let first = max(0, consecutiveHeight + 1 - ResourceTransfer.maximumWindowFast)
        let last = min(consecutiveHeight + 1 + ResourceTransfer.maximumWindowFast, partCount)
        guard first < last, (first ..< last).contains(where: { parts[$0] != nil && hashmap[$0] == mapHash }) else { return }
        flow.recordEarlyRepeat(after: latestLoss.pause, before: latestLoss.previous)
        self.latestLoss = nil
    }

    /// Stores a part in every empty slot that expects its map hash, among the
    /// next `ResourceTransfer.maximumWindowFast` parts. The span is the largest
    /// window, not the current one, so a late part of a request made before
    /// the window shrank is still kept; the sender keeps map hashes unique over
    /// a wider span, so the match cannot be ambiguous. Returns whether the part was stored.
    private mutating func store(_ part: Data) -> Bool {
        let mapHash = ResourceTransfer.mapHash(part: part, randomHash: advertisement.randomHash)
        let first = consecutiveHeight + 1
        let last = min(first + ResourceTransfer.maximumWindowFast, partCount)
        var stored = false
        if first < last {
            for index in first ..< last where parts[index] == nil && hashmap[index] == mapHash {
                guard receivedBytes + part.count <= advertisement.transferSize else { break }
                parts[index] = part
                receivedBytes += part.count
                roundBytes += part.count
                receivedCount += 1
                outstandingParts = max(0, outstandingParts - 1)
                stored = true
            }
        }
        while consecutiveHeight + 1 < partCount, parts[consecutiveHeight + 1] != nil {
            consecutiveHeight += 1
        }
        return stored
    }

    /// Runs the timer: when the requested parts do not arrive within the
    /// controller's timeout, records a loss (which shrinks the window) and
    /// asks again; gives up when the retries are exhausted. Call it at `deadline`,
    /// or about once a second.
    ///
    /// - Returns: Packets to send and what changed.
    public mutating func tick(at now: Date) -> (packets: [Data], update: Update) {
        guard let deadline, now >= deadline else { return ([], .none) }
        guard retriesLeft > 0 else {
            return failing(.timedOut)
        }
        recordArrivalRate()
        let pause = now.timeIntervalSince(lastActivity)
        latestLoss = (pause, flow)
        flow.recordLoss(parts: roundParts, arrived: max(0, roundParts - outstandingParts), wait: pause)
        retriesLeft -= 1
        return (repeatRequest(at: now), .none)
    }

    /// When the parts still missing count as lost, unless one arrives before; nil when the transfer is over.
    public var deadline: Date? {
        guard state == .transferring else { return nil }
        let outstandingBytes = outstandingParts * partSize
        var wait = flow.timeout(
            outstandingBytes: outstandingBytes, awaitingHashmap: waitingForHashmap || outstandingParts == 0,
            retriesUsed: ResourceTransfer.maximumRetries - retriesLeft
        )
        if !waitingForHashmap, outstandingParts > 0, roundArrival != nil,
           let silence = flow.silenceTimeout(
               outstandingBytes: outstandingBytes, lastPartArrived: !isRepeat && roundLastIndex.map { parts[$0] != nil } ?? false,
               needsRhythm: !asksAgainEarly
           ) {
            wait = min(wait, silence)
        }
        return lastActivity.addingTimeInterval(wait)
    }

    /// Cancels the transfer and tells the sender with RESOURCE_RCL (`Resource.cancel` of a receiver).
    ///
    /// - Parameter notify: Whether to send the cancel packet.
    /// - Returns: The cancel packet, when one is sent.
    public mutating func cancel(reason: ResourceFailure = .cancelled, notify: Bool = true) -> [Data] {
        guard state == .transferring else { return [] }
        state = .failed(reason)
        return notify ? [rejectPacket()] : []
    }

    /// Progress of the transfer, from 0 to 1: the share of parts received.
    public var progress: Double {
        state == .complete ? 1 : Double(receivedCount) / Double(max(1, partCount))
    }

    // MARK: - Internals

    /// The RESOURCE_RCL packet that refuses or cancels this resource.
    private func rejectPacket() -> Data {
        cipher.encryptedPacket(context: LinkPacket.Context.resourceReceiverCancel, plaintext: hash)
    }

    /// Fails the transfer and returns the cancel packet with the update.
    private mutating func failing(_ reason: ResourceFailure) -> (packets: [Data], update: Update) {
        let packets = cancel(reason: reason)
        return (packets, .failed(reason))
    }

    /// Stores the map hashes of one hashmap segment.
    private mutating func applyHashmap(segment: Int, hashes: Data) {
        let count = hashes.count / ResourceTransfer.mapHashLength
        for offset in 0 ..< count {
            let index = segment * ResourceTransfer.hashmapMaximumLength + offset
            guard index < partCount else { break }
            if hashmap[index] == nil { hashmapHeight += 1 }
            let start = hashes.startIndex + offset * ResourceTransfer.mapHashLength
            hashmap[index] = Data(hashes[start ..< start + ResourceTransfer.mapHashLength])
        }
        waitingForHashmap = false
    }

    /// What the next request asks for: the map hashes of the missing parts in
    /// the window, and the flag that tells the sender whether the receiver
    /// needs more of the hashmap first.
    private func nextRequestContents() -> (flag: UInt8, mapHashes: [Data], last: Int?) {
        guard partCount > 0, hashmap[0] != nil else { return (ResourceTransfer.hashmapEmpty, [], nil) }
        var mapHashes: [Data] = []
        var last: Int?
        let first = consecutiveHeight + 1
        for index in first ..< max(first, min(first + window, partCount)) where parts[index] == nil {
            // A missing map hash means the known hashmap ends here: ask for its next segment.
            guard let mapHash = hashmap[index] else { return (ResourceTransfer.hashmapExhausted, mapHashes, last) }
            mapHashes.append(mapHash)
            last = index
        }
        return (ResourceTransfer.hashmapNotExhausted, mapHashes, last)
    }

    /// Builds the next part request (RESOURCE_REQ): the flag, the last known
    /// map hash when the hashmap is exhausted, the resource hash, and the
    /// requested map hashes.
    private mutating func requestNext(at now: Date) -> [Data] {
        guard state == .transferring, !waitingForHashmap else { return [] }
        let (flag, mapHashes, last) = nextRequestContents()
        var payload = Data([flag])
        switch flag {
        case ResourceTransfer.hashmapExhausted:
            payload.append(hashmap[hashmapHeight - 1] ?? Data(count: ResourceTransfer.mapHashLength))
            waitingForHashmap = true
        case ResourceTransfer.hashmapEmpty:
            waitingForHashmap = true
        default:
            break
        }
        payload.append(hash)
        for mapHash in mapHashes { payload.append(mapHash) }
        outstandingParts = mapHashes.count
        roundParts = mapHashes.count
        roundLastIndex = last
        roundArrival = nil
        isRepeat = false
        doubtfulRounds = max(0, doubtfulRounds - 1)
        lastActivity = now
        requestSentAt = now
        roundAnswered = false
        roundBytes = 0
        return [cipher.encryptedPacket(context: LinkPacket.Context.resourceRequest, plaintext: payload)]
    }

    /// Joins the parts, decrypts, decompresses and checks the data, and proves it (`Resource.assemble`, `prove`).
    private mutating func assemble() -> (packets: [Data], update: Update) {
        var stream = Data(capacity: receivedBytes)
        for part in parts {
            guard let part else { return failing(.corrupt("a part is missing")) }
            stream.append(part)
        }
        parts = []
        let decrypted: Data
        if advertisement.isEncrypted {
            guard let plaintext = cipher.decrypt(stream) else { return corrupt("the data does not decrypt") }
            decrypted = plaintext
        } else {
            decrypted = stream
        }
        guard decrypted.count >= ResourceTransfer.randomHashLength else { return corrupt("the data is too short") }
        let body = Data(decrypted.dropFirst(ResourceTransfer.randomHashLength))
        let data: Data
        if advertisement.isCompressed {
            do {
                data = try BZip2.decompress(body, maximumOutput: maximumSize)
            } catch .outputTooLarge {
                return corrupt("the data decompresses to more than \(maximumSize) bytes")
            } catch {
                return corrupt("the data does not decompress: \(error)")
            }
        } else {
            data = body
        }
        guard RNSHash.full(data + advertisement.randomHash) == hash else {
            return corrupt("the data does not match the resource hash")
        }
        if advertisement.isSplit, data.count != advertisement.segmentDataSize {
            return corrupt("segment \(advertisement.segmentIndex) carries \(data.count) bytes, not \(advertisement.segmentDataSize)")
        }

        var content = data
        var metadata: MsgPackValue?
        // Only the first segment of a split resource carries the metadata (`Resource.assemble`).
        if advertisement.hasMetadata, advertisement.segmentIndex == 1 {
            guard data.count >= 3 else { return corrupt("the metadata is truncated") }
            let bytes = [UInt8](data.prefix(3))
            let size = Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2])
            guard size <= data.count - 3, let value = try? MsgPack.decode(Data(data.dropFirst(3).prefix(size))) else {
                return corrupt("the metadata is not valid")
            }
            metadata = value
            content = Data(data.dropFirst(3 + size))
        }

        state = .complete
        let proof = RNSHash.full(data + hash)
        let packet = cipher.plainPacket(packetType: .proof, context: LinkPacket.Context.resourceProof, payload: hash + proof)
        let received = ReceivedResource(
            hash: hash,
            data: content,
            metadata: metadata,
            requestID: advertisement.requestID,
            isRequest: advertisement.isRequest,
            isResponse: advertisement.isResponse,
            wasCompressed: advertisement.isCompressed,
            transferSize: advertisement.transferSize
        )
        return ([packet], .complete(received))
    }

    /// Fails the transfer as corrupt. The reference then rejects the resource and tears the link down;
    /// the link does the latter.
    private mutating func corrupt(_ reason: String) -> (packets: [Data], update: Update) {
        failing(.corrupt(reason))
    }
}
