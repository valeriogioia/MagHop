// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The messages without an alert that the notification service hears about.
struct SilentMessageState: Sendable {
    /// The service; nil unless the user saw what it learns and has instant notifications on.
    var service: NotifierDestination?
    /// Whether the wait for the service is over, by the transient ID of each message: it answered,
    /// or it had its time. A message is announced once.
    var isOver: [Data: Bool] = [:]
    /// The messages of the next request.
    var collected: [Data] = []
    /// The requests on their way, and the short wait that collects one.
    var tasks: [UUID: Task<Void, Never>] = [:]
}

/// Tells the notification service which messages need no alert, before they are left on a relay:
/// receipts, reactions, profile photos and statuses, in which the recipient would find nothing to
/// read. The service sees sealed messages only and cannot tell them from the others.
///
/// It never holds a message up for more than `silentLimit`, and a missing answer changes nothing
/// but an alert too many. The request does not show who we are, and goes out only while the user
/// has instant notifications on.
extension EngineCore {
    /// The most seconds a message waits for the service.
    static let silentLimit: TimeInterval = 5
    /// Seconds to collect messages that leave together, part of `silentLimit`.
    static let silentCollection: TimeInterval = 0.1

    /// Whether a message clearly holds nothing to read. Everything else gets an alert, also a
    /// message in a format that this version does not know.
    static func needsNoAlert(_ message: LXMFMessage) -> Bool {
        let fields = MsgPackValue.map(message.fields)
        if case .receipt = LXMFDeliveryReceipt.parse(fields: fields) { return true }
        switch LXMFReaction.parse(fields: fields) {
        case .reaction, .removal: return true
        default: break
        }
        switch LXMFProfilePhoto.parse(fields: fields) {
        case .photo, .invalidation, .request: return true
        default: break
        }
        switch LXMFPersonalStatus.parse(fields: fields) {
        case .status, .removal, .request: return true
        default: return false
        }
    }

    /// Announces such messages to `service` from now on. With nil nothing more is sent, and
    /// messages that wait for an answer leave.
    func useSilentService(_ service: NotifierDestination?) {
        guard silentMessages.service != service else { return }
        silentMessages.service = service
        if let service {
            // Its announces count from now on: the first message then needs no search for the path.
            notifier.services.insert(service.hash)
            return
        }
        for task in silentMessages.tasks.values { task.cancel() }
        silentMessages.tasks = [:]
        silentMessages.collected = []
        silentAnswered(silentMessages.isOver.filter { !$0.value }.map(\.key))
    }

    /// The transient ID of a message is known, before its propagation stamp. When the message is
    /// already meant for the relay, the service hears about it while the stamp is searched.
    func depositSealed(_ id: UUID, node: Data, transientID: Data) {
        outbound[id]?.sealedIDs[node] = transientID
        guard case .depositPreparing(node) = outbound[id]?.phase else { return }
        announceSilent(id, node: node)
    }

    /// Tells the service about a message whose turn on the relay has come, unless it needs an alert,
    /// the service already heard about it, or its ID is not known yet.
    func announceSilent(_ id: UUID, node: Data) {
        guard silentMessages.service != nil, isConnected, let message = outbound[id], message.needsNoAlert,
              let transientID = message.deposits[node]?.transientID ?? message.sealedIDs[node],
              silentMessages.isOver[transientID] == nil else { return }
        if silentMessages.isOver.count >= 256 {
            silentMessages.isOver = silentMessages.isOver.filter { !$0.value }
        }
        silentMessages.isOver[transientID] = false
        silentMessages.collected.append(transientID)
        guard silentMessages.collected.count == 1 else { return }
        runSilentTask { engine in
            try? await Task.sleep(for: .seconds(Self.silentCollection))
            guard !Task.isCancelled else { return }
            await engine.sendSilentRequests()
        }
    }

    /// Whether a deposit still waits for the service.
    func waitsForSilentAnswer(_ transientID: Data) -> Bool {
        silentMessages.isOver[transientID] == false
    }

    /// Sends the collected messages, in as few requests as they need.
    private func sendSilentRequests() {
        let collected = silentMessages.collected
        silentMessages.collected = []
        guard let service = silentMessages.service else { return }
        for start in stride(from: 0, to: collected.count, by: NotifierRequest.maximumMessages) {
            let ids = Array(collected[start ..< min(start + NotifierRequest.maximumMessages, collected.count)])
            runSilentTask { engine in
                _ = try? await engine.askNotifier(.silent(ids), of: service, within: Self.silentLimit - Self.silentCollection)
                guard !Task.isCancelled else { return }
                await engine.silentAnswered(ids)
            }
        }
    }

    /// Runs `work` in a task that `useSilentService(nil)` and the end of the engine cancel.
    private func runSilentTask(_ work: @escaping @Sendable (EngineCore) async -> Void) {
        let id = UUID()
        silentMessages.tasks[id] = Task { [weak self] in
            guard let self else { return }
            await work(self)
            await self.silentTaskEnded(id)
        }
    }

    /// Forgets a task that ended.
    private func silentTaskEnded(_ id: UUID) {
        silentMessages.tasks[id] = nil
    }

    /// The wait for these messages is over, with or without an answer: those whose relay link is open
    /// leave now, the others when it opens.
    private func silentAnswered(_ transientIDs: [Data]) {
        let ids = Set(transientIDs)
        for id in ids { silentMessages.isOver[id] = true }
        for id in outboundOrder {
            guard let message = outbound[id], case .depositing(let node) = message.phase, message.depositTransfer == nil,
                  let deposit = message.deposits[node], ids.contains(deposit.transientID),
                  let linkID = links.first(where: { $0.value.purpose == .relay(node) && $0.value.initiator.isActive })?.key else { continue }
            sendDeposit(id, on: linkID)
        }
    }
}
