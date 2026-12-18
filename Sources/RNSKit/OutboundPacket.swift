// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

extension Packet {
    public enum BuildError: Error, Equatable {
        /// A hash is not 16 bytes long.
        case invalidHash
        /// The packet would be longer than the Reticulum MTU. Carries the length it would have.
        case tooLarge(Int)
    }

    /// The Reticulum MTU: the longest packet, in bytes.
    public static let mtu = 500

    /// Builds a DATA packet whose payload is already encrypted (or plain, for
    /// PLAIN destinations), the way `RNS.Packet.pack` and `RNS.Transport.outbound` do.
    ///
    /// When `nextHop` is nil the packet is HEADER_1, broadcast: what the
    /// reference sends when the destination is one hop away or the path is
    /// unknown. When `nextHop` is a transport ID the packet is HEADER_2 in
    /// transport mode, addressed to that transport node: what the reference
    /// sends when its path table says the destination is more than one hop away.
    /// The hop count is zero either way.
    ///
    /// - Parameters:
    ///   - destinationHash: The 16-byte destination hash.
    ///   - destinationType: The destination type written into the flags.
    ///   - context: The packet context. `0` (`RNS.Packet.NONE`) for ordinary data.
    ///   - payload: The bytes after the header.
    ///   - nextHop: The 16-byte transport ID of the next hop, or nil.
    /// - Returns: The raw packet.
    public static func data(
        destinationHash: Data,
        destinationType: DestinationType = .single,
        context: UInt8 = 0,
        payload: Data,
        nextHop: Data? = nil
    ) throws -> Data {
        guard destinationHash.count == RNSHash.truncatedLength else { throw BuildError.invalidHash }
        let typeBits = (destinationType.rawValue << 2) | PacketType.data.rawValue
        var raw: Data
        if let nextHop {
            guard nextHop.count == RNSHash.truncatedLength else { throw BuildError.invalidHash }
            // HEADER_2 (bit 6) and transport type TRANSPORT (bit 4).
            raw = Data([0x40 | 0x10 | typeBits, 0x00])
            raw.append(nextHop)
        } else {
            raw = Data([typeBits, 0x00])
        }
        raw.append(destinationHash)
        raw.append(context)
        raw.append(payload)
        guard raw.count <= mtu else { throw BuildError.tooLarge(raw.count) }
        return raw
    }

    /// The bytes the packet hash covers (`RNS.Packet.get_hashable_part`): the
    /// low four bits of the flags, then everything after the hop count and the
    /// transport ID. The hash is therefore the same in both header forms and at every hop.
    public var hashablePart: Data {
        let skip = headerType == .header2 ? 2 + RNSHash.truncatedLength : 2
        return Data([raw[raw.startIndex] & 0x0F]) + raw.dropFirst(skip)
    }

    /// The packet hash: SHA-256 of `hashablePart` (`RNS.Packet.get_hash`).
    public var packetHash: Data {
        RNSHash.full(hashablePart)
    }

    /// The first 16 bytes of the packet hash: the destination a proof of this packet is addressed to.
    public var truncatedPacketHash: Data {
        Data(packetHash.prefix(RNSHash.truncatedLength))
    }
}

/// Proofs of delivery, as `RNS.PacketReceipt.validate_proof` checks them.
///
/// The recipient of a packet proves it with a PROOF packet addressed to the
/// truncated hash of the proved packet. The data is either the Ed25519
/// signature of the packet hash (implicit proof, 64 bytes, the default of the
/// reference) or the packet hash followed by that signature (explicit proof, 96 bytes).
public enum PacketProof {
    public enum Verdict: Sendable, Equatable {
        /// An implicit proof signed by the expected identity.
        case validImplicit
        /// An explicit proof signed by the expected identity.
        case validExplicit
        /// A proof for this packet whose signature does not verify.
        case invalidSignature
        /// Not a proof of this packet: another packet type, destination, or proved hash.
        case notForThisPacket
        /// A proof for this packet whose length is neither 64 nor 96 bytes.
        case malformed
    }

    /// Length in bytes of an implicit proof.
    public static let implicitLength = 64
    /// Length in bytes of an explicit proof.
    public static let explicitLength = 32 + 64

    /// Checks whether `proof` proves delivery of the packet with hash `packetHash`,
    /// signed by the identity with the 64-byte `signerPublicKey`.
    ///
    /// The proof comes from the network: nothing is assumed about its length or contents.
    public static func validate(_ proof: Packet, packetHash: Data, signerPublicKey: Data) -> Verdict {
        guard proof.packetType == .proof, packetHash.count == 32,
              proof.destinationHash == packetHash.prefix(RNSHash.truncatedLength) else {
            return .notForThisPacket
        }
        let data = proof.data
        let signature: Data
        let verdict: Verdict
        switch data.count {
        case implicitLength:
            signature = Data(data)
            verdict = .validImplicit
        case explicitLength:
            guard Data(data.prefix(32)) == packetHash else { return .notForThisPacket }
            signature = Data(data.suffix(64))
            verdict = .validExplicit
        default:
            return .malformed
        }
        guard signerPublicKey.count == Identity.keyLength,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: Data(signerPublicKey.suffix(32))),
              key.isValidSignature(signature, for: packetHash) else {
            return .invalidSignature
        }
        return verdict
    }
}
