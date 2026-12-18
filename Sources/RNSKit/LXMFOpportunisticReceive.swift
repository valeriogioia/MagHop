// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The receiving side of opportunistic LXMF delivery: one encrypted DATA
/// packet addressed to our `lxmf.delivery` destination, no link.
///
/// The reference handles such a packet in three steps:
///
/// 1. `RNS.Transport.inbound` hands the packet to the destination whose hash
///    and type match, and `RNS.Destination.receive` decrypts it with
///    `RNS.Identity.decrypt` (ratchets first, then the identity key). A packet
///    that does not decrypt is dropped without a proof.
/// 2. `LXMF.LXMRouter.delivery_packet` proves the packet first, with
///    `RNS.Packet.prove`, then puts the destination hash back in front of the
///    plaintext (the sender left it out, because the packet header carries it)
///    and unpacks the LXMF message.
/// 3. `RNS.Identity.prove` signs the packet hash and sends the proof as a
///    PROOF packet to the truncated packet hash, HEADER_1, SINGLE, context
///    `none`. With the default `use_implicit_proof` the data is the 64-byte
///    signature alone (implicit proof); otherwise it is the packet hash
///    followed by the signature (explicit proof).
///
/// Nothing here does I/O. Every byte of the packet is untrusted: lengths are
/// checked before anything is read, and malformed input gives an error.
public enum LXMFOpportunisticReceive {
    /// Why a packet was not opened.
    public enum Failure: Error, Sendable, Equatable {
        /// The packet is not a DATA packet with context `none` for a SINGLE destination.
        case notOpportunisticData
        /// The packet is addressed to another destination.
        case otherDestination
        /// The packet carries a transport ID: it is meant for a transport node,
        /// not for an endpoint (`RNS.Transport.packet_filter`).
        case addressedToTransport
        /// No key opens the token: it is malformed, made for another identity,
        /// or made for a ratchet we do not hold. The reference sends no proof.
        case decryptionFailed
    }

    /// An opened packet.
    public struct Opened: Sendable, Equatable {
        /// The decrypted data: the packed LXMF message without its destination hash.
        public let plaintext: Data
        /// The LXMF data as `LXMRouter.delivery_packet` rebuilds it: our
        /// destination hash followed by `plaintext`. Unpack it with `LXMFMessage.unpack`.
        public let lxmfData: Data
        /// Hash of the packet (`RNS.Packet.get_hash`): what the proof signs.
        public let packetHash: Data
    }

    /// Decrypts an opportunistic LXMF packet addressed to the `lxmf.delivery`
    /// destination of `identity`.
    ///
    /// - Parameters:
    ///   - packet: The received packet.
    ///   - identity: Our identity, which owns the destination.
    ///   - ratchetPrivateKeys: Private keys of the ratchets we announced, newest
    ///     first. Empty when we announce no ratchets.
    ///   - enforceRatchets: When true, a packet encrypted to the identity key is refused.
    /// - Returns: The decrypted data, or why the packet was not opened.
    public static func open(
        _ packet: Packet,
        identity: Identity,
        ratchetPrivateKeys: [Data] = [],
        enforceRatchets: Bool = false
    ) -> Result<Opened, Failure> {
        guard packet.packetType == .data, packet.destinationType == .single,
              packet.context == LinkPacket.Context.none else {
            return .failure(.notOpportunisticData)
        }
        let destinationHash = identity.destinationHash(for: .lxmfDelivery)
        guard packet.destinationHash == destinationHash else { return .failure(.otherDestination) }
        guard packet.transportID == nil else { return .failure(.addressedToTransport) }
        guard let plaintext = IdentityEncryption.decrypt(
            packet.data, identity: identity, ratchetPrivateKeys: ratchetPrivateKeys, enforceRatchets: enforceRatchets
        ) else {
            return .failure(.decryptionFailed)
        }
        return .success(Opened(
            plaintext: plaintext,
            lxmfData: destinationHash + plaintext,
            packetHash: packet.packetHash
        ))
    }
}

extension PacketProof {
    /// Builds the proof of a packet received by a SINGLE destination, as
    /// `RNS.Identity.prove` sends it: a HEADER_1 PROOF packet with zero hops,
    /// addressed to the truncated packet hash, destination type SINGLE,
    /// context `none`, not encrypted.
    ///
    /// The transport node that forwarded the packet routes the proof back by
    /// its reverse table, which is keyed by that truncated hash.
    ///
    /// - Parameters:
    ///   - packetHash: The full 32-byte hash of the proved packet.
    ///   - identity: The identity of the destination; it signs the hash.
    ///   - implicit: True for the implicit form (the signature alone, the
    ///     default of the reference), false for the explicit form (the hash, then the signature).
    /// - Returns: The raw proof packet, or nil when the hash is not 32 bytes or signing fails.
    public static func packet(provingPacketHash packetHash: Data, identity: Identity, implicit: Bool = true) -> Data? {
        let hash = Data(packetHash)
        guard hash.count == 32, let signature = try? identity.sign(hash) else { return nil }
        return LinkPacket.build(
            destination: Data(hash.prefix(RNSHash.truncatedLength)),
            packetType: .proof,
            destinationType: .single,
            context: LinkPacket.Context.none,
            payload: implicit ? signature : hash + signature
        )
    }
}
