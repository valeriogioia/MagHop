// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The link requests to a contact since the first one without an answer.
struct RepeatedLinkRequest: Sendable {
    /// When the first request left: the repeats count from it.
    let since: Date
    /// When the first request on the present route left.
    var routeSince: Date
    /// The requests replaced by a later one, by link ID. A proof that comes late still opens its link.
    var earlier: [Data: OutboundLink] = [:]
}

/// Links to a contact that was away, for what does not fit one packet: long texts, photos and files.
///
/// A contact that comes back tells the sender nothing (see `EngineCore+Repeats`), and two waits of the
/// reference then hold a message back: a link request sent while the contact was away is lost, and its
/// proof is awaited for 6 s and 6 s more per hop; and a link from before the absence is used until
/// five offers of the message went unanswered. So, only on a route on which the contact answered within
/// `repeatMaximumAnswerTime`:
///
/// - A link request without an answer is repeated as often as a text is. Each repeat asks for a new
///   link, because nodes drop a packet they saw before; the earlier requests can still be answered.
/// - A link that was open before the message is closed when nothing at all came back on it for
///   `silentLinkTimeout` after the message, or ten round trips. Any packet of the contact, such as a
///   request for a part or the answer to a keepalive, keeps the link, so no running transfer is cut.
///
/// The time at which a message goes to a relay does not change, and ends the repeats. Without a relay
/// they end `slowRepeatDuration` after the first link request of the latest message, and a later
/// attempt of that message does not start them again.
extension EngineCore {
    /// Repeats the link requests that are due (see above). A repeat takes no link another message or
    /// an inbox check waits for: with every link in use, the request keeps its ordinary timeout.
    func repeatLinkRequests(at time: Date) {
        let waiting = Set(outbound.values.filter { $0.phase == .linking }.map(\.destination))
        directAttempts.linkRequests = directAttempts.linkRequests.filter { waiting.contains($0.key) }
        guard isConnected, running, configuration.repeatInterval > 0 else { return }
        for (linkID, link) in links {
            guard case .delivery(let destination) = link.purpose, link.initiator.state == .pending, !link.isChosen, waiting.contains(destination),
                  let answer = fastRoutes(to: destination, at: time).map(\.answer).max(),
                  let peer = peers.entry(for: destination),
                  links.keys.filter({ isInUse($0) }).count + openingLinks.count < max(1, configuration.maximumOutboundLinks) else { continue }
            let requestedAt = link.initiator.requestedAt
            let messages = outbound.filter { $0.value.phase == .linking && $0.value.destination == destination }
            for id in messages.filter({ $0.value.firstCopyAt == nil }).keys {
                outbound[id]?.firstCopyAt = requestedAt
            }
            let age = time.timeIntervalSince(messages.values.map { $0.firstCopyAt ?? requestedAt }.max() ?? requestedAt)
            guard age >= 0, age < configuration.slowRepeatDuration else { continue }
            let pace = age < configuration.repeatDuration ? configuration.repeatInterval : configuration.slowRepeatInterval
            guard time.timeIntervalSince(requestedAt) >= max(pace, 10 * answer) else { continue }
            setAsideRequest(linkID, to: destination, at: time)
            // As for a text: the contact may have left the server its path goes through.
            let routeSince = directAttempts.linkRequests[destination]?.routeSince ?? requestedAt
            if time.timeIntervalSince(routeSince) >= configuration.freshRouteGrace, router.hasOtherRoute(to: destination) {
                router.markPathUnresponsive(destination)
                directAttempts.linkRequests[destination]?.routeSince = time
            }
            log("LINK \(linkID.hex) to \(destination.hex) has no answer yet; asking again")
            _ = ensureLink(
                link.purpose, publicKey: peer.recipient.publicKey, linkCost: peer.linkCost,
                nextHop: peer.recipient.nextHop, hops: peer.recipient.pathHops
            )
        }
    }

    /// Takes a link request without an answer out of `links`, so that another one can leave. Its proof
    /// is still accepted until its own timeout.
    func setAsideRequest(_ linkID: Data, to destination: Data, at time: Date) {
        guard let link = links.removeValue(forKey: linkID) else { return }
        let requestedAt = link.initiator.requestedAt
        var request = directAttempts.linkRequests[destination] ?? RepeatedLinkRequest(since: requestedAt, routeSince: requestedAt)
        request.earlier = request.earlier.filter {
            time < $0.value.initiator.requestedAt.addingTimeInterval($0.value.initiator.establishmentTimeout)
        }
        request.earlier[linkID] = link
        directAttempts.linkRequests[destination] = request
    }

    /// The link request with this ID that a later one replaced, if its proof is still accepted.
    func earlierRequest(_ linkID: Data) -> OutboundLink? {
        directAttempts.linkRequests.values.lazy.compactMap { $0.earlier[linkID] }.first
    }

    /// Hands a packet to an earlier link request. A valid proof opens that link, in place of the
    /// request that replaced it; anything else changes nothing.
    func receiveOnEarlierRequest(_ packet: Packet, from interface: InterfaceID, at time: Date) {
        let linkID = packet.destinationHash
        guard var link = earlierRequest(linkID), link.interface == interface, connections[interface]?.number == link.connection else { return }
        let output = link.initiator.receive(packet, at: time)
        guard link.initiator.isActive else { return }
        directAttempts.linkRequests[link.purpose.destination]?.earlier[linkID] = nil
        openingLinks.removeValue(forKey: link.purpose)?.task.cancel()
        for id in links.filter({ $0.value.purpose == link.purpose }).keys {
            links[id] = nil
        }
        log("LINK \(linkID.hex): an earlier request was answered")
        links[linkID] = link
        process(output, linkID: linkID)
    }

    /// Closes the links from before a message on which nothing came back since the message left (see
    /// above). The message then goes out over a new one.
    func closeSilentLinks(at time: Date) {
        guard configuration.repeatInterval > 0 else { return }
        for (linkID, link) in links {
            guard case .delivery = link.purpose, link.initiator.isActive, let rtt = link.initiator.rtt,
                  rtt <= configuration.repeatMaximumAnswerTime, let openedAt = link.initiator.activatedAt,
                  link.initiator.transfers?.incomingResources.isEmpty != false,
                  let sentAt = outbound.values.filter({ $0.phase == .directSending(linkID: linkID) }).compactMap(\.lastAttemptAt).min(),
                  link.initiator.lastInbound < sentAt,
                  sentAt.timeIntervalSince(openedAt) >= configuration.repeatInterval,
                  time.timeIntervalSince(sentAt) >= max(configuration.silentLinkTimeout, 10 * rtt) else { continue }
            closeLink(linkID, reason: "no answer on a link from before the message")
        }
    }
}
