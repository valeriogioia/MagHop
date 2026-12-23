// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Progress of a resource transfer, in bytes of the whole transfer. For a resource split into
/// segments it counts the confirmed parts of every segment once, as `RNS.Resource` weighs
/// them; retransmitted parts are not counted again.
public struct TransferProgress: Equatable, Sendable {
    /// Bytes confirmed so far.
    public var completed: Int
    /// Bytes of the whole transfer.
    public var total: Int

    /// Creates progress.
    public init(completed: Int, total: Int) {
        self.completed = max(0, min(completed, total))
        self.total = max(0, total)
    }

    /// The share done, from 0 to 1.
    public var fraction: Double {
        total > 0 ? Double(completed) / Double(total) : 0
    }

    /// The milestone reached, for announcements: 0, 25, 50, 75 or 100.
    public var milestone: Int {
        guard total > 0 else { return 0 }
        if completed >= total { return 100 }
        return Int(fraction * 4) * 25
    }
}

/// What happened to the transfer of a message we send over a link (direct or to a relay).
public enum OutboundTransferState: Equatable, Sendable {
    /// More of the message was confirmed by the other side.
    case progress(TransferProgress)
    /// The transfer stopped before it completed (the link dropped or timed out). The message
    /// keeps its retry window and is tried again.
    case interrupted

    /// The transfer line to show under a message in `delivery`: none once the message was sent,
    /// stored on a relay, delivered, or ended, so a bar never sits under a receipt that says
    /// every part already went out.
    ///
    /// - Parameters:
    ///   - transfer: The last transfer state the engine reported, if any.
    ///   - delivery: The stored delivery state of the message.
    public static func visible(_ transfer: OutboundTransferState?, delivery: DeliveryState?) -> OutboundTransferState? {
        guard let transfer else { return nil }
        switch delivery ?? .queued {
        case .sent, .delivered, .storedForDelivery, .failed, .relayFailed, .stopped:
            return nil
        case .queued, .waitingForPath, .preparing, .sendingToRelay, .storageUnconfirmed, .retrying:
            return transfer
        }
    }
}

/// A resource that a contact is sending us over a link: a message too large for one packet,
/// usually with attachments.
public struct InboundTransfer: Equatable, Sendable {
    /// Where the transfer stands.
    public enum State: Equatable, Sendable {
        /// Parts are arriving.
        case receiving(TransferProgress)
        /// It was refused before any part arrived: `size` bytes exceed the local limit `limit`.
        case refused(size: Int, limit: Int)
        /// It stopped before it completed; the partial data was discarded.
        case interrupted
        /// The sender ended it, for example with Stop sending; the partial data was discarded.
        case cancelled
        /// It completed; the message follows as `.received` when it is valid.
        case completed
    }

    /// The resource hash (the original hash of a segmented resource).
    public var id: Data
    /// The sender's `lxmf.delivery` destination when the link identifies it, else nil.
    public var sender: Data?
    /// Where the transfer stands.
    public var state: State

    /// Creates a transfer report.
    public init(id: Data, sender: Data?, state: State) {
        self.id = id
        self.sender = sender
        self.state = state
    }
}

/// An engine that sends messages with attachments.
///
/// Optional on top of `MessengerEngine`: `LXMFMessengerEngine` conforms. The message carries
/// its text and `LXMFAttachmentFields` in one LXMF message; it travels over a link as a
/// resource (segmented above 1 MiB) or through a relay that accepts its size. Progress is
/// reported with `.outboundTransfer`.
public protocol AttachmentSending: MessengerEngine {
    /// Largest packed message, in bytes, that the engine sends.
    var maximumMessageSize: Int { get }

    /// Sends a message with attachments. See `MessengerEngine.send(id:to:content:sentAt:retryUntil:)`;
    /// the same id, text, attachments and `sentAt` retry the same LXMF message.
    ///
    /// - Parameter directOnly: The user confirmed that the message goes directly only: it is
    ///   never deposited on a relay, and waits for a link to the recipient until its deadline.
    func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        sentAt: Date, retryUntil: Date?
    ) async

    /// Hands back a message with attachments after a stop or a relaunch, keeping its pacing.
    /// See `PacingPersisting.resume`.
    func resume(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async
}

extension OutboundStatus {
    /// The reason of a message the recipient or every route refused for its size. It is final:
    /// sending the same bytes again would be refused again.
    public static let tooLargeReason = "Message too large"
}
