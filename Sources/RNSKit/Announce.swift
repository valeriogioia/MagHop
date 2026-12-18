// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// A parsed and validated Reticulum announce.
///
/// The layout of the announce payload (`packet.data`) is:
///
///     publicKey (64) | nameHash (10) | randomHash (10) | [ratchet (32)] | signature (64) | appData
///
/// The ratchet is present only when the context flag of the packet is set.
/// Parsing never fails because of a bad signature or a weak stamp: the outcome
/// of the checks is reported by `signatureValid`, `destinationHashValid`, and
/// `stampStatus`.
public struct Announce: Sendable, Equatable {
    public enum ParseError: Error, Equatable {
        /// The packet type is not `announce`.
        case notAnAnnounce
        /// The payload is shorter than the fixed fields of an announce.
        case tooShort
    }

    /// The proof-of-work stamp that Reticulum 1.6 and later append to the
    /// application data of an announce.
    ///
    /// Wire layout, 18 bytes at the very end of the application data
    /// (`RNS.Identity.validate_announce` and `RNS.Destination._announce`):
    ///
    ///     0xC1 | flags (1) | stamp (14) | link cost fraction (1) | link cost integer (1)
    ///
    /// The most significant bit of the last byte is reserved and must be clear.
    /// The work of the stamp is SHA-256(destinationHash | publicKey | nameHash | stamp):
    /// it covers the destination, not the application data or the emission time,
    /// so a destination keeps the same stamp from one announce to the next.
    ///
    /// A value of this type only says that the trailer is well formed. Whether
    /// the stamp is worth anything is told by `value`, by `Announce.stampStatus`,
    /// and by `Announce.stampSatisfies(cost:)`.
    public struct DestinationStamp: Sendable, Equatable {
        /// Total length in bytes of the trailer (`RNS.Identity.EXTPAYLOADLENGTH`).
        public static let length = 18
        /// First byte of the trailer. Never a valid MessagePack type byte or UTF-8 byte.
        public static let marker: UInt8 = Stamp.extensionMarker
        /// Length in bytes of the stamp itself.
        public static let stampLength = Stamp.length
        /// Highest cost that the reference implementation accepts.
        public static let costCap = Stamp.costCap

        /// Flags byte. Reserved: the reference writes zero and ignores it when reading.
        public let flags: UInt8
        /// The 14-byte stamp.
        public let stamp: Data
        /// Stamp cost that the destination requires on link requests.
        public let linkCost: Double
        /// Number of leading zero bits of SHA-256(destinationHash | publicKey | nameHash | stamp).
        ///
        /// This is the integer part of `value`.
        public let leadingZeroBits: Int
        /// Value of the stamp as the reference computes it (`RNS.Stamps.stamp_value`),
        /// a multiple of 1/256. The stamp satisfies every cost up to this value.
        public let value: Double
    }

    /// How the destination stamp of an announce compares with a required cost.
    ///
    /// The cases correspond to what `RNS.Identity.validate_announce` signals
    /// when stamps are enforced.
    public enum StampStatus: Sendable, Equatable {
        /// There is no well-formed stamp trailer. The reference signals `no_stamp`.
        case missing
        /// The stamp does not satisfy the required cost. The reference signals `invalid_stamp`.
        case insufficient(value: Double)
        /// The stamp satisfies the required cost.
        case valid(value: Double)
    }

    static let publicKeyLength = 64
    static let randomHashLength = 10
    static let ratchetLength = 32
    static let signatureLength = 64

    /// Maximum number of characters of `displayName`.
    public static let maxDisplayNameLength = 64

    /// Hash of the announced destination (16 bytes).
    public let destinationHash: Data
    /// Public key of the identity (64 bytes): X25519 (32) then Ed25519 (32).
    public let publicKey: Data
    /// Hash of the destination name (10 bytes).
    public let nameHash: Data
    /// 5 random bytes followed by the emission time (10 bytes in total).
    public let randomHash: Data
    /// Ratchet public key (32 bytes), present when the context flag of the packet is set.
    public let ratchet: Data?
    /// Ed25519 signature (64 bytes).
    public let signature: Data
    /// Application data exactly as signed, including the destination stamp when present. May be empty.
    public let appData: Data
    /// Number of hops the announce has travelled.
    public let hops: Int
    /// Whether the signature matches the announced public key.
    public let signatureValid: Bool
    /// Whether the destination hash matches the name hash and the public key.
    public let destinationHashValid: Bool
    /// The complete packet as received.
    public let rawPacket: Data
    /// The destination stamp trailer found at the end of `appData`, if any,
    /// whatever its value.
    public let destinationStamp: DestinationStamp?
    /// The stamp cost this announce was judged against when it was parsed.
    public let requiredStampCost: Double
    /// How the destination stamp compares with `requiredStampCost`.
    public let stampStatus: StampStatus

    /// True when both the signature and the destination hash are valid.
    ///
    /// This says nothing about the stamp. A node that enforces stamps, which
    /// is the default from Reticulum 1.6, also requires `stampStatus` to be
    /// `valid`: see `isAccepted` and `isAcceptedByDefaultNode`.
    public var isValid: Bool {
        signatureValid && destinationHashValid
    }

    /// Value of the destination stamp as the reference computes it, or nil
    /// when the announce carries no well-formed stamp trailer.
    public var stampValue: Double? {
        destinationStamp?.value
    }

    /// The bytes the destination stamp is bound to: destination hash, public
    /// key, and name hash (`RNS.Destination.stamp_material`).
    public var stampMaterial: Data {
        destinationHash + publicKey + nameHash
    }

    /// True when the announce carries a stamp that satisfies `cost`
    /// (`RNS.Stamps.stamp_valid`).
    public func stampSatisfies(cost: Double) -> Bool {
        guard let destinationStamp else { return false }
        return Stamp.isValid(stamp: destinationStamp.stamp, cost: cost, material: stampMaterial)
    }

    /// True when a node that enforces stamps and requires `requiredStampCost`
    /// accepts this announce: the signature and the destination hash are valid
    /// and the stamp satisfies the cost.
    ///
    /// This reproduces the verdict of `RNS.Identity.validate_announce` with
    /// `STAMPS_ENFORCED` for a destination the node has not seen before. The
    /// reference also rejects announces of blackholed identities and announces
    /// whose public key differs from the one it remembers for the destination.
    public var isAccepted: Bool {
        guard case .valid = stampStatus else { return false }
        return isValid
    }

    /// True when a Reticulum 1.6.2 node with default settings accepts this
    /// announce: stamps enforced, with a required cost of `Stamp.defaultDestinationCost`.
    ///
    /// Nodes drop announces that fail this check and never rebroadcast them.
    public var isAcceptedByDefaultNode: Bool {
        isValid && stampSatisfies(cost: Stamp.defaultDestinationCost)
    }

    /// Hash of the announcing identity: SHA-256 of the public key, truncated to 16 bytes.
    public var identityHash: Data {
        RNSHash.truncated(publicKey)
    }

    /// Emission time claimed by the sender, read from the last 5 bytes of
    /// `randomHash` (big-endian seconds since the Unix epoch). Nil when zero.
    public var emittedAt: Date? {
        guard randomHash.count == Self.randomHashLength else { return nil }
        var seconds: UInt64 = 0
        for byte in randomHash.suffix(5) {
            seconds = seconds << 8 | UInt64(byte)
        }
        guard seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// The known aspect that matches `nameHash`, if any.
    public var aspect: KnownAspect? {
        KnownAspect(nameHash: nameHash)
    }

    /// Application data as the reference implementation hands it to applications.
    ///
    /// The stamp trailer is removed only when the stamp satisfies
    /// `requiredStampCost`, exactly as `RNS.Identity.validate_announce` does. A
    /// trailer whose stamp is too weak stays in place, because the reference
    /// then treats those bytes as application data.
    public var appDataWithoutStamp: Data {
        guard case .valid = stampStatus, appData.count >= DestinationStamp.length else { return appData }
        return Data(appData.prefix(appData.count - DestinationStamp.length))
    }

    /// Human readable name carried by the announce, for the aspects whose
    /// application data format is known.
    ///
    /// The name comes from the network and is sanitized: control characters,
    /// line separators, and bidirectional overrides are removed, and the length
    /// is capped at `maxDisplayNameLength` characters.
    public var displayName: String? {
        guard let aspect else { return nil }
        let payload = appDataWithoutStamp
        guard !payload.isEmpty else { return nil }
        let nameBytes: Data?
        switch aspect {
        case .lxmfDelivery:
            if Self.isMsgPackArray(payload) {
                nameBytes = (try? MsgPack.decode(payload))?.arrayValue?.first?.bytesValue
            } else {
                // Announce format used before LXMF 0.5.0: the name itself.
                nameBytes = payload
            }
        case .nomadNetworkNode:
            nameBytes = payload
        case .lxmfPropagation:
            guard let fields = (try? MsgPack.decode(payload))?.arrayValue, fields.count > 6 else { return nil }
            nameBytes = fields[6].mapValue(forIntKey: 1)?.bytesValue
        case .lxstTelephony:
            nameBytes = nil
        }
        guard let nameBytes, let name = String(data: nameBytes, encoding: .utf8) else { return nil }
        return Self.sanitize(name)
    }

    /// Stamp cost that the peer requires on LXMF messages, rounded up to an integer.
    /// Only LXMF delivery announces carry it.
    public var stampCost: Int? {
        guard let cost = stampCostValue, cost.isFinite, cost >= 0, cost <= 1_000_000 else { return nil }
        return Int(cost.rounded(.up))
    }

    /// Stamp cost that the peer requires on LXMF messages, possibly fractional.
    ///
    /// Follows `stamp_cost_from_app_data` of the reference implementation: the
    /// fourth element of the application data array when it is a number,
    /// otherwise the second element.
    public var stampCostValue: Double? {
        guard aspect == .lxmfDelivery else { return nil }
        let payload = appDataWithoutStamp
        guard Self.isMsgPackArray(payload),
              let fields = (try? MsgPack.decode(payload))?.arrayValue,
              fields.count >= 2 else { return nil }
        if fields.count > 3, let exact = fields[3].numberValue {
            return exact
        }
        return fields[1].numberValue
    }

    /// Parses an announce packet and checks its signature, its destination
    /// hash, and its stamp.
    ///
    /// - Parameters:
    ///   - packet: The packet to parse.
    ///   - requiredStampCost: The stamp cost to judge the announce against. It decides
    ///     `stampStatus`, `isAccepted`, and whether the stamp trailer is removed from the
    ///     application data. Defaults to the cost a Reticulum 1.6.2 node requires.
    public init(
        packet: Packet,
        requiredStampCost: Double = Stamp.defaultDestinationCost
    ) throws(ParseError) {
        guard packet.packetType == .announce else { throw .notAnAnnounce }
        let data = packet.data
        let nameHashLength = RNSHash.nameHashLength
        let ratchetLength = packet.contextFlag ? Self.ratchetLength : 0
        let fixedLength = Self.publicKeyLength + nameHashLength + Self.randomHashLength
            + ratchetLength + Self.signatureLength
        guard data.count >= fixedLength, packet.destinationHash.count == RNSHash.truncatedLength else {
            throw .tooShort
        }

        var offset = 0
        let publicKey = data.slice(offset, Self.publicKeyLength)
        offset += Self.publicKeyLength
        let nameHash = data.slice(offset, nameHashLength)
        offset += nameHashLength
        let randomHash = data.slice(offset, Self.randomHashLength)
        offset += Self.randomHashLength
        let ratchet: Data? = ratchetLength > 0 ? data.slice(offset, ratchetLength) : nil
        offset += ratchetLength
        let signature = data.slice(offset, Self.signatureLength)
        offset += Self.signatureLength
        let appData = data.suffix(from: offset)

        var signedData = Data(capacity: RNSHash.truncatedLength + data.count)
        signedData.append(packet.destinationHash)
        signedData.append(publicKey)
        signedData.append(nameHash)
        signedData.append(randomHash)
        if let ratchet {
            signedData.append(ratchet)
        }
        signedData.append(appData)

        // The second half of the public key is the Ed25519 signing key.
        let signingKeyBytes = publicKey.suffix(from: 32)
        if let signingKey = try? Curve25519.Signing.PublicKey(rawRepresentation: signingKeyBytes) {
            self.signatureValid = signingKey.isValidSignature(signature, for: signedData)
        } else {
            self.signatureValid = false
        }

        let expectedHash = RNSHash.truncated(nameHash + RNSHash.truncated(publicKey))
        self.destinationHashValid = expectedHash == packet.destinationHash

        self.destinationHash = packet.destinationHash
        self.publicKey = publicKey
        self.nameHash = nameHash
        self.randomHash = randomHash
        self.ratchet = ratchet
        self.signature = signature
        self.appData = appData
        self.hops = packet.hops
        self.rawPacket = packet.raw
        let material = packet.destinationHash + publicKey + nameHash
        self.requiredStampCost = requiredStampCost
        if let (destinationStamp, digest) = Self.parseDestinationStamp(appData: appData, material: material) {
            let valid = Stamp.Target(cost: requiredStampCost).accepts(digest: digest)
            self.destinationStamp = destinationStamp
            self.stampStatus = valid ? .valid(value: destinationStamp.value)
                : .insufficient(value: destinationStamp.value)
        } else {
            self.destinationStamp = nil
            self.stampStatus = .missing
        }
    }

    /// Recognizes the destination stamp trailer at the end of the application data.
    ///
    /// Mirrors the structural checks of `validate_announce` in the reference
    /// implementation: marker byte, reserved bit clear, and link cost within the cap.
    /// Returns the trailer together with the digest that carries the work of its stamp.
    private static func parseDestinationStamp(appData: Data, material: Data) -> (DestinationStamp, Data)? {
        guard appData.count >= DestinationStamp.length else { return nil }
        let trailer = [UInt8](appData.suffix(DestinationStamp.length))
        guard trailer.count == DestinationStamp.length, trailer[0] == DestinationStamp.marker else { return nil }
        let anchor = trailer[DestinationStamp.length - 1]
        let fraction = trailer[DestinationStamp.length - 2]
        guard anchor & 0x80 == 0 else { return nil }
        let linkCost = Double(anchor & 0x7F) + Double(fraction) / 256
        guard linkCost <= DestinationStamp.costCap else { return nil }
        let stamp = Data(trailer[2 ..< 2 + DestinationStamp.stampLength])
        let digest = Stamp.digest(material: material, stamp: stamp)
        let destinationStamp = DestinationStamp(
            flags: trailer[1],
            stamp: stamp,
            linkCost: linkCost,
            leadingZeroBits: leadingZeroBits(digest),
            value: Stamp.value(digest: digest) ?? 0
        )
        return (destinationStamp, digest)
    }

    /// Counts the zero bits before the first set bit.
    private static func leadingZeroBits(_ data: Data) -> Int {
        var count = 0
        for byte in data {
            if byte == 0 {
                count += 8
            } else {
                count += byte.leadingZeroBitCount
                break
            }
        }
        return count
    }

    /// True when the first byte marks a MessagePack array (fixarray or array 16),
    /// the test the reference implementation uses to tell the announce formats apart.
    private static func isMsgPackArray(_ data: Data) -> Bool {
        guard let first = data.first else { return false }
        return (0x90...0x9f).contains(first) || first == 0xdc
    }

    /// Removes characters that could disrupt a user interface and caps the length.
    /// Returns nil when nothing printable is left.
    static func sanitize(_ name: String) -> String? {
        // Bound the work on hostile input before looking at characters.
        let maxScalars = maxDisplayNameLength * 8
        var scalars = String.UnicodeScalarView()
        var kept = 0
        for scalar in name.unicodeScalars {
            if kept >= maxScalars { break }
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .surrogate, .unassigned:
                continue
            default:
                break
            }
            switch scalar.value {
            case 0x202A...0x202E, 0x2066...0x2069, 0x200E, 0x200F, 0x061C, 0xFEFF:
                // Bidirectional embeddings, overrides, isolates, marks, and the byte order mark.
                continue
            default:
                scalars.append(scalar)
                kept += 1
            }
        }
        let trimmed = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(trimmed.prefix(maxDisplayNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? nil : capped
    }
}
