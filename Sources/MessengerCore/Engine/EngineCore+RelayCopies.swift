// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The copies that wait for the MagHop inbox, and the one on its way.
struct RelayCopyState: Sendable {
    /// The copy being stamped or uploaded: one at a time.
    struct Active: Sendable {
        /// The message.
        let id: UUID
        /// The inbox it goes to.
        let node: Data
        /// The link of the upload; nil while the copy is stamped.
        var linkID: Data?
        /// The packet or resource hash the link events name.
        var transfer: Data?
        /// When the upload, or the search for its stamp, started.
        let startedAt: Date
    }

    /// The waiting copies, the one on its way included.
    var waiting: [UUID: RelayCopy] = [:]
    /// The copy on its way.
    var active: Active?
    /// When the next copy may leave; nil until the inbox answered and nothing else held it back.
    var nextAt: Date?
    /// The stamp search of the copy on its way.
    var stampTask: Task<Void, Never>?
}

/// Leaves a message on the MagHop inbox as well, after it went to another relay.
///
/// Automatic prefers the MagHop inbox, on both sides: the recipient checks another relay only while
/// the inbox does not answer. A message that had to go elsewhere would stay there unseen, so the
/// sender keeps it sealed and uploads the same bytes to the inbox once that answers again. The first
/// copy stays, and nothing about the message's state changes.
///
/// The copy travels only on a link that is already open, normally the one of the check for messages
/// that found the inbox back, so it costs no path request and no handshake. It gives way to every
/// message and check of its own device, waits a random time first, and copies leave one by one with a
/// random pause between them: a relay that has just restarted gets no burst.
///
/// Manual names the one relay the user wants, and Off none: neither leaves a copy.
extension EngineCore {
    /// Keeps a message `node` just stored for the MagHop inbox, when it had to go elsewhere.
    ///
    /// - Parameters:
    ///   - message: The message, still with its deposits.
    ///   - node: The relay that stored it.
    func keepRelayCopy(of message: OutboundMessage, storedOn node: Data) {
        guard message.leavesRelayCopy, let preferred = preferredRelay, preferred != node,
              var deposit = message.deposits[node] else { return }
        // The same bytes as on the first relay, unless their stamp is too weak for the inbox and a
        // deposit was stamped for it before.
        if let relay = relays[preferred], deposit.stampValue < relay.announce.node.requiredStampCost,
           let own = message.deposits[preferred] {
            deposit = own
        }
        let copy = RelayCopy(id: message.id, recipient: message.destination, storedAt: now(), stamped: deposit.stampedData)
        guard copy.stamped.count <= RelayCopy.maximumSize else {
            log("MESSAGE \(message.id): no copy for the MagHop inbox, \(copy.stamped.count) B is too large")
            return
        }
        log("MESSAGE \(message.id): copy waits for the MagHop inbox \(preferred.hex)")
        relayCopies.waiting[message.id] = copy
        emit(.relayCopies(RelayCopiesChange(saved: [copy])))
        dropRelayCopies(RelayCopy.dropped(from: relayCopies.waiting.values), reason: "too many are waiting")
    }

    /// Puts back the copies of an earlier launch (`RelayCopyPersisting`).
    func restoreRelayCopies(_ saved: [RelayCopy]) {
        let time = now()
        var refused: [UUID] = []
        for copy in saved {
            if copy.isPlausible(at: time), !refusedSources.refuses(source: copy.recipient) {
                relayCopies.waiting[copy.id] = copy
            } else {
                refused.append(copy.id)
            }
        }
        log("INBOX \(saved.count - refused.count) of \(saved.count) saved copies wait for the MagHop inbox")
        if !refused.isEmpty {
            emit(.relayCopies(RelayCopiesChange(removed: refused)))
        }
    }

    /// Drops copies that are not needed any more, and stops the upload of one on its way.
    func dropRelayCopies(_ ids: [UUID], reason: String) {
        let dropped = ids.filter { relayCopies.waiting.removeValue(forKey: $0) != nil }
        guard !dropped.isEmpty else { return }
        if let active = relayCopies.active, dropped.contains(active.id) {
            endActiveRelayCopy()
            cancelDeposit(active.transfer, on: active.linkID)
        }
        for id in dropped {
            log("MESSAGE \(id): copy for the MagHop inbox dropped (\(reason))")
        }
        emit(.relayCopies(RelayCopiesChange(removed: dropped)))
    }

    /// Forgets the copy on its way; it still waits. Called when the engine stops, too.
    func endActiveRelayCopy() {
        relayCopies.stampTask?.cancel()
        relayCopies.stampTask = nil
        relayCopies.active = nil
        relayCopies.nextAt = nil
    }

    /// Whether a message of our own is on its way. Copies wait for it.
    private var isSendingMessages: Bool {
        outbound.values.contains { message in
            switch message.phase {
            case .retryWait, .waitingForPath: false
            default: true
            }
        }
    }

    /// Starts the next copy when the inbox answers and nothing else needs it, and drops expired ones.
    func tickRelayCopies(at time: Date) {
        guard !relayCopies.waiting.isEmpty else { return }
        dropRelayCopies(relayCopies.waiting.values.filter { !$0.isPlausible(at: time) }.map(\.id), reason: "it waited too long")
        guard relayCopies.active == nil else { return }
        guard let node = preferredRelay, let relay = relays[node], !relayFailures.isUnproven(node),
              let linkID = links.first(where: { $0.value.purpose == .relay(node) && $0.value.initiator.isActive })?.key else {
            relayCopies.nextAt = nil
            return
        }
        guard inboxSync == nil, !isSendingMessages else { return }
        guard let nextAt = relayCopies.nextAt else {
            relayCopies.nextAt = time.addingTimeInterval(.random(in: configuration.relayCopyDelay))
            return
        }
        guard time >= nextAt, let copy = relayCopies.waiting.values.min(by: { $0.storedAt < $1.storedAt }) else { return }
        let info = relay.announce.node
        guard info.isEnabled, info.requiredStampCost <= configuration.relaySelection.maximumStampCost else { return }
        guard info.accepts(messageSize: copy.stamped.count) else {
            dropRelayCopies([copy.id], reason: "larger than the MagHop inbox takes")
            return
        }
        let cost = max(info.requiredStampCost, configuration.minimumRelayStampCost)
        if LXMFPropagationStamp.value(transientID: copy.transientID, stamp: copy.stamp) >= info.requiredStampCost {
            uploadRelayCopy(copy, to: node, on: linkID)
        } else {
            stampRelayCopy(copy, for: node, cost: cost)
        }
    }

    /// Generates the stamp the inbox asks for, when it is worth more than the one of the first relay.
    /// The copy is saved with it, so the work is done once.
    private func stampRelayCopy(_ copy: RelayCopy, for node: Data, cost: Double) {
        log(String(format: "MESSAGE %@: copy for the MagHop inbox gets a stamp of cost %.1f", copy.id.uuidString, cost))
        relayCopies.active = RelayCopyState.Active(id: copy.id, node: node, startedAt: now())
        let transientID = copy.transientID
        relayCopies.stampTask = Task { [weak self] in
            let stamp = try? await LXMFPropagationStamp.generate(transientID: transientID, cost: cost, priority: .utility).stamp
            guard !Task.isCancelled else { return }
            await self?.relayCopyStamped(copy.id, stamp: stamp)
        }
    }

    /// Saves a copy with its new stamp; the next tick uploads it.
    private func relayCopyStamped(_ id: UUID, stamp: Data?) {
        guard relayCopies.active?.id == id, relayCopies.active?.linkID == nil, var copy = relayCopies.waiting[id] else { return }
        relayCopies.active = nil
        relayCopies.stampTask = nil
        guard let stamp else {
            relayCopyFailed(id, reason: "no stamp")
            return
        }
        copy.stamped = copy.sealed + stamp
        relayCopies.waiting[id] = copy
        emit(.relayCopies(RelayCopiesChange(saved: [copy])))
    }

    /// Sends a copy on the open link to the inbox, as `sendDeposit` sends a message.
    private func uploadRelayCopy(_ copy: RelayCopy, to node: Data, on linkID: Data) {
        guard var link = links[linkID] else { return }
        let time = now()
        do {
            let container = try LXMFPropagationDeposit.container(
                stampedMessages: [copy.stamped], timestamp: time.timeIntervalSince1970
            )
            let transfer: Data
            let output: LinkInitiator.Output
            if container.count <= LXMFPropagationDeposit.linkPacketMaxContent {
                let sent = try link.initiator.send(container, timeout: configuration.depositProofTimeout, at: time)
                (transfer, output) = (sent.packetHash, sent.output)
            } else {
                let sent = try link.initiator.sendResource(container, applicationFlag: true, at: time)
                (transfer, output) = (sent.hash, sent.output)
            }
            link.lastActivity = time
            links[linkID] = link
            relayCopies.active = RelayCopyState.Active(id: copy.id, node: node, linkID: linkID, transfer: transfer, startedAt: time)
            log("MESSAGE >  \(copy.id) deposit on \(node.hex) as a copy, \(container.count) B,"
                + " transient ID \(copy.transientID.hex)")
            process(output, linkID: linkID)
        } catch {
            relayCopyFailed(copy.id, reason: "not sent: \(error)")
        }
    }

    /// Applies the outcome of a transfer on a link to the copy on its way. Returns whether it was one.
    func relayCopyOutcome(_ event: LinkTransfers.Event, linkID: Data) -> Bool {
        guard let active = relayCopies.active, active.linkID == linkID, let transfer = active.transfer else { return false }
        switch event {
        case .packetDelivered(let hash) where hash == transfer, .resourceSent(let hash) where hash == transfer:
            log("MESSAGE \(active.id) stored for delivery on \(active.node.hex) as well")
            relayCopies.active = nil
            relayCopies.waiting[active.id] = nil
            relayCopies.nextAt = now().addingTimeInterval(.random(in: configuration.relayCopySpacing))
            emit(.relayCopies(RelayCopiesChange(removed: [active.id])))
        case .resourceFailed(let hash, true, .rejected) where hash == transfer:
            relayCopies.active = nil
            dropRelayCopies([active.id], reason: "the MagHop inbox refused it")
        case .packetTimedOut(let hash) where hash == transfer, .resourceFailed(let hash, true, _) where hash == transfer:
            relayCopyFailed(active.id, reason: "no confirmation from the MagHop inbox")
            closeLink(linkID, reason: "the copy was not confirmed")
        default:
            return false
        }
        return true
    }

    /// The inbox refused the copy on `linkID` with a signal (its stamp or its size).
    func relayCopyRejected(on linkID: Data, code: LXMFPropagationSync.ErrorCode) {
        guard let active = relayCopies.active, active.linkID == linkID else { return }
        dropRelayCopies([active.id], reason: "the MagHop inbox refused it: error \(code)")
    }

    /// The link of the copy on its way is gone.
    func relayCopyLinkClosed(_ linkID: Data) {
        guard let active = relayCopies.active, active.linkID == linkID else { return }
        relayCopyFailed(active.id, reason: "the link closed")
    }

    /// Lets a copy wait for the next time the inbox answers, or drops it after
    /// `maximumRelayCopyAttempts`. The inbox may hold it already: the same bytes are one message there.
    /// An upload that a suspension of the device interrupted is no attempt.
    private func relayCopyFailed(_ id: UUID, reason: String) {
        let time = now()
        let wasInterrupted = relayCopies.active.map { $0.id == id && wasSuspended(since: $0.startedAt, at: time) } ?? false
        relayCopies.active = nil
        relayCopies.nextAt = time.addingTimeInterval(configuration.relayCopyRetryDelay)
        guard var copy = relayCopies.waiting[id] else { return }
        if wasInterrupted {
            log("MESSAGE \(id): copy for the MagHop inbox interrupted by a suspension (\(reason))")
            return
        }
        copy.failures += 1
        guard copy.failures < configuration.maximumRelayCopyAttempts else {
            dropRelayCopies([id], reason: "\(copy.failures) attempts, the last one: \(reason)")
            return
        }
        log("MESSAGE \(id): copy not left on the MagHop inbox (\(reason))")
        relayCopies.waiting[id] = copy
        emit(.relayCopies(RelayCopiesChange(saved: [copy])))
    }
}
