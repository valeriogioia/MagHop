// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Propagation nodes and inbox checks: the engine hears `lxmf.propagation` announces, selects a
/// node for offline delivery, and downloads the messages the node holds for us.
extension EngineCore {
    /// Most propagation nodes kept. When full, the one heard longest ago makes room.
    static let relayCapacity = 64

    // MARK: Nodes

    /// Takes a stamped `lxmf.propagation` announce. Returns true when it describes a node.
    func learnRelay(_ announce: Announce, packet: Packet, at time: Date, seeded: Bool, from interface: InterfaceID? = nil) -> Bool {
        guard let info = try? LXMFPropagationAnnounce(announce: announce) else { return false }
        let destination = announce.destinationHash
        let existing = relays[destination]
        let sameAnnounce = existing?.randomHash == announce.randomHash
        guard packet.hops < PathTable.maximumHops else { return false }
        let isPathResponse = packet.context == AnnounceBuilder.pathResponseContext
        if let existing {
            if seeded && sameAnnounce { return true }
            if let previous = existing.announce.emittedAt, let emitted = info.emittedAt, emitted < previous {
                return true
            }
        }
        if let interface, !seeded {
            let path = router.path(to: destination, at: time)
            if !router.hasFreshPath(to: destination, at: time) {
                // A server can repeat the last signed announce after a reconnect.
                router.removePath(to: destination)
            } else if sameAnnounce, let path {
                let changed = path.interface != interface || path.receivedFrom != (packet.transportID ?? destination)
                    || path.hops != packet.hops + 1
                // Keep a useful path when several online servers repeat the same broadcast.
                let preferred = path.interface == interface || packet.hops + 1 < path.hops || existing?.routeFailure != nil
                guard changed && preferred else {
                    notePath(packet: packet, announce: announce, on: interface, at: time)
                    if isPathResponse, existing?.routeRetry == .asked {
                        // The server found the relay again on the route we hold.
                        refreshRelayRoute(destination, at: time, isPathResponse: true)
                        updateRelaySelection()
                    }
                    return true
                }
                router.removePath(to: destination)
            }
        }
        let heardAt = seeded ? min(info.emittedAt ?? time, time) : time
        relays[destination] = RelayEntry(
            announce: info,
            heardAt: heardAt,
            linkCost: announce.destinationStamp?.linkCost,
            randomHash: announce.randomHash,
            routeFailure: existing?.routeFailure,
            routeRetry: existing?.routeRetry
        )
        // The chosen relay, the previous one and the MagHop inbox are never evicted: they are
        // used by address.
        let kept: Set<Data> = Set([chosenRelay, previousRelay?.destination, configuration.magHopInbox].compactMap { $0 })
        if relays.count > Self.relayCapacity,
           let oldest = relays.filter({ !kept.contains($0.key) }).min(by: { $0.value.heardAt < $1.value.heardAt })?.key {
            relays[oldest] = nil
        }
        if !seeded, let interface {
            notePath(packet: packet, announce: announce, on: interface, at: time)
            refreshRelayRoute(destination, at: time, isPathResponse: isPathResponse)
            if selectedRelay == destination, existing?.announce.pathHops != info.pathHops {
                relayReported = false
            }
            log("ANNOUNCE <  propagation node \(info.node.name.map { "\"\($0)\"" } ?? "-")  dest=\(destination.hex)"
                + "  hops=\(info.pathHops)  stamp cost \(info.node.requiredStampCost)\(info.node.isEnabled ? "" : "  (disabled)")")
            emit(.propagationNode(PropagationNodeAnnouncement(
                destination: destination,
                name: info.node.name,
                heardAt: heardAt,
                hops: info.pathHops,
                stampCost: info.node.requiredStampCost,
                isEnabled: info.node.isEnabled,
                rawPacket: packet.raw,
                transferLimit: info.node.transferLimit
            )))
            updateRelaySelection()
            relayBecameAvailable()
        }
        return true
    }

    /// Selects the node for offline delivery and reports it when it changes. A node heard
    /// after an inbox check found none starts a check, and so does the preferred relay when it
    /// was not checked on this connection yet. With a specific relay, the selection is
    /// that relay once it is known, whatever its failures, and nothing before. In Off, nothing.
    ///
    /// - Parameter afresh: Whether the relay in use gets no advantage over the others.
    func updateRelaySelection(afresh: Bool = false) {
        if relaysAreOff {
            guard selectedRelay != nil || !relayReported else { return }
            selectedRelay = nil
            relayReported = true
            emit(.relay(nil))
            return
        }
        let chosen: Data?
        if let specific = chosenRelay {
            chosen = relays[specific] == nil ? nil : specific
        } else {
            chosen = relaySelector.select(
                relays.values.map(\.candidate), current: afresh ? nil : selectedRelay, now: now(), failures: relayFailures,
                preferred: preferredRelay
            )?.destinationHash
        }
        if chosen != nil, chosenRelayLookup.destination != nil {
            chosenRelayFound()
        }
        guard chosen != selectedRelay || !relayReported else { return }
        let previous = selectedRelay
        selectedRelay = chosen
        relayReported = true
        let selection = chosen.flatMap { relays[$0] }.map {
            RelaySelection(
                destination: $0.announce.destinationHash, name: $0.announce.node.name, hops: $0.announce.pathHops,
                transferLimit: $0.announce.node.transferLimit, syncLimit: $0.announce.node.syncLimit
            )
        }
        log("RELAY \(chosen.map { "selected \($0.hex)" } ?? "none available")")
        emit(.relay(selection))
        if previous == nil, chosen != nil, lastSyncFailure == .noRelay, isConnected {
            syncWanted = true
        }
        if chosen != previous {
            wantPreferredInboxCheckIfDue()
        }
    }

    // MARK: Inbox checks

    /// Asks for an automatic inbox check every `inboxCheckInterval` seconds while the app is in
    /// the foreground (`publicHubAccess == .afterDelay`) and connected. The interval counts from
    /// the latest check of any kind, so it never stacks on a foreground or manual check; a tick
    /// is skipped while a check runs or a failure back-off is pending.
    func tickPeriodicInboxCheck(at time: Date) {
        let interval = configuration.inboxCheckInterval
        guard interval > 0, running, isConnected, !relaysAreOff, publicHubAccess == .afterDelay else { return }
        guard inboxSync == nil, syncRetryAt == nil, !syncWanted else { return }
        guard let last = lastInboxActivity else {
            lastInboxActivity = time
            return
        }
        guard time.timeIntervalSince(last) >= interval else { return }
        lastInboxActivity = time
        log("INBOX periodic check")
        requestInboxSync(userInitiated: false)
    }

    /// Asks for an inbox check. A check the user asks for runs even shortly after another. With
    /// a specific relay, a check the user asks for while that relay is being checked is the
    /// same check: there is never a parallel attempt. In Off, nothing is checked.
    func requestInboxSync(userInitiated: Bool) {
        guard !relaysAreOff else {
            log("INBOX not checked: relay selection is Off")
            return
        }
        if userInitiated, let chosen = chosenRelay, let run = inboxSync, !run.isPreviousRelay, run.node == chosen {
            log("INBOX \(chosen.hex) is being checked already")
            return
        }
        syncWanted = true
        if userInitiated {
            syncWantedByUser = true
        }
        startInboxSyncIfWanted()
    }

    /// Whether the latest automatic check started less than `automaticSyncInterval` ago, or less than
    /// `returnSyncInterval` when we came back since. One in the future (the clock was set back) does
    /// not count, or it would hold back every check.
    func isWithinAutomaticSyncInterval(at time: Date) -> Bool {
        guard let last = lastAutomaticSync else { return false }
        let elapsed = time.timeIntervalSince(last)
        let hasReturned = returnedAt.map { $0 > last } ?? false
        let interval = hasReturned ? min(configuration.returnSyncInterval, configuration.automaticSyncInterval) : configuration.automaticSyncInterval
        return elapsed >= 0 && elapsed < interval
    }

    /// Forgets an automatic check asked for while the one that just ended ran: that one did its
    /// work. Without this, it would follow as soon as `automaticSyncInterval` is over.
    func dropInboxCheckAskedMeanwhile() {
        guard !syncWantedByUser, isWithinAutomaticSyncInterval(at: now()) else { return }
        syncWanted = false
    }

    /// Starts the inbox check that was asked for, when connected and a node is known.
    ///
    /// An automatic check waits until `automaticSyncInterval` after the previous one, also across
    /// a relaunch.
    ///
    /// The check tries the selected node first, then the next ones of the ranking, up to
    /// `maximumRelayNodesPerAttempt`. Nodes backing off after recent failures are left out of
    /// automatic checks; a check the user asks for tries them too. When nodes are known but
    /// none can be tried or none answers, the engine reports `.relayUnreachable` with the time
    /// of its next automatic check, never `.noRelay`.
    ///
    /// After a connect, a check that resumes an interrupted one (`inboxResumeWanted`) starts at
    /// once, even within `automaticSyncInterval` of the previous automatic check. It is still an
    /// automatic check: nodes backing off after failures are left out. The check the
    /// preferred relay waits for (`wantPreferredInboxCheckIfDue()`) skips that interval too,
    /// since the previous automatic check went to another relay.
    func startInboxSyncIfWanted() {
        guard syncWanted || preferredInboxCheckWanted, !relaysAreOff, inboxSync == nil, running, isConnected else { return }
        let time = now()
        let preferredDue = canCheckPreferredInbox(at: time)
        preferredInboxCheckWanted = preferredDue
        guard syncWanted || preferredDue else { return }
        let byUser = syncWantedByUser
        let resuming = !byUser && inboxResumeOnConnect && inboxResumeWanted
        if !byUser, !resuming, !preferredDue, isWithinAutomaticSyncInterval(at: time) {
            // Postponed, not dropped: the tick comes back here until the interval is over.
            inboxResumeOnConnect = false
            return
        }
        let order = inboxSyncOrder(ignoringBackoff: byUser)
        guard let node = order.first else {
            if let deadline = relayDiscoveryDeadline, time < deadline, !(byUser && chosenRelay != nil) {
                // Just connected: give the network a moment to announce a node. Try again with a
                // chosen relay looks for it at once instead.
                return
            }
            syncWanted = false
            syncWantedByUser = false
            inboxResumeOnConnect = false
            if let chosen = chosenRelay {
                reportChosenRelayUnavailable(chosen, at: time, byUser: byUser)
                if !byUser {
                    startPreviousRelayCheckIfDue(afterChecking: nil)
                }
                return
            }
            if let retryAt = relaySelector.nextRetry(
                relays.values.map(\.candidate), now: time, failures: relayFailures, preferred: preferredRelay
            ) {
                log("INBOX every propagation node is backing off after failures; next check at \(clock.string(from: retryAt))")
                reportSyncUnreachable(retryAt: retryAt)
            } else {
                lastSyncFailure = .noRelay
                log("INBOX no propagation node is known")
                emit(.inboxSync(.failed(.noRelay)))
            }
            if !byUser {
                startPreviousRelayCheckIfDue(afterChecking: nil)
            }
            return
        }
        syncWanted = false
        syncWantedByUser = false
        preferredInboxCheckWanted = false
        inboxResumeOnConnect = false
        syncRetryAt = nil
        syncRetryNodes.removeAll()
        if !byUser {
            lastAutomaticSync = time
        }
        lastInboxActivity = time
        var run = InboxSyncRun(node: node, order: order, userInitiated: byUser)
        run.resumed = resuming || inboxResumeWanted
        if run.resumed {
            run.carried = inboxCarriedCompleted
        } else {
            inboxCarriedCompleted = 0
        }
        inboxSync = run
        log("INBOX checking \(node.hex)\(byUser ? " (asked by the user)" : "")\(resuming ? " (resuming the interrupted check)" : "")"
            + (order.count > 1 ? ", then \(order.dropFirst().map(\.hex).joined(separator: ", "))" : ""))
        emit(.inboxSync(.checking))
        openInboxLink()
    }

    /// The nodes an inbox check tries, in order: the selected node first, then the ranking. The
    /// preferred relay comes before the selected one, so a check the user asks for tries it first
    /// even while it backs off and another relay is in use. With a specific relay, that relay
    /// alone once it is known, and only after its back-off for an automatic check.
    ///
    /// - Parameter ignoringBackoff: Whether nodes backing off after failures are included, for
    ///   a check the user asked for.
    func inboxSyncOrder(ignoringBackoff: Bool) -> [Data] {
        if let chosen = chosenRelay {
            guard relays[chosen] != nil else { return [] }
            if !ignoringBackoff, let end = relayBackoffEnd(of: chosen),
               end > now() {
                return []
            }
            return [chosen]
        }
        let candidates = relays.values.map(\.candidate)
        let ranked = relaySelector.ranked(
            candidates, now: now(), failures: ignoringBackoff ? PropagationNodeSelector.FailureLog() : relayFailures,
            preferred: preferredRelay
        ).map(\.destinationHash)
        var order = ranked
        if order.first != preferredRelay, let selected = selectedRelay, let index = order.firstIndex(of: selected) {
            order.remove(at: index)
            order.insert(selected, at: 0)
        }
        return Array(order.prefix(max(1, configuration.maximumRelayNodesPerAttempt)))
    }

    /// Opens, or reuses, the link to the node the inbox check is trying now.
    func openInboxLink() {
        guard let run = inboxSync, isConnected, let relay = relays[run.node] else {
            if let run = inboxSync {
                inboxNodeFailed(run.node, reason: "the node is no longer known")
            }
            return
        }
        if run.node == preferredRelay {
            preferredInboxAttemptedAt = now()
        }
        switch ensureLink(
            .relay(run.node), publicKey: relay.announce.publicKey, linkCost: relay.linkCost,
            nextHop: nil, hops: relay.announce.pathHops
        ) {
        case .active(let linkID):
            requestInboxList(on: linkID)
        case .pending:
            break
        case .unavailable:
            inboxNodeFailed(run.node, reason: "no link can be opened now")
        }
    }

    /// Handles a node that could not be reached during an inbox check: it backs off, and the
    /// check moves on to the next node, or ends with `.relayUnreachable` when none is left.
    func inboxNodeFailed(_ node: Data, reason: String, recordFailure: Bool = true) {
        guard var run = inboxSync, run.node == node else { return }
        if run.isPreviousRelay {
            endPreviousRelayCheck(run, succeeded: false, reason: reason, recordFailure: recordFailure)
            return
        }
        let time = now()
        if recordFailure { relayFailures.recordFailure(of: node, at: time) }
        reportRelayActivity(node, .checkFailed)
        run.tried.append(node)
        log("INBOX \(node.hex) unreachable: \(reason)")
        if canCheckPreferredInbox(at: time), let preferred = preferredRelay, !run.order.contains(preferred) {
            // Selected while this check ran: the check goes on with it instead of failing.
            run.order.insert(preferred, at: 0)
        }
        if let next = run.order.first(where: { !run.tried.contains($0) }) {
            run.node = next
            run.phase = .linking
            if next == preferredRelay {
                preferredInboxCheckWanted = false
            }
            inboxSync = run
            log("INBOX trying \(next.hex)")
            openInboxLink()
            updateRelaySelection()
            return
        }
        inboxSync = nil
        lastInboxActivity = now()
        if resumedCheckFailed(run) {
            inboxResumeWanted = false
        }
        updateRelaySelection()
        syncRetryNodes = Set(run.tried)
        // A missing path backs off like an unanswered handshake; a new route retries earlier.
        let retryAt = relaySelector.nextRetry(
            relays.values.map(\.candidate), now: time, failures: relayFailures, preferred: preferredRelay
        ) ?? time.addingTimeInterval(configuration.relaySelection.failureBackoff)
        log("INBOX failed: no propagation node answered; next check at \(clock.string(from: retryAt))")
        reportSyncUnreachable(retryAt: retryAt)
        continueInboxChecks(after: run)
    }

    /// Reports that the chosen relay cannot be checked now: never heard (it is looked for with a
    /// path request, and `.noRelay` lets its first announce start a check), or backing off after
    /// failures (`.relayUnreachable` with the end of its back-off).
    ///
    /// Try again (`byUser`) on a relay never heard looks for it and reports `.lookingForRelay`
    /// (see `startChosenRelayLookup`); an automatic check while that lookup waits stays quiet.
    func reportChosenRelayUnavailable(_ chosen: Data, at time: Date, byUser: Bool) {
        guard relays[chosen] != nil else {
            if byUser {
                startChosenRelayLookup(chosen, at: time)
                return
            }
            if chosenRelayLookup.userDeadline != nil {
                return
            }
            requestChosenRelayPathIfUnknown(restart: false)
            lastSyncFailure = .noRelay
            log("INBOX chosen relay \(chosen.hex) not heard yet")
            emit(.inboxSync(.failed(.noRelay)))
            return
        }
        let retryAt = relayBackoffEnd(of: chosen)
            ?? time.addingTimeInterval(configuration.relaySelection.failureBackoff)
        log("INBOX chosen relay \(chosen.hex) is backing off after failures; next check at \(clock.string(from: retryAt))")
        reportSyncUnreachable(retryAt: retryAt)
    }

    /// Reports that the known nodes did not answer and schedules the next automatic check.
    func reportSyncUnreachable(retryAt: Date) {
        lastSyncFailure = .unreachable
        syncRetryAt = retryAt
        emit(.inboxSync(.relayUnreachable(retryAt: retryAt)))
    }

    /// Starts the automatic check scheduled after unreachable nodes, when its time has come.
    func tickSyncRetry(at time: Date) {
        guard let retryAt = syncRetryAt, time >= retryAt, inboxSync == nil, isConnected else { return }
        syncRetryAt = nil
        lastAutomaticSync = nil
        syncWanted = true
    }

    /// Identifies on the node's link, if not yet done, and asks for the list of our messages.
    func requestInboxList(on linkID: Data) {
        guard var run = inboxSync, var link = links[linkID] else { return }
        let time = now()
        do {
            var output = LinkInitiator.Output()
            if !link.identified {
                output = try link.initiator.identify(as: identity, at: time)
                link.identified = true
            }
            let sent = try link.initiator.request(
                path: LXMFPropagationSync.path, data: LXMFPropagationSync.Request.list.value,
                timeout: configuration.listTimeout(roundTrip: link.initiator.rtt), at: time
            )
            output.events += sent.output.events
            output.packets += sent.output.packets
            link.lastActivity = time
            links[linkID] = link
            run.phase = .listing(requestID: sent.requestID)
            run.listRequestedAt = time
            run.listWasSuspended = false
            inboxSync = run
            process(output, linkID: linkID)
        } catch {
            log("INBOX list request not sent: \(error)")
            endInboxSync(failure: .interrupted, resumable: true)
        }
    }

    /// Asks for the next batch of messages, or lets the node delete what we hold and ends the
    /// check when nothing is left to download (see `InboxBatchPlan`).
    ///
    /// Every request reports the messages held since the previous one as `haves`, so the node
    /// deletes a batch as soon as it is stored: the request for the next batch carries it, and
    /// after the last batch a purge request (`[nil, haves]`, as the reference client sends it).
    func requestNextBatch(on linkID: Data) {
        guard var run = inboxSync, var link = links[linkID] else { return }
        let downloaded = downloadedTransientIDs
        let awaiting = awaitingTransientIDs
        let limit = inboxTransferLimit(for: run.node, full: run.fullLimit)
        guard let request = InboxBatchPlan.next(
            listed: run.listed, downloaded: { downloaded.contains($0) }, awaitingStorage: { awaiting.contains($0) },
            acknowledged: run.acknowledged,
            batchSize: run.fullLimit ? InboxBatchPlan.fullBatchSize : configuration.syncBatchSize, transferLimit: limit
        ) else {
            finishInboxSync()
            return
        }
        switch request {
        case .download(let wants, let haves, _):
            run.pendingWants = wants
            run.acknowledged.formUnion(haves)
            log("INBOX asking for \(wants.count) messages up to \(Int(limit)) KB"
                + (haves.isEmpty ? "" : ", \(haves.count) held ones to delete"))
        case .purge(let haves):
            run.pendingWants = []
            run.acknowledged.formUnion(haves)
            log("INBOX letting the node delete \(haves.count) held messages")
        case .list:
            break
        }
        let time = now()
        do {
            let sent = try link.initiator.request(
                path: LXMFPropagationSync.path, data: request.value, timeout: configuration.syncRequestTimeout,
                maximumResponseSize: configuration.maximumInboxResponseSize, at: time
            )
            link.lastActivity = time
            links[linkID] = link
            run.phase = .downloading(requestID: sent.requestID)
            run.transferResource = nil
            run.transferReportedAt = nil
            run.transferReported = 0
            inboxSync = run
            process(sent.output, linkID: linkID)
        } catch {
            log("INBOX download request not sent: \(error)")
            endInboxSync(failure: .interrupted, resumable: true)
        }
    }

    /// The transfer limit of a download request to `node`, in kilobytes: the smaller limit of
    /// `InboxBatchPlan.transferLimit`, or with `full` the largest one.
    func inboxTransferLimit(for node: Data, full: Bool) -> Double {
        let announced = relays[node]?.announce.node
        if full {
            return InboxBatchPlan.fullTransferLimit(
                nodeSyncLimit: announced?.syncLimit, maximumResponseSize: configuration.maximumInboxResponseSize
            )
        }
        return InboxBatchPlan.transferLimit(
            configured: configuration.syncTransferLimit, nodeTransferLimit: announced?.transferLimit,
            nodeSyncLimit: announced?.syncLimit, maximumResponseSize: configuration.maximumInboxResponseSize
        )
    }

    /// Handles the node's answer to a list or download request.
    func inboxResponse(requestID: Data, response: MsgPackValue, linkID: Data) {
        guard var run = inboxSync else { return }
        switch run.phase {
        case .listing(let pending) where pending == requestID:
            switch LXMFPropagationSync.parseList(response) {
            case .failure(let error):
                log("INBOX list refused: \(error)")
                endInboxSync(failure: Self.syncFailure(for: error))
            case .success(let listed):
                run.listed = listed
                let awaiting = awaitingTransientIDs
                run.total = listed.filter { !downloadedTransientIDs.contains($0) && !awaiting.contains($0) }.count
                inboxSync = run
                log("INBOX \(listed.count) messages listed, \(run.total) new\(run.resumed ? " (resumed check)" : "")")
                if run.total > 0 {
                    reportInboxDownloading(run)
                }
                requestNextBatch(on: linkID)
            }
        case .downloading(let pending) where pending == requestID:
            switch LXMFPropagationSync.parseMessages(response) {
            case .failure(let error):
                log("INBOX download refused: \(error)")
                endInboxSync(failure: Self.syncFailure(for: error))
            case .success(let items):
                receiveDownloaded(items)
                // The downloaded IDs are saved at once: a relaunch must not ask for them again.
                emitPacingIfChanged()
                guard var current = inboxSync else { return }
                if current.pendingWants.isEmpty {
                    // The last request only let the node delete what we have.
                    finishInboxSync()
                } else if items.isEmpty {
                    let full = inboxTransferLimit(for: current.node, full: true)
                    if !current.fullLimit, inboxTransferLimit(for: current.node, full: false) < full {
                        // The node skips a message larger than the limit: ask again with the
                        // largest one. The node sorts by size, so the rest are as large.
                        log("INBOX the node sent none of the \(current.pendingWants.count) messages asked for; "
                            + "asking again up to \(Int(full)) KB")
                        current.fullLimit = true
                        inboxSync = current
                        requestNextBatch(on: linkID)
                        return
                    }
                    log("INBOX the node sent none of the \(current.pendingWants.count) messages asked for")
                    // A listed message may have expired on the node meanwhile: go on without it.
                    let skipped = current.pendingWants
                    current.listed.removeAll { skipped.contains($0) }
                    if hasDownloadLeft(current) {
                        current.total -= skipped.count
                        inboxSync = current
                        requestNextBatch(on: linkID)
                        return
                    }
                    endInboxSync(failure: .interrupted)
                } else {
                    reportInboxDownloading(current)
                    requestNextBatch(on: linkID)
                }
            }
        default:
            break
        }
    }

    /// Reports how many messages of the check are downloaded, counting those of the interrupted
    /// checks a resumed one continues. A quiet check of the previous relay reports nothing.
    func reportInboxDownloading(_ run: InboxSyncRun) {
        guard !run.isPreviousRelay else { return }
        emit(.inboxSync(.downloading(completed: run.carried + run.completed, total: run.carried + run.total)))
    }

    /// Follows the resource that carries the response to the download request in flight on the
    /// node's link, and reports how far it got (`InboxSyncState.transferring`): at once when the
    /// node advertises it, then at most every `inboxProgressInterval` while its parts arrive,
    /// and only when the fraction grew. Other resources, the list response, and the final purge
    /// are ignored.
    ///
    /// - Parameters:
    ///   - event: A transfer event of a link to a propagation node.
    ///   - node: The node of the link.
    func inboxTransfer(_ event: LinkTransfers.Event, node: Data) {
        guard var run = inboxSync, run.node == node, !run.isPreviousRelay, !run.pendingWants.isEmpty,
              case .downloading(let requestID) = run.phase else { return }
        let time = now()
        let fraction: Double
        switch event {
        case .resourceOffered(let advertisement, true):
            guard advertisement.requestID == requestID, run.transferResource == nil else { return }
            run.transferResource = advertisement.hash
            fraction = 0
        case .resourceProgress(let hash, let received, let total):
            guard hash == run.transferResource, total > 0 else { return }
            fraction = min(1, max(0, Double(received) / Double(total)))
            guard fraction > run.transferReported else { return }
            if let last = run.transferReportedAt, fraction < 1,
               time.timeIntervalSince(last) < configuration.inboxProgressInterval {
                return
            }
        default:
            return
        }
        run.transferReportedAt = time
        run.transferReported = fraction
        inboxSync = run
        emit(.inboxSync(.transferring(
            completed: run.carried + run.completed, total: run.carried + run.total,
            batch: run.pendingWants.count, fraction: fraction
        )))
    }

    /// Opens and delivers downloaded messages.
    ///
    /// A message reported to the app as new counts as held only once the app confirms it
    /// stored (`confirmInboxStored`), when the app asked for that
    /// (`requireInboxStorageConfirmation`): until then the node keeps it, and a relaunch
    /// downloads it again. Every other message counts as held at once, so the node may delete
    /// it: one that does not open, is not for us, comes from a blocked source, or is a receipt,
    /// a reaction, or a profile message; asking again would not change the outcome.
    func receiveDownloaded(_ items: [Data]) {
        guard var run = inboxSync else { return }
        let time = now()
        for item in items {
            let transientID: Data
            var awaiting: Data?
            switch LXMFPropagationDownload.open(item, identity: identity) {
            case .success(let received):
                transientID = received.transientID
                lastInboundReport = nil
                if deliver(
                    received.deliveryData, linkID: Self.opportunisticLinkID, linkIdentity: nil,
                    route: .propagated, relay: run.node, at: time
                ) {
                    run.delivered += 1
                }
                if inboxWaitsForStorage, let report = lastInboundReport,
                   report.reported || awaitingStorage[report.hash] != nil {
                    awaiting = report.hash
                }
                lastInboundReport = nil
            case .failure(let failure):
                transientID = RNSHash.full(item)
                log("INBOX message \(transientID.hex) not opened: \(failure)")
            }
            if let hash = awaiting {
                awaitStorage(of: hash, transientID: transientID)
            } else {
                _ = downloadedTransientIDs.insert(transientID)
            }
            if run.pendingWants.contains(transientID) {
                run.completed += 1
            }
        }
        inboxSync = run
    }

    /// Makes downloaded messages that are reported as new wait for `confirmInboxStored` before
    /// they count as held.
    func requireInboxStorageConfirmation() {
        inboxWaitsForStorage = true
    }

    /// Most messages waiting for the app's storage confirmation; past it, the oldest wait is
    /// forgotten, and that message is downloaded again later (the app ignores a duplicate).
    static let maximumAwaitingStorage = 4096

    /// Remembers a downloaded message until the app confirms it stored.
    func awaitStorage(of messageHash: Data, transientID: Data) {
        if awaitingStorage[messageHash] == nil, awaitingStorage.count >= Self.maximumAwaitingStorage,
           let dropped = awaitingStorage.keys.first {
            awaitingStorage[dropped] = nil
        }
        awaitingStorage[messageHash, default: []].insert(transientID)
    }

    /// The transient IDs of the downloaded messages not confirmed stored yet.
    var awaitingTransientIDs: Set<Data> {
        awaitingStorage.values.reduce(into: Set<Data>()) { $0.formUnion($1) }
    }

    /// The app stored the messages with these hashes durably: they count as held from now on,
    /// and the node may delete them. A check in progress reports them with its next request;
    /// after the check ended, a purge request goes on the node's link while it is still open,
    /// otherwise the next check reports them.
    func confirmInboxStored(_ messageHashes: [Data]) {
        var confirmed: [Data] = []
        for hash in messageHashes {
            guard let transientIDs = awaitingStorage.removeValue(forKey: hash) else { continue }
            for transientID in transientIDs {
                downloadedTransientIDs.insert(transientID)
                confirmed.append(transientID)
            }
        }
        guard !confirmed.isEmpty else { return }
        emitPacingIfChanged()
        // During a check, its next request carries them.
        guard inboxSync == nil, let node = lastInboxNode else { return }
        sendPurge(confirmed, to: node)
    }

    /// Sends a purge request (`[nil, haves]`) on the open link to `node`, without waiting for
    /// its answer, as the reference client does after a download. Nothing is sent without an
    /// open link, nor in Off: the next check reports the messages instead.
    func sendPurge(_ haves: [Data], to node: Data) {
        guard !haves.isEmpty, !relaysAreOff,
              let (linkID, found) = links.first(where: { $0.value.purpose == .relay(node) }), found.initiator.isActive,
              var link = links[linkID] else { return }
        let time = now()
        do {
            let sent = try link.initiator.request(
                path: LXMFPropagationSync.path, data: LXMFPropagationSync.Request.purge(haves: haves).value,
                timeout: configuration.syncRequestTimeout, at: time
            )
            link.lastActivity = time
            links[linkID] = link
            log("INBOX letting \(node.hex) delete \(haves.count) messages stored after the check")
            process(sent.output, linkID: linkID)
        } catch {
            log("INBOX purge request not sent: \(error)")
        }
    }

    /// Handles a list or download request that got no answer.
    ///
    /// A node that opens the link but never sends the list does not work now, like one that
    /// does not answer a link request: it counts a failure and backs off, and the check goes on
    /// with the next node. Its link is closed when nothing else uses it, since the node may have
    /// restarted and forgotten it. Not after a suspension, when the answer may have come unread,
    /// nor once a list arrived: the check then resumes.
    func inboxRequestFailed(requestID: Data, failure: LinkRequestFailure, linkID: Data) {
        guard let run = inboxSync else { return }
        switch run.phase {
        case .listing(let pending) where pending == requestID && failure == .timedOut && !run.listWasSuspended:
            inboxNodeFailed(run.node, reason: "no answer to the list request")
            if !isInUse(linkID) {
                closeLink(linkID, reason: "the node did not send the list")
            }
        case .listing(let pending) where pending == requestID, .downloading(let pending) where pending == requestID:
            log("INBOX request failed: \(failure)")
            endInboxSync(failure: .interrupted, resumable: true)
        default:
            break
        }
    }

    /// Ends the inbox check in progress successfully.
    func finishInboxSync() {
        guard let run = inboxSync else { return }
        if run.isPreviousRelay {
            endPreviousRelayCheck(run, succeeded: true, reason: "")
            return
        }
        inboxSync = nil
        dropInboxCheckAskedMeanwhile()
        lastInboxActivity = now()
        lastSyncFailure = nil
        syncRetryAt = nil
        inboxResumeWanted = false
        inboxCarriedCompleted = 0
        inboxResumeFailures = []
        lastInboxNode = run.node
        notePreferredInboxChecked(run.node, at: now())
        // Messages confirmed stored while the last request was in flight.
        let late = run.listed.filter { downloadedTransientIDs.contains($0) && !run.acknowledged.contains($0) }
        sendPurge(late, to: run.node)
        relayFailures.recordSuccess(of: run.node)
        log("INBOX done: \(run.delivered) new messages")
        reportRelayActivity(run.node, .checkSucceeded)
        emit(.inboxSync(.finished(at: now(), downloaded: run.delivered)))
        emitPacingIfChanged()
        continueInboxChecks(after: run)
    }

    /// Ends the inbox check in progress with a failure.
    ///
    /// - Parameters:
    ///   - failure: What the user is told.
    ///   - resumable: Whether the check was cut off (link or connection lost, app suspended,
    ///     engine stopped, request unanswered) rather than refused. With messages left to
    ///     download or not listed yet, the next connect then resumes it at once
    ///     (`inboxResumeWanted`); any other end clears that wish.
    func endInboxSync(failure: InboxSyncFailure, resumable: Bool = false) {
        guard let run = inboxSync else { return }
        if run.isPreviousRelay {
            endPreviousRelayCheck(run, succeeded: false, reason: "\(failure)")
            return
        }
        inboxSync = nil
        dropInboxCheckAskedMeanwhile()
        lastInboxActivity = now()
        lastSyncFailure = failure
        lastInboxNode = run.node
        inboxResumeWanted = resumable && hasDownloadLeft(run) && !resumedCheckFailed(run)
        inboxCarriedCompleted = inboxResumeWanted ? run.carried + run.completed : 0
        // Still connected (a link found dead after the app was suspended, a request that got
        // no answer): resume at once. Each failure of a resumed check counts, so this stops
        // after `maximumInboxResumeFailures`.
        let resumeNow = inboxResumeWanted && running && isConnected
        if resumeNow {
            inboxResumeOnConnect = true
            syncWanted = true
        }
        log("INBOX failed: \(failure)" + (resumeNow ? "; resuming at once" : inboxResumeWanted ? "; resuming on the next connect" : ""))
        reportRelayActivity(run.node, .checkFailed)
        emit(.inboxSync(.failed(failure)))
        continueInboxChecks(after: run)
    }

    /// Whether a check still had messages to download, or had not listed them yet.
    func hasDownloadLeft(_ run: InboxSyncRun) -> Bool {
        switch run.phase {
        case .linking, .listing:
            return true
        case .downloading:
            let awaiting = awaitingTransientIDs
            return run.listed.contains { !downloadedTransientIDs.contains($0) && !awaiting.contains($0) }
        }
    }

    /// Counts the failure of a resumed check, unless the engine is stopped or offline (a
    /// suspension or a lost connection is not the node's fault). Returns true once
    /// `maximumInboxResumeFailures` resumed checks failed within `inboxResumeFailureWindow`:
    /// the interrupted check then waits for the normal schedule and the relay back-off.
    func resumedCheckFailed(_ run: InboxSyncRun) -> Bool {
        guard run.resumed, running, isConnected else { return false }
        let time = now()
        let window = max(0, configuration.inboxResumeFailureWindow)
        inboxResumeFailures = inboxResumeFailures.filter { time.timeIntervalSince($0) < window && $0 <= time }
        inboxResumeFailures.append(time)
        guard inboxResumeFailures.count >= max(1, configuration.maximumInboxResumeFailures) else { return false }
        log("INBOX \(inboxResumeFailures.count) resumed checks failed within \(Int(window)) s; back to the normal schedule")
        inboxResumeFailures = []
        return true
    }

    /// The failure a node's answer means for the user.
    static func syncFailure(for error: LXMFPropagationSync.ResponseError) -> InboxSyncFailure {
        switch error {
        case .node(.noIdentity), .node(.noAccess):
            return .refused
        default:
            return .interrupted
        }
    }
}
