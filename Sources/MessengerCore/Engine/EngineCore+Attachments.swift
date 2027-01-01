// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// An incoming resource on a link a peer opened to us, followed for progress reports.
struct IncomingTransferTracking: Sendable {
    /// The link it arrives on.
    let linkID: Data
    /// The sender's `lxmf.delivery` destination, when the link identifies it.
    var sender: Data?
    /// Its size, as advertised.
    let total: Int
    /// The progress reported last.
    var reported: TransferProgress
}

extension LXMFMessengerEngine: AttachmentSending {}

/// Messages with attachments: size checks, direct-only delivery, transfer progress, and
/// incoming transfers. Messages with attachments travel like long text messages, as one LXMF
/// message over a link (a resource, segmented above 1 MiB) or through a relay.
extension EngineCore {
    // MARK: Sending

    /// Checks the size of a message with attachments before it is accepted. Reports the
    /// failure and returns false when it is larger than the engine sends. The size counts the
    /// delivery receipt marker when the message will carry it (`willCarryReceiptMarker`).
    func attachmentsAcceptable(_ id: UUID, content: String, attachments: LXMFAttachmentFields, reply: OutgoingReply? = nil) -> Bool {
        guard !attachments.isEmpty || reply != nil else { return true }
        let size = MessageSizing.packedLength(
            content: content, attachments: attachments, reply: reply, carriesReceiptMarker: willCarryReceiptMarker(id)
        )
        guard size <= configuration.maximumOutgoingMessageSize else {
            log("MESSAGE \(id) refused: \(size) B with attachments, at most \(configuration.maximumOutgoingMessageSize)")
            emit(.outbound(id: id, status: .failed(reason: OutboundStatus.tooLargeReason)))
            return false
        }
        return true
    }

    /// The exact length of the stamped deposit of a message, which relays check against their
    /// announced limits. The message is packed for it once only (`packedSize(of:)`): the engine asks
    /// at every tick while the relay's turn is near.
    func depositSizeEstimate(_ message: OutboundMessage) -> Int {
        let size = packedSize(of: message.id)
        // 0: it cannot be packed, so no relay takes it.
        guard size > 0 else { return LXMFPropagatedMessage.stampedLength(packedLength: Int.max / 2) }
        // The stamp is one more binary value, with 2 bytes of header.
        return LXMFPropagatedMessage.stampedLength(packedLength: size + (message.stamp == nil ? 0 : LXMFMessage.stampLength + 2))
    }

    /// Why a message may not go to a relay, or nil when it may: relay selection is Off, the user
    /// chose Send directly,
    /// or every known relay announced a limit the message exceeds. The limit is checked again
    /// at every handoff, against the latest announces.
    func relayExcluded(_ message: OutboundMessage) -> String? {
        if relaysAreOff {
            return "relay selection is Off"
        }
        if message.directOnly {
            return "it goes directly only"
        }
        if let chosen = chosenRelay {
            // Only the chosen relay may hold it: unknown yet, the relay stage waits for it.
            guard let relay = relays[chosen] else { return nil }
            let size = depositSizeEstimate(message)
            return relay.announce.node.accepts(messageSize: size) ? nil : "the chosen relay does not accept \(size) B"
        }
        guard !relays.isEmpty else { return nil }
        let size = depositSizeEstimate(message)
        let accepting = relays.values.contains { $0.announce.node.isEnabled && $0.announce.node.accepts(messageSize: size) }
        return accepting ? nil : "no relay accepts \(size) B"
    }

    /// Keeps a message that may not go to a relay in the direct stage: it waits and opens a
    /// new link to the recipient later, until its deadline.
    func waitForDirectLink(_ id: UUID, reason: String) {
        guard let message = outbound[id] else { return }
        let failed = message.directLinkAttempts > 0 ? "\(message.directLinkAttempts) links to the recipient failed; " : ""
        log("MESSAGE \(id): \(failed)not using a relay: \(reason)")
        scheduleRetry(
            id, status: .retrying(.recipientUnreachable), finalStatus: .failed(reason: "The recipient could not be reached directly")
        )
    }

    /// Records that the resource in flight of a message stopped before it completed, and
    /// reports it once when some of it had been confirmed.
    func noteTransferInterrupted(_ message: inout OutboundMessage) {
        guard let progress = message.reportedProgress else { return }
        message.reportedProgress = nil
        if progress.completed < progress.total {
            log("MESSAGE \(message.id): transfer interrupted at \(progress.completed) of \(progress.total) B")
            emit(.outboundTransfer(id: message.id, .interrupted))
        }
    }

    /// Reports the progress of every message whose resource is in flight, when it changed, and
    /// reports a direct message Sent once every part of its resource went out: the full
    /// progress always comes first, so the bar is never left short of the Sent receipt.
    func reportTransferProgress() {
        for id in outboundOrder {
            guard var message = outbound[id], let progress = transferProgress(of: message) else { continue }
            let allSent = progress.total > 0 && progress.completed >= progress.total
            let reportSent: Bool
            if case .directSending = message.phase, allSent, !message.sentReported {
                reportSent = true
            } else {
                reportSent = false
            }
            guard progress != message.reportedProgress || reportSent else { continue }
            let changed = progress != message.reportedProgress
            message.reportedProgress = progress
            if reportSent {
                message.sentReported = true
            }
            outbound[id] = message
            if changed {
                emit(.outboundTransfer(id: id, .progress(progress)))
            }
            if reportSent {
                log("MESSAGE \(id): every part of its resource went out")
                noteSentByServer(id)
                emit(.outbound(id: id, status: .sent(at: now())))
            }
        }
    }

    /// The progress of the resource a message has in flight, or nil.
    ///
    /// The link counts a part once it hands it over. With large parts a receiver can ask for more
    /// than a megabyte at once, so the parts that still wait in the send queue are taken off: the
    /// bar moves with what leaves, and the message is not Sent before its last part is. A link
    /// sends one resource at a time, so all of them belong to it. The bar never goes back.
    func transferProgress(of message: OutboundMessage) -> TransferProgress? {
        /// The progress of a resource of `total` bytes of which `fraction` was handed over.
        func progress(_ fraction: Double, of total: Int, on linkID: Data) -> TransferProgress {
            let handedOver = Int((Double(total) * fraction).rounded(.down))
            let waiting = links[linkID].flatMap { connections[$0.interface]?.queue.waitingBytes(of: linkID) } ?? 0
            let reported = min(message.reportedProgress?.completed ?? 0, handedOver)
            return TransferProgress(completed: max(reported, handedOver - waiting), total: total)
        }
        switch message.phase {
        case .directSending(let linkID):
            guard let transfer = message.directTransfer, transfer.representation == .resource,
                  let fraction = links[linkID]?.initiator.transfers?.progress(ofResource: transfer.transferID) else { return nil }
            let total = (try? message.message.packedLength(withStamp: message.stamp != nil)) ?? 0
            return progress(fraction, of: total, on: linkID)
        case .depositing(let node):
            guard let hash = message.depositTransfer, let linkID = message.depositLink, let deposit = message.deposits[node],
                  deposit.representation == .resource,
                  let fraction = links[linkID]?.initiator.transfers?.progress(ofResource: hash) else { return nil }
            let total = deposit.container.count
            return progress(fraction, of: total, on: linkID)
        default:
            return nil
        }
    }

    // MARK: Receiving

    /// Follows the resources peers send us on links they opened: reports their progress,
    /// a refusal for size, an interruption and their completion, with the sender when the link
    /// identifies it.
    func trackIncomingTransfers(_ output: LinkResponder.Output, on interface: InterfaceID) {
        for event in output.events {
            switch event {
            case .resourceAdvertised(let linkID, let advertisement, let rejected):
                guard let advertisement, let size = advertisement.dataSize else { continue }
                let sender = incomingSender(linkID: linkID, on: interface)
                if rejected {
                    let limit = configuration.maximumIncomingResourceSize
                    if size > limit {
                        log("LINK \(linkID.hex): refused a resource of \(size) B, over the \(limit) B limit")
                        emit(.inboundTransfer(InboundTransfer(
                            id: advertisement.hash, sender: sender, state: .refused(size: size, limit: limit)
                        )))
                    }
                    continue
                }
                // Later segments of a split resource are advertised on the same link.
                guard !incomingTransfers.values.contains(where: { $0.linkID == linkID }) else { continue }
                let progress = TransferProgress(completed: 0, total: size)
                incomingTransfers[advertisement.hash] = IncomingTransferTracking(
                    linkID: linkID, sender: sender, total: size, reported: progress
                )
                emit(.inboundTransfer(InboundTransfer(id: advertisement.hash, sender: sender, state: .receiving(progress))))
            case .closed(let linkID, _):
                for (hash, tracking) in incomingTransfers where tracking.linkID == linkID {
                    incomingTransfers[hash] = nil
                    emit(.inboundTransfer(InboundTransfer(id: hash, sender: tracking.sender, state: .interrupted)))
                }
            default:
                continue
            }
        }
        for transfer in output.transfers {
            switch transfer.event {
            case .resourceProgress(let hash, let received, let total):
                guard var tracking = incomingTransfers[hash], total > 0 else { continue }
                if tracking.sender == nil {
                    tracking.sender = incomingSender(linkID: transfer.linkID, on: interface)
                }
                let bytes = Int((Double(tracking.total) * Double(received) / Double(total)).rounded(.down))
                let progress = TransferProgress(completed: bytes, total: tracking.total)
                // One event per 2% of the size (and the last part), not one per part.
                let step = max(1, tracking.total / 50)
                guard progress != tracking.reported,
                      bytes >= tracking.total || bytes - tracking.reported.completed >= step else { continue }
                tracking.reported = progress
                incomingTransfers[hash] = tracking
                emit(.inboundTransfer(InboundTransfer(id: hash, sender: tracking.sender, state: .receiving(progress))))
            case .resourceReceived:
                for (hash, tracking) in incomingTransfers where tracking.linkID == transfer.linkID {
                    incomingTransfers[hash] = nil
                    emit(.inboundTransfer(InboundTransfer(id: hash, sender: tracking.sender, state: .completed)))
                }
            case .resourceFailed(let hash, false, let reason):
                guard let tracking = incomingTransfers.removeValue(forKey: hash) else { continue }
                let state: InboundTransfer.State = reason == .cancelledBySender ? .cancelled : .interrupted
                emit(.inboundTransfer(InboundTransfer(id: hash, sender: tracking.sender, state: state)))
            default:
                continue
            }
        }
    }

    /// The `lxmf.delivery` destination of the peer that identified on a link it opened to us.
    func incomingSender(linkID: Data, on interface: InterfaceID) -> Data? {
        guard let key = responders[interface]?.sessions[linkID]?.remoteIdentityPublicKey else { return nil }
        return LXMFMessage.Unpacked.lxmfDeliveryHash(publicKey: key)
    }

    /// A summary of a received message's attachments for the log: ", image jpg 92000 B,
    /// 2 files 40700 B, audio Opus 12000 B".
    static func attachmentSummary(_ decoded: LXMFAttachmentFields.Decoded) -> String {
        let fields = decoded.fields
        var parts: [String] = []
        if let image = fields.image {
            parts.append("image \(image.format) \(image.data.count) B")
        }
        if !fields.files.isEmpty {
            parts.append("\(fields.files.count) file\(fields.files.count == 1 ? "" : "s") \(fields.files.reduce(0) { $0 + $1.data.count }) B")
        }
        if let audio = fields.audio {
            parts.append("audio \(LXMFAudioMode.name(audio.mode)) \(audio.data.count) B")
        }
        if decoded.droppedEntries > 0 {
            parts.append("\(decoded.droppedEntries) malformed attachment entries dropped")
        }
        return parts.isEmpty ? "" : ", " + parts.joined(separator: ", ")
    }
}
