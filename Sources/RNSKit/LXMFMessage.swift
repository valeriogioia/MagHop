// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// An LXMF message, packed and signed as `LXMF.LXMessage.pack` does it (LXMF 1.3.2).
///
/// Wire layout of a packed message:
///
///     destination hash (16) | source hash (16) | signature (64) | msgpack payload
///
/// The payload is the MessagePack array `[timestamp, title, content, fields]`,
/// with the timestamp as a double, title and content as binary, and fields as
/// a map. A stamp, when the recipient requires one, is appended as a fifth
/// element. The message hash (also the message ID) is SHA-256 of
/// `destination hash | source hash | payload without the stamp`. The Ed25519
/// signature covers those same bytes followed by the message hash.
///
/// For opportunistic delivery the destination hash is left out of the
/// encrypted data, because the packet header already carries it.
public struct LXMFMessage: Sendable, Equatable {
    public enum PackError: Error, Equatable {
        /// A hash is not 16 bytes long.
        case invalidHash
        /// The timestamp is not finite.
        case invalidTimestamp
        /// The stamp is not `stampLength` bytes long.
        case invalidStamp
        /// The signing identity does not own the source hash.
        case wrongSigner
        /// The content is too large for one opportunistic packet. Carries its size,
        /// counted as LXMF counts it.
        case tooLargeForOpportunistic(Int)
    }

    public enum UnpackError: Error, Equatable {
        /// The bytes are shorter than the fixed fields.
        case tooShort
        /// The payload is not a MessagePack array of four or five elements of the expected types.
        case invalidPayload
    }

    /// Length in bytes of the destination and source hashes.
    public static let hashLength = RNSHash.truncatedLength
    /// Length in bytes of the Ed25519 signature.
    public static let signatureLength = 64
    /// Length in bytes of a message stamp (`LXMF.LXStamper.STAMP_SIZE`).
    public static let stampLength = 32
    /// Largest content that fits one opportunistic packet
    /// (`LXMessage.ENCRYPTED_PACKET_MAX_CONTENT` with default Reticulum parameters).
    /// Content size is the packed payload minus 16 bytes, as LXMF counts it.
    public static let opportunisticMaxContent = 287

    /// Hash of the `lxmf.delivery` destination of the recipient.
    public let destinationHash: Data
    /// Hash of the `lxmf.delivery` destination of the sender.
    public let sourceHash: Data
    /// Seconds since the Unix epoch, as a double.
    public let timestamp: Double
    /// Title bytes (UTF-8 text for text messages).
    public let title: Data
    /// Content bytes (UTF-8 text for text messages).
    public let content: Data
    /// The fields map. Empty for a plain text message.
    public let fields: [MsgPackPair]

    /// Creates a message. Nothing is checked until it is packed.
    public init(
        destinationHash: Data,
        sourceHash: Data,
        timestamp: Double = Date().timeIntervalSince1970,
        title: String = "",
        content: String,
        fields: [MsgPackPair] = []
    ) {
        self.destinationHash = Data(destinationHash)
        self.sourceHash = Data(sourceHash)
        self.timestamp = timestamp
        self.title = Data(title.utf8)
        self.content = Data(content.utf8)
        self.fields = fields
    }

    /// The MessagePack payload without a stamp: `[timestamp, title, content, fields]`.
    public func packedPayload() throws -> Data {
        guard timestamp.isFinite else { throw PackError.invalidTimestamp }
        return try MsgPack.encode(payloadValue(stamp: nil))
    }

    /// The bytes the message hash covers: destination hash, source hash, and the payload without a stamp.
    public func hashedPart() throws -> Data {
        guard destinationHash.count == Self.hashLength, sourceHash.count == Self.hashLength else {
            throw PackError.invalidHash
        }
        return destinationHash + sourceHash + (try packedPayload())
    }

    /// The message hash, also the message ID: SHA-256 of `hashedPart()`.
    public func hash() throws -> Data {
        RNSHash.full(try hashedPart())
    }

    /// A packed and signed message.
    public struct Packed: Sendable, Equatable {
        /// The complete packed message (`LXMessage.packed`).
        public let bytes: Data
        /// The message hash.
        public let hash: Data
        /// The Ed25519 signature.
        public let signature: Data
        /// The stamp included in the payload, if any.
        public let stamp: Data?

        /// The data that opportunistic delivery encrypts: the packed message without the destination hash.
        public var opportunisticPayload: Data {
            Data(bytes.dropFirst(LXMFMessage.hashLength))
        }
    }

    /// Packs and signs the message.
    ///
    /// - Parameters:
    ///   - signer: The identity of the sender. Its `lxmf.delivery` destination hash must be `sourceHash`.
    ///   - stamp: A stamp for the recipient's stamp cost, from `generateStamp`, or nil when none is required.
    public func pack(signer: Identity, stamp: Data? = nil) throws -> Packed {
        guard signer.destinationHash(for: .lxmfDelivery) == sourceHash else { throw PackError.wrongSigner }
        if let stamp, stamp.count != Self.stampLength { throw PackError.invalidStamp }
        let hashedPart = try hashedPart()
        let hash = RNSHash.full(hashedPart)
        let signature = try signer.sign(hashedPart + hash)
        let payload = try MsgPack.encode(payloadValue(stamp: stamp.map { Data($0) }))
        return Packed(
            bytes: destinationHash + sourceHash + signature + payload,
            hash: hash,
            signature: signature,
            stamp: stamp.map { Data($0) }
        )
    }

    /// Checks that the message fits one opportunistic packet, as `LXMessage.pack` does
    /// before it falls back to link delivery.
    public func checkOpportunisticSize(stamp: Data? = nil) throws {
        let payload = try MsgPack.encode(payloadValue(stamp: stamp))
        let contentSize = payload.count - 16
        guard contentSize <= Self.opportunisticMaxContent else { throw PackError.tooLargeForOpportunistic(contentSize) }
    }

    /// Generates a message stamp of at least `cost` for a message ID, as
    /// `LXMF.LXStamper.generate_stamp` does with the default expand rounds
    /// (zero): the workblock is the message ID itself and the stamp is 32 bytes.
    public static func generateStamp(messageID: Data, cost: Double) async throws -> Stamp.SearchResult {
        try await Stamp.generate(material: Data(messageID), cost: cost, length: stampLength)
    }

    /// Value of a message stamp for a message ID (`RNS.Stamps.stamp_value` over the non-expanded workblock).
    public static func stampValue(messageID: Data, stamp: Data) -> Double {
        Stamp.value(material: Data(messageID), stamp: Data(stamp))
    }

    /// The payload array, with the stamp as a fifth element when given.
    private func payloadValue(stamp: Data?) -> MsgPackValue {
        var items: [MsgPackValue] = [.double(timestamp), .binary(title), .binary(content), .map(fields)]
        if let stamp {
            items.append(.binary(stamp))
        }
        return .array(items)
    }

    /// A packed message read back from bytes, as `LXMessage.unpack_from_bytes` reads it.
    public struct Unpacked: Sendable, Equatable {
        public let destinationHash: Data
        public let sourceHash: Data
        public let signature: Data
        public let timestamp: Double
        public let title: Data
        public let content: Data
        public let fields: MsgPackValue
        public let stamp: Data?
        /// The message hash, computed over the payload without the stamp.
        public let hash: Data
        /// The bytes the signature covers.
        public let signedPart: Data

        /// Whether the signature verifies with the 64-byte public key of the sender.
        public func signatureValid(senderPublicKey: Data) -> Bool {
            guard senderPublicKey.count == Identity.keyLength,
                  let key = try? Curve25519.Signing.PublicKey(rawRepresentation: Data(senderPublicKey.suffix(32))) else {
                return false
            }
            return key.isValidSignature(signature, for: signedPart)
        }
    }

    /// Reads a packed message. The bytes are untrusted: every length and type is checked.
    public static func unpack(_ bytes: Data) throws -> Unpacked {
        let data = Data(bytes)
        let fixed = 2 * hashLength + signatureLength
        guard data.count > fixed else { throw UnpackError.tooShort }
        let destinationHash = Data(data.prefix(hashLength))
        let sourceHash = Data(data.dropFirst(hashLength).prefix(hashLength))
        let signature = Data(data.dropFirst(2 * hashLength).prefix(signatureLength))
        let payloadBytes = Data(data.dropFirst(fixed))
        guard let items = (try? MsgPack.decode(payloadBytes))?.arrayValue, items.count == 4 || items.count == 5,
              let timestamp = items[0].numberValue, let title = items[1].bytesValue, let content = items[2].bytesValue else {
            throw UnpackError.invalidPayload
        }
        var stamp: Data?
        var hashedPayload = payloadBytes
        if items.count == 5 {
            stamp = items[4].bytesValue
            // The reference hashes the payload re-packed without the stamp.
            guard let repacked = try? MsgPack.encode(.array(Array(items.prefix(4)))) else { throw UnpackError.invalidPayload }
            hashedPayload = repacked
        }
        let hashedPart = destinationHash + sourceHash + hashedPayload
        let hash = RNSHash.full(hashedPart)
        return Unpacked(
            destinationHash: destinationHash,
            sourceHash: sourceHash,
            signature: signature,
            timestamp: timestamp,
            title: title,
            content: content,
            fields: items[3],
            stamp: stamp,
            hash: hash,
            signedPart: hashedPart + hash
        )
    }
}
