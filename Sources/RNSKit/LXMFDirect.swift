// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One LXMF message sent by direct delivery: over a link to the recipient's
/// `lxmf.delivery` destination (`LXMessage.DIRECT`).
///
/// The packed message (destination hash included) goes in one link packet
/// when it fits the link MDU (`LXMessage.LINK_PACKET_MAX_CONTENT`), and is
/// delivered when the recipient proves that packet. A larger message goes as
/// a resource and is delivered when the recipient proves the resource; a
/// recipient that refuses the resource rejects the message
/// (`LXMessage.REJECTED`). Any other failure leaves the message to be sent
/// again, as LXMF does after tearing the link down.
public struct LXMFDirectTransfer: Sendable, Equatable {
    /// How the message travels (`LXMessage.representation`).
    public enum Representation: Sendable, Equatable {
        /// One link packet.
        case packet
        /// A resource.
        case resource
    }

    /// The outcome of a delivery.
    public enum Outcome: Sendable, Equatable {
        /// The recipient proved the packet or the resource.
        case delivered
        /// The recipient refused the resource (RESOURCE_RCL). LXMF does not send it again.
        case rejected
        /// The proof did not arrive in time or the transfer failed. LXMF closes the link and tries again.
        case failed(String)
    }

    /// Hash of the message.
    public let messageHash: Data
    /// How the message travels.
    public let representation: Representation
    /// The packet hash (for a packet) or the resource hash (for a resource) that the link events name.
    public let transferID: Data
    /// The link it travels on.
    public let linkID: Data

    /// How a packed message travels over a link with the given MDU: as one
    /// packet when it fits, otherwise as a resource. With the default MTU this
    /// is LXMF's rule of at most 319 bytes of content in one packet.
    public static func representation(of packed: LXMFMessage.Packed, linkMDU: Int = LinkPacket.mdu(mtu: LinkRequest.defaultMTU)) -> Representation {
        representation(packedLength: packed.bytes.count, linkMDU: linkMDU)
    }

    /// How a packed message of the given length travels over a link with the given MDU.
    public static func representation(packedLength: Int, linkMDU: Int = LinkPacket.mdu(mtu: LinkRequest.defaultMTU)) -> Representation {
        packedLength <= linkMDU ? .packet : .resource
    }

    /// Sends a packed message on an active link (`LXMessage.send` for DIRECT).
    ///
    /// - Parameters:
    ///   - packed: The message, packed and signed (`LXMFMessage.pack`); for
    ///     direct delivery the whole packed message is sent, destination hash included.
    ///   - link: An active link to the recipient's `lxmf.delivery` destination.
    ///   - now: The current time.
    /// - Returns: The transfer to follow with `outcome(of:)`, and the output of the link.
    public static func send(
        _ packed: LXMFMessage.Packed,
        on link: inout LinkInitiator,
        at now: Date = Date()
    ) throws(LinkInitiator.Error) -> (transfer: LXMFDirectTransfer, output: LinkInitiator.Output) {
        guard let mdu = link.mdu else { throw .notActive }
        // LXMF decides with the MDU of a default link (431 bytes), whatever the link negotiated.
        switch representation(of: packed, linkMDU: min(mdu, LinkPacket.mdu(mtu: LinkRequest.defaultMTU))) {
        case .packet:
            let sent = try link.send(packed.bytes, at: now)
            let transfer = LXMFDirectTransfer(messageHash: packed.hash, representation: .packet, transferID: sent.packetHash, linkID: link.linkID)
            return (transfer, sent.output)
        case .resource:
            let sent = try link.sendResource(packed.bytes, at: now)
            let transfer = LXMFDirectTransfer(messageHash: packed.hash, representation: .resource, transferID: sent.hash, linkID: link.linkID)
            return (transfer, sent.output)
        }
    }

    /// The outcome that a link event means for this transfer, or nil when the event is about something else.
    public func outcome(of event: LinkTransfers.Event) -> Outcome? {
        switch (representation, event) {
        case (.packet, .packetDelivered(let hash)) where hash == transferID:
            return .delivered
        case (.packet, .packetTimedOut(let hash)) where hash == transferID:
            return .failed("no proof of the message packet arrived in time")
        case (.resource, .resourceSent(let hash)) where hash == transferID:
            return .delivered
        case (.resource, .resourceFailed(let hash, true, let reason)) where hash == transferID:
            return reason == .rejected ? .rejected : .failed("resource transfer failed: \(reason)")
        default:
            return nil
        }
    }

    /// The outcome that an event of the link initiator means for this
    /// transfer, or nil. A link that closes before the outcome fails the transfer.
    public func outcome(of event: LinkInitiator.Event) -> Outcome? {
        switch event {
        case .transfer(let inner):
            return outcome(of: inner)
        case .closed(let reason):
            return .failed("the link closed: \(reason)")
        default:
            return nil
        }
    }
}

extension LinkLXMFReceiver {
    /// Unpacks and checks an LXMF message that arrived as a resource on a
    /// link (`LXMRouter.delivery_resource_concluded`). Resources that carry
    /// a request or a response are not messages and give nil.
    ///
    /// - Parameters:
    ///   - resource: The completed resource.
    ///   - linkID: The link it arrived on.
    ///   - linkIdentityPublicKey: The 64-byte public key the peer identified
    ///     with: the initiator's LINKIDENTIFY on a link it opened to us, or
    ///     the destination's own key on a link we opened (its backchannel).
    ///   - now: The time of reception.
    /// - Returns: The delivery, the reason the bytes are not a message, or nil.
    public mutating func receive(
        resource: ReceivedResource,
        linkID: Data,
        linkIdentityPublicKey: Data? = nil,
        at now: Date = Date()
    ) -> Result<LinkLXMFDelivery, LXMFMessage.UnpackError>? {
        guard resource.requestID == nil, !resource.isRequest, !resource.isResponse else { return nil }
        return receive(plaintext: resource.data, linkID: linkID, linkIdentityPublicKey: linkIdentityPublicKey, at: now)
    }
}
