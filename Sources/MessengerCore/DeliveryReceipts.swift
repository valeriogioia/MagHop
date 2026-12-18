// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

// App-level delivery receipts for messages delivered through a propagation node (see
// `LXMFDeliveryReceipt` in RNSKit and the protocol notes in README.md).
//
// - Every new outgoing message carries the marker "accepts delivery receipts" while the user's
//   "Send delivery receipts" setting is on (`DeliveryReceiptHandling.setRequestsDeliveryReceipts`).
// - The recipient's app answers a message that carries the marker and that it downloaded from a
//   propagation node with a hidden receipt message (`sendDeliveryReceipt`). Messages delivered
//   directly need none: the recipient already proved them with a packet proof.
// - The sender's engine checks a receipt's signature and reports it
//   (`MessengerEvent.deliveryReceipt`); the app model matches the hashes with its own outgoing
//   messages to that peer and marks them delivered.

/// A delivery receipt that a peer sent us, with a valid signature: the peer says it received
/// our messages with these LXMF hashes.
public struct IncomingDeliveryReceipt: Equatable, Sendable {
    /// The peer that sent the receipt (its `lxmf.delivery` destination hash, 16 bytes). Only a
    /// receipt from the recipient of a message confirms that message.
    public var source: Data
    /// The LXMF hashes of the messages received, 1 to `LXMFDeliveryReceipt.maximumHashesPerReceipt`.
    public var messageHashes: [Data]
    /// When this device received the receipt.
    public var receivedAt: Date
    /// How the receipt reached this device.
    public var route: DeliveryRoute

    /// Creates a receipt.
    public init(source: Data, messageHashes: [Data], receivedAt: Date, route: DeliveryRoute) {
        self.source = source
        self.messageHashes = messageHashes
        self.receivedAt = receivedAt
        self.route = route
    }
}

/// An engine that sends and answers delivery receipts.
///
/// Optional on top of `MessengerEngine`: when the engine conforms, the app model sets the marker
/// from the "Send delivery receipts" setting, keeps the marker choice of each message across
/// relaunches (so a resumed message keeps its LXMF hash), and asks for receipts. An engine that
/// conforms reports `MessengerEvent.outboundMessage` for every message it builds for `send`,
/// `InboundMessage.requestsDeliveryReceipt` for received messages, and
/// `MessengerEvent.deliveryReceipt` for valid receipts, which never appear as `.received`.
public protocol DeliveryReceiptHandling: MessengerEngine {
    /// Whether the messages built from now on for `send` carry the marker "accepts delivery
    /// receipts". Messages already built keep theirs. Off until called.
    func setRequestsDeliveryReceipts(_ enabled: Bool) async

    /// The marker choice of one message, for the next time the engine builds it (a message
    /// handed back after a relaunch, or tried again after the engine forgot it): it overrides
    /// `setRequestsDeliveryReceipts` once, so the message keeps the LXMF hash it was first sent
    /// with.
    func setRequestsDeliveryReceipt(_ requests: Bool, forMessage id: UUID) async

    /// Sends a hidden receipt message to `destination`, naming the messages with these LXMF
    /// hashes (`issuedAt` is the LXMF timestamp of the receipt message), with the normal delivery (directly, else through a propagation node, with the
    /// stamp the recipient requires) until `retryUntil`. Progress is reported with
    /// `.outbound(id:status:)` events like any message; the receipt itself never carries the
    /// marker. Calling it again with the same values after a relaunch builds the same LXMF
    /// message, and a receipt stored on a relay is reported as stored without being sent again.
    func sendDeliveryReceipt(id: UUID, to destination: Data, messageHashes: [Data], issuedAt: Date, retryUntil: Date) async
}

extension LXMFMessengerEngine: DeliveryReceiptHandling {
    /// Whether the messages built from now on carry the marker (see `DeliveryReceiptHandling`).
    public func setRequestsDeliveryReceipts(_ enabled: Bool) async {
        await core.setRequestsDeliveryReceipts(enabled)
    }

    /// The marker choice of one message the next time it is built (see `DeliveryReceiptHandling`).
    public func setRequestsDeliveryReceipt(_ requests: Bool, forMessage id: UUID) async {
        await core.setRequestsDeliveryReceipt(requests, forMessage: id)
    }

    /// Sends a hidden receipt message (see `DeliveryReceiptHandling`).
    public func sendDeliveryReceipt(id: UUID, to destination: Data, messageHashes: [Data], issuedAt: Date, retryUntil: Date) async {
        await core.sendDeliveryReceipt(
            id: id, to: destination, messageHashes: messageHashes, issuedAt: issuedAt, retryUntil: retryUntil
        )
    }
}
