// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the app may read about a contact's reachability without any network traffic: the
/// established direct links and the cached paths.
///
/// Nothing here sends a packet, opens a link, or asks for a path; it only reads the engine's
/// link and path tables.
extension EngineCore {
    /// The contacts (`lxmf.delivery` destinations) with at least one established, usable link
    /// we opened. A link being opened, a stale link, and links to propagation nodes do not count.
    var directLinkDestinations: Set<Data> {
        var result = Set<Data>()
        for link in links.values {
            guard case .delivery(let destination) = link.purpose, link.initiator.state == .active else { continue }
            result.insert(destination)
        }
        return result
    }

    /// Reports every contact whose direct link opened or whose last direct link closed since the
    /// previous report. Called after every change of `links`.
    func reconcileDirectLinks() {
        let current = directLinkDestinations
        guard current != reportedDirectLinks else { return }
        let opened = current.subtracting(reportedDirectLinks)
        let closed = reportedDirectLinks.subtracting(current)
        reportedDirectLinks = current
        for destination in closed.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            emit(.directLink(destination: destination, isOpen: false))
        }
        for destination in opened.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            emit(.directLink(destination: destination, isOpen: true))
        }
    }

    /// The cached path to `destination`: its hop count when an unexpired path of the current
    /// session is known (the same path the Delivery path screen shows); `.directLink` while an
    /// established direct link is open, whatever the path table says; else `.noPath`. Reads the
    /// path and link tables only.
    func deliveryPathLookup(to destination: Data) -> DeliveryPathLookup {
        guard destination.count == RNSHash.truncatedLength else { return .unavailable }
        let report = deliveryPathReport(to: destination)
        if let link = establishedLinkRoute(to: destination) {
            let linkHops = link.hops >= 0 ? link.hops : nil
            if case .known(let path) = report.path {
                return .directLink(hops: path.hops ?? linkHops)
            }
            return .directLink(hops: linkHops)
        }
        switch report.path {
        case .known(let path): return .known(hops: path.hops)
        case .expired, .noPath, .notConnected: return .noPath
        case .unavailable: return running ? .unavailable : .noPath
        }
    }

    /// The route of the established direct link to `destination` (the one over the fewest
    /// hops, when several are open), or nil when none is established.
    func establishedLinkRoute(to destination: Data) -> LinkRoute? {
        var best: LinkRoute?
        for link in links.values {
            guard case .delivery(let linked) = link.purpose, linked == destination, link.initiator.state == .active else { continue }
            if best.map({ link.route.hops >= 0 && ($0.hops < 0 || link.route.hops < $0.hops) }) ?? true {
                best = link.route
            }
        }
        return best
    }

    /// The current path to `destination` and the round-trip time of an open direct link to it
    /// (RM-082). Reads the path, link, relay and peer tables only.
    ///
    /// A path counts only while it is unexpired and was learned on the current connection of an
    /// online interface; an expired path still in the table is reported with its expiry. The
    /// server and the next hop are combined only when the server's signed tunnel synthesis
    /// proved that its transport id is the next hop.
    func deliveryPathReport(to destination: Data) -> DeliveryPathReport {
        guard running, destination.count == RNSHash.truncatedLength else { return .unavailable }
        let time = now()
        var roundTrip: TimeInterval?
        for link in links.values {
            guard case .delivery(let linked) = link.purpose, linked == destination, link.initiator.state == .active else { continue }
            if let rtt = link.initiator.rtt, rtt.isFinite, rtt >= 0 {
                roundTrip = min(roundTrip ?? rtt, rtt)
            }
        }
        let linkHops = establishedLinkRoute(to: destination).map { $0.hops >= 0 ? $0.hops : nil }
        guard !onlineInterfaces.isEmpty else { return DeliveryPathReport(path: .notConnected, linkHops: linkHops) }
        guard let entry = router.paths.entries[destination] else { return DeliveryPathReport(path: .noPath, linkRoundTrip: roundTrip, linkHops: linkHops) }
        let server = servers.first { Self.interfaceID($0) == entry.interface }
        guard time <= entry.expires else {
            // `expire(_:)` sets a past time that is no evidence of when the path expired.
            let path: DeliveryPathState = entry.expires == .distantPast ? .noPath : .expired(at: entry.expires, server: server)
            return DeliveryPathReport(path: path, linkRoundTrip: roundTrip, linkHops: linkHops)
        }
        guard router.hasFreshPath(to: destination, at: time) else {
            return DeliveryPathReport(path: .noPath, linkRoundTrip: roundTrip, linkHops: linkHops)
        }
        let nextHop = entry.nextHop.flatMap { $0.count == RNSHash.truncatedLength ? $0 : nil }
        let proven = nextHop != nil && connections[entry.interface]?.serverTransportID == nextHop
        let kind: PathTimestampKind
        switch entry.state {
        case .unknown: kind = .learned
        case .responsive: kind = .confirmed
        case .unresponsive: kind = .updated
        }
        let known = KnownDeliveryPath(
            hops: entry.hops >= 0 ? entry.hops : nil,
            server: server,
            nextHop: nextHop,
            nextHopName: nextHop.flatMap(announcedName(ofIdentity:)),
            serverIsNextHop: proven,
            timestamp: entry.timestamp,
            timestampKind: kind,
            expires: entry.expires
        )
        return DeliveryPathReport(path: .known(known), linkRoundTrip: roundTrip, linkHops: linkHops)
    }

    /// The name announced by a relay or a peer whose identity hash is `identityHash`: a
    /// transport node is named only through a destination of its own identity.
    func announcedName(ofIdentity identityHash: Data) -> String? {
        let relayName = relays.values
            .filter { $0.announce.identityHash == identityHash }
            .max { $0.heardAt < $1.heardAt }?
            .announce.node.name
        if let name = relayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let peerName = peers.entries.values
            .filter { $0.announcement.identityHash == identityHash }
            .max { $0.announcement.heardAt < $1.announcement.heardAt }?
            .announcement.displayName
        if let name = peerName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return nil
    }

    /// Find a new path, asked by the user (RM-082): one path request through the gate and the
    /// pacing of `requestPath(for:)`. A request for the destination already sent within the
    /// gate is not repeated; the lookup waits for its answer instead. Blocked contacts are
    /// refused, so no path request is ever sent for them.
    func lookUpPath(for destination: Data) -> PathLookupStart {
        guard running, destination.count == RNSHash.truncatedLength, !refusedSources.refuses(source: destination) else {
            return .unavailable
        }
        let time = now()
        let gate = configuration.pathRequestGate
        if let last = pathRequests[destination], time.timeIntervalSince(last) < gate {
            log("PATH LOOKUP for \(destination.hex) waits for the request sent \(Int(time.timeIntervalSince(last))) s ago")
            return .pending(since: last, eligibleAt: last.addingTimeInterval(gate))
        }
        if let sentAt = contactPathRequest(to: destination, at: time) {
            log("PATH LOOKUP for \(destination.hex) waits for the request the engine sent on its own")
            return .pending(since: sentAt, eligibleAt: sentAt.addingTimeInterval(configuration.linkPathWait))
        }
        guard !onlineInterfaces.isEmpty else { return .notConnected }
        log("PATH LOOKUP for \(destination.hex) asked by the user")
        requestPath(for: destination)
        guard let sentAt = pathRequests[destination], sentAt >= time else { return .notConnected }
        return .sent(at: sentAt, eligibleAt: sentAt.addingTimeInterval(gate))
    }

    /// Reports the route of a transmission of the message `id`.
    func noteOutboundRoute(_ id: UUID, _ route: DeliveryRoute) {
        emit(.outboundRoute(id: id, route: route))
    }
}
