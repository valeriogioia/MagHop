// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Outbound delivery beyond one opportunistic packet: DIRECT over a link to the recipient, and
/// deposits on a propagation node (the relay stage).
///
/// One message keeps its id, its LXMF message, and its hash through every stage. Once a node
/// confirmed a deposit, the message is never deposited again; the proof of a direct copy
/// (`EngineCore+DirectAttempts`) still turns it into delivered.
extension EngineCore {
    /// Whether the message travels as one opportunistic packet.
    func fitsOnePacket(_ message: OutboundMessage) -> Bool {
        let message = message.message
        guard Self.carriesOnlyReceiptFields(message) else { return false }
        return message.content.count + message.title.count + Self.fieldsOverhead(message) <= opportunisticLimit
    }

    /// Whether a propagation node could take a deposit, even one backing off after a failure.
    /// With a specific relay, whether that relay is known. Never in Off.
    var hasRelayCandidates: Bool {
        if relaysAreOff { return false }
        if let chosen = chosenRelay {
            return relays[chosen] != nil
        }
        return !relaySelector.ranked(relays.values.map(\.candidate), now: now()).isEmpty
    }

    /// The node selector.
    var relaySelector: PropagationNodeSelector {
        var selection = configuration.relaySelection
        // From the identity: the same in every launch, and spread evenly over the apps.
        selection.preferredBackoffShare = ownDestination.prefix(2).reduce(0) { $0 * 256 + Double($1) } / 65_535
        return PropagationNodeSelector(configuration: selection)
    }

    /// The end of a relay's back-off under the owner's choice, or nil when it has none.
    func relayBackoffEnd(of node: Data) -> Date? {
        relayFailures.backoffEnd(of: node, configuration: relaySelector.configuration, preferred: preferredRelay)
    }

    // MARK: Direct

    /// Sends a message over a link to the recipient, opening the link first.
    func advanceDirect(_ id: UUID, to peer: PeerEntry) {
        guard let message = outbound[id] else { return }
        let recipient = peer.recipient
        if let cost = recipient.stampCost, message.stamp == nil || message.stampCost != cost {
            guard cost.isFinite, cost <= configuration.maximumMessageStampCost else {
                fail(id, reason: String(format: "The recipient requires too much work per message (stamp cost %.1f)", cost))
                return
            }
            prepareStamp(id, cost: cost)
            return
        }
        let chosen = fileRoute(for: message, at: now())
        if let chosen {
            leaveIdleLink(to: message.destination, for: chosen)
        }
        switch ensureLink(
            .delivery(message.destination), publicKey: recipient.publicKey, linkCost: peer.linkCost,
            nextHop: recipient.nextHop, hops: recipient.pathHops, chosen: chosen
        ) {
        case .active(let linkID):
            sendDirect(id, on: linkID)
        case .pending:
            outbound[id]?.phase = .linking
            noteAttempt(id)
        case .unavailable:
            outbound[id]?.phase = .queued
        }
    }

    /// Sends the packed message on an established link to the recipient.
    func sendDirect(_ id: UUID, on linkID: Data) {
        guard var message = outbound[id], var link = links[linkID],
              let recipient = peers.entry(for: message.destination)?.recipient else { return }
        let time = now()
        do {
            let packed = try message.message.pack(signer: identity, stamp: recipient.stampCost == nil ? nil : message.stamp)
            let sent = try LXMFDirectTransfer.send(packed, on: &link.initiator, at: time)
            link.lastActivity = time
            links[linkID] = link
            message.directTransfer = sent.transfer
            message.transferRoute = link.route
            message.directSince = message.directSince ?? time
            message.recipientPublicKey = recipient.publicKey
            message.phase = .directSending(linkID: linkID)
            // A packet is sent once it is written. A resource is sent only once its last part
            // went out (`reportTransferProgress`): reporting Sent at the advertisement showed
            // "Sent" over a half-full transfer bar.
            let reportsWrite = !message.sentReported && sent.transfer.representation != .resource
            outbound[id] = message
            log("\(outboundLogPrefix(id))\(id) over link \(linkID.hex) as a \(sent.transfer.representation), \(packed.bytes.count) B,"
                + " message \(packed.hash.hex)")
            noteOutboundRoute(id, .direct)
            noteAttempt(id)
            process(sent.output, linkID: linkID, carrying: reportsWrite ? id : nil)
            // The link is open, so the attempt to reach the recipient ended. The progress comes
            // first: the message goes from that attempt to Sending with nothing between them.
            reportTransferProgress()
            reportAttemptState(id)
        } catch {
            directAttemptFailed(id, reason: "the message could not be sent on the link: \(error)")
        }
    }

    /// Reports a message Sent once its packet on a link was written. One that failed to be waits for
    /// the end of the connection, which puts it back in the queue.
    func linkMessageWritten(_ id: UUID, linkID: Data) {
        guard let message = outbound[id], message.phase == .directSending(linkID: linkID), !message.sentReported else { return }
        outbound[id]?.sentReported = true
        noteSentByServer(id)
        emit(.outbound(id: id, status: .sent(at: now())))
        reportAttemptState(id)
    }

    /// Applies the outcome of a direct delivery.
    func directOutcome(_ id: UUID, outcome: LXMFDirectTransfer.Outcome, linkID: Data) {
        switch outcome {
        case .delivered:
            log("MESSAGE \(id) delivered over link \(linkID.hex)")
            // A resource proven before the tick saw its last part go out was sent too: its
            // bar is completed first, so the last progress reported is always the full one.
            let reportSent = outbound[id].map { !$0.sentReported } ?? false
            let reported = outbound[id]?.reportedProgress
            let time = now()
            if let message = outbound[id], let transfer = message.directTransfer, transfer.representation == .resource {
                noteFileDelivered(transfer.transferID, on: linkID, to: message.destination, at: time)
            }
            finish(id)
            if let reported, reported.completed < reported.total {
                emit(.outboundTransfer(id: id, .progress(TransferProgress(completed: reported.total, total: reported.total))))
            }
            if reportSent {
                emit(.outbound(id: id, status: .sent(at: time)))
            }
            emit(.outbound(id: id, status: .delivered(at: time)))
            identifyOnLink(linkID)
        case .rejected:
            // LXMF refuses a resource only for its size (`delivery_resource_advertised`).
            log("MESSAGE \(id): the recipient refused the resource; it is too large for them")
            fail(id, reason: OutboundStatus.tooLargeReason)
        case .failed(let reason):
            // As LXMF does, tear the link down and start again with a new one. The link goes
            // first: a message that moved on while it was still open went out over it again.
            if let link = links[linkID], link.isChosen {
                fileLinkLost(linkID, to: link.purpose.destination, on: link.route, reason: reason)
                return
            }
            recordDirectFailure(id, reason: reason)
            closeLink(linkID, reason: "the delivery failed")
            advance(id)
        }
    }

    /// Counts a failed link delivery and moves on: another link, or a relay. The link that
    /// failed must be gone already (`closeLink`), or the message would go out over it again.
    func directAttemptFailed(_ id: UUID, reason: String) {
        recordDirectFailure(id, reason: reason)
        advance(id)
    }

    /// Counts a failed link delivery and takes the message off its link, without starting the
    /// next attempt.
    func recordDirectFailure(_ id: UUID, reason: String) {
        guard var message = outbound[id] else { return }
        // Links the engine closes to stop say nothing about the recipient.
        if isConnected, running {
            message.directLinkAttempts += 1
        }
        if !isConnected || (message.reportedProgress?.completed ?? 0) > 0 {
            // The recipient was there, or we were not: the wait for a relay starts again.
            message.directSince = nil
        }
        noteFailedTransfer(&message)
        noteTransferInterrupted(&message)
        message.directTransfer = nil
        message.phase = .queued
        outbound[id] = message
        log("MESSAGE \(id): link delivery attempt \(message.directLinkAttempts) failed: \(reason)")
    }

    /// Identifies on a link to a recipient after a delivery, so that its replies can come back
    /// over the same link, as LXMF does.
    func identifyOnLink(_ linkID: Data) {
        guard var link = links[linkID], !link.identified, case .delivery = link.purpose,
              let output = try? link.initiator.identify(as: identity, at: now()) else { return }
        link.identified = true
        links[linkID] = link
        process(output, linkID: linkID)
    }

    // MARK: Relay

    /// Moves a message to the relay stage, when the recipient did not answer in time or the direct
    /// attempts are used up; the copies it has left go on. In Off, and for a message the user sends
    /// directly, the direct attempts start again later instead.
    func goToRelay(_ id: UUID, reason: String) {
        guard var message = outbound[id] else { return }
        if relaysAreOff || message.directOnly {
            log("MESSAGE \(id): \(reason)")
            waitForDirectLink(id, reason: relayExcluded(message) ?? "")
            return
        }
        guard peers.entry(for: message.destination) != nil else {
            recipientUnknown(id)
            return
        }
        log("MESSAGE \(id) goes to a relay: \(reason)")
        keepDirectCopies(of: message)
        message.stage = .relay
        message.phase = .queued
        message.unreachableNodes = []
        message.relayReported = false
        outbound[id] = message
        advance(id)
    }

    /// Takes the next step of a message in the relay stage: choose a node, prepare the deposit,
    /// link, and send it.
    func advanceRelay(_ id: UUID) {
        guard let message = outbound[id] else { return }
        guard let peer = peers.entry(for: message.destination) else {
            recipientUnknown(id)
            return
        }
        let recipient = peer.recipient
        if let cost = recipient.stampCost, message.stamp == nil || message.stampCost != cost {
            guard cost.isFinite, cost <= configuration.maximumMessageStampCost else {
                fail(id, reason: String(format: "The recipient requires too much work per message (stamp cost %.1f)", cost))
                return
            }
            prepareStamp(id, cost: cost)
            return
        }
        guard message.unreachableNodes.count < max(1, configuration.maximumRelayNodesPerAttempt) else {
            relayAttemptFailed(id, failure: message.relayFailure)
            return
        }
        guard let node = chooseRelay(for: message) else {
            relayAttemptFailed(id, failure: message.relayFailure)
            return
        }
        guard message.deposits[node] != nil else {
            prepareDeposit(id, node: node, recipient: recipient)
            return
        }
        guard let relay = relays[node] else { return }
        outbound[id]?.phase = .depositing(node: node)
        outbound[id]?.depositTransfer = nil
        outbound[id]?.depositLink = nil
        outbound[id]?.lastNode = node
        if !message.relayReported {
            outbound[id]?.relayReported = true
            emit(.outbound(id: id, status: .sendingToRelay(node: node)))
        }
        noteAttempt(id)
        announceSilent(id, node: node)
        switch ensureLink(
            .relay(node), publicKey: relay.announce.publicKey, linkCost: relay.linkCost,
            nextHop: nil, hops: relay.announce.pathHops
        ) {
        case .active(let linkID):
            sendDeposit(id, on: linkID)
        case .pending:
            break
        case .unavailable:
            outbound[id]?.phase = .queued
        }
    }

    /// The node to deposit a message on: the node of the previous attempt on a retry, otherwise
    /// the selected node when it can take the message, otherwise the best ranked one. Nodes
    /// backing off after a failure come last, and are tried when no other node is left. The
    /// preferred relay takes no deposit after a failure until a check of it completed, while
    /// another node can take it: no message waits to find out whether it is back.
    ///
    /// With a specific relay, that relay or nothing: a relay that did not answer in this attempt,
    /// is unknown, asks for more work than the budget, or does not take the message's size is
    /// never replaced by another operator.
    func chooseRelay(for message: OutboundMessage) -> Data? {
        let size = message.deposits.values.first?.stampedData.count ?? depositSizeEstimate(message)
        if chosenRelay != nil {
            guard let chosen = chosenRelayAccepts(size: size), !message.unreachableNodes.contains(chosen) else { return nil }
            return chosen
        }
        let candidates = relays.values.map(\.candidate)
        let preferred = preferredRelay
        var order = relaySelector.ranked(
            candidates, now: now(), messageSize: size, failures: relayFailures, preferred: preferred
        ).map(\.destinationHash).filter { !message.unreachableNodes.contains($0) }
        let othersFailed = order.isEmpty
        if othersFailed {
            // Every eligible node left failed recently: trying one is better than giving up.
            order = relaySelector.ranked(candidates, now: now(), messageSize: size, preferred: preferred)
                .map(\.destinationHash).filter { !message.unreachableNodes.contains($0) }
        }
        if message.userRetry, let last = message.lastNode, order.contains(last) {
            return last
        }
        if let preferred, order.first == preferred {
            guard relayFailures.isUnproven(preferred), !othersFailed, order.count > 1 else { return preferred }
            order.removeFirst()
        }
        if let selected = selectedRelay, order.contains(selected) {
            return selected
        }
        return order.first
    }

    /// Bytes a sealed and stamped message adds to its content, for choosing a node before the
    /// deposit is prepared: header, signature, encryption, and stamp, with slack.
    static let depositOverheadEstimate = 256

    /// Seals and stamps the message for `node` in the background.
    func prepareDeposit(_ id: UUID, node: Data, recipient: LXMFRecipient) {
        guard let message = outbound[id], relays[node] != nil else { return }
        outbound[id]?.phase = .depositPreparing(node: node)
        outbound[id]?.preparingAhead = nil
        // Under way already when it was started ahead for this node.
        if message.preparingAhead != node || preparationTasks[id] == nil {
            preparationTasks.removeValue(forKey: id)?.cancel()
            startDepositPreparation(id, node: node, recipient: recipient)
        } else {
            announceSilent(id, node: node)
        }
        let delay = configuration.preparingReportDelay
        preparingReports[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.reportPreparing(id)
        }
    }

    /// Starts the work of `prepareDeposit`; `depositPrepared` takes its result.
    func startDepositPreparation(_ id: UUID, node: Data, recipient: LXMFRecipient) {
        guard let message = outbound[id], let relay = relays[node] else { return }
        let signer = identity
        let lxmf = message.message
        let stamp = recipient.stampCost == nil ? nil : message.stamp
        let info = relay.announce.node
        let minimumCost = configuration.minimumRelayStampCost
        log(String(
            format: "MESSAGE %@: preparing a deposit for %@ (stamp cost %.1f)",
            id.uuidString, node.hex, max(info.requiredStampCost, minimumCost)
        ))
        var onSealed: (@Sendable (Data) -> Void)?
        if message.needsNoAlert {
            onSealed = { [weak self] transientID in
                Task { await self?.depositSealed(id, node: node, transientID: transientID) }
            }
        }
        preparationTasks[id] = Task { [weak self, onSealed] in
            let result: Result<LXMFPropagationDeposit, any Error>
            do {
                result = .success(try await LXMFPropagationDeposit.prepare(
                    message: lxmf, signer: signer, recipient: recipient, messageStamp: stamp, node: info,
                    minimumStampCost: minimumCost, onSealed: onSealed
                ))
            } catch {
                result = .failure(error)
            }
            await self?.depositPrepared(id, node: node, result: result)
        }
    }

    /// Reports `.preparing` when the propagation stamp is still being generated.
    func reportPreparing(_ id: UUID) {
        preparingReports[id] = nil
        guard case .depositPreparing? = outbound[id]?.phase else { return }
        emit(.outbound(id: id, status: .preparing))
        reportAttemptState(id)
    }

    /// Resumes a message once its deposit is ready.
    func depositPrepared(_ id: UUID, node: Data, result: Result<LXMFPropagationDeposit, any Error>) {
        // A cancelled search must not end the one that replaced it.
        guard !Task.isCancelled else { return }
        preparationTasks[id] = nil
        if outbound[id]?.preparingAhead == node {
            // Ready before the wait ended. A refusal shows again when the relay's turn comes.
            if case .success(let deposit) = result {
                outbound[id]?.deposits[node] = deposit
                log("MESSAGE \(id): deposit ready ahead, \(deposit.container.count) B, transient ID \(deposit.transientID.hex)")
            }
            return
        }
        preparingReports.removeValue(forKey: id)?.cancel()
        guard case .depositPreparing(let preparing)? = outbound[id]?.phase, preparing == node else { return }
        switch result {
        case .success(let deposit):
            outbound[id]?.deposits[node] = deposit
            outbound[id]?.phase = .queued
            log("MESSAGE \(id): deposit ready, \(deposit.container.count) B, transient ID \(deposit.transientID.hex)")
        case .failure(let error):
            // The node does not take this message (size, disabled): try another one. Nothing was
            // sent, so the message must not say that this node did not answer.
            log("MESSAGE \(id): no deposit for \(node.hex): \(error)")
            outbound[id]?.unreachableNodes.append(node)
            outbound[id]?.refusedNodes.insert(node)
            outbound[id]?.phase = .queued
        }
        advance(id)
    }

    /// Sends the prepared deposit on an established link to the node.
    func sendDeposit(_ id: UUID, on linkID: Data) {
        guard var message = outbound[id], case .depositing(let node) = message.phase,
              let deposit = message.deposits[node], !waitsForSilentAnswer(deposit.transientID),
              var link = links[linkID] else { return }
        let time = now()
        do {
            let transfer: Data
            let output: LinkInitiator.Output
            switch deposit.representation {
            case .packet:
                let sent = try link.initiator.send(deposit.container, timeout: configuration.depositProofTimeout, at: time)
                (transfer, output) = (sent.packetHash, sent.output)
            case .resource:
                let sent = try link.initiator.sendResource(deposit.container, applicationFlag: true, at: time)
                (transfer, output) = (sent.hash, sent.output)
            }
            link.lastActivity = time
            links[linkID] = link
            message.depositTransfer = transfer
            message.depositLink = linkID
            outbound[id] = message
            log("\(outboundLogPrefix(id))\(id) deposit on \(node.hex) as a \(deposit.representation), \(deposit.container.count) B,"
                + " transient ID \(deposit.transientID.hex)")
            process(output, linkID: linkID)
        } catch {
            relayUnreachable(id, node: node, reason: "the deposit could not be sent: \(error)")
        }
    }

    /// Ends a message the node confirmed storing.
    func depositStored(_ id: UUID, node: Data) {
        relayFailures.recordSuccess(of: node)
        reportRelayActivity(node, .depositAccepted)
        outbound[id]?.storedOn = node
        let stored = outbound[id]
        retire(id, status: .storedForDelivery(at: now(), node: node))
        // After the report, so that the app knows the message as stored when it saves the copy.
        if let stored {
            dropRelayCopies([id], reason: "stored again")
            keepRelayCopy(of: stored, storedOn: node)
        }
    }

    /// Handles a deposit that left but was never confirmed. Inside the retry window the same
    /// sealed message goes again later (the node recognizes its transient ID); without a
    /// window the message ends: the node may have stored it.
    func depositUnconfirmed(_ id: UUID, node: Data, reason: String) {
        log("MESSAGE \(id): deposit on \(node.hex) unconfirmed: \(reason)")
        relayFailures.recordFailure(of: node, at: now())
        outbound[id]?.depositUnconfirmed = true
        if var message = outbound[id] {
            noteTransferInterrupted(&message)
            outbound[id] = message
        }
        if relaysAreOff {
            // The last deposit of the time before Off: the message goes on directly.
            takeBackDeposit(id)
            return
        }
        scheduleRetry(id, status: .storageUnconfirmed(node: node), finalStatus: .storageUnconfirmed(node: node))
        updateRelaySelection()
    }

    /// Handles a deposit the node refused: another attempt later, or the end without a window.
    /// With a specific relay, a refusal is not a failure of the relay: its inbox checks keep
    /// their pace.
    func depositDeclined(_ id: UUID, node: Data, reason: String) {
        log("MESSAGE \(id): deposit on \(node.hex) declined: \(reason)")
        if chosenRelay == nil {
            relayFailures.recordFailure(of: node, at: now())
        }
        reportRelayActivity(node, .depositRefused)
        if relaysAreOff {
            takeBackDeposit(id)
            return
        }
        relayAttemptFailed(id, failure: .declined)
        updateRelaySelection()
    }

    // MARK: Retry window

    /// Tells the app that the engine made an attempt for the message now.
    func noteAttempt(_ id: UUID) {
        guard outbound[id] != nil else { return }
        let time = now()
        outbound[id]?.lastAttemptAt = time
        emit(.outboundAttempt(id: id, at: time))
    }

    /// Whether the message's retry window is open now.
    func isWithinWindow(_ message: OutboundMessage) -> Bool {
        message.hasRetryWindow && now() < message.deadline
    }

    /// Handles a relay attempt that failed: another attempt later inside the window, or the
    /// end of the message.
    func relayAttemptFailed(_ id: UUID, failure: RelayFailure) {
        outbound[id]?.lastRelayFailure = failure
        outbound[id]?.depositUnconfirmed = false
        scheduleRetry(id, status: .retrying(failure), finalStatus: .relayFailed(failure))
    }

    /// Waits before the next attempt of a message, with a delay that doubles each time, and
    /// reports `status`. Outside its window the message ends instead: with the reason of the
    /// window's end when it had one, with `finalStatus` when it had none.
    func scheduleRetry(_ id: UUID, status: OutboundStatus, finalStatus: OutboundStatus) {
        guard var message = outbound[id] else { return }
        guard isWithinWindow(message) else {
            if message.hasRetryWindow {
                fail(id, reason: expiryReason(message))
            } else {
                retire(id, status: finalStatus)
            }
            return
        }
        let time = now()
        let maximum = max(configuration.maximumRetryInterval, 0.01)
        let delay = min(max(message.retryDelay ?? configuration.retryInterval, 0.01), maximum)
        message.retryDelay = min(delay * 2, maximum)
        message.phase = .retryWait(until: min(time.addingTimeInterval(delay), message.deadline))
        message.depositTransfer = nil
        message.depositLink = nil
        message.directTransfer = nil
        outbound[id] = message
        log(String(format: "MESSAGE %@: %@; trying again in %.0f s", id.uuidString, "\(status)", delay))
        emit(.outbound(id: id, status: status))
        reportAttemptState(id)
    }

    /// Starts the next attempt of a message waiting after a failure: the direct way first when
    /// `direct` is true or the message never left it, otherwise a relay again.
    func retryNow(_ id: UUID, direct: Bool) {
        guard var message = outbound[id], case .retryWait = message.phase else { return }
        message.phase = .queued
        message.resumesOnRoute = false
        message.unreachableNodes = []
        message.userRetry = message.depositUnconfirmed
        if !message.depositUnconfirmed {
            message.relayReported = false
        }
        if direct || message.stage == .direct {
            message.stage = .direct
            directAttempts.copies[id] = nil
            message.directSince = nil
            message.directSentAt = nil
            message.preparingAhead = nil
            message.transmissions = 0
            message.directLinkAttempts = 0
            message.waitedForFreshRoute = false
            message.awaitsNewRoute = false
            message.retriesOnAnnounce = false
        }
        outbound[id] = message
        log("MESSAGE \(id): trying again\(direct ? " directly" : "")")
        advance(id)
    }

    /// Starts again the messages that wait because no relay was available, when one appears.
    /// With a specific relay, only when that relay is known. Never in Off. A message that a known
    /// relay did not take waits for its next attempt: announces repeat, and would prepare the same
    /// deposit each time.
    func relayBecameAvailable() {
        guard !relaysAreOff else { return }
        if let chosen = chosenRelay, relays[chosen] == nil {
            return
        }
        for id in outboundOrder {
            guard let message = outbound[id], case .retryWait = message.phase,
                  message.stage == .relay, message.lastRelayFailure == .noRelay,
                  message.unreachableNodes.isEmpty else { continue }
            retryNow(id, direct: false)
        }
    }

    /// Handles a message whose recipient's key is not known: it waits for the recipient's
    /// announce, asking for its path, while the window is open; otherwise it fails.
    func recipientUnknown(_ id: UUID) {
        guard let message = outbound[id] else { return }
        guard isWithinWindow(message) else {
            fail(id, reason: message.hasRetryWindow ? expiryReason(message) : "The recipient was not found: no announce")
            return
        }
        outbound[id]?.stage = .direct
        outbound[id]?.waitedForFreshRoute = false
        outbound[id]?.phase = .queued
        advance(id)
    }

    /// Sends another path request for a recipient that is still unknown and waits longer for
    /// its announce: at the times of `pathRequestRetryTimes` after the first request, then
    /// after `pathRequestBackoff`, twice as long each time, up to the maximum retry interval,
    /// and never beyond the window.
    func askPathAgain(_ id: UUID) {
        guard let message = outbound[id] else { return }
        let maximum = max(configuration.maximumRetryInterval, configuration.pathTimeout)
        let times = configuration.pathRequestRetryTimes
        let count = message.pathRetryCount
        let delay: TimeInterval
        if count + 1 < times.count {
            delay = max(times[count + 1] - times[count], 0)
        } else {
            delay = min(message.pathRetryDelay ?? configuration.pathRequestBackoff, maximum)
            outbound[id]?.pathRetryDelay = min(delay * 2, maximum)
        }
        outbound[id]?.pathRetryCount = count + 1
        outbound[id]?.phase = .waitingForPath(deadline: min(now().addingTimeInterval(delay), message.deadline))
        log(String(format: "MESSAGE %@: the recipient is still unknown; asking for its path again, next in %.0f s",
                   id.uuidString, delay))
        requestPath(for: message.destination)
        noteAttempt(id)
    }

    /// The reason a message fails with when its window ends, from the latest failure: the
    /// recipient never announced, the last deposit was not confirmed, or no relay was
    /// available, accepted the message, or responded.
    func expiryReason(_ message: OutboundMessage) -> String {
        let span = Self.windowSpan(message.deadline.timeIntervalSince(message.windowStart))
        if [.waitingForServer, .waitingForContact].contains(message.reportedAttempt) { return "No server route \(span.within)" }
        if message.directOnly || (message.stage == .direct && relayExcluded(message) != nil && peers.entry(for: message.destination) != nil) {
            return "Transfer timed out \(span.after)"
        }
        if peers.entry(for: message.destination) == nil {
            return "No path to the recipient \(span.after)"
        }
        if message.depositUnconfirmed {
            return "Delivery was not confirmed \(span.within)"
        }
        switch message.lastRelayFailure {
        case .noRelay?: return "No relay was available \(span.within)"
        case .declined?: return "No relay accepted the message \(span.within)"
        case .unreachable?: return "No relay responded \(span.within)"
        case .recipientUnreachable?, nil: return "Delivery was not confirmed \(span.within)"
        }
    }

    /// "after 24 hours" and "within 24 hours" for a window of `seconds`; "in time" for a window
    /// shorter than half an hour.
    static func windowSpan(_ seconds: TimeInterval) -> (after: String, within: String) {
        let hours = Int((seconds / 3600).rounded())
        guard hours >= 1 else { return ("in time", "in time") }
        let unit = hours == 1 ? "hour" : "hours"
        return ("after \(hours) \(unit)", "within \(hours) \(unit)")
    }

    /// Handles the signal a node sends before it tears down a link whose deposit it refused.
    func depositRejected(on linkID: Data, node: Data, code: LXMFPropagationSync.ErrorCode) {
        relayCopyRejected(on: linkID, code: code)
        for id in outboundOrder {
            guard let message = outbound[id], case .depositing = message.phase, message.depositLink == linkID else { continue }
            depositDeclined(id, node: node, reason: "error \(code)")
        }
    }

    /// Moves on to the next node after a node could not be reached.
    func relayUnreachable(_ id: UUID, node: Data, reason: String, recordFailure: Bool = true) {
        guard var message = outbound[id] else { return }
        message.phase = .queued
        message.depositTransfer = nil
        message.depositLink = nil
        if isConnected {
            log("MESSAGE \(id): relay \(node.hex) unreachable: \(reason)")
            if recordFailure { relayFailures.recordFailure(of: node, at: now()) }
            message.unreachableNodes.append(node)
            message.refusedNodes.remove(node)
        }
        outbound[id] = message
        updateRelaySelection()
        advance(id)
    }

    /// Resumes messages that wait for a link nobody is opening any more (the link limit was
    /// reached when they asked).
    func resumeLinkWaiters() {
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            let purpose: OutboundLinkPurpose
            switch message.phase {
            case .linking:
                purpose = .delivery(message.destination)
            case .depositing(let node) where message.depositTransfer == nil:
                purpose = .relay(node)
            default:
                continue
            }
            if linkPathWaits[purpose] == nil, openingLinks[purpose] == nil,
               !links.values.contains(where: { $0.purpose == purpose }) {
                outbound[id]?.phase = .queued
                advance(id)
            }
        }
        if let run = inboxSync, run.phase == .linking, linkPathWaits[.relay(run.node)] == nil,
           openingLinks[.relay(run.node)] == nil, !links.values.contains(where: { $0.purpose == .relay(run.node) }) {
            openInboxLink()
        }
    }
}
