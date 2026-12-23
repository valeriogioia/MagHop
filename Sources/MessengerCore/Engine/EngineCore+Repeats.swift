// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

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
    /// When the latest one left that also went on the present route, if that one is not measured.
    var newRouteAt: Date
    /// Repeats sent.
    var count = 0
}

/// Repeats of a text to a contact that is away, so that it arrives moments after the contact is
/// connected again.
///
/// A contact that opens its app again tells only its own server where it is; no announce reaches the
/// sender unless one is due. So the sender repeats the text every `repeatInterval` for
/// `repeatDuration` after its first copy, also when a relay has it, and every `slowRepeatInterval`
/// until `slowRepeatDuration` while no relay does. The repeats come on top of the ordinary
/// transmissions and do not count as such: neither the time a relay gets the message nor the status
/// changes.
///
/// The limits:
///
/// - Only texts in one packet, never a file or anything that needs a link.
/// - Only the oldest text for each contact. Its proof, or a message from the contact, shows that the
///   contact is there, and then everything else that waits for it goes at once (`contactIsThere`).
/// - Only for the `maximumRepeatedContacts` contacts written to last.
/// - That often only on a route on which the contact answered within `repeatMaximumAnswerTime` lately,
///   and at most every ten times that answer. The number of hops does not show a radio further along
///   the path, but the time of an answer does: on a fast route the repeats take a tenth of the air
///   at most.
/// - On a route without an answer yet, fewer (`NewRoutePace`). A person who leaves home changes the
///   route, and that is when the repeats are needed.
/// - None on a slow route to a contact that never answered fast.
/// - Only while a server is connected. The time goes on without one, and across a stop or a relaunch.
///
/// Every copy has the same message hash, so the recipient shows the message once.
extension EngineCore {
    /// Remembers that a copy of a message left. The first copy of a text starts its repeats.
    func noteTextSent(_ id: UUID, at time: Date) {
        if directAttempts.repeats[id] != nil {
            directAttempts.repeats[id]?.sentAt = time
            directAttempts.repeats[id]?.newRouteAt = time
            return
        }
        guard let message = outbound[id], fitsOnePacket(message), !receiptState.receiptIDs.contains(id) else { return }
        let since = message.firstCopyAt ?? time
        outbound[id]?.firstCopyAt = since
        directAttempts.repeats[id] = RepeatedText(
            message: message.message, destination: message.destination, stamp: message.stamp, stampCost: message.stampCost,
            since: since, sentAt: time, newRouteAt: time
        )
    }

    /// Whether a text is still repeated at `time`. A clock set back ends the repeats.
    func isRepeated(_ id: UUID, _ text: RepeatedText, at time: Date) -> Bool {
        let age = time.timeIntervalSince(text.since)
        // Stored on a relay, a message is no longer among the outbound ones.
        let isStored = outbound[id] == nil
        return age >= 0 && age < max(configuration.repeatDuration, isStored ? 0 : configuration.slowRepeatDuration)
    }

    /// The texts whose turn it is to be repeated: the oldest for each contact, for the
    /// `maximumRepeatedContacts` contacts written to last. Forgets the stored ones that are over.
    func textsToRepeat(at time: Date) -> [(id: UUID, text: RepeatedText)] {
        directAttempts.repeats = directAttempts.repeats.filter { outbound[$0.key] != nil || isRepeated($0.key, $0.value, at: time) }
        let current = directAttempts.repeats.filter { isRepeated($0.key, $0.value, at: time) }
        let latest = Dictionary(current.values.map { ($0.destination, $0.since) }, uniquingKeysWith: max)
        let contacts = Set(
            latest.sorted { ($0.value, $0.key.hex) > ($1.value, $1.key.hex) }
                .prefix(max(0, configuration.maximumRepeatedContacts)).map(\.key)
        )
        var chosen: Set<Data> = []
        return current.sorted { ($0.value.since, $0.key.uuidString) < ($1.value.since, $1.key.uuidString) }
            .filter { contacts.contains($0.value.destination) && chosen.insert($0.value.destination).inserted }
            .map { (id: $0.key, text: $0.value) }
    }

    /// Sends the repeats that are due (see above).
    func sendRepeats(at time: Date) {
        guard isConnected, running, configuration.repeatInterval > 0, !directAttempts.repeats.isEmpty else { return }
        for (id, text) in textsToRepeat(at: time) {
            let measured = fastRoutes(to: text.destination, at: time)
            if let answer = measured.map(\.answer).max() {
                let isFirstPart = time.timeIntervalSince(text.since) < configuration.repeatDuration
                let interval = max(isFirstPart ? configuration.repeatInterval : configuration.slowRepeatInterval, 10 * answer)
                if time.timeIntervalSince(text.sentAt) >= interval {
                    repeatText(id, on: measured.map(\.route), at: time)
                    directAttempts.repeats[id]?.sentAt = time
                }
            }
            if let (route, pace) = newRoute(to: text.destination, at: time),
               time.timeIntervalSince(text.newRouteAt) >= gap(of: text, id: id, pace: pace, at: time) {
                repeatText(id, on: [route], at: time)
                directAttempts.repeats[id]?.newRouteAt = time
            }
        }
    }

    /// How often a text is repeated on a route on which the contact did not answer fast yet.
    enum NewRoutePace: Equatable {
        /// The contact answered fast in the last `answerHintDuration` on a route at most one hop
        /// shorter: it most likely only changed its network. Every `newRouteRepeatInterval` for
        /// `repeatDuration`, until a relay has the text; then as `careful`.
        case likelyFast
        /// Nothing is known, or the route may be slow: `carefulRepeatInterval` after the first copy,
        /// then each time after as long as all before it, and at least ten times the answer.
        case careful(answer: TimeInterval)
    }

    /// The present route to a contact and the pace of the repeats on it, when no fast answer was
    /// measured there. Nil when it gets none: a contact that only ever answered slowly.
    func newRoute(to destination: Data, at time: Date) -> (route: LinkRoute, pace: NewRoutePace)? {
        guard configuration.carefulRepeatInterval > 0, let path = router.path(to: destination, at: time),
              let connection = connections[path.interface], let route = answerRoute(to: destination, at: time) else { return nil }
        let answers = directAttempts.answers[destination]
        let measured = answers?.fastest(on: route, of: 1)
        if let measured, measured <= configuration.repeatMaximumAnswerTime { return nil }
        let link = LinkRoute(
            interface: path.interface, connection: connection.number,
            nextHop: router.paths.routes[destination]?[path.interface]?.receivedFrom, hops: path.hops
        )
        guard let answers, !answers.isEmpty else { return (link, .careful(answer: 0)) }
        let fast = answers.fastHops(within: configuration.repeatMaximumAnswerTime)
        guard !fast.isEmpty else { return nil }
        let age = time.timeIntervalSince(answers.latest)
        let isLikelyFast = measured == nil && age < configuration.answerHintDuration && fast.contains { path.hops <= $0 + 1 }
        return (link, isLikelyFast ? .likelyFast : .careful(answer: measured ?? 0))
    }

    /// Seconds between two copies of a text on a route that `newRoute` returned.
    func gap(of text: RepeatedText, id: UUID, pace: NewRoutePace, at time: Date) -> TimeInterval {
        let soFar = max(configuration.carefulRepeatInterval, text.newRouteAt.timeIntervalSince(text.since))
        switch pace {
        case .likelyFast:
            let isFirstPart = time.timeIntervalSince(text.since) < configuration.repeatDuration
            return isFirstPart && outbound[id] != nil ? configuration.newRouteRepeatInterval : soFar
        case .careful(let answer):
            return max(soFar, 10 * answer)
        }
    }

    /// The routes to a contact on which it answered fast enough for repeats, with the time of its
    /// fastest answer, two at most: the present one, and those through the servers that heard the
    /// contact on their present connection.
    func fastRoutes(to destination: Data, at time: Date) -> [(route: LinkRoute, answer: TimeInterval)] {
        guard let answers = directAttempts.answers[destination] else { return [] }
        let heard = router.paths.routes[destination] ?? [:]
        let current = router.path(to: destination, at: time)?.interface
        let fast = onlineInterfaces.compactMap { id -> (route: LinkRoute, answer: TimeInterval)? in
            guard let route = heard[id], let connection = connections[id], id == current || router.isCurrent(route, on: id),
                  let server = announceKey(of: id),
                  let answer = answers.fastest(on: DirectAttemptState.Route(server: server, hops: route.hops), of: 1),
                  answer <= configuration.repeatMaximumAnswerTime else { return nil }
            return (LinkRoute(interface: id, connection: connection.number, nextHop: route.receivedFrom, hops: route.hops), answer)
        }
        return Array(fast.sorted { $0.route.interface == current && $1.route.interface != current }.prefix(2))
    }

    /// Sends one more copy of a text on each of `routes`, or on the present route when there is none.
    func repeatText(_ id: UUID, on routes: [LinkRoute], at time: Date) {
        guard let text = directAttempts.repeats[id], !refusedSources.refuses(source: text.destination),
              let peer = peers.entry(for: text.destination)?.recipient,
              peer.stampCost == nil || peer.stampCost == text.stampCost else { return }
        let ways: [(recipient: LXMFRecipient, interfaces: [InterfaceID])] = routes.isEmpty ? [routed(peer)] : routes.map { route in
            (LXMFRecipient(
                destinationHash: peer.destinationHash, publicKey: peer.publicKey, ratchet: peer.ratchet, stampCost: peer.stampCost,
                displayName: peer.displayName, pathHops: route.hops, receivedFrom: route.nextHop ?? peer.receivedFrom
            ), [route.interface])
        }
        for (recipient, interfaces) in ways {
            _ = sendCopy(of: text.message, stamp: text.stamp, id: id, to: recipient, on: interfaces, at: time, what: "repeat \(text.count + 1)")
        }
        directAttempts.repeats[id]?.count += 1
    }

    /// Sends at once what waits for a contact that just proved a message or sent one: the texts whose
    /// latest copy had enough time for its own proof, and the messages waiting for their next
    /// attempt. Each proof and each new message of the contact does this once.
    ///
    /// - Parameters:
    ///   - destination: The contact.
    ///   - answerTime: How long the proof took that shows it, nil for a message. A younger copy of
    ///     another text may still be answered in that time, as on a slow route.
    ///   - time: The current time.
    func contactIsThere(_ destination: Data, answerTime: TimeInterval? = nil, at time: Date) {
        guard isConnected, running else { return }
        let measured = answerRoute(to: destination, at: time).flatMap { directAttempts.answers[destination]?.fastest(on: $0, of: 1) }
        let grace = max(proofGrace(for: destination), 2 * (measured ?? 0), answerTime ?? 0)
        let waiting = directAttempts.repeats.filter {
            $0.value.destination == destination && time.timeIntervalSince($0.value.sentAt) >= grace
        }
        for (id, _) in waiting.sorted(by: { ($0.value.since, $0.key.uuidString) < ($1.value.since, $1.key.uuidString) }) {
            repeatText(id, on: [], at: time)
            directAttempts.repeats[id]?.sentAt = time
            directAttempts.repeats[id]?.newRouteAt = time
        }
        replaceUnansweredLink(to: destination, at: time)
        for id in outboundOrder {
            guard let message = outbound[id], message.destination == destination, case .retryWait = message.phase,
                  waiting[id] == nil, !message.depositUnconfirmed, isWithinWindow(message) else { continue }
            retryNow(id, direct: true)
        }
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
        ), enqueue(built.packet, purpose: .message(id, transmission: 0), on: interfaces) else { return false }
        noteCopy(built.packetHash, to: recipient.destinationHash, at: time)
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
