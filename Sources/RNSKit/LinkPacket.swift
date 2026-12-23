// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation

/// Wire format of the packets that belong to a Reticulum link (`RNS/Link.py`, `RNS/Packet.py`).
///
/// Every packet on an established link is addressed to the link id, with the
/// destination type `link`. Everything in this type is pure: it builds and
/// reads bytes and never sends anything.
public enum LinkPacket {
    /// Packet context values of the reference (`RNS.Packet`).
    public enum Context {
        /// Generic data. On a link the payload is a token encrypted with the link key.
        public static let none: UInt8 = 0x00
        /// Part of a resource (`RNS.Packet.RESOURCE`).
        public static let resource: UInt8 = 0x01
        /// Resource advertisement (`RNS.Packet.RESOURCE_ADV`).
        public static let resourceAdvertisement: UInt8 = 0x02
        /// Resource part request (`RNS.Packet.RESOURCE_REQ`).
        public static let resourceRequest: UInt8 = 0x03
        /// Resource hashmap update (`RNS.Packet.RESOURCE_HMU`).
        public static let resourceHashmapUpdate: UInt8 = 0x04
        /// Resource proof (`RNS.Packet.RESOURCE_PRF`).
        public static let resourceProof: UInt8 = 0x05
        /// Resource cancelled by the initiator of the transfer (`RNS.Packet.RESOURCE_ICL`).
        public static let resourceInitiatorCancel: UInt8 = 0x06
        /// Resource rejected by the receiver (`RNS.Packet.RESOURCE_RCL`).
        public static let resourceReceiverCancel: UInt8 = 0x07
        /// Cache request (`RNS.Packet.CACHE_REQUEST`).
        public static let cacheRequest: UInt8 = 0x08
        /// Request (`RNS.Packet.REQUEST`).
        public static let request: UInt8 = 0x09
        /// Response to a request (`RNS.Packet.RESPONSE`).
        public static let response: UInt8 = 0x0A
        /// Channel data (`RNS.Packet.CHANNEL`).
        public static let channel: UInt8 = 0x0E
        /// Keepalive (`RNS.Packet.KEEPALIVE`). The payload is one clear byte.
        public static let keepalive: UInt8 = 0xFA
        /// Identification of the initiator (`RNS.Packet.LINKIDENTIFY`).
        public static let linkIdentify: UInt8 = 0xFB
        /// Link close (`RNS.Packet.LINKCLOSE`).
        public static let linkClose: UInt8 = 0xFC
        /// Link packet proof (`RNS.Packet.LINKPROOF`). The reference defines it but proves link packets with context `none`.
        public static let linkProof: UInt8 = 0xFD
        /// Round-trip time measurement sent by the initiator (`RNS.Packet.LRRTT`).
        public static let roundTripTime: UInt8 = 0xFE
        /// Link request proof (`RNS.Packet.LRPROOF`).
        public static let linkRequestProof: UInt8 = 0xFF
    }

    /// Payload of a keepalive sent by the initiator (`RNS.Link.send_keepalive`).
    public static let keepaliveRequest: UInt8 = 0xFF
    /// Payload of the keepalive the responder answers with (`RNS.Link.__receive`).
    public static let keepaliveResponse: UInt8 = 0xFE

    /// Flags byte of a HEADER_1, broadcast packet without the context flag (`RNS.Packet.get_packed_flags`).
    public static func flags(packetType: Packet.PacketType, destinationType: Packet.DestinationType) -> UInt8 {
        destinationType.rawValue << 2 | packetType.rawValue
    }

    /// Builds a HEADER_1 packet with zero hops, as `RNS.Packet.pack` does for
    /// every packet that a link endpoint sends.
    ///
    /// The packet goes back the way the link request came: a transport node
    /// forwards it by its link table, which is keyed by the link id, and
    /// expects the hop count it counted on the way in.
    ///
    /// - Parameters:
    ///   - destination: The 16-byte address: the link id for link packets.
    ///   - packetType: The packet type.
    ///   - destinationType: The destination type, `link` for link packets.
    ///   - context: The context byte, one of `Context`.
    ///   - payload: The payload exactly as it goes on the wire (already encrypted when it must be).
    public static func build(
        destination: Data,
        packetType: Packet.PacketType,
        destinationType: Packet.DestinationType = .link,
        context: UInt8,
        payload: Data
    ) -> Data {
        var raw = Data([flags(packetType: packetType, destinationType: destinationType), 0])
        raw.append(Data(destination))
        raw.append(context)
        raw.append(Data(payload))
        return raw
    }

    /// The part of a packet that its hash covers (`RNS.Packet.get_hashable_part`):
    /// the low four bits of the flags (destination type and packet type), then
    /// everything after the hop count and the transport id. Hops, header type,
    /// and transport id are left out, so the hash does not change in transit.
    public static func hashablePart(of packet: Packet) -> Data {
        let raw = packet.raw
        let skip = packet.headerType == .header2 ? 2 + RNSHash.truncatedLength : 2
        var part = Data([raw[raw.startIndex] & 0x0F])
        if raw.count > skip {
            part.append(raw.suffix(from: skip))
        }
        return part
    }

    /// Full SHA-256 hash of a packet (`RNS.Packet.get_hash`), the hash that proofs sign.
    public static func packetHash(of packet: Packet) -> Data {
        RNSHash.full(hashablePart(of: packet))
    }

    /// The 3 signalling bytes that carry the link MTU and mode (`RNS.Link.signalling_bytes`).
    ///
    /// The MTU fills the low 21 bits and the mode the top 3 bits of a 24-bit big-endian value.
    public static func signallingBytes(mtu: Int, mode: UInt8) -> Data {
        let value = UInt32(mtu & LinkRequest.mtuMask) + (UInt32((mode << 5) & LinkRequest.modeMask) << 16)
        return Data([UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    /// Reads an MTU from 3 signalling bytes (`RNS.Link.mtu_from_lr_packet`). Returns nil when they are not 3 bytes.
    public static func mtu(fromSignalling signalling: Data) -> Int? {
        let bytes = [UInt8](signalling)
        guard bytes.count == LinkRequest.signallingLength else { return nil }
        return ((Int(bytes[0]) << 16) + (Int(bytes[1]) << 8) + Int(bytes[2])) & LinkRequest.mtuMask
    }

    /// Reads a link mode from 3 signalling bytes (`RNS.Link.mode_from_lr_packet`). Returns nil when they are not 3 bytes.
    public static func mode(fromSignalling signalling: Data) -> UInt8? {
        let bytes = [UInt8](signalling)
        guard bytes.count == LinkRequest.signallingLength else { return nil }
        return (bytes[0] & LinkRequest.modeMask) >> 5
    }
}

/// A link request (LINKREQUEST packet) received for one of our destinations,
/// read the way `RNS.Link.validate_request` reads it.
///
/// Payload layout:
///
///     initiator X25519 public key (32) | initiator Ed25519 public key (32) | [signalling (3)]
///
/// Parsing only checks the layout. Whether the request is acceptable (its key
/// stamp and mode) is told by `stampSatisfies(cost:)` and `mode`.
public struct LinkRequest: Sendable, Equatable {
    public enum ParseError: Error, Equatable {
        /// The packet is not a LINKREQUEST packet for a SINGLE destination.
        case notALinkRequest
        /// The payload is neither 64 nor 67 bytes long. Carries its length.
        case invalidLength(Int)
    }

    /// Length in bytes of each of the two public keys.
    public static let keyLength = 32
    /// Length in bytes of the signalling bytes (`RNS.Link.LINK_MTU_SIZE`).
    public static let signallingLength = 3
    /// Bits of the signalling value that hold the MTU (`RNS.Link.MTU_BYTEMASK`).
    public static let mtuMask = 0x1FFFFF
    /// Bits of the first signalling byte that hold the mode (`RNS.Link.MODE_BYTEMASK`).
    public static let modeMask: UInt8 = 0xE0
    /// Link mode AES-256-CBC (`RNS.Link.MODE_AES256_CBC`), the only mode the reference enables.
    public static let modeAES256CBC: UInt8 = 0x01
    /// Default MTU of Reticulum (`RNS.Reticulum.MTU`).
    public static let defaultMTU = 500
    /// Largest MTU MagHop asks for or confirms: what the reference `TCPClientInterface` and
    /// `TCPServerInterface` use at their default bitrate of 10 Mbit/s
    /// (`RNS.Interfaces.Interface.optimise_mtu`). A peer may signal up to `mtuMask` (2 MiB);
    /// this bounds the packets and the receive buffers whatever it signals. A round of
    /// `ResourceTransfer.maximumWindowFast` parts then holds at most about 1.2 MB.
    public static let maximumMTU = 16384
    /// Smallest MTU accepted from a peer, the minimum the reference documents for
    /// `RNS.Reticulum.MTU`. Far below it a segment would need hundreds of thousands of parts.
    public static let minimumMTU = 219

    /// Hash of the destination the request is for.
    public let destinationHash: Data
    /// Ephemeral X25519 public key of the initiator. It is also the key stamp.
    public let encryptionPublicKey: Data
    /// Ed25519 public key of the initiator for this link (not its identity key).
    public let signingPublicKey: Data
    /// The signalling bytes, or nil when the request carries none.
    public let signalling: Data?
    /// Link id: truncated hash of the packet without the signalling bytes (`RNS.Link.link_id_from_lr_packet`).
    public let linkID: Data
    /// Full hash of the request packet.
    public let packetHash: Data
    /// Hop count of the packet as received.
    public let hops: Int

    /// Reads a link request from a parsed packet.
    ///
    /// - Throws: `ParseError` when the packet is not a link request or its payload has the wrong length.
    public init(packet: Packet) throws(ParseError) {
        guard packet.packetType == .linkRequest, packet.destinationType == .single else { throw .notALinkRequest }
        let data = packet.data
        let keys = 2 * Self.keyLength
        guard data.count == keys || data.count == keys + Self.signallingLength else {
            throw .invalidLength(data.count)
        }
        destinationHash = packet.destinationHash
        encryptionPublicKey = data.slice(0, Self.keyLength)
        signingPublicKey = data.slice(Self.keyLength, Self.keyLength)
        signalling = data.count > keys ? data.slice(keys, Self.signallingLength) : nil
        linkID = Self.linkID(of: packet)
        packetHash = LinkPacket.packetHash(of: packet)
        hops = packet.hops
    }

    /// Link id of a link request packet (`RNS.Link.link_id_from_lr_packet`): the
    /// truncated hash of the hashable part, without the bytes that follow the
    /// two public keys. Transport nodes may rewrite the signalling bytes, so
    /// they are left out.
    public static func linkID(of packet: Packet) -> Data {
        var part = LinkPacket.hashablePart(of: packet)
        let extra = packet.data.count - 2 * keyLength
        if extra > 0 {
            part = Data(part.prefix(part.count - extra))
        }
        return RNSHash.truncated(part)
    }

    /// MTU asked for by the initiator, or nil when the request carries no signalling.
    /// A zero MTU counts as no MTU, as in the reference.
    public var requestedMTU: Int? {
        guard let signalling, let mtu = LinkPacket.mtu(fromSignalling: signalling), mtu > 0 else { return nil }
        return mtu
    }

    /// Link mode asked for by the initiator. AES-256-CBC when the request carries no signalling.
    public var mode: UInt8 {
        signalling.flatMap(LinkPacket.mode(fromSignalling:)) ?? Self.modeAES256CBC
    }

    /// The bytes the key stamp is bound to: destination hash and the initiator's Ed25519 key.
    public var stampMaterial: Data {
        destinationHash + signingPublicKey
    }

    /// Value of the key stamp (`RNS.Stamps.stamp_value(destination_hash | sig_pub, x25519_pub)`).
    ///
    /// The initiator searches for an ephemeral X25519 key such that
    /// SHA-256(destination hash | Ed25519 key | X25519 key) is small enough
    /// (`RNS.Stamps.generate_stamped_key`), so the key itself is the stamp.
    public var stampValue: Double {
        Stamp.value(material: stampMaterial, stamp: encryptionPublicKey)
    }

    /// True when the key stamp meets `cost`, the link cost the destination announced (`RNS.Stamps.stamp_valid`).
    public func stampSatisfies(cost: Double) -> Bool {
        Stamp.isValid(stamp: encryptionPublicKey, cost: cost, material: stampMaterial)
    }
}

/// Key agreement and the link request proof of the destination side of a link.
public enum LinkHandshake {
    public enum Error: Swift.Error, Equatable {
        /// The initiator's X25519 key is not usable, or the agreement gives no secret.
        case invalidPeerKey
        /// The mode is not AES-256-CBC, the only mode the reference enables.
        case unsupportedMode(UInt8)
        /// Signing failed.
        case signingFailed
    }

    /// Length in bytes of the derived link key in AES-256-CBC mode: 32 for HMAC, 32 for AES.
    public static let derivedKeyLength = 64

    /// The raw X25519 shared secret between our ephemeral key and the initiator's key.
    public static func sharedSecret(
        ephemeralKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Data
    ) throws(Error) -> Data {
        guard let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(peerPublicKey)),
              let secret = try? ephemeralKey.sharedSecretFromKeyAgreement(with: peer) else {
            throw .invalidPeerKey
        }
        return secret.withUnsafeBytes { Data($0) }
    }

    /// Derives the link key as `RNS.Link.handshake` does: HKDF-SHA256 of the
    /// X25519 shared secret, with the link id as salt, no context, and 64
    /// bytes of output (AES-256-CBC mode). The result is the key of the
    /// link's `Token`: HMAC key first, AES key second.
    public static func deriveKey(sharedSecret: Data, linkID: Data) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(sharedSecret)),
            salt: Data(linkID),
            info: Data(),
            outputByteCount: derivedKeyLength
        )
        return key.withUnsafeBytes { Data($0) }
    }

    /// The data the link request proof signs (`RNS.Link.prove`):
    /// link id | our ephemeral X25519 key | our identity's Ed25519 key | signalling.
    public static func proofSignedData(linkID: Data, ephemeralPublicKey: Data, identity: Identity, signalling: Data) -> Data {
        Data(linkID) + Data(ephemeralPublicKey) + Data(identity.publicKey.suffix(32)) + Data(signalling)
    }

    /// Builds the link request proof packet (`RNS.Link.prove`): a PROOF packet
    /// with context LRPROOF, addressed to the link id, carrying
    ///
    ///     signature (64) | our ephemeral X25519 key (32) | signalling (3)
    ///
    /// The signature is made with the Ed25519 key of the destination's
    /// identity, so the initiator and every transport node on the way can
    /// check it against the announced public key.
    ///
    /// - Parameters:
    ///   - linkID: The link id.
    ///   - ephemeralPublicKey: Our ephemeral X25519 public key for this link.
    ///   - identity: The identity of the destination.
    ///   - mtu: The MTU confirmed to the initiator.
    ///   - mode: The link mode.
    /// - Returns: The raw packet.
    public static func proofPacket(
        linkID: Data,
        ephemeralPublicKey: Data,
        identity: Identity,
        mtu: Int,
        mode: UInt8 = LinkRequest.modeAES256CBC
    ) throws(Error) -> Data {
        guard mode == LinkRequest.modeAES256CBC else { throw .unsupportedMode(mode) }
        let signalling = LinkPacket.signallingBytes(mtu: mtu, mode: mode)
        let signed = proofSignedData(linkID: linkID, ephemeralPublicKey: ephemeralPublicKey, identity: identity, signalling: signalling)
        guard let signature = try? identity.sign(signed) else { throw .signingFailed }
        return LinkPacket.build(
            destination: linkID,
            packetType: .proof,
            context: LinkPacket.Context.linkRequestProof,
            payload: signature + Data(ephemeralPublicKey) + signalling
        )
    }

    /// Builds the proof of a received link packet (`RNS.Link.prove_packet`): a
    /// PROOF packet addressed to the link id, context `none`, not encrypted,
    /// carrying the full packet hash followed by its Ed25519 signature made
    /// with the destination's identity key. The reference always sends this
    /// explicit form on links.
    public static func packetProof(linkID: Data, packetHash: Data, identity: Identity) throws(Error) -> Data {
        guard let signature = try? identity.sign(packetHash) else { throw .signingFailed }
        return LinkPacket.build(
            destination: linkID,
            packetType: .proof,
            context: LinkPacket.Context.none,
            payload: Data(packetHash) + signature
        )
    }
}
