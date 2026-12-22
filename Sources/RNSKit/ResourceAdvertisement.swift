// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Constants of resource transfers (`RNS.Resource` and `RNS.ResourceAdvertisement` of RNS 1.6.2).
public enum ResourceTransfer {
    /// Window of parts requested at the start of a transfer (`Resource.WINDOW`).
    public static let initialWindow = 4
    /// Smallest window (`Resource.WINDOW_MIN`).
    public static let minimumWindow = 2
    /// Largest window: the most parts a sender searches for requested map hashes behind the receiver (`Resource.WINDOW_MAX`).
    public static let maximumWindowFast = 75
    /// Length in bytes of a map hash (`Resource.MAPHASH_LEN`).
    public static let mapHashLength = 4
    /// Length in bytes of the random hash and of the random prefix (`Resource.RANDOM_HASH_SIZE`).
    public static let randomHashLength = 4
    /// Largest segment (`Resource.MAX_EFFICIENT_SIZE`). Larger data is split into segments.
    public static let maximumEfficientSize = 1024 * 1024 - 1
    /// Largest resource sent or received split into segments, metadata included.
    /// The reference sets no bound; this one keeps a reassembled resource,
    /// which is held in memory, within the size the reference decompresses (`Resource.AUTO_COMPRESS_MAX_SIZE`).
    public static let maximumSegmentedSize = 64 * 1024 * 1024
    /// Data size above which a resource counts as large (`LinkTransfers.Configuration.largeResourceBudget`):
    /// LXMF's default delivery limit, in bytes.
    public static let largeSize = 1_000_000
    /// Longest wait for a new part of an incoming large resource, in seconds, before the
    /// transfer fails and gives its share of the budget back.
    ///
    /// The other timeouts follow the RTT, which the peer reports, and start again with every
    /// packet; this one counts only from the last part stored, so a peer that sends nothing
    /// useful cannot hold a transfer open. It bounds the pause, never the whole transfer: at
    /// 300 bytes per second a part takes 2 s and a lost round is asked for again after about
    /// 30 s, so a slow link has some ten attempts at one new part. The reference sender itself
    /// gives up after 78 s without a request on a fast link, plus 96 times the RTT.
    public static let largeStallTimeout: TimeInterval = 300
    /// Extra time granted to a response, in seconds (`Resource.RESPONSE_MAX_GRACE_TIME`).
    public static let responseMaxGraceTime: TimeInterval = 10
    /// Factor of the proof timeout (`Resource.PROOF_TIMEOUT_FACTOR`).
    public static let proofTimeoutFactor = 3.0
    /// Retries of part requests (`Resource.MAX_RETRIES`).
    public static let maximumRetries = 16
    /// Retries of the advertisement (`Resource.MAX_ADV_RETRIES`).
    public static let maximumAdvertisementRetries = 4
    /// Grace time of the sender, in seconds (`Resource.SENDER_GRACE_TIME`).
    public static let senderGraceTime: TimeInterval = 10
    /// Processing grace time of the advertisement, in seconds (`Resource.PROCESSING_GRACE`).
    public static let processingGrace: TimeInterval = 1
    /// Extra delay per retry, in seconds (`Resource.PER_RETRY_DELAY`).
    public static let perRetryDelay: TimeInterval = 0.5
    /// Retries of the proof (cache requests) once every part was sent.
    public static let proofRetries = 3
    /// Flag of a part request whose hashmap is not exhausted (`Resource.HASHMAP_IS_NOT_EXHAUSTED`).
    public static let hashmapNotExhausted: UInt8 = 0x00
    /// Flag of a part request that needs the next hashmap segment (`Resource.HASHMAP_IS_EXHAUSTED`).
    public static let hashmapExhausted: UInt8 = 0xFF
    /// Flag of a part request sent when the advertisement carried no hashmap (`Resource.HASHMAP_IS_EMPTY`).
    public static let hashmapEmpty: UInt8 = 0xFE
    /// Fixed overhead of an advertisement (`ResourceAdvertisement.OVERHEAD`).
    public static let advertisementOverhead = 134
    /// Map hashes carried by one advertisement or hashmap update (`ResourceAdvertisement.HASHMAP_MAX_LEN`),
    /// computed from the default link MDU whatever the link MTU, as in the reference.
    public static let hashmapMaximumLength = (LinkPacket.mdu(mtu: LinkRequest.defaultMTU) - advertisementOverhead) / mapHashLength
    /// Parts the sender searches for requested map hashes (`ResourceAdvertisement.COLLISION_GUARD_SIZE`).
    public static let collisionGuardSize = 2 * maximumWindowFast + hashmapMaximumLength
    /// Largest metadata (`Resource.METADATA_MAX_SIZE`).
    public static let maximumMetadataSize = 16 * 1024 * 1024 - 1
    /// Length in bytes of a resource hash.
    public static let hashLength = 32

    /// Number of segments of a resource of `totalSize` bytes, metadata included
    /// (`Resource.total_segments`): one up to `maximumEfficientSize`, then one more per `maximumEfficientSize` bytes.
    public static func segmentCount(totalSize: Int) -> Int {
        totalSize <= maximumEfficientSize ? 1 : (totalSize - 1) / maximumEfficientSize + 1
    }

    /// Size in bytes of one segment of a resource of `totalSize` bytes, before
    /// compression: every segment but the last carries `maximumEfficientSize`
    /// bytes (the first one counts the metadata in front of the data), the last one the rest.
    ///
    /// - Parameters:
    ///   - index: Index of the segment, from 1.
    ///   - totalSize: Size of the whole resource, metadata included.
    /// - Returns: The size, or 0 when the index is out of range.
    public static func segmentSize(index: Int, totalSize: Int) -> Int {
        let count = segmentCount(totalSize: totalSize)
        guard index >= 1, index <= count, totalSize > 0 else { return 0 }
        return index < count ? maximumEfficientSize : totalSize - (count - 1) * maximumEfficientSize
    }

    /// Progress of a transfer split into segments, from 0 to 1, as `Resource.get_progress` computes it:
    /// every segment weighs as many parts as a full segment has, and the current one is scaled to that weight.
    ///
    /// - Parameters:
    ///   - segmentIndex: Index of the current segment, from 1.
    ///   - segmentCount: Number of segments.
    ///   - processedParts: Parts of the current segment sent or received.
    ///   - partCount: Parts of the current segment.
    ///   - partSize: Size of a part on the link (`LinkPacket.resourcePartSize(mtu:)`).
    /// - Returns: The progress, and the processed and total parts it is computed from.
    public static func segmentedProgress(
        segmentIndex: Int,
        segmentCount: Int,
        processedParts: Int,
        partCount: Int,
        partSize: Int
    ) -> (progress: Double, processed: Double, total: Double) {
        let partsPerSegment = Double((maximumEfficientSize + max(1, partSize) - 1) / max(1, partSize))
        let current = Double(max(1, partCount))
        let factor = current < partsPerSegment ? partsPerSegment / current : 1
        let processed = Double(max(0, segmentIndex - 1)) * partsPerSegment + Double(processedParts) * factor
        let total = Double(max(1, segmentCount)) * partsPerSegment
        return (min(1, processed / total), processed, total)
    }

    /// The map hash of a part: the first 4 bytes of SHA-256(part | random hash) (`Resource.get_map_hash`).
    public static func mapHash(part: Data, randomHash: Data) -> Data {
        Data(RNSHash.full(Data(part) + Data(randomHash)).prefix(mapHashLength))
    }
}

extension LinkPacket {
    /// Packet MDU of a link with the given MTU (`RNS.Link.update_mdu`): the
    /// longest plaintext that one encrypted link packet carries. 431 bytes for the default MTU of 500.
    public static func mdu(mtu: Int) -> Int {
        let headerMinimum = 2 + 1 + RNSHash.truncatedLength
        let usable = mtu - 1 - headerMinimum - Token.overhead
        return max(0, usable / Token.blockSize * Token.blockSize - 1)
    }

    /// Size of a resource part on a link with the given MTU (`RNS.Resource` `sdu`):
    /// the MTU less the largest header and the smallest interface access code. 464 bytes for an MTU of 500.
    public static func resourcePartSize(mtu: Int) -> Int {
        max(1, mtu - (2 + 1 + 2 * RNSHash.truncatedLength) - 1)
    }
}

/// Encryption and packet building for one established link.
///
/// Both sides of a link derive the same token from the X25519 exchange; this
/// value holds it with the link id, so that the link state machines and the
/// resource transfers build their packets the same way.
public struct LinkCipher: Sendable {
    /// The link id, which every link packet is addressed to.
    public let linkID: Data
    /// Token keyed with the derived link key.
    let token: Token

    /// Creates the cipher of a link from its derived 64-byte key.
    ///
    /// - Throws: `Token.Error.invalidKey` when the key has the wrong length.
    public init(linkID: Data, derivedKey: Data) throws {
        self.linkID = Data(linkID)
        token = try Token(key: derivedKey)
    }

    /// Encrypts a payload with the link key.
    public func encrypt(_ plaintext: Data) -> Data {
        token.encrypt(plaintext)
    }

    /// Encrypts a payload with the link key and a given initialization vector. Meant for test vectors.
    public func encrypt(_ plaintext: Data, iv: Data) -> Data {
        token.encrypt(plaintext, iv: iv)
    }

    /// Decrypts a payload with the link key. Returns nil when it does not authenticate.
    public func decrypt(_ ciphertext: Data) -> Data? {
        try? token.decrypt(ciphertext)
    }

    /// Builds a DATA packet on the link whose payload is encrypted with the
    /// link key, with a random initialization vector unless one is given for test vectors.
    public func encryptedPacket(context: UInt8, plaintext: Data, iv: Data? = nil) -> Data {
        let payload = iv.map { encrypt(plaintext, iv: $0) } ?? encrypt(plaintext)
        return LinkPacket.build(destination: linkID, packetType: .data, context: context, payload: payload)
    }

    /// Builds a packet on the link whose payload travels as it is.
    public func plainPacket(packetType: Packet.PacketType = .data, context: UInt8, payload: Data) -> Data {
        LinkPacket.build(destination: linkID, packetType: packetType, context: context, payload: payload)
    }
}

/// Why a resource transfer failed.
public enum ResourceFailure: Error, Sendable, Equatable {
    /// The advertisement is not valid. Carries a readable reason.
    case invalidAdvertisement(String)
    /// The resource is larger than allowed. Carries the size it announced.
    case tooLarge(Int)
    /// A segment of a resource split into segments does not follow the
    /// previous ones: no first segment, the wrong index, or fields that differ from the first segment's.
    case segmented
    /// The receiver refused it (RESOURCE_RCL).
    case rejected
    /// The sender cancelled it (RESOURCE_ICL).
    case cancelledBySender
    /// The receiver cancelled it, or it was cancelled locally.
    case cancelled
    /// Nothing arrived in time and the retries are exhausted.
    case timedOut
    /// The reassembled data does not decrypt, decompress, or match its hash.
    case corrupt(String)
    /// The sender answered with a hashmap the receiver cannot use.
    case sequencingError
    /// Too many resources are being received on the link.
    case tooManyTransfers
    /// The link closed.
    case linkClosed
}

/// A resource advertisement (`RNS.ResourceAdvertisement`): the MessagePack map
/// that offers a resource, with the first segment of its hashmap.
///
/// Keys, in the order the reference packs them: `t` transfer size, `d` data
/// size, `n` number of parts, `h` resource hash, `r` random hash, `o` original
/// hash, `i` segment index, `l` number of segments, `q` request id (or nil),
/// `f` flags, `m` map hashes.
public struct ResourceAdvertisement: Sendable, Equatable {
    /// Flag bits of `flags`.
    public enum Flag {
        /// The data is encrypted with the link key.
        public static let encrypted: UInt8 = 0x01
        /// The data is compressed with bzip2.
        public static let compressed: UInt8 = 0x02
        /// The data is one segment of a larger resource.
        public static let split: UInt8 = 0x04
        /// The resource carries a request.
        public static let request: UInt8 = 0x08
        /// The resource carries a response.
        public static let response: UInt8 = 0x10
        /// The data starts with metadata.
        public static let metadata: UInt8 = 0x20
        /// The application flag.
        public static let application: UInt8 = 0x40
    }

    /// Bytes to transfer: the encrypted (and maybe compressed) data ("t").
    public var transferSize: Int
    /// Size of the data once reassembled, metadata included ("d").
    public var dataSize: Int
    /// Number of parts ("n").
    public var partCount: Int
    /// Resource hash: SHA-256 of the data and the random hash ("h", 32 bytes).
    public var hash: Data
    /// Random hash that salts the resource and map hashes ("r", 4 bytes).
    public var randomHash: Data
    /// Hash of the first segment ("o", 32 bytes).
    public var originalHash: Data
    /// Index of this segment, from 1 ("i").
    public var segmentIndex: Int
    /// Number of segments ("l").
    public var segmentCount: Int
    /// The request this resource carries or answers ("q"), or nil.
    public var requestID: Data?
    /// Flag bits ("f"), see `Flag`.
    public var flags: UInt8
    /// Map hashes of the first parts ("m"), `mapHashLength` bytes each.
    public var hashmap: Data

    /// Whether the data is encrypted with the link key.
    public var isEncrypted: Bool { flags & Flag.encrypted != 0 }
    /// Whether the data is compressed with bzip2.
    public var isCompressed: Bool { flags & Flag.compressed != 0 }
    /// Whether the resource is one segment of a larger one.
    public var isSplit: Bool { flags & Flag.split != 0 }
    /// Whether the resource carries a request.
    public var isRequest: Bool { requestID != nil && flags & Flag.request != 0 }
    /// Whether the resource carries a response.
    public var isResponse: Bool { requestID != nil && flags & Flag.response != 0 }
    /// Whether the data starts with metadata. On a resource split into segments the
    /// flag is set on every segment, but only the first one carries the metadata.
    public var hasMetadata: Bool { flags & Flag.metadata != 0 }

    /// Size before compression of the data this advertisement's segment carries:
    /// the whole data size for a resource of one segment.
    public var segmentDataSize: Int {
        isSplit ? ResourceTransfer.segmentSize(index: segmentIndex, totalSize: dataSize) : dataSize
    }

    /// Checks the segment fields against each other, as the reference sets them
    /// (`Resource.__init__`): a resource of one segment has index 1 of 1, no
    /// split flag, and its own hash as original hash; a split resource has the
    /// split flag, the number of segments its data size calls for, an index in
    /// range, and, on its first segment, its own hash as original hash.
    ///
    /// - Throws: `ResourceFailure.invalidAdvertisement` with the reason.
    public func validateSegmentFields() throws(ResourceFailure) {
        let expectedCount = ResourceTransfer.segmentCount(totalSize: dataSize)
        guard isSplit else {
            guard segmentIndex == 1, segmentCount == 1 else {
                throw .invalidAdvertisement("segment \(segmentIndex) of \(segmentCount) without the split flag")
            }
            return
        }
        guard segmentCount >= 2, segmentCount == expectedCount else {
            throw .invalidAdvertisement("\(segmentCount) segments for \(dataSize) bytes")
        }
        guard segmentIndex >= 1, segmentIndex <= segmentCount else {
            throw .invalidAdvertisement("segment \(segmentIndex) of \(segmentCount)")
        }
        guard segmentIndex != 1 || originalHash == hash else {
            throw .invalidAdvertisement("first segment whose original hash is not its own")
        }
    }

    /// Creates an advertisement from its fields.
    public init(
        transferSize: Int,
        dataSize: Int,
        partCount: Int,
        hash: Data,
        randomHash: Data,
        originalHash: Data,
        segmentIndex: Int = 1,
        segmentCount: Int = 1,
        requestID: Data?,
        flags: UInt8,
        hashmap: Data
    ) {
        self.transferSize = transferSize
        self.dataSize = dataSize
        self.partCount = partCount
        self.hash = Data(hash)
        self.randomHash = Data(randomHash)
        self.originalHash = Data(originalHash)
        self.segmentIndex = segmentIndex
        self.segmentCount = segmentCount
        self.requestID = requestID.map { Data($0) }
        self.flags = flags
        self.hashmap = Data(hashmap)
    }

    /// Reads an advertisement from its MessagePack plaintext, as
    /// `ResourceAdvertisement.unpack` does, and checks the types and lengths
    /// of every field. Sizes are not compared with a limit here.
    ///
    /// - Throws: `ResourceFailure.invalidAdvertisement` with the reason.
    public init(plaintext: Data) throws(ResourceFailure) {
        guard let value = try? MsgPack.decode(plaintext), let pairs = value.mapValue else {
            throw .invalidAdvertisement("not a MessagePack map")
        }
        /// Returns the value stored under a one-letter string key.
        func field(_ key: String) throws(ResourceFailure) -> MsgPackValue {
            guard let value = pairs.first(where: { $0.key.bytesValue == Data(key.utf8) })?.value else {
                throw .invalidAdvertisement("missing \"\(key)\"")
            }
            return value
        }
        /// Returns the non-negative integer stored under a key.
        func count(_ key: String) throws(ResourceFailure) -> Int {
            guard let number = try field(key).intValue, number >= 0, let value = Int(exactly: number) else {
                throw .invalidAdvertisement("\"\(key)\" is not a non-negative integer")
            }
            return value
        }
        /// Returns the bytes stored under a key, checking their length when one is given.
        func bytes(_ key: String, length: Int? = nil) throws(ResourceFailure) -> Data {
            guard let data = try field(key).binaryValue, length.map({ data.count == $0 }) ?? true else {
                throw .invalidAdvertisement("\"\(key)\" is not \(length.map { "\($0) bytes" } ?? "bytes")")
            }
            return data
        }
        transferSize = try count("t")
        dataSize = try count("d")
        partCount = try count("n")
        hash = try bytes("h", length: ResourceTransfer.hashLength)
        randomHash = try bytes("r", length: ResourceTransfer.randomHashLength)
        originalHash = try bytes("o", length: ResourceTransfer.hashLength)
        segmentIndex = try count("i")
        segmentCount = try count("l")
        let flagValue = try count("f")
        guard flagValue <= 0xFF else { throw .invalidAdvertisement("\"f\" is out of range") }
        flags = UInt8(flagValue)
        hashmap = try bytes("m")
        guard hashmap.count % ResourceTransfer.mapHashLength == 0 else {
            throw .invalidAdvertisement("\"m\" is not a whole number of map hashes")
        }
        switch try field("q") {
        case .null:
            requestID = nil
        case .binary(let data) where !data.isEmpty && data.count <= ResourceTransfer.hashLength:
            requestID = data
        default:
            throw .invalidAdvertisement("\"q\" is neither nil nor a request id")
        }
        // ResourceAdvertisement.unpack refuses transfer sizes above three segments.
        guard transferSize <= ResourceTransfer.maximumEfficientSize * 3 else {
            throw .invalidAdvertisement("transfer size \(transferSize) is too large")
        }
    }

    /// The MessagePack plaintext of the advertisement (`ResourceAdvertisement.pack`).
    ///
    /// The map hashes are left out when the advertisement would not fit in one
    /// link packet of `mdu` bytes; the receiver then asks for them.
    public func pack(mdu: Int = LinkPacket.mdu(mtu: LinkRequest.defaultMTU)) -> Data {
        let packed = encoded(hashmap: hashmap)
        return packed.count > mdu ? encoded(hashmap: Data()) : packed
    }

    /// The MessagePack map with the given map hashes.
    private func encoded(hashmap: Data) -> Data {
        let map: MsgPackValue = .map([
            MsgPackPair(key: .string("t"), value: .int(Int64(transferSize))),
            MsgPackPair(key: .string("d"), value: .int(Int64(dataSize))),
            MsgPackPair(key: .string("n"), value: .int(Int64(partCount))),
            MsgPackPair(key: .string("h"), value: .binary(hash)),
            MsgPackPair(key: .string("r"), value: .binary(randomHash)),
            MsgPackPair(key: .string("o"), value: .binary(originalHash)),
            MsgPackPair(key: .string("i"), value: .int(Int64(segmentIndex))),
            MsgPackPair(key: .string("l"), value: .int(Int64(segmentCount))),
            MsgPackPair(key: .string("q"), value: requestID.map { .binary($0) } ?? .null),
            MsgPackPair(key: .string("f"), value: .int(Int64(flags))),
            MsgPackPair(key: .string("m"), value: .binary(hashmap)),
        ])
        // A handful of small fields never reaches the size at which encoding fails.
        return (try? MsgPack.encode(map)) ?? Data()
    }
}
