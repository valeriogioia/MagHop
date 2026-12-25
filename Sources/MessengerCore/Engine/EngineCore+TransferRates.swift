// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine keeps to choose the route of large files. Only `rates` outlives a launch.
struct FileRouteState: Sendable {
    /// A file on its way, to be measured.
    struct Running: Sendable {
        /// The resource; nil for one that arrives.
        var transfer: Data?
        /// When its first parts were asked for, or when it was offered to us.
        let since: Date
        /// Bytes of its parts that left, compressed and encrypted as on the wire.
        var bytes = 0
        /// Whether other files travelled at the same time.
        var isShared: Bool
        /// Whether the device slept meanwhile: the time then measures nothing.
        var isVoid = false
    }

    /// The measured rates.
    var rates = TransferRates()
    /// The files on their way, by link: one at a time on each.
    var running: [Data: Running] = [:]
    /// The routes that failed a file, and until when no file is sent there on purpose.
    var leftOut: [Data: [TransferRates.Route: Date]] = [:]
    /// The MTU agreed on the latest link of a route, and until when it is taken for the next one's.
    var linkMTUs: [Data: [TransferRates.Route: (mtu: Int, until: Date)]] = [:]
}

/// An engine that can forget how a contact was reached: the time of its answers and the speed of
/// its files, by server.
public protocol ContactRouteForgetting: MessengerEngine {
    /// Forgets the routes to `contacts` (a deleted chat or contact).
    func forgetRoutes(to contacts: Set<Data>) async
}

extension LXMFMessengerEngine: ContactRouteForgetting {
    /// Forgets the routes to `contacts`. See `ContactRouteForgetting`.
    public func forgetRoutes(to contacts: Set<Data>) async {
        await core.forgetRoutes(to: contacts)
    }
}

#if DEBUG
extension MockMessengerEngine: ContactRouteForgetting {
    /// Records the forgotten contacts.
    public func forgetRoutes(to contacts: Set<Data>) async {
        record(.forgetRoutes(contacts))
    }
}
#endif

/// The route of a large file to a contact that several connected servers heard.
///
/// The path of the protocol takes the server with the latest announce or the fewest hops, which says
/// nothing about speed: a small radio node at home can carry 10 KB/s, and a server on the internet more
/// than a hundred times that. So a message that needs a resource of `fileRouteMinimumSize` or more asks
/// for its link where it is likely to arrive first:
///
/// - The measured rate of earlier files with this contact counts first (`TransferRates`). Without one,
///   the MTU agreed on a link and the time of an answer give a guess.
/// - Only servers that heard the contact on their present connection count, and another route than the
///   ordinary one needs a clear advantage (`TransferRates.isClearlyFaster`).
/// - A route without a measured rate is asked for a link once in `TransferRates.lifetime`, when it could
///   be clearly faster with the largest MTU, and never when an answer there took longer than
///   `repeatMaximumAnswerTime`: it may be a radio. Without any answer there, the contact must have
///   answered that fast on the ordinary route. No data leaves before the link shows the MTU it agreed on
///   and its round trip; if they are no better, the file takes the ordinary route.
/// - The MTU of the ordinary route shows only when its link opens. So a file that waits for that link is
///   compared once more then, before its data leaves.
/// - There is one link request, not one for each server. Without an answer within `fileRouteWait` the
///   ordinary request follows, the first answer opens the link, and that route gets no file on
///   purpose for `fileRouteLeaveOut`. This is no failed attempt, and the time at which a relay gets the
///   message does not change.
/// - A link nobody uses gives way to a clearly faster route. A running transfer never does.
///
/// Texts, repeats, uploads to a relay, and the path itself do not change. No packet is sent to measure.
extension EngineCore {
    // MARK: Choosing

    /// The route a message should take instead of the ordinary one, or nil for the ordinary one.
    func fileRoute(for message: OutboundMessage, at time: Date) -> LinkRoute? {
        guard onlineInterfaces.count > 1, configuration.maximumOutboundLinks > 0 else { return nil }
        let destination = message.destination
        let purpose = OutboundLinkPurpose.delivery(destination)
        let open = links.first { $0.value.purpose == purpose }
        if let open, !open.value.initiator.isActive || isInUse(open.key) { return nil }
        guard openingLinks[purpose] == nil else { return nil }
        let size = packedSize(of: message.id)
        guard size >= configuration.fileRouteMinimumSize else { return nil }
        return fasterRoute(to: destination, size: size, than: open?.value.route, at: time)
    }

    /// The bytes of a message as packed, without a stamp. Counted once: a message can hold 25 MB, and the
    /// engine asks at each attempt. 0 for one that cannot be packed.
    private func packedSize(of id: UUID) -> Int {
        if let known = outbound[id]?.packedSize { return known }
        let size = (try? outbound[id]?.message.packedLength()) ?? 0
        outbound[id]?.packedSize = size
        return size
    }

    /// The sizes of the messages that wait for a link to a contact.
    private func waitingSizes(to destination: Data) -> [Int] {
        outbound.filter { $0.value.phase == .linking && $0.value.destination == destination }.keys.map { packedSize(of: $0) }
    }

    /// The route on which `size` bytes arrive clearly sooner than on `present`, the route of an open
    /// link, or than on the ordinary route when that is nil. Nil when there is none.
    func fasterRoute(to destination: Data, size: Int, than present: LinkRoute?, at time: Date) -> LinkRoute? {
        guard let path = router.path(to: destination, at: time), connections[path.interface] != nil else { return nil }
        let heard = router.paths.routes[destination] ?? [:]
        let ordinary = Self.rateRoute(server: announceKey(of: path.interface), hops: path.hops)
        guard let ordinary, let from = present.map({ Self.rateRoute(server: announceKey(of: $0.interface), hops: $0.hops) }) ?? ordinary else { return nil }
        let baseline = estimate(of: from, to: destination, through: present?.interface ?? path.interface, at: time)
        var best: (route: LinkRoute, estimate: TransferRates.Estimate)?
        for id in onlineInterfaces where id != (present?.interface ?? path.interface) {
            guard let route = heard[id], router.isCurrent(route, on: id), let connection = connections[id],
                  let key = Self.rateRoute(server: announceKey(of: id), hops: route.hops),
                  id == path.interface || mayTakeFile(key, to: destination, through: id, ordinary: ordinary, at: time) else { continue }
            let expected = estimate(of: key, to: destination, through: id, at: time)
            guard TransferRates.isClearlyFaster(expected, than: baseline, size: size, saving: configuration.fileRouteMinimumSaving),
                  best.map({ expected.expected > $0.estimate.expected }) ?? true else { continue }
            let nextHop = route.hops > 1 ? route.receivedFrom : nil
            best = (LinkRoute(interface: id, connection: connection.number, nextHop: nextHop, hops: route.hops), expected)
        }
        return best?.route
    }

    /// Whether a file may leave the ordinary route for this one: always with a measured rate, else
    /// under the conditions above, unless the route failed a file lately.
    private func mayTakeFile(
        _ route: TransferRates.Route, to destination: Data, through id: InterfaceID, ordinary: TransferRates.Route, at time: Date
    ) -> Bool {
        if let until = fileRoutes.leftOut[destination]?[route], time < until { return false }
        let record = fileRoutes.rates.record(to: destination, on: route, day: TransferRates.day(of: time))
        if record?.sent != nil || record?.received != nil { return true }
        guard record?.triedOn == nil, linkMTU(to: destination, through: id) > LinkRequest.defaultMTU else { return false }
        let answers = directAttempts.answers[destination]
        guard let answer = answers?.fastest(on: route, of: 1) ?? answers?.fastest(on: ordinary, of: 1) else { return false }
        return answer <= configuration.repeatMaximumAnswerTime
    }

    /// What to expect of a route. As long as no link agreed on an MTU there, the one to ask for counts:
    /// that is only a reason to ask, and the answer decides.
    private func estimate(
        of route: TransferRates.Route, to destination: Data, through id: InterfaceID, at time: Date
    ) -> TransferRates.Estimate {
        let record = fileRoutes.rates.record(to: destination, on: route, day: TransferRates.day(of: time))
        let agreed = fileRoutes.linkMTUs[destination]?[route].flatMap { time < $0.until ? $0.mtu : nil }
        let mtu = min(agreed ?? .max, linkMTU(to: destination, through: id))
        return TransferRates.Estimate(
            sent: record?.sent?.bytesPerSecond, received: record?.received?.bytesPerSecond,
            guess: TransferRates.guess(mtu: mtu, answer: directAttempts.answers[destination]?.fastest(on: route, of: 1))
        )
    }

    /// The key of a route in the records; nil when its server is no longer in the list.
    static func rateRoute(server: String?, hops: Int) -> TransferRates.Route? {
        server.map { TransferRates.Route(server: $0, hops: hops) }
    }

    /// The key of the route of a link in the records.
    func rateRoute(of route: LinkRoute) -> TransferRates.Route? {
        Self.rateRoute(server: announceKey(of: route.interface), hops: route.hops)
    }

    // MARK: The link

    /// Makes room for the link of a file on `route`: a link nobody uses closes.
    func leaveIdleLink(to destination: Data, for route: LinkRoute) {
        let purpose = OutboundLinkPurpose.delivery(destination)
        for (linkID, link) in links where link.purpose == purpose && link.initiator.isActive && !isInUse(linkID) {
            closeLink(linkID, reason: "a file takes another server")
        }
    }

    /// Notes that the request of a chosen link left, and waits for its answer.
    func fileLinkRequested(_ linkID: Data, to destination: Data, on route: LinkRoute) {
        let time = now()
        guard let key = rateRoute(of: route) else { return }
        let day = TransferRates.day(of: time)
        let record = fileRoutes.rates.record(to: destination, on: key, day: day)
        if record?.sent == nil, record?.received == nil {
            fileRoutes.rates.noteTry(to: destination, on: key, day: day)
        }
        let wait = fileRouteWait(to: destination, on: key)
        // The tick is too coarse for a wait this short.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
            await self?.fileLinkOverdue(linkID)
        }
    }

    /// Seconds a chosen route has for its answer: four times the known one, at least a quarter of a
    /// second and at most `fileRouteWait`.
    func fileRouteWait(to destination: Data, on route: TransferRates.Route) -> TimeInterval {
        let longest = min(max(configuration.fileRouteWait, 0), 60)
        guard let answer = directAttempts.answers[destination]?.fastest(on: route, of: 1) else { return longest }
        return min(longest, max(0.25, 4 * answer))
    }

    /// Sends the ordinary link request too when a chosen route did not answer. The proof of the first
    /// request still opens its link, if it comes earlier.
    func fileLinkOverdue(_ linkID: Data) {
        guard let link = links[linkID], link.isChosen, link.initiator.state == .pending, isConnected, running else { return }
        let destination = link.purpose.destination
        let time = now()
        setAsideRequest(linkID, to: destination, at: time)
        // The path did not fail: its time without an answer starts now.
        directAttempts.linkRequests[destination]?.routeSince = time
        leaveOut(link.route, to: destination, at: time)
        log("LINK \(linkID.hex) to \(destination.hex) has no answer yet; asking on the ordinary route too")
        openOrdinaryLink(to: destination)
    }

    /// Sends the ordinary requests that are due by the engine's clock.
    func tickFileLinks(at time: Date) {
        for (linkID, link) in links where link.isChosen && link.initiator.state == .pending {
            guard let route = rateRoute(of: link.route),
                  time.timeIntervalSince(link.initiator.requestedAt) >= fileRouteWait(to: link.purpose.destination, on: route) else { continue }
            fileLinkOverdue(linkID)
        }
    }

    /// Opens the ordinary link for the messages that wait for one.
    private func openOrdinaryLink(to destination: Data) {
        guard let peer = peers.entry(for: destination),
              outbound.values.contains(where: { $0.phase == .linking && $0.destination == destination }) else { return }
        _ = ensureLink(
            .delivery(destination), publicKey: peer.recipient.publicKey, linkCost: peer.linkCost,
            nextHop: peer.recipient.nextHop, hops: peer.recipient.pathHops
        )
    }

    /// Handles a chosen link that could not open, for example because its server went away: the
    /// message asks on the ordinary route at once, and nothing counts as a failed attempt.
    func fileLinkFailed(to destination: Data, on route: LinkRoute, reason: String) {
        log("LINK to \(destination.hex): \(reason); taking the ordinary route")
        leaveOut(route, to: destination, at: now())
        openOrdinaryLink(to: destination)
    }

    /// Handles a chosen link that was open and ended, or on which a file failed: the files on it go again
    /// at once, on the ordinary route, and nothing counts as a failed attempt. This happens once, since
    /// the route is left out then. The link closes first, or a file would go out over it again.
    func fileLinkLost(_ linkID: Data, to destination: Data, on route: LinkRoute, reason: String) {
        let sending = outboundOrder.filter { outbound[$0]?.phase == .directSending(linkID: linkID) }
        guard running, !sending.isEmpty else { return }
        leaveOut(route, to: destination, at: now())
        for id in sending {
            guard var message = outbound[id] else { continue }
            message.directTransfer = nil
            // The contact answered: the wait for a relay starts again with the next link.
            message.directSince = nil
            noteTransferInterrupted(&message)
            message.phase = .queued
            outbound[id] = message
            log("MESSAGE \(id): \(reason); sending again on the ordinary route")
        }
        closeLink(linkID, reason: "the file takes the ordinary route")
        sending.forEach(advance)
    }

    /// Looks at a link to a contact that just opened, before any data left. Returns whether it gave way:
    /// - a chosen one whose round trip shows a slow route, or whose MTU is so small that the ordinary
    ///   route is clearly faster;
    /// - an ordinary one whose MTU makes another route clearly faster, when only large files wait for it.
    func fileLinkGivesWay(_ linkID: Data, to destination: Data, rtt: TimeInterval, mtu: Int) -> Bool {
        guard let link = links[linkID], let key = rateRoute(of: link.route) else { return false }
        let time = now()
        noteLinkMTU(mtu, to: destination, on: key, at: time)
        guard link.isChosen else { return ordinaryLinkGivesWay(linkID, link: link, to: destination, at: time) }
        let record = fileRoutes.rates.record(to: destination, on: key, day: TransferRates.day(of: time))
        guard record?.sent == nil, record?.received == nil else { return false }
        let size = waitingSizes(to: destination).max() ?? 0
        let isSlow = rtt > configuration.repeatMaximumAnswerTime
        guard isSlow || fasterRoute(to: destination, size: size, than: link.route, at: time) != nil else { return false }
        leaveOut(link.route, to: destination, at: time)
        closeLink(linkID, reason: "the ordinary route is faster")
        openOrdinaryLink(to: destination)
        return true
    }

    /// Opens a clearly faster link instead of the ordinary one that just opened. A message below
    /// `fileRouteMinimumSize` that waits for the link keeps it: it leaves at once.
    private func ordinaryLinkGivesWay(_ linkID: Data, link: OutboundLink, to destination: Data, at time: Date) -> Bool {
        guard onlineInterfaces.count > 1, let peer = peers.entry(for: destination) else { return false }
        guard let smallest = waitingSizes(to: destination).min(), smallest >= configuration.fileRouteMinimumSize,
              let route = fasterRoute(to: destination, size: smallest, than: link.route, at: time) else { return false }
        closeLink(linkID, reason: "a file takes another server")
        _ = ensureLink(
            .delivery(destination), publicKey: peer.recipient.publicKey, linkCost: peer.linkCost,
            nextHop: peer.recipient.nextHop, hops: peer.recipient.pathHops, chosen: route
        )
        return true
    }

    /// Remembers the MTU agreed on a route, as long as a smaller one is remembered after a loss.
    private func noteLinkMTU(_ mtu: Int, to destination: Data, on route: TransferRates.Route, at time: Date) {
        fileRoutes.linkMTUs[destination, default: [:]][route] = (mtu, time.addingTimeInterval(configuration.defaultMTUPeriod))
    }

    /// Keeps files off a route for `fileRouteLeaveOut`, unless it is the ordinary one.
    func leaveOut(_ route: LinkRoute, to destination: Data, at time: Date) {
        guard let key = rateRoute(of: route) else { return }
        fileRoutes.leftOut[destination, default: [:]][key] = time.addingTimeInterval(configuration.fileRouteLeaveOut)
    }

    // MARK: Measuring

    /// Notes that the contact asked for parts of the file on a link: the first time starts its clock.
    func noteFileRequested(on linkID: Data, at time: Date) {
        guard let link = links[linkID], case .delivery = link.purpose, let transfer = link.initiator.transfers?.outgoingResources.first,
              fileRoutes.running[linkID]?.transfer != transfer else { return }
        fileRoutes.running[linkID] = FileRouteState.Running(transfer: transfer, since: time, isShared: hasOtherTransfers(than: linkID))
    }

    /// Counts the parts among packets that leave on a link. The context of a packet follows its flags,
    /// its hop count and its destination.
    func noteFileParts(_ packets: [Data], on linkID: Data) {
        guard fileRoutes.running[linkID] != nil else { return }
        fileRoutes.running[linkID]?.bytes += packets.reduce(0) { sum, raw in
            raw.count > 19 && raw[raw.startIndex + 18] == LinkPacket.Context.resource ? sum + raw.count - 19 : sum
        }
    }

    /// Measures a file that arrived at the contact.
    func noteFileDelivered(_ transfer: Data, on linkID: Data, to destination: Data, at time: Date) {
        guard let running = fileRoutes.running.removeValue(forKey: linkID), running.transfer == transfer, let link = links[linkID] else { return }
        addRate(of: running, bytes: running.bytes, .sent, contact: destination, on: rateRoute(of: link.route), linkID: linkID, at: time)
    }

    /// Follows the files peers send on links they opened, to measure them.
    func noteFilesOffered(_ output: LinkResponder.Output, at time: Date) {
        for event in output.events {
            switch event {
            case .resourceAdvertised(let linkID, _, false) where fileRoutes.running[linkID] == nil:
                fileRoutes.running[linkID] = FileRouteState.Running(since: time, isShared: hasOtherTransfers(than: linkID))
            case .closed(let linkID, _):
                fileRoutes.running[linkID] = nil
            default:
                break
            }
        }
        for transfer in output.transfers {
            if case .resourceFailed = transfer.event { fileRoutes.running[transfer.linkID] = nil }
        }
    }

    /// Measures a file from a contact. Only with a valid signature, and only from a contact that
    /// answered us before, so that strangers cannot push out what is known about others.
    func noteFileReceived(_ delivery: LinkLXMFDelivery?, bytes: Int, on linkID: Data, through interface: InterfaceID, at time: Date) {
        guard let running = fileRoutes.running.removeValue(forKey: linkID), let delivery, delivery.isForUs, delivery.signature == .valid else { return }
        let source = delivery.message.sourceHash
        guard directAttempts.answers[source] != nil, let heard = router.paths.routes[source]?[interface], router.isCurrent(heard, on: interface) else { return }
        addRate(
            of: running, bytes: bytes, .received, contact: source,
            on: Self.rateRoute(server: announceKey(of: interface), hops: heard.hops), linkID: linkID, at: time
        )
    }

    /// Adds the rate of a finished file.
    private func addRate(
        of running: FileRouteState.Running, bytes: Int, _ direction: TransferRates.Direction, contact: Data,
        on route: TransferRates.Route?, linkID: Data, at time: Date
    ) {
        guard !running.isVoid, bytes >= configuration.fileRouteMinimumSize, let route else { return }
        fileRoutes.rates.add(
            Double(bytes) / max(0.01, time.timeIntervalSince(running.since)), direction, to: contact, on: route, day: TransferRates.day(of: time),
            isShared: running.isShared || hasOtherTransfers(than: linkID)
        )
        emitPacingIfChanged()
    }

    /// Whether a file travels on another link than `linkID`, in any direction.
    private func hasOtherTransfers(than linkID: Data) -> Bool {
        links.contains { id, link in
            id != linkID && (link.initiator.transfers.map { !$0.outgoingResources.isEmpty || !$0.incomingResources.isEmpty } ?? false)
        } || fileRoutes.running.contains { id, running in id != linkID && running.transfer == nil }
    }

    // MARK: Housekeeping

    /// Makes the files on their way measure nothing: the device slept meanwhile.
    func voidRunningFiles() {
        for linkID in fileRoutes.running.keys {
            fileRoutes.running[linkID]?.isVoid = true
        }
    }

    /// Forgets the files whose link is gone, the routes that may be tried again, and old MTUs.
    func pruneFileRoutes(at time: Date) {
        fileRoutes.running = fileRoutes.running.filter { linkID, running in
            running.transfer == nil ? responders.values.contains { $0.sessions[linkID] != nil } : links[linkID] != nil
        }
        fileRoutes.leftOut = fileRoutes.leftOut.compactMapValues { routes in
            let kept = routes.filter { time < $0.value }
            return kept.isEmpty ? nil : kept
        }
        fileRoutes.linkMTUs = fileRoutes.linkMTUs.compactMapValues { routes in
            let kept = routes.filter { time < $0.value.until }
            return kept.isEmpty ? nil : kept
        }
    }

    /// Forgets how these contacts were reached: the time of their answers and the speed of their files.
    func forgetRoutes(to contacts: Set<Data>) {
        forgetContactPaths(to: contacts)
        for contact in contacts {
            directAttempts.answers[contact] = nil
            directAttempts.copyTimes = directAttempts.copyTimes.filter { $0.value.destination != contact }
            fileRoutes.rates.forget(contact)
            fileRoutes.leftOut[contact] = nil
            fileRoutes.linkMTUs[contact] = nil
        }
        emitPacingIfChanged()
    }
}
