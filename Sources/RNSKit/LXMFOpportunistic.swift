// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What a sender needs to know about an LXMF recipient, taken from an
/// `lxmf.delivery` announce received from the network.
public struct LXMFRecipient: Sendable, Equatable {
    public enum Error: Swift.Error, Equatable {
        /// The packet is not an announce of an `lxmf.delivery` destination.
        case notAnLXMFDeliveryAnnounce
        /// The signature or the destination hash of the announce does not verify.
        case invalidAnnounce
    }

    /// Hash of the `lxmf.delivery` destination.
    public let destinationHash: Data
    /// The 64-byte public key of the recipient identity.
    public let publicKey: Data
    /// The ratchet public key of the announce, if it carried one. The
    /// reference encrypts to the most recent ratchet when there is one.
    public let ratchet: Data?
    /// Stamp cost the recipient requires on messages (`stamp_cost_from_app_data`), or nil.
    public let stampCost: Double?
    /// Display name from the announce, sanitized.
    public let displayName: String?
    /// Hops to the destination as the reference stores them in its path
    /// table: the hop field of the received announce plus one.
    public let pathHops: Int
    /// The node the announce was received from (`received_from` in the
    /// reference): the transport ID of a HEADER_2 announce, otherwise the
    /// destination hash itself.
    public let receivedFrom: Data

    /// Creates a recipient from known values, for example ones stored from an earlier announce.
    public init(
        destinationHash: Data,
        publicKey: Data,
        ratchet: Data?,
        stampCost: Double?,
        displayName: String?,
        pathHops: Int,
        receivedFrom: Data
    ) {
        self.destinationHash = Data(destinationHash)
        self.publicKey = Data(publicKey)
        self.ratchet = ratchet.map { Data($0) }
        self.stampCost = stampCost
        self.displayName = displayName
        self.pathHops = pathHops
        self.receivedFrom = Data(receivedFrom)
    }

    /// Reads the recipient from a received announce. The announce must be
    /// valid; its stamp is not judged here, since the node already did.
    public init(announcePacket packet: Packet) throws {
        guard packet.packetType == .announce, let announce = try? Announce(packet: packet),
              announce.aspect == .lxmfDelivery else {
            throw Error.notAnLXMFDeliveryAnnounce
        }
        guard announce.isValid else { throw Error.invalidAnnounce }
        destinationHash = announce.destinationHash
        publicKey = announce.publicKey
        ratchet = announce.ratchet
        stampCost = announce.stampCostValue
        displayName = announce.displayName
        pathHops = packet.hops + 1
        receivedFrom = packet.transportID ?? packet.destinationHash
    }

    /// The transport ID to address packets to, or nil to send them as
    /// HEADER_1 broadcasts. Like `RNS.Transport.outbound` for a client that is
    /// not behind a shared instance: a transport header is added only when the
    /// destination is more than one hop away.
    public var nextHop: Data? {
        pathHops > 1 ? receivedFrom : nil
    }
}

/// One LXMF message sent by opportunistic delivery: a single encrypted DATA
/// packet to the `lxmf.delivery` destination of the recipient, no link.
public struct LXMFOpportunisticDelivery: Sendable, Equatable {
    /// The message as it was packed.
    public let message: LXMFMessage
    /// The packed and signed message.
    public let packed: LXMFMessage.Packed
    /// The raw packet, ready for `TCPClientInterface.send(packet:)`.
    public let packet: Data
    /// The packet hash that the delivery proof must sign.
    public let packetHash: Data
    /// Identifier of the ratchet the message was encrypted to, or nil when it
    /// was encrypted to the identity key.
    public let ratchetID: Data?

    /// Packs, signs, and encrypts a message for opportunistic delivery.
    ///
    /// - Parameters:
    ///   - message: The message. Its destination must be the recipient and its
    ///     source the `lxmf.delivery` destination of `signer`.
    ///   - signer: The identity of the sender.
    ///   - recipient: The recipient, from its announce.
    ///   - stamp: A message stamp when the recipient requires one.
    public static func build(
        message: LXMFMessage,
        signer: Identity,
        recipient: LXMFRecipient,
        stamp: Data? = nil
    ) throws -> LXMFOpportunisticDelivery {
        guard message.destinationHash == recipient.destinationHash else { throw LXMFMessage.PackError.invalidHash }
        try message.checkOpportunisticSize(stamp: stamp)
        let packed = try message.pack(signer: signer, stamp: stamp)
        let token = try IdentityEncryption.encrypt(
            packed.opportunisticPayload, recipientPublicKey: recipient.publicKey, ratchet: recipient.ratchet
        )
        let raw = try Packet.data(destinationHash: recipient.destinationHash, payload: token, nextHop: recipient.nextHop)
        let parsed = try Packet(raw: raw)
        return LXMFOpportunisticDelivery(
            message: message,
            packed: packed,
            packet: raw,
            packetHash: parsed.packetHash,
            ratchetID: recipient.ratchet.map(IdentityEncryption.ratchetID)
        )
    }
}
