// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine keeps to decide how long a message waits for its recipient, and the direct
/// copies that go on next to a relay. In memory only.
struct DirectAttemptState: Sendable {
    /// A route to a contact, as far as the time of its answers depends on it.
    struct Route: Hashable, Sendable {
        /// The server it goes through (`EnginePacing.key(for:)`).
        let server: String
        /// Its length.
        let hops: Int
    }

    /// How fast a contact answered lately, by route.
    struct AnswerTimes: Sendable {
        /// Seconds from a copy to its proof, the latest last.
        private(set) var times: [Route: [TimeInterval]] = [:]
        /// When the latest answer came.
        private(set) var latest: Date

        /// Creates an empty record.
        init(at time: Date) {
            latest = time
        }

        /// Adds an answer that took `seconds`. The oldest route makes room for a new one, in no
        /// particular order: a contact has few.
        mutating func add(_ seconds: TimeInterval, on route: Route, at time: Date) {
            if times[route] == nil, times.count >= DirectAttemptState.maximumRoutes, let any = times.keys.first {
                times[any] = nil
            }
            times[route] = ((times[route] ?? []) + [max(0, seconds)]).suffix(DirectAttemptState.maximumTimes)
            latest = max(latest, time)
        }

        /// The fastest answer on a route, or nil with fewer than `count`.
        func fastest(on route: Route, of count: Int) -> TimeInterval? {
            guard let known = times[route], known.count >= count else { return nil }
            return known.min()
        }

        /// The slowest answer on a route, or nil with fewer than `count`.
        func slowest(on route: Route, of count: Int) -> TimeInterval? {
            guard let known = times[route], known.count >= count else { return nil }
            return known.max()
        }
    }

    /// The copies of a message in one packet that still go straight to its recipient while a
    /// relay takes or holds the message.
    struct Copies: Sendable {
        /// The message, kept here because a stored message drops its content.
        let message: LXMFMessage
        /// The recipient's `lxmf.delivery` destination hash.
        let destination: Data
        /// The message stamp.
        let stamp: Data?
        /// The cost `stamp` was generated for.
        let stampCost: Double?
        /// The copies that went out, those before the relay included.
        var sent: Int
        /// When the next one goes.
        var next: Date
        /// Whether the latest one used a route heard on a live connection.
        var usedFreshRoute: Bool
        /// Whether a path request went out with the second one, so that a new route brings the
        /// next one forward (`OutboundMessage.awaitsNewRoute`).
        var awaitsNewRoute: Bool
        /// When the latest one left.
        var sentAt: Date
        /// Whether `next` comes from a new announce: that copy goes although the others are used up.
        var onAnnounce: Bool
        /// Whether the copies were used up, and their route marked as failed, before the relay's turn.
        let wereUsedUp: Bool
    }

    /// Most contacts whose answer times are kept.
    static let maximumContacts = 256
    /// Most answer times kept for a contact.
    static let maximumTimes = 4
    /// Seconds within which the proofs of several copies count as sent together.
    static let proofBurst: TimeInterval = 1
    /// Most routes whose answer times are kept for a contact.
    static let maximumRoutes = 4

    /// Answer times by destination.
    var answers: [Data: AnswerTimes] = [:]
    /// When each copy left, to whom and on which route (nil when not known), by truncated packet
    /// hash, while its proof still measures the route.
    var copyTimes: [Data: (destination: Data, route: Route?, sentAt: Date)] = [:]
    /// When the latest proof of a copy came, by contact.
    var lastProofs: [Data: Date] = [:]
    /// Direct copies still to send, by message.
    var copies: [UUID: Copies] = [:]
    /// The texts without an answer, by message (`EngineCore+Repeats`).
    var repeats: [UUID: RepeatedText] = [:]
    /// The link requests without an answer that were repeated, by contact (`EngineCore+LinkRepeats`).
    var linkRequests: [Data: RepeatedLinkRequest] = [:]
    /// When announces made waiting messages try again, by contact.
    var announceRetries: [Data: [Date]] = [:]
}

/// Direct delivery next to a relay.
///
/// A message goes straight to its recipient first. Without an answer within `relayDelay(for:)`,
/// 3 s on ordinary routes, 10 s when it does not fit one packet, and at most 15 s on longer routes not
/// measured yet, it goes to a relay, and the direct way goes on beside it:
///
/// - A message in one packet keeps the copies it has left (`maximumTransmissions`), at their usual
///   times (`proofTimeout` apart), also once a relay stored it: a recipient that is there but lost
///   the first packet gets it then, not at its next inbox check.
/// - A longer message takes a link that opens while nothing of its deposit has left. After that it
///   is not sent a second time.
///
/// The recipient recognizes both copies by the message hash. Without a relay that may take the
/// message, nothing changes: every direct attempt is made first.
extension EngineCore {
    // MARK: The wait

    /// Seconds a message to `destination` waits for an answer before it goes to a relay.
    ///
    /// Twice the measured time of an answer when there is one, and 1 s (`answerOverdue`) more than the
    /// slowest recent one; otherwise a time that grows with the hops above `relayDelayHops`, up to
    /// `relayDelayMaximum`. Never less than `relayDelay`, or `relayDelayOverLink` for a message that
    /// does not fit one packet. The number of hops does not tell a slow radio from the internet:
    /// only a measurement does, and only a measurement waits longer than that maximum.
    ///
    /// - Parameters:
    ///   - destination: The contact.
    ///   - needsLink: Whether the message does not fit one packet.
    ///   - isCapped: Whether `relayDelayMaximum` applies; false for a message no relay may take.
    func relayDelay(for destination: Data, needsLink: Bool = false, isCapped: Bool = true) -> TimeInterval {
        let time = now()
        let hops = router.path(to: destination, at: time)?.hops ?? peers.entry(for: destination)?.recipient.pathHops ?? 1
        let ordinary = max(configuration.relayDelay, needsLink ? configuration.relayDelayOverLink : 0, 0)
        if let measured = answerTime(of: destination) {
            return max(ordinary, 2 * measured, overdueTime(of: destination) ?? 0)
        }
        let extraHops = max(0, hops - configuration.relayDelayHops)
        guard extraHops > 0 else { return ordinary }
        let byLength = ordinary + Double(extraHops) * max(configuration.relayDelayPerHop, 0)
        return isCapped ? min(byLength, max(ordinary, configuration.relayDelayMaximum)) : byLength
    }

    /// Seconds before the end of a wait of `delay` at which the deposit is prepared: at most
    /// `relayPreparationLead`, and not before the answer is overdue. A deposit whose proof of work takes
    /// longer leaves that much later.
    func relayPreparationLead(for destination: Data, delay: TimeInterval) -> TimeInterval {
        let longest = max(configuration.relayPreparationLead, 0)
        guard let overdue = overdueTime(of: destination) else { return longest }
        return min(longest, max(0, delay - overdue))
    }

    /// Seconds after a copy from which its answer is later than usual: `answerOverdue` after the
    /// slowest recent answer on the present route, of which `slowestAnswerMaximum` counts at most, or
    /// after `answerTime(of:)` when that is longer. Nil while the route is not measured.
    func overdueTime(of destination: Data) -> TimeInterval? {
        guard let measured = answerTime(of: destination) else { return nil }
        let slowest = answerRoute(to: destination, at: now()).flatMap { directAttempts.answers[destination]?.slowest(on: $0, of: 2) } ?? 0
        return max(measured, min(slowest, max(configuration.slowestAnswerMaximum, 0))) + max(configuration.answerOverdue, 0)
    }

    /// How long an answer from `destination` takes on its present route: the round trip of a link
    /// open to it, or its fastest recent proof. Nil while unknown.
    ///
    /// The fastest, and only from two proofs on: a phone that wakes up proves a message late, which
    /// says nothing about the route.
    func answerTime(of destination: Data) -> TimeInterval? {
        if let link = links.values.first(where: { $0.purpose == .delivery(destination) && $0.initiator.isActive }),
           let rtt = link.initiator.rtt {
            return rtt
        }
        guard let route = answerRoute(to: destination, at: now()) else { return nil }
        return directAttempts.answers[destination]?.fastest(on: route, of: 2)
    }

    /// The present route to a contact, for its answer times.
    func answerRoute(to destination: Data, at time: Date) -> DirectAttemptState.Route? {
        guard let path = router.path(to: destination, at: time), let server = announceKey(of: path.interface) else { return nil }
        return DirectAttemptState.Route(server: server, hops: path.hops)
    }

    /// Remembers when a copy left and on which route, to measure its proof.
    func noteCopy(_ packetHash: Data, to destination: Data, on route: DirectAttemptState.Route?, at time: Date) {
        directAttempts.copyTimes[Data(packetHash.prefix(RNSHash.truncatedLength))] = (destination, route, time)
    }

    /// Takes a valid proof of a copy: the contact is there, and the time since that copy measures
    /// the route the copy took. Unless a later copy left before the proof came: the contact may have
    /// proved the earlier one only now, long after it reached the device. A slow proof right after
    /// another one does not count either: a phone that wakes up proves all it received at once, which
    /// says nothing about the route. Returns that time when it is known.
    @discardableResult
    func noteAnswer(_ packetHash: Data, at time: Date) -> TimeInterval? {
        guard let copy = directAttempts.copyTimes.removeValue(forKey: Data(packetHash.prefix(RNSHash.truncatedLength))) else { return nil }
        let taken = max(0, time.timeIntervalSince(copy.sentAt))
        let earlier = directAttempts.lastProofs.updateValue(time, forKey: copy.destination)
        let isInBurst = earlier.map { abs(time.timeIntervalSince($0)) < DirectAttemptState.proofBurst } ?? false
        guard let route = copy.route, !isInBurst || taken <= configuration.repeatMaximumAnswerTime,
              !directAttempts.copyTimes.values.contains(where: { $0.destination == copy.destination && $0.sentAt > copy.sentAt }) else { return taken }
        addAnswer(taken, of: copy.destination, on: route, at: time)
        return taken
    }

    /// Keeps the time of an answer. The contact that answered longest ago makes room for a new one.
    func addAnswer(_ seconds: TimeInterval, of destination: Data, on route: DirectAttemptState.Route, at time: Date) {
        var answers = directAttempts.answers[destination] ?? DirectAttemptState.AnswerTimes(at: time)
        answers.add(seconds, on: route, at: time)
        if directAttempts.answers[destination] == nil, directAttempts.answers.count >= DirectAttemptState.maximumContacts,
           let oldest = directAttempts.answers.min(by: { $0.value.latest < $1.value.latest })?.key {
            directAttempts.answers[oldest] = nil
        }
        directAttempts.answers[destination] = answers
        emitPacingIfChanged()
    }

    /// Takes the round trip of a link that just opened to a contact as an answer on its route. A slow
    /// one after repeated requests does not count: the contact was away, and answered when it was back.
    func noteLinkAnswer(_ rtt: TimeInterval, from destination: Data, on route: LinkRoute, wasRepeated: Bool) {
        guard let server = announceKey(of: route.interface), !wasRepeated || rtt <= configuration.repeatMaximumAnswerTime else { return }
        addAnswer(rtt, of: destination, on: DirectAttemptState.Route(server: server, hops: route.hops), at: now())
    }

    /// The fastest answers by route, for the next launch. Rounded, so that not every proof writes the
    /// file again.
    func savedAnswerTimes() -> [EnginePacing.AnswerTime] {
        let recent = directAttempts.answers.sorted { ($0.value.latest, $0.key.hex) > ($1.value.latest, $1.key.hex) }
        let records = recent.flatMap { destination, answers in
            answers.times.compactMap { route, times -> EnginePacing.AnswerTime? in
                guard let fastest = times.min() else { return nil }
                return EnginePacing.AnswerTime(
                    destination: destination, server: route.server, hops: route.hops, seconds: max(0.2, (fastest * 5).rounded(.up) / 5)
                )
            }
        }
        return records.prefix(EnginePacing.maximumAnswerTimes)
            .sorted { ($0.destination.hex, $0.server, $0.hops) < ($1.destination.hex, $1.server, $1.hops) }
    }

    /// Takes back the answers of an earlier launch, for contacts that did not answer in this one. A
    /// record no engine can have written is left out.
    func restoreAnswerTimes(_ records: [EnginePacing.AnswerTime], at time: Date) {
        let known = Set(directAttempts.answers.keys)
        for record in records.prefix(EnginePacing.maximumAnswerTimes)
            where record.destination.count == RNSHash.truncatedLength && !known.contains(record.destination)
            && (0 ... EnginePacing.maximumAnswerSeconds).contains(record.seconds) && (0 ... Int(UInt8.max)).contains(record.hops)
            && record.server.utf8.count <= 300 {
            directAttempts.answers[record.destination, default: DirectAttemptState.AnswerTimes(at: time)]
                .add(record.seconds, on: DirectAttemptState.Route(server: record.server, hops: record.hops), at: time)
        }
    }

    /// Forgets the copies too old to measure anything and the contacts no longer silent.
    func pruneDirectAttempts(at time: Date) {
        let longest = configuration.proofTimeout * Double(max(1, configuration.maximumTransmissions))
        directAttempts.copyTimes = directAttempts.copyTimes.filter { time.timeIntervalSince($0.value.sentAt) < longest }
        directAttempts.lastProofs = directAttempts.lastProofs.filter { abs(time.timeIntervalSince($0.value)) < DirectAttemptState.proofBurst }
        directAttempts.announceRetries = directAttempts.announceRetries.filter {
            $0.value.contains { countsAsAnnounceRetry($0, at: time) }
        }
    }

    // MARK: A new announce

    /// Seconds a copy has for its proof before a new announce of the contact sends another one:
    /// `freshRouteGrace`, or twice the fastest answer measured lately when that is shorter, but 1 s
    /// at least. Without it, an announce that comes just before a proof would cost a copy.
    func proofGrace(for destination: Data) -> TimeInterval {
        let longest = max(configuration.freshRouteGrace, 0)
        // On any route: the copy that waits may have taken another one than the present.
        guard let fastest = directAttempts.answers[destination]?.times.values.filter({ $0.count > 1 }).compactMap({ $0.min() }).min() else {
            return longest
        }
        return min(longest, max(1, 2 * fastest))
    }

    /// Whether an earlier announce retry still counts at `time`. One in the future (the clock was
    /// set back) does not.
    private func countsAsAnnounceRetry(_ earlier: Date, at time: Date) -> Bool {
        let age = time.timeIntervalSince(earlier)
        return age >= 0 && age < configuration.announceRetryWindow
    }

    /// Takes one of the retries that announces of a contact may cause. Returns false when they are
    /// used up for now (`maximumAnnounceRetries`).
    func takeAnnounceRetry(for destination: Data) -> Bool {
        let time = now()
        let recent = (directAttempts.announceRetries[destination] ?? []).filter { countsAsAnnounceRetry($0, at: time) }
        guard recent.count < configuration.maximumAnnounceRetries else {
            log("ANNOUNCE of \(destination.hex) sends nothing again: \(recent.count) did lately")
            return false
        }
        directAttempts.announceRetries[destination] = recent + [time]
        return true
    }

    /// Whether an announce with this news may send something to the contact again: a message or a
    /// copy that waits for an answer, or a message that waits for its next attempt.
    func mayRetry(on news: RouteNews, to destination: Data) -> Bool {
        if news.isNewer, directAttempts.copies.values.contains(where: { $0.destination == destination }) { return true }
        return outbound.values.contains { message in
            guard message.destination == destination else { return false }
            switch message.phase {
            case .awaitingProof, .linking: return news.isNewer
            case .retryWait: return news.isNewer || news.changesRoute || news.isFirstHere
            default: return false
            }
        }
    }

    /// Seconds the copy that just left waits for its proof. After the first one that is
    /// `freshRouteGrace`, or half of a longer wait for the relay, when another server heard the
    /// recipient too: it may have left the server its path goes through, and the next copy goes
    /// through the other one.
    func proofWait(for message: OutboundMessage) -> TimeInterval {
        guard message.transmissions == 1, router.hasOtherRoute(to: message.destination) else { return configuration.proofTimeout }
        let delay = relayDelay(for: message.destination, needsLink: !fitsOnePacket(message), isCapped: mayUseRelay(message))
        return min(configuration.proofTimeout, max(configuration.freshRouteGrace, delay / 2))
    }

    // MARK: From the direct way to a relay

    /// Whether a relay may take the message now. Off, a message that goes directly only, no known
    /// relay, and a size no relay accepts keep the message on the direct way.
    func mayUseRelay(_ message: OutboundMessage) -> Bool {
        hasRelayCandidates && relayExcluded(message) == nil
    }

    /// Sends a message to a relay when its recipient did not answer in time, and prepares the
    /// deposit shortly before. Returns whether the message went to a relay.
    func goToRelayIfDue(_ id: UUID, at time: Date) -> Bool {
        guard isConnected, running, let message = outbound[id], message.stage == .direct else { return false }
        let latest: Date
        switch message.phase {
        case .awaitingProof:
            guard let sentAt = message.directSentAt else { return false }
            latest = sentAt
        case .linking:
            // Nothing was asked yet while the message waits for a path or for its turn.
            guard let link = links.values.first(where: {
                $0.purpose == .delivery(message.destination) && $0.initiator.state == .pending
            }) else { return false }
            // Repeats of the request do not put off the relay.
            latest = directAttempts.linkRequests[message.destination]?.since ?? link.initiator.requestedAt
        default:
            return false
        }
        let since = message.directSince ?? latest
        if message.directSince == nil {
            outbound[id]?.directSince = since
        }
        let delay = relayDelay(for: message.destination, needsLink: !fitsOnePacket(message))
        // A copy or a link request that just left has a moment too, for example on a new route.
        let due = max(since.addingTimeInterval(delay), latest.addingTimeInterval(min(configuration.freshRouteGrace, delay)))
        guard time >= due.addingTimeInterval(-relayPreparationLead(for: message.destination, delay: delay)), mayUseRelay(message) else {
            return false
        }
        guard time >= due else {
            prepareDepositAhead(id)
            return false
        }
        if case .linking = message.phase {
            outbound[id]?.directLinkAttempts += 1
        }
        goToRelay(id, reason: String(format: "no answer from the recipient within %.0f s", time.timeIntervalSince(since)))
        return true
    }

    /// Prepares the deposit of a message that still waits for its recipient, once, so that it can
    /// leave when the wait ends. A proof meanwhile stops the work (`finish`). It is sealed and stamped
    /// only: nothing is sent and no link is opened. When the stamp takes longer than the wait, the
    /// deposit leaves once it is found (`prepareDeposit`).
    func prepareDepositAhead(_ id: UUID) {
        guard let message = outbound[id], message.preparingAhead == nil, preparationTasks[id] == nil,
              let recipient = peers.entry(for: message.destination)?.recipient,
              recipient.stampCost == nil || (message.stamp != nil && message.stampCost == recipient.stampCost),
              depositSizeEstimate(message) <= configuration.relayPreparationMaximumSize,
              let node = chooseRelay(for: message), message.deposits[node] == nil else { return }
        outbound[id]?.preparingAhead = node
        startDepositPreparation(id, node: node, recipient: recipient)
    }

    /// Stops the work started by `prepareDepositAhead` while the message is on the direct way.
    func cancelPreparationAhead(_ id: UUID) {
        guard let message = outbound[id], message.preparingAhead != nil else { return }
        outbound[id]?.preparingAhead = nil
        if message.phase != .preparing {
            preparationTasks.removeValue(forKey: id)?.cancel()
        }
    }

    // MARK: Beside a relay

    /// Keeps the copies a message has left when it goes to a relay. When they are used up, a new
    /// announce of the recipient within `proofTimeout` still sends one.
    func keepDirectCopies(of message: OutboundMessage) {
        guard case .awaitingProof(let deadline) = message.phase else { return }
        let time = now()
        let usedUp = message.transmissions >= configuration.maximumTransmissions && !message.retriesOnAnnounce
        let next = usedUp ? max(deadline, time.addingTimeInterval(configuration.proofTimeout)) : deadline
        directAttempts.copies[message.id] = DirectAttemptState.Copies(
            message: message.message, destination: message.destination, stamp: message.stamp, stampCost: message.stampCost,
            sent: message.transmissions, next: next, usedFreshRoute: message.transmittedOnFreshRoute,
            awaitsNewRoute: message.awaitsNewRoute, sentAt: message.directSentAt ?? time,
            onAnnounce: message.retriesOnAnnounce, wereUsedUp: usedUp
        )
    }

    /// Sends the direct copies that are due. They change nothing in what the relay does with the
    /// message, and end with a proof, a receipt, Stop sending, or the last copy.
    func sendDirectCopies(at time: Date) {
        guard isConnected, running else { return }
        for (id, copies) in directAttempts.copies where time >= copies.next {
            if !copies.onAnnounce, !copies.wereUsedUp {
                router.markPathUnresponsive(copies.destination)
            }
            guard copies.onAnnounce || copies.sent < configuration.maximumTransmissions, !refusedSources.refuses(source: copies.destination),
                  let peer = peers.entry(for: copies.destination),
                  peer.recipient.stampCost == nil || peer.recipient.stampCost == copies.stampCost else {
                directAttempts.copies[id] = nil
                continue
            }
            let (recipient, interfaces) = routed(peer.recipient)
            let number = copies.sent + 1
            guard sendCopy(
                of: copies.message, stamp: copies.stamp, id: id, to: recipient, on: interfaces, at: time,
                what: "transmission \(number) beside the relay"
            ) else { continue }
            noteTextSent(id, at: time)
            noteSentByServer(id)
            directAttempts.copies[id]?.sent = number
            directAttempts.copies[id]?.next = time.addingTimeInterval(configuration.proofTimeout)
            directAttempts.copies[id]?.usedFreshRoute = isLiveConnection(peer.heardOnConnection)
            directAttempts.copies[id]?.sentAt = time
            directAttempts.copies[id]?.onAnnounce = false
            directAttempts.copies[id]?.awaitsNewRoute = false
            if number == 2, !copies.onAnnounce {
                // As for a message without a relay: the recipient's connection may have changed.
                directAttempts.copies[id]?.awaitsNewRoute = requestPath(for: copies.destination)
            }
        }
    }

    /// Brings forward the next copy to a contact heard again, as `routeRefreshed` does for a message
    /// without a relay.
    ///
    /// - Parameter retries: Whether the announce is new and may send one more copy of everything.
    func refreshDirectCopies(to destination: Data, news: RouteNews, retries: Bool) {
        let time = now()
        for (id, copies) in directAttempts.copies where copies.destination == destination {
            if retries {
                let next = max(time, copies.sentAt.addingTimeInterval(proofGrace(for: destination)))
                directAttempts.copies[id]?.next = min(copies.next, next)
                directAttempts.copies[id]?.onAnnounce = true
            } else if !copies.usedFreshRoute || (copies.awaitsNewRoute && news.changesRoute) {
                directAttempts.copies[id]?.next = min(copies.next, time.addingTimeInterval(configuration.freshRouteGrace))
                directAttempts.copies[id]?.usedFreshRoute = true
                directAttempts.copies[id]?.awaitsNewRoute = false
            }
        }
        if retries {
            sendDirectCopies(at: time)
        }
    }

    /// Takes a long message back from the relay stage when a link to its recipient is open and
    /// nothing of the deposit has left, and opens the links it has left meanwhile.
    func continueOverLink(_ id: UUID) {
        guard isConnected, running, let message = outbound[id], message.stage == .relay, !message.depositUnconfirmed else { return }
        switch message.phase {
        case .depositPreparing, .retryWait: break
        case .depositing where message.depositTransfer == nil: break
        default: return
        }
        let limit = max(1, configuration.directLinkAttempts)
        guard message.directLinkAttempts <= limit, !fitsOnePacket(message),
              let peer = peers.entry(for: message.destination) else { return }
        let purpose = OutboundLinkPurpose.delivery(message.destination)
        if links.values.contains(where: { $0.purpose == purpose && $0.initiator.isActive }) {
            guard message.linkTakeBacks < limit else { return }
            log("MESSAGE \(id): a link to the recipient opened before the deposit left; going directly")
            takePreparation(of: message)?.cancel()
            outbound[id]?.returnToDirect()
            outbound[id]?.linkTakeBacks += 1
            // The attempt of the open link is not spent yet: it counts if its delivery fails.
            outbound[id]?.directLinkAttempts = max(0, message.directLinkAttempts - 1)
            emit(.outbound(id: id, status: .queued))
            advance(id)
            return
        }
        // Never at the cost of another link, and only where it needs no search for a server.
        guard message.directLinkAttempts < limit, !isOpeningLink(to: message.destination),
              links.count + openingLinks.count < configuration.maximumOutboundLinks else { return }
        if case .unknown = router.route(to: message.destination, at: now()), onlineInterfaces.count > 1 { return }
        outbound[id]?.directLinkAttempts += 1
        _ = ensureLink(
            purpose, publicKey: peer.recipient.publicKey, linkCost: peer.linkCost,
            nextHop: peer.recipient.nextHop, hops: peer.recipient.pathHops
        )
    }

    /// Stops the rest of a deposit, or of a message to its recipient, that is still being uploaded,
    /// and tells the other end. The link stays open: other messages use it. The message must have
    /// left it already, so that the end of the transfer changes nothing.
    func cancelDeposit(_ transfer: Data?, on linkID: Data?) {
        guard let transfer, let linkID, var link = links[linkID], link.initiator.isActive else { return }
        let isSending = link.initiator.transfers?.outgoingResources.first == transfer
        let output = link.initiator.cancelResource(transfer, at: now())
        links[linkID] = link
        if isSending {
            // A link sends one resource at a time: the parts that still wait are all of this one.
            connections[link.interface]?.queue.dropParts(of: linkID)
        }
        process(output, linkID: linkID)
    }
}
