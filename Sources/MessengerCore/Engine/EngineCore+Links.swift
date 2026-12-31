// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Links the engine opens: to a recipient for direct delivery, and to a propagation node for
/// deposits and inbox checks.
///
/// Links are opened on demand, at most `maximumOutboundLinks` at a time, reused while they
/// last, closed after `linkIdleTimeout` without use, and closed politely (LINKCLOSE) when the
/// engine stops. Each link is bound to the server it was opened on: every packet of the link
/// goes there, and packets of the link from another server are dropped. They die with the
/// connection of that server.
extension EngineCore {
    /// What `ensureLink` found.
    enum LinkAvailability: Equatable {
        /// An established link.
        case active(Data)
        /// A link is being opened or waits for its proof.
        case pending
        /// No link can be opened now (too many links, or no key for the destination).
        case unavailable
    }

    /// The established link for `purpose`, or starts opening one.
    ///
    /// - Parameters:
    ///   - purpose: What the link is for.
    ///   - publicKey: The 64-byte public key of the destination's identity.
    ///   - linkCost: The key stamp cost the destination announced.
    ///   - nextHop: The transport ID to address the request to, or nil, when no server knows
    ///     a path; otherwise the path's next hop is used.
    ///   - hops: Hops to the destination, when no server knows a path.
    ///   - chosen: A faster route for a file, instead of the path (`EngineCore+TransferRates`).
    func ensureLink(
        _ purpose: OutboundLinkPurpose,
        publicKey: Data,
        linkCost: Double?,
        nextHop: Data?,
        hops: Int,
        chosen: LinkRoute? = nil
    ) -> LinkAvailability {
        if let (linkID, link) = links.first(where: { $0.value.purpose == purpose }) {
            if link.initiator.isActive {
                links[linkID]?.lastActivity = now()
                return .active(linkID)
            }
            if link.initiator.state == .pending {
                return .pending
            }
        }
        if openingLinks[purpose] != nil {
            return .pending
        }
        guard isConnected else { return .unavailable }
        let isChosen = chosen.map { connections[$0.interface]?.number == $0.connection } ?? false
        guard let (interface, nextHop, hops) = isChosen
                ? chosen.map({ ($0.interface, $0.nextHop, $0.hops) }) : linkRoute(for: purpose, nextHop: nextHop, hops: hops) else {
            return .pending
        }
        guard let connection = connections[interface] else { return .unavailable }
        if links.count + openingLinks.count >= max(1, configuration.maximumOutboundLinks) {
            // Make room by closing a link nobody uses.
            guard let idle = links.first(where: { !isInUse($0.key) })?.key else {
                // Every link is busy: wait for one to close (`resumeLinkWaiters`).
                return .pending
            }
            closeLink(idle, reason: "making room for another link")
        }
        let run = runNumber
        let number = connection.number
        let mtu = linkMTU(to: purpose.destination, through: interface)
        // An inbox response carries a whole message and what the node adds around it.
        let transfers = LinkTransfers.Configuration(
            maximumResourceSize: configuration.maximumInboxResponseSize,
            largeResourceBudget: configuration.maximumLargeIncomingBytes,
            largePacketTimeout: configuration.largePacketTimeout
        )
        let establishmentTimeout = configuration.linkEstablishmentTimeout
        let clock = now
        log("LINK opening to \(purpose.destination.hex) (\(hops) hops\(nextHop.map { ", via \($0.hex)" } ?? "")"
            + "\(servers.count > 1 ? ", through \(interface)" : ""))")
        let route = LinkRoute(interface: interface, connection: number, nextHop: nextHop, hops: hops)
        let task = Task { [weak self] in
            let initiator = try? await LinkInitiator.open(
                destinationHash: purpose.destination,
                destinationPublicKey: publicKey,
                linkCost: linkCost,
                nextHop: nextHop,
                hops: max(1, hops),
                mtu: mtu,
                establishmentTimeout: establishmentTimeout,
                configuration: transfers,
                clock: clock
            )
            await self?.linkOpened(initiator, purpose: purpose, run: run, route: route)
        }
        openingLinks[purpose] = OpeningLink(route: route, isChosen: isChosen, task: task)
        return .pending
    }

    /// Adopts a newly learned path without interrupting an established link or resending
    /// a deposit that could already be on the relay. A relay that failed is tried again at once
    /// on a new route, and once on the same route when the path answers our own request.
    ///
    /// - Parameters:
    ///   - node: The relay.
    ///   - time: The current time.
    ///   - isPathResponse: Whether the path came as the answer to a path request, not as a
    ///     broadcast.
    func refreshRelayRoute(_ node: Data, at time: Date, isPathResponse: Bool) {
        guard router.hasFreshPath(to: node, at: time), let path = router.path(to: node, at: time),
              let connection = connections[path.interface] else { return }
        let route = LinkRoute(interface: path.interface, connection: connection.number, nextHop: path.nextHop, hops: path.hops)
        let purpose = OutboundLinkPurpose.relay(node)
        if let opening = openingLinks[purpose], !opening.route.usesSameTransport(as: route) {
            opening.task.cancel()
            openingLinks[purpose] = nil
            resumePathWaiters(for: node)
        } else if let (id, link) = links.first(where: { $0.value.purpose == purpose }),
                  link.initiator.state == .pending, !link.route.usesSameTransport(as: route) {
            // No data has left on this link. Ignore a late proof for its old link ID.
            links[id] = nil
            log("LINK to \(node.hex) restarting on the new relay path")
            resumePathWaiters(for: node)
        }

        guard let failure = relays[node]?.routeFailure else { return }
        let asked = relays[node]?.routeRetry == .asked
        switch failure {
        case .unanswered(let previous):
            // A repeated broadcast on the failed route cannot waive the relay backoff. The answer
            // to the request sent after the failure can, once: a server that had lost the relay
            // finds it again while it answers.
            guard previous.interface != route.interface || previous.nextHop != route.nextHop
                    || (asked && isPathResponse) else { return }
        case .missing:
            // Any current path ends a missing one: it comes from a path response or an announce.
            break
        }
        if asked {
            let failures = relayFailures.entries[node]?.count ?? 1
            relays[node]?.routeRetry = .granted(failures: failures, since: time)
            log("RELAY \(node.hex) has a path again; trying it once more")
        }
        if node == preferredRelay {
            // Tried again at once, but still to be proven: its check runs, and deposits wait for
            // that before they go to it.
            relayFailures.setRetryTime(of: node, to: time)
        } else {
            relayFailures.recordSuccess(of: node)
        }
        relays[node]?.routeFailure = nil
        guard chosenRelay == nil || chosenRelay == node else { return }
        if syncRetryAt != nil, syncRetryNodes.contains(node) {
            syncRetryAt = time
            tickSyncRetry(at: time)
            startInboxSyncIfWanted()
        }
        if asked {
            // What went on to another relay comes back to this one only if that one fails too.
            inboxSync?.tried.removeAll { $0 == node }
        }
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            // A deposit still being prepared for another relay goes there: once ready, it would
            // choose between both again and could wait for a second handshake here.
            if case .depositPreparing = message.phase { continue }
            guard case .retryWait = message.phase else {
                if asked { outbound[id]?.unreachableNodes.removeAll { $0 == node } }
                continue
            }
            guard message.stage == .relay, message.lastRelayFailure == .unreachable,
                  message.unreachableNodes.contains(node), !message.depositUnconfirmed,
                  isWithinWindow(message) else { continue }
            retryNow(id, direct: false)
        }
    }

    /// Handles a relay link whose handshake went unanswered: asks for a new path to the relay,
    /// which gets one more try when the answer comes (`refreshRelayRoute`). Nothing waits for it:
    /// the inbox check and the deposits go on to the next relay at once.
    ///
    /// A server can lose a relay that restarted, or keep an old route to it, while we still hold
    /// the path; it drops our link requests until someone asks for the path. Within
    /// `pathRequestGate` of an earlier request nothing is asked: that answer is still recent.
    ///
    /// - Parameters:
    ///   - node: The relay.
    ///   - link: The link that closed.
    /// - Returns: Whether this counts as a new failure. The second try does not: the relay backs
    ///   off again from now, as long as after the first one, and no path is asked for, so a relay
    ///   gets at most two link requests before each back-off.
    func relayLinkUnanswered(_ node: Data, link: OutboundLink) -> Bool {
        let retry = relays[node]?.routeRetry
        relays[node]?.routeFailure = .unanswered(link.route)
        relays[node]?.routeRetry = nil
        if case .granted(let failures, let since) = retry,
           link.initiator.requestedAt.timeIntervalSince(since) < configuration.pathRequestGate {
            log("RELAY \(node.hex) did not answer on the new path either")
            relayFailures.recordSuccess(of: node)
            relayFailures.restore(node, count: failures, last: now())
            return false
        }
        if chosenRelay == nil || chosenRelay == node, requestPath(for: node) {
            relays[node]?.routeRetry = .asked
        }
        return true
    }

    /// Replaces a link request to a contact that is still without an answer when the contact made a
    /// new announce, by one on the route of that announce. A request that left less than
    /// `proofGrace` ago stays: its answer may be on its way.
    func replaceUnansweredLink(to destination: Data, at time: Date) {
        let purpose = OutboundLinkPurpose.delivery(destination)
        guard let (linkID, link) = links.first(where: { $0.value.purpose == purpose && $0.value.initiator.state == .pending }),
              time.timeIntervalSince(link.initiator.requestedAt) >= proofGrace(for: destination),
              // Not a link beside a relay: a message there may have no attempt left for another one.
              outbound.values.contains(where: { $0.destination == destination && $0.phase == .linking }) else { return }
        // As the reference does with a link whose proof never came, nothing is sent.
        setAsideRequest(linkID, to: destination, at: time)
        log("LINK \(linkID.hex) to \(destination.hex) had no answer; opening a new one on the new announce")
        resumePathWaiters(for: destination)
    }

    /// Uses only a path learned on a live connection for a relay. Direct links can fall
    /// back to the stored route after giving multiple servers time to answer.
    func linkRoute(for purpose: OutboundLinkPurpose, nextHop: Data?, hops: Int) -> (InterfaceID, Data?, Int)? {
        let destination = purpose.destination
        let time = now()
        let online = onlineInterfaces
        if case .relay = purpose, !router.hasFreshPath(to: destination, at: time) {
            if linkPathWaits[purpose] == nil {
                linkPathWaits[purpose] = time.addingTimeInterval(max(0, configuration.linkPathWait))
                log("LINK to \(destination.hex) waits for a current relay path")
                requestPath(for: destination)
            }
            return nil
        }
        switch router.route(to: destination, at: time) {
        case .path(let interface, let pathHops, let pathNextHop):
            linkPathWaits[purpose] = nil
            return (interface, pathNextHop, pathHops)
        case .unknown:
            // The path went meanwhile; the request asks for it again or ends.
            if case .notifier = purpose { return nil }
            guard let first = online.first else { return nil }
            if online.count > 1 {
                if let until = linkPathWaits[purpose] {
                    guard time >= until else { return nil }
                } else if configuration.linkPathWait > 0 {
                    linkPathWaits[purpose] = time.addingTimeInterval(configuration.linkPathWait)
                    log("LINK to \(destination.hex) waits for a path to choose a server")
                    requestPath(for: destination)
                    return nil
                }
            }
            linkPathWaits[purpose] = nil
            let heard = online.compactMap { id in router.lastHeard(destination, on: id).map { (id, $0) } }
            let chosen = heard.max { $0.1 < $1.1 }?.0 ?? first
            return (chosen, nextHop, hops)
        }
    }

    /// Registers a link whose request is ready and sends the request on its server; a link
    /// that could not be prepared fails its waiters.
    func linkOpened(_ initiator: LinkInitiator?, purpose: OutboundLinkPurpose, run: Int, route: LinkRoute) {
        // A cancelled search can finish after the replacement has started on the same connection.
        guard !Task.isCancelled, isCurrent(run), connections[route.interface]?.number == route.connection,
              let opening = openingLinks[purpose], opening.route == route else { return }
        openingLinks[purpose] = nil
        guard let initiator else {
            log("LINK to \(purpose.destination.hex) could not be prepared")
            linkFailed(purpose, linkID: nil, established: false, reason: "the link request could not be prepared")
            return
        }
        links[initiator.linkID] = OutboundLink(
            purpose: purpose, initiator: initiator, route: route, lastActivity: now(), isChosen: opening.isChosen
        )
        enqueue(initiator.requestPacket, purpose: .link("LINKREQUEST to \(purpose.destination.hex)"), on: [route.interface])
        if opening.isChosen {
            fileLinkRequested(initiator.linkID, to: purpose.destination, on: route)
        }
    }

    /// Whether a packet is addressed to one of our outbound links.
    func isOutboundLinkPacket(_ packet: Packet) -> Bool {
        (links[packet.destinationHash] ?? earlierRequest(packet.destinationHash))?.initiator.isAddressed(packet) ?? false
    }

    /// Bytes of the large resources arriving now (`ResourceTransfer.largeSize`), over every
    /// server and link, in both link directions: they share `maximumLargeIncomingBytes`.
    func largeIncomingBytes() -> Int {
        responders.values.reduce(0) { $0 + $1.largeIncomingBytes }
            + links.values.reduce(0) { $0 + $1.initiator.largeIncomingBytes }
    }

    /// Hands a packet to the responder of the server it came from. A resource offer may take
    /// what the large resources of the other servers and of our own links leave.
    func receiveOnResponder(_ packet: Packet, from interface: InterfaceID, at time: Date) {
        if packet.context == LinkPacket.Context.resourceAdvertisement, let own = responders[interface]?.largeIncomingBytes {
            // Computed first: the sum reads `responders`, which the assignment modifies.
            let budget = max(0, configuration.maximumLargeIncomingBytes - largeIncomingBytes() + own)
            responders[interface]?.largeResourceBudget = budget
        }
        if let output = responders[interface]?.receive(packet, at: time) {
            apply(output, on: interface)
        }
    }

    /// Hands a packet to its outbound link, when it came from the link's server.
    func receiveOnLink(_ packet: Packet, from interface: InterfaceID, at time: Date) {
        let linkID = packet.destinationHash
        guard var link = links[linkID] else {
            receiveOnEarlierRequest(packet, from: interface, at: time)
            return
        }
        guard link.interface == interface else {
            log("LINK \(linkID.hex): packet received through another server dropped")
            return
        }
        if packet.context == LinkPacket.Context.resourceAdvertisement {
            let others = largeIncomingBytes() - link.initiator.largeIncomingBytes
            link.initiator.setLargeResourceBudget(configuration.maximumLargeIncomingBytes - others)
        }
        if packet.context == LinkPacket.Context.resourceRequest || packet.context == LinkPacket.Context.resourceProof {
            connections[interface]?.queue.noteAnswer(on: linkID, rtt: link.initiator.rtt ?? 0)
        }
        if packet.context == LinkPacket.Context.resourceRequest {
            noteFileRequested(on: linkID, at: time)
        }
        // Keepalives and proofs do not count as use: only transfers keep a link from going idle.
        let output = link.initiator.receive(packet, at: time)
        links[linkID] = link
        process(output, linkID: linkID)
    }

    /// Runs the timers of the outbound links and closes the idle ones.
    func tickLinks(at time: Date) {
        for linkID in Array(links.keys) {
            guard var link = links[linkID] else { continue }
            if connections[link.interface]?.queue.holdsParts(of: linkID) == true {
                link.initiator.noteSendBacklog(at: time)
            }
            let output = link.initiator.tick(at: time)
            links[linkID] = link
            process(output, linkID: linkID)
            guard let current = links[linkID], current.initiator.isActive else { continue }
            guard !isInUse(linkID) else { continue }
            if relaysAreOff, case .relay = current.purpose {
                closeLink(linkID, reason: "relay selection is Off")
            } else if time.timeIntervalSince(current.lastActivity) >= configuration.linkIdleTimeout {
                closeLink(linkID, reason: "idle")
            }
        }
        closeSilentLinks(at: time)
        tickFileLinks(at: time)
        repeatLinkRequests(at: time)
        resumeLinkWaiters()
    }

    /// Whether a message or an inbox check uses the link.
    func isInUse(_ linkID: Data) -> Bool {
        guard let link = links[linkID] else { return false }
        if let run = inboxSync, link.purpose == .relay(run.node) { return true }
        if relayCopies.active?.linkID == linkID { return true }
        if case .notifier(_, let request) = link.purpose { return notifier.exchanges[request] != nil }
        return outboundOrder.contains { id in
            guard let message = outbound[id] else { return false }
            switch message.phase {
            case .linking:
                return link.purpose == .delivery(message.destination)
            case .directSending(let used):
                return used == linkID
            case .depositing(let node):
                return link.purpose == .relay(node)
            default:
                return false
            }
        }
    }

    /// Closes one outbound link with LINKCLOSE. The link is gone when the messages still on it
    /// move on, so each of them goes to another link or waits for its next attempt.
    func closeLink(_ linkID: Data, reason: String) {
        guard var link = links[linkID] else { return }
        log("LINK \(linkID.hex) to \(link.purpose.destination.hex) closing: \(reason)")
        let output = link.initiator.close(at: now())
        links[linkID] = link
        process(output, linkID: linkID)
    }

    /// Sends LINKCLOSE on every link, ours and those peers opened to us, and waits briefly
    /// for the packets to be written. Called when the engine stops.
    func closeLinksPolitely() async {
        guard isConnected else { return }
        for linkID in Array(links.keys) {
            closeLink(linkID, reason: "the messenger stops")
        }
        for id in onlineInterfaces {
            if let output = responders[id]?.closeAll(at: now()) {
                apply(output, on: id)
            }
        }
        let senders = connections.values.map(\.sender)
        for current in connections.values {
            current.queue.finish()
        }
        // Give the queues half a second to drain; the connections close right after. A write on
        // a stalled connection ends only when that closes, and waiting for a task cannot be
        // cancelled, so the first of the two ends the wait by finishing the stream. The wait has
        // a task of its own: a caller already cancelled (a background refresh that iOS ends
        // early) still gives the last packets their time.
        let (wait, end) = AsyncStream<Void>.makeStream()
        Task {
            for sender in senders {
                await sender.value
            }
            end.finish()
        }
        let timeout = Task {
            try? await Task.sleep(for: .milliseconds(500))
            end.finish()
        }
        await Task { for await _ in wait {} }.value
        timeout.cancel()
    }

    /// Forgets the outbound links of the connection `number` (nil: of every connection), when
    /// it is gone. Their work fails or requeues; links on other servers go on.
    ///
    /// - Parameter lost: Whether the other side ended the connection, and not the network, a
    ///   suspension of the device, or the engine. When that happens on the first large packets of a
    ///   link, they may be the cause, and the next links to its destination get the default MTU.
    func dropLinks(onConnection number: Int?, lost: Bool) {
        let opening = openingLinks.filter { number == nil || $0.value.route.connection == number }
        for (purpose, link) in opening {
            openingLinks[purpose] = nil
            link.task.cancel()
        }
        let dropped = links.filter { number == nil || $0.value.connection == number }
        for (linkID, link) in dropped {
            links[linkID] = nil
            if lost, link.initiator.transfers?.awaitsLargePackets == true {
                useDefaultMTU(for: link.purpose.destination, reason: "the connection ended on the first large packets")
            }
        }
        for (purpose, link) in opening {
            if case .relay = purpose { continue }
            if link.isChosen {
                fileLinkFailed(to: purpose.destination, on: link.route, reason: "the connection was lost")
                continue
            }
            linkFailed(purpose, linkID: nil, established: false, reason: "the connection was lost")
        }
        for (linkID, link) in dropped {
            // Pending relay work can resume on the next transport without blaming the relay.
            if case .relay = link.purpose, link.initiator.state == .pending { continue }
            if link.isChosen, link.initiator.state == .pending {
                fileLinkFailed(to: link.purpose.destination, on: link.route, reason: "the connection was lost")
                continue
            }
            if link.isChosen { fileLinkLost(linkID, to: link.purpose.destination, on: link.route, reason: "the connection was lost") }
            linkFailed(link.purpose, linkID: linkID, established: link.initiator.isActive || link.initiator.activatedAt != nil,
                       reason: "the connection was lost")
        }
    }

    /// Sends the packets of a link and handles its events.
    ///
    /// A link that closed leaves `links` before its events are handled: a message that fails
    /// with it then never picks it again. Every event is handled even when an earlier one
    /// closed the link, since each may settle another message.
    ///
    /// - Parameter message: The message that the packets carry, when it is Sent once they are written.
    func process(_ output: LinkInitiator.Output, linkID: Data, carrying message: UUID? = nil) {
        guard let link = links[linkID] else { return }
        let purpose = link.purpose
        noteFileParts(output.packets, on: linkID)
        defer { watchIncomingParts() }
        for packet in output.packets {
            let purpose = message.map { OutgoingPurpose.linkMessage($0, linkID: linkID) } ?? .link(Self.label(ofLinkPacket: packet))
            enqueue(packet, purpose: purpose, on: [link.interface])
        }
        if let transfers = link.initiator.transfers, transfers.largePacketsProven, (link.initiator.mtu ?? 0) > LinkRequest.defaultMTU {
            noteLargePacketsCrossed(link.interface)
        }
        if case .closed = link.initiator.state {
            links[linkID] = nil
            connections[link.interface]?.queue.dropParts(of: linkID)
            // Before the events: the first of them fails the files on the link, which would count as an
            // attempt. After a loss of large packets, `largePacketsLost` starts them again.
            if link.isChosen, link.initiator.activatedAt != nil, !output.events.contains(where: \.isLossOfLargePackets) {
                fileLinkLost(linkID, to: purpose.destination, on: link.route, reason: "the link closed")
            }
        }
        for event in output.events {
            switch event {
            case .established(let rtt, let mtu):
                log(String(format: "LINK %@ to %@ established, rtt %.3f s, mtu %d", linkID.hex, purpose.destination.hex, rtt, mtu))
                noteServerAnswer(rtt, on: link.route)
                if case .delivery(let destination) = purpose {
                    let requests = directAttempts.linkRequests.removeValue(forKey: destination)
                    noteLinkAnswer(rtt, from: destination, on: link.route, wasRepeated: requests != nil)
                    if fileLinkGivesWay(linkID, to: destination, rtt: rtt, mtu: mtu) { continue }
                }
                linkEstablished(linkID, purpose: purpose)
            case .stale:
                log("LINK \(linkID.hex) stale")
            case .closed(let reason):
                let wasActive = link.initiator.activatedAt != nil
                if link.isChosen, !wasActive {
                    fileLinkFailed(to: purpose.destination, on: link.route, reason: "the link closed (\(reason))")
                    continue
                }
                log("LINK \(linkID.hex) to \(purpose.destination.hex) closed: \(reason)")
                var isNewFailure = true
                if !wasActive, case .relay(let node) = purpose {
                    isNewFailure = relayLinkUnanswered(node, link: link)
                }
                linkFailed(purpose, linkID: linkID, established: wasActive, reason: "the link closed (\(reason))",
                           recordFailure: isNewFailure)
            case .transfer(let transfer):
                links[linkID]?.lastActivity = now()
                if case .largePacketsLost = transfer {
                    if !isNetworkGone(on: link.interface) {
                        noteLargePacketsLost(to: purpose.destination, through: link.interface)
                    }
                    if link.isChosen { leaveOut(link.route, to: purpose.destination, at: now()) }
                    largePacketsLost(linkID: linkID, purpose: purpose, interface: link.interface)
                    continue
                }
                linkTransfer(transfer, linkID: linkID, purpose: purpose)
            case .dropped(let reason):
                log("LINK \(linkID.hex): packet dropped: \(reason)")
            }
        }
    }

    /// Opens the links to a destination with the default MTU for `period`, or for `defaultMTUPeriod`.
    func useDefaultMTU(for destination: Data, period: TimeInterval? = nil, reason: String) {
        let period = min(period ?? .infinity, configuration.defaultMTUPeriod)
        log("LINK to \(destination.hex): \(reason); packets of \(LinkRequest.defaultMTU) B"
            + " for \(Int(period)) s")
        let until = now().addingTimeInterval(period)
        defaultMTUDestinations[destination] = max(until, defaultMTUDestinations[destination] ?? until)
    }

    /// Handles a link on which no large packet got through, while the link closes: the next
    /// links to the destination use the default MTU for `defaultMTUPeriod`, and the messages on
    /// this one go again at once. That is no failure of the recipient or of the relay, so it
    /// counts as none. An inbox check resumes when the link closes, as after any cut. Without a
    /// network, which explains the loss, the small packets last only `networkGoneMTUPeriod`.
    func largePacketsLost(linkID: Data, purpose: OutboundLinkPurpose, interface: InterfaceID) {
        if isNetworkGone(on: interface) {
            useDefaultMTU(for: purpose.destination, period: Self.networkGoneMTUPeriod, reason: "the network is gone")
        } else {
            useDefaultMTU(for: purpose.destination, reason: "no large packet got through")
        }
        for id in outboundOrder {
            guard var message = outbound[id] else { continue }
            switch message.phase {
            case .directSending(let used) where used == linkID:
                message.directTransfer = nil
                // The recipient answered the link: it is no silent one, and the wait for a relay
                // starts again with the next link.
                message.directSince = nil
            case .depositing where message.depositLink == linkID:
                message.depositTransfer = nil
                message.depositLink = nil
            default:
                continue
            }
            noteTransferInterrupted(&message)
            message.phase = .queued
            outbound[id] = message
            log("MESSAGE \(id): sending again in small packets")
            advance(id)
        }
    }

    /// Resumes the work that waited for a link.
    func linkEstablished(_ linkID: Data, purpose: OutboundLinkPurpose) {
        if case .notifier(_, let request) = purpose {
            sendNotifierRequest(request, on: linkID)
            return
        }
        if case .relay(let node) = purpose {
            relays[node]?.routeFailure = nil
            relays[node]?.routeRetry = nil
        }
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            switch (message.phase, purpose) {
            case (.linking, .delivery(let destination)) where destination == message.destination:
                sendDirect(id, on: linkID)
            case (.depositing(let node), .relay(let destination)) where node == destination && message.depositTransfer == nil:
                sendDeposit(id, on: linkID)
            default:
                break
            }
        }
        if case .relay(let node) = purpose, let run = inboxSync, run.node == node, run.phase == .linking {
            requestInboxList(on: linkID)
        }
    }

    /// Settles the work of a link that failed to open, or closed.
    ///
    /// - Parameters:
    ///   - purpose: What the link was for.
    ///   - linkID: The link, when it had been registered.
    ///   - established: Whether the link had been established.
    ///   - reason: Why, for the log.
    ///   - recordFailure: Whether a relay link that never opened counts as a relay failure;
    ///     false when the failure was already counted (`isFirstExpiryOfPathRequest(to:)`,
    ///     `relayLinkUnanswered(_:link:)`).
    ///
    /// Work that waits for a link fails only with a link that never opened: when an established
    /// one closes, it waits for another link, which is still to come (a message that just left
    /// the closed link, or one that found it stale).
    ///
    /// A relay link that never opened counts as one relay failure, whether its handshake went
    /// unanswered or no current path arrived within `linkPathWait`: a relay that ignores our
    /// path requests then backs off like one that ignores our link requests (5 minutes,
    /// doubling up to 60; less for the preferred relay), instead of being asked for its path at
    /// every path request gate.
    /// One unanswered path request counts once, however many path waits ended on it.
    /// A new route waives that back-off (see `refreshRelayRoute`).
    func linkFailed(
        _ purpose: OutboundLinkPurpose, linkID: Data?, established: Bool, reason: String, recordFailure: Bool = true
    ) {
        if let linkID {
            relayCopyLinkClosed(linkID)
        }
        // A link that does not open even with small packets: their size was not the problem.
        if !established { defaultMTUDestinations[purpose.destination] = nil }
        if case .notifier(_, let request) = purpose {
            notifierLinkFailed(request, established: established, reason: reason)
            return
        }
        // Count one failure even when an inbox check and several deposits share the link.
        if case .relay(let node) = purpose, !established, running, recordFailure {
            relayFailures.recordFailure(of: node, at: now())
        }
        // A link to a contact that did not open: the next one goes through another server that
        // heard the contact, if any.
        if case .delivery(let destination) = purpose, !established, running {
            router.markPathUnresponsive(destination)
        }
        if case .delivery(let destination) = purpose, !established {
            directAttempts.linkRequests[destination] = nil
        }
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            switch (message.phase, purpose) {
            case (.linking, .delivery(let destination)) where destination == message.destination && !established:
                directAttemptFailed(id, reason: reason)
            case (.directSending(let used), _) where used == linkID:
                directAttemptFailed(id, reason: reason)
            case (.depositing(let node), .relay(let destination)) where node == destination:
                if message.depositTransfer != nil, message.depositLink == linkID {
                    depositUnconfirmed(id, node: node, reason: reason)
                } else if message.depositTransfer == nil, !established {
                    relayUnreachable(id, node: node, reason: reason, recordFailure: false)
                }
            default:
                break
            }
        }
        if case .relay(let node) = purpose, let run = inboxSync, run.node == node {
            if run.phase == .linking {
                // No link: the next node, or a later check.
                if !established {
                    inboxNodeFailed(node, reason: reason, recordFailure: false)
                }
            } else {
                endInboxSync(failure: .interrupted, resumable: true)
                updateRelaySelection()
            }
        }
    }

    /// Routes an event of a link's transfers to the message or the inbox check it concerns.
    func linkTransfer(_ event: LinkTransfers.Event, linkID: Data, purpose: OutboundLinkPurpose) {
        if case .notifier(_, let request) = purpose {
            notifierTransfer(event, request: request)
            return
        }
        switch event {
        case .data(let plaintext, _, _):
            switch purpose {
            case .notifier:
                break
            case .relay(let node):
                if let code = LXMFPropagationSync.depositRejection(plaintext) {
                    depositRejected(on: linkID, node: node, code: code)
                }
            case .delivery(let destination):
                // A reply on the backchannel of a link we opened: signed by the recipient.
                let key = peers.entry(for: destination)?.recipient.publicKey
                deliver(plaintext, linkID: linkID, linkIdentity: key, route: .direct, at: now())
            }
        case .resourceReceived(let resource):
            if case .delivery(let destination) = purpose,
               let result = receiver.receive(resource: resource, linkID: linkID,
                                             linkIdentityPublicKey: peers.entry(for: destination)?.recipient.publicKey, at: now()) {
                report(result, route: .direct, at: now())
            }
        case .response(let requestID, let response, _):
            inboxResponse(requestID: requestID, response: response, linkID: linkID)
        case .requestFailed(let requestID, let failure):
            inboxRequestFailed(requestID: requestID, failure: failure, linkID: linkID)
        case .packetDelivered, .packetTimedOut, .resourceSent, .resourceFailed:
            transferOutcome(event, linkID: linkID)
        case .resourceOffered(let advertisement, let accepted):
            log("LINK \(linkID.hex): resource of \(advertisement.dataSize) B offered, \(accepted ? "accepted" : "refused")")
            if case .relay(let node) = purpose {
                inboxTransfer(event, node: node)
            }
        case .resourceProgress:
            if case .relay(let node) = purpose {
                inboxTransfer(event, node: node)
            }
        case .largePacketsLost, .resourceAdvertised, .duplicate:
            // `process` handles a loss, which depends on the server.
            break
        case .dropped(let reason):
            log("LINK \(linkID.hex): \(reason)")
        }
    }

    /// Applies the outcome of a packet or resource we sent on a link to its message. As LXMF
    /// does, a deposit without a confirmation closes its link: the retry opens a new one.
    func transferOutcome(_ event: LinkTransfers.Event, linkID: Data) {
        if relayCopyOutcome(event, linkID: linkID) { return }
        for id in outboundOrder {
            guard let message = outbound[id] else { continue }
            if case .directSending(let used) = message.phase, used == linkID, let transfer = message.directTransfer,
               let outcome = transfer.outcome(of: event) {
                directOutcome(id, outcome: outcome, linkID: linkID)
                return
            }
            if case .depositing(let node) = message.phase, message.depositLink == linkID,
               let transfer = message.depositTransfer {
                switch event {
                case .packetDelivered(let hash) where hash == transfer, .resourceSent(let hash) where hash == transfer:
                    depositStored(id, node: node)
                    return
                case .packetTimedOut(let hash) where hash == transfer:
                    depositUnconfirmed(id, node: node, reason: "no confirmation from the node in time")
                    closeLink(linkID, reason: "the deposit was not confirmed")
                    return
                case .resourceFailed(let hash, true, let reason) where hash == transfer:
                    if reason == .rejected {
                        depositDeclined(id, node: node, reason: "the node refused the resource")
                    } else {
                        depositUnconfirmed(id, node: node, reason: "the upload failed: \(reason)")
                        closeLink(linkID, reason: "the deposit was not confirmed")
                    }
                    return
                default:
                    break
                }
            }
        }
    }
}
