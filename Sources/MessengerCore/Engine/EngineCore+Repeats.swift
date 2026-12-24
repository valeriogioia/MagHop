// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The servers that the repeats of a message may use: the first two that carried it.
struct RepeatServers: Sendable {
    /// The first two servers that carried the message.
    private var used: Set<InterfaceID> = []

    /// Whether a repeat may go through a server.
    func allows(_ server: InterfaceID) -> Bool {
        used.contains(server) || used.count < 2
    }

    /// Remembers that the message went through a server. A third one, to which an ordinary
    /// transmission followed the contact, changes nothing.
    mutating func note(_ server: InterfaceID) {
        if used.count < 2 { used.insert(server) }
    }
}

/// A text without an answer, kept so that it can be repeated until its recipient is back.
struct RepeatedText: Sendable {
    /// The message, kept here because a stored message drops its content.
    let message: LXMFMessage
    /// The recipient's `lxmf.delivery` destination hash.
    let destination: Data
    /// The message stamp.
    let stamp: Data?
    /// The cost `stamp` was generated for.
    let stampCost: Double?
    /// When its first copy left: the repeats count from it.
    let since: Date
    /// When the latest copy left, repeated or not.
    var sentAt: Date
    /// Every copy of it that left, on every server: the limit is `maximumMessagePackets`.
    var packets = 0
    /// The servers that its repeats and extra copies may use.
    var servers = RepeatServers()
    /// The times of `extraCopyTimes` that are over.
    var extraCopies = 0
    /// When the proof of the latest copy that `contactIsThere` sent on a slow route should be here, with
    /// the copies that left before it, and that route. Until then another sign of the contact sends no
    /// further copy, unless the next one would take another route.
    var proofDue: (time: Date, route: DirectAttemptState.Route)?
}

/// Repeats of a text to a contact that is away, so that it arrives moments after the contact is
/// connected again.
///
/// A contact that opens its app again tells only its own server where it is; no announce reaches the
/// sender unless one is due. So the sender repeats the text every `repeatInterval` for
/// `repeatDuration` after its first copy, also when a relay has it, and then, while no relay does,
/// every `slowRepeatInterval` until `lateRepeatStart` and every `lateRepeatInterval` until
/// `slowRepeatDuration`. The repeats come on top of the ordinary transmissions and do not count as
/// such: neither the time a relay gets the message nor the status changes.
///
/// The limits:
///
/// - Only texts in one packet, never a file or anything that needs a link.
/// - Only the oldest text for each contact. Its proof, or a message from the contact, shows that the
///   contact is there, and then everything else that waits for it goes at once (`contactIsThere`).
/// - Only for the `maximumRepeatedContacts` contacts written to last, those with repeated link
///   requests included.
/// - Only on a route, by server and number of hops, on which the contact itself answered within
///   `repeatMaximumAnswerTime`, and at most every ten times that answer. The number of hops does not
///   show a radio along the path, but the time of an answer does. An answer on another route says
///   nothing about this one.
/// - On a route on which the contact never answered: only the copies of `extraCopyTimes`. On a route
///   with slow answers only: none.
/// - Through two servers at most, and one after `repeatDuration`. Only an ordinary transmission, and
///   the copy for a contact that just answered (`contactIsThere`), follow the contact to a third one.
/// - At most `maximumMessagePackets` packets for a text, the ordinary transmissions included.
/// - Only while a server is connected. The time goes on without one, and across a stop or a relaunch.
///
/// Every copy has the same message hash, so the recipient shows the message once.
extension EngineCore {
    /// Remembers that a copy of a message left. The first copy of a text starts its repeats.
    func noteTextSent(_ id: UUID, at time: Date) {
        defer {
            if let text = directAttempts.repeats[id] {
                directAttempts.repeats[id]?.packets += 1
                if let server = router.path(to: text.destination, at: time)?.interface {
                    directAttempts.repeats[id]?.servers.note(server)
                }
            }
        }
        if directAttempts.repeats[id] != nil {
            directAttempts.repeats[id]?.sentAt = time
            return
        }
        guard let message = outbound[id], fitsOnePacket(message), !receiptState.receiptIDs.contains(id) else { return }
        let since = message.firstCopyAt ?? time
        outbound[id]?.firstCopyAt = since
        directAttempts.repeats[id] = RepeatedText(
            message: message.message, destination: message.destination, stamp: message.stamp, stampCost: message.stampCost,
            since: since, sentAt: time
        )
    }

    /// Whether a text is still repeated at `time`. A clock set back ends the repeats.
    func isRepeated(_ id: UUID, _ text: RepeatedText, at time: Date) -> Bool {
        let age = time.timeIntervalSince(text.since)
        // Stored on a relay, a message is no longer among the outbound ones.
        let isStored = outbound[id] == nil
        return age >= 0 && age < max(configuration.repeatDuration, isStored ? 0 : configuration.slowRepeatDuration)
    }

    /// The contacts to which texts or link requests may be repeated: the `maximumRepeatedContacts`
    /// written to last, among those with something that is still repeated.
    func repeatedContacts(at time: Date) -> Set<Data> {
        var latest: [Data: Date] = [:]
        for (id, text) in directAttempts.repeats where isRepeated(id, text, at: time) {
            latest[text.destination] = max(latest[text.destination] ?? .distantPast, text.since)
        }
        for message in outbound.values where message.phase == .linking {
            let since = message.firstCopyAt ?? time
            guard time.timeIntervalSince(since) < configuration.slowRepeatDuration else { continue }
            latest[message.destination] = max(latest[message.destination] ?? .distantPast, since)
        }
        return Set(
            latest.sorted { ($0.value, $0.key.hex) > ($1.value, $1.key.hex) }
                .prefix(max(0, configuration.maximumRepeatedContacts)).map(\.key)
        )
    }

    /// The texts whose turn it is to be repeated: the oldest for each of `repeatedContacts`. Forgets
    /// the stored ones that are over.
    func textsToRepeat(at time: Date) -> [(id: UUID, text: RepeatedText)] {
        directAttempts.repeats = directAttempts.repeats.filter { outbound[$0.key] != nil || isRepeated($0.key, $0.value, at: time) }
        let contacts = repeatedContacts(at: time)
        var chosen: Set<Data> = []
        return directAttempts.repeats.filter { contacts.contains($0.value.destination) && isRepeated($0.key, $0.value, at: time) }
            .sorted { ($0.value.since, $0.key.uuidString) < ($1.value.since, $1.key.uuidString) }
            .filter { chosen.insert($0.value.destination).inserted }
            .map { (id: $0.key, text: $0.value) }
    }

    /// Seconds between two repeats of a message whose first copy or link request left `age` seconds
    /// ago, on a route with an answer of `answer` seconds.
    func repeatGap(at age: TimeInterval, answer: TimeInterval) -> TimeInterval {
        let pace = if age < configuration.repeatDuration {
            configuration.repeatInterval
        } else if age < configuration.lateRepeatStart {
            configuration.slowRepeatInterval
        } else {
            configuration.lateRepeatInterval
        }
        return max(pace, 10 * answer)
    }

    /// Sends the repeats that are due (see above).
    func sendRepeats(at time: Date) {
        guard isConnected, running, configuration.repeatInterval > 0, !directAttempts.repeats.isEmpty else { return }
        for (id, text) in textsToRepeat(at: time) {
            let routes = repeatRoutes(for: text, at: time)
            if let answer = routes.map(\.answer).max(),
               time.timeIntervalSince(text.sentAt) >= repeatGap(at: time.timeIntervalSince(text.since), answer: answer) {
                repeatText(id, on: routes.map(\.route), at: time)
            } else {
                sendExtraCopy(id, text, at: time)
            }
        }
    }

    /// The routes for the repeats of a text: the present one and another one, both with a fast answer
    /// of the contact, and only the first of them after `repeatDuration`. With the servers that have
    /// a copy already, they are two servers at most.
    func repeatRoutes(for text: RepeatedText, at time: Date) -> [(route: LinkRoute, answer: TimeInterval)] {
        var servers = text.servers
        let routes = fastRoutes(to: text.destination, at: time).filter {
            guard servers.allows($0.route.interface) else { return false }
            servers.note($0.route.interface)
            return true
        }
        return Array(routes.prefix(time.timeIntervalSince(text.since) < configuration.repeatDuration ? 2 : 1))
    }

    /// Sends one of the few extra copies of a text when its present route has no answer yet: the
    /// contact may have just changed its network. One of them at most after a pause of the sender,
    /// and none through a third server.
    func sendExtraCopy(_ id: UUID, _ text: RepeatedText, at time: Date) {
        let age = time.timeIntervalSince(text.since)
        let due = configuration.extraCopyTimes.filter { $0 <= age }.count
        guard due > text.extraCopies, age < configuration.repeatDuration,
              time.timeIntervalSince(text.sentAt) >= configuration.repeatInterval,
              let server = router.path(to: text.destination, at: time)?.interface,
              text.servers.allows(server),
              let route = answerRoute(to: text.destination, at: time),
              directAttempts.answers[text.destination]?.fastest(on: route, of: 1) == nil else { return }
        directAttempts.repeats[id]?.extraCopies = due
        repeatText(id, on: [], at: time)
    }

    /// The route to a contact through one server, with the time of the contact's fastest answer on
    /// it. Nil unless the contact answered fast enough for repeats on that very route.
    func fastRoute(to destination: Data, through id: InterfaceID, at time: Date) -> (route: LinkRoute, answer: TimeInterval)? {
        guard let heard = router.paths.routes[destination]?[id], let connection = connections[id], router.isOnline(id),
              id == router.path(to: destination, at: time)?.interface || router.isCurrent(heard, on: id),
              let server = announceKey(of: id),
              let answer = directAttempts.answers[destination]?.fastest(on: DirectAttemptState.Route(server: server, hops: heard.hops), of: 1),
              answer <= configuration.repeatMaximumAnswerTime else { return nil }
        return (LinkRoute(interface: id, connection: connection.number, nextHop: heard.receivedFrom, hops: heard.hops), answer)
    }

    /// The routes to a contact on which it answered fast enough for repeats, the present one first:
    /// that one, and those through the servers that heard the contact on their present connection.
    func fastRoutes(to destination: Data, at time: Date) -> [(route: LinkRoute, answer: TimeInterval)] {
        let current = router.path(to: destination, at: time)?.interface
        return onlineInterfaces.compactMap { fastRoute(to: destination, through: $0, at: time) }
            .sorted { $0.route.interface == current && $1.route.interface != current }
    }

    /// Sends one more copy of a text on each of `routes`, or on the present route when there is none,
    /// unless the text had its `maximumMessagePackets`.
    func repeatText(_ id: UUID, on routes: [LinkRoute], at time: Date) {
        guard let text = directAttempts.repeats[id], !refusedSources.refuses(source: text.destination),
              let peer = peers.entry(for: text.destination)?.recipient,
              peer.stampCost == nil || peer.stampCost == text.stampCost,
              text.packets + max(1, routes.count) <= configuration.maximumMessagePackets else { return }
        let ways: [(recipient: LXMFRecipient, interfaces: [InterfaceID])] = routes.isEmpty ? [routed(peer)] : routes.map { route in
            (LXMFRecipient(
                destinationHash: peer.destinationHash, publicKey: peer.publicKey, ratchet: peer.ratchet, stampCost: peer.stampCost,
                displayName: peer.displayName, pathHops: route.hops, receivedFrom: route.nextHop ?? peer.receivedFrom
            ), [route.interface])
        }
        for (recipient, interfaces) in ways {
            _ = sendCopy(of: text.message, stamp: text.stamp, id: id, to: recipient, on: interfaces, at: time, what: "repeat \(text.packets)")
            for server in interfaces { directAttempts.repeats[id]?.servers.note(server) }
        }
        directAttempts.repeats[id]?.packets += ways.reduce(0) { $0 + $1.interfaces.count }
        directAttempts.repeats[id]?.sentAt = time
    }

    /// Sends at once what waits for a contact that just proved a message or sent one: the texts whose
    /// latest copy had enough time for its own proof, and the messages waiting for their next
    /// attempt. Each proof and each new message of the contact does this once. A file that keeps failing
    /// waits (`holdsFile`).
    ///
    /// - Parameters:
    ///   - destination: The contact.
    ///   - answerTime: How long the proof took that shows it, nil for a message. The proof of
    ///     another text that left at about the same time comes after it, as on a slow route, so the
    ///     others have twice that time.
    ///   - time: The current time.
    func contactIsThere(_ destination: Data, answerTime: TimeInterval? = nil, at time: Date) {
        guard isConnected, running else { return }
        let route = answerRoute(to: destination, at: time)
        let measured = route.flatMap { directAttempts.answers[destination]?.fastest(on: $0, of: 1) }
        let grace = max(proofGrace(for: destination), 2 * max(measured ?? 0, answerTime ?? 0))
        let texts = directAttempts.repeats.filter { $0.value.destination == destination }
        let onTheirWay = texts.filter { $0.value.proofDue.map { $0.time > time && $0.route == route } == true }
        let waiting = texts.filter { onTheirWay[$0.key] == nil && time.timeIntervalSince($0.value.sentAt) >= grace }
        let textTime = slowTextTime(to: destination, answer: measured, at: time)
        // One after the other: each copy waits for those before it.
        var due = onTheirWay.values.compactMap(\.proofDue?.time).max() ?? time
        for (id, _) in waiting.sorted(by: { ($0.value.since, $0.key.uuidString) < ($1.value.since, $1.key.uuidString) }) {
            repeatText(id, on: [], at: time)
            guard let textTime, let route, directAttempts.repeats[id]?.sentAt == time else { continue }
            due = due.addingTimeInterval(textTime)
            // Once more for what the measurement does not show.
            directAttempts.repeats[id]?.proofDue = (due.addingTimeInterval(textTime), route)
        }
        replaceUnansweredLink(to: destination, at: time)
        let holdsFiles = isSlow(to: destination, answer: measured, at: time)
        for id in outboundOrder {
            guard let message = outbound[id], message.destination == destination, case .retryWait = message.phase,
                  waiting[id] == nil, onTheirWay[id] == nil, !message.depositUnconfirmed, isWithinWindow(message),
                  !(holdsFiles && holdsFile(id, at: time)) else { continue }
            retryNow(id, direct: true)
        }
    }

    /// Seconds that one text and its proof take on the present route to a contact, when that route is
    /// slow; nil on a fast one, and when nothing is known about it.
    ///
    /// - Parameters:
    ///   - destination: The contact.
    ///   - answer: Its fastest answer on that route, if any. Without one, the rate of a file on that
    ///     route tells how long a full packet takes.
    ///   - time: The current time.
    func slowTextTime(to destination: Data, answer: TimeInterval?, at time: Date) -> TimeInterval? {
        let record = answerRoute(to: destination, at: time).flatMap {
            fileRoutes.rates.record(to: destination, on: $0, day: TransferRates.day(of: time))
        }
        let rate = (record?.sent ?? record?.received)?.bytesPerSecond
        guard let taken = answer ?? rate.map({ Double(LinkRequest.defaultMTU) / max($0, 1) }),
              taken > configuration.repeatMaximumAnswerTime else { return nil }
        return taken
    }

    /// Builds one more packet of a message, queues it, and accepts its proof as a delivery. Returns
    /// whether it was queued.
    ///
    /// - Parameters:
    ///   - message: The message; its hash is the same in every copy.
    ///   - stamp: The message stamp, used when the recipient requires one.
    ///   - id: The app's id of the message.
    ///   - recipient: The recipient as seen through the server that carries the copy.
    ///   - interfaces: The servers to send on.
    ///   - time: The current time.
    ///   - what: What the copy is, for the log.
    func sendCopy(
        of message: LXMFMessage, stamp: Data?, id: UUID, to recipient: LXMFRecipient, on interfaces: [InterfaceID], at time: Date, what: String
    ) -> Bool {
        guard let built = try? LXMFOpportunisticDelivery.build(
            message: message, signer: identity, recipient: recipient, stamp: recipient.stampCost == nil ? nil : stamp
        ), enqueue(built.packet, purpose: .message(id, copy: nil), on: interfaces) else { return false }
        let server = interfaces.count == 1 ? announceKey(of: interfaces[0]) : nil
        noteCopy(
            built.packetHash, to: recipient.destinationHash,
            on: server.map { DirectAttemptState.Route(server: $0, hops: recipient.pathHops) }, at: time
        )
        log("\(outboundLogPrefix(id))\(id) \(what) to \(recipient.destinationHash.hex), \(built.packet.count) B,"
            + " message \(built.packed.hash.hex), packet \(built.packetHash.hex)")
        let key = Data(built.packetHash.prefix(RNSHash.truncatedLength))
        if outbound[id] != nil {
            outbound[id]?.packetHashes.append(built.packetHash)
            outbound[id]?.recipientPublicKey = recipient.publicKey
            proofIndex[key] = id
        } else {
            lateProofs[key] = (id, built.packetHash, recipient.publicKey)
            lateProofOrder.append(key)
        }
        return true
    }
}
