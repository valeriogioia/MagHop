// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Answers to path requests for our own `lxmf.delivery` destination.
///
/// A Python node answers a path request for one of its own destinations with an announce
/// marked as a path response. A transport node that has lost our path forwards such requests
/// to us; without an answer we stay unreachable until our next periodic announce. Path
/// responses are exempt from the announce rate limit at the node, so answering keeps us
/// reachable without announcing more often. Repeated requests (the same tag, heard through
/// several servers) get one answer, and answers are spaced by `pathResponseInterval`.
extension EngineCore {
    /// How many recent path request tags are remembered to drop repeats.
    static let maximumPathRequestTags = 64

    /// Answers `packet`, a path request heard on `interface`, when it asks for our destination.
    func answerPathRequest(_ packet: Packet, from interface: InterfaceID) {
        guard let request = PathRequest(data: packet.data), request.destinationHash == ownDestination else { return }
        guard !pathRequestTagsSeen.contains(request.tag) else { return }
        pathRequestTagsSeen.append(request.tag)
        if pathRequestTagsSeen.count > Self.maximumPathRequestTags {
            pathRequestTagsSeen.removeFirst(pathRequestTagsSeen.count - Self.maximumPathRequestTags)
        }
        let time = now()
        if let last = lastPathResponse, time.timeIntervalSince(last) >= 0,
           time.timeIntervalSince(last) < configuration.pathResponseInterval {
            log("PATH REQUEST <  for our destination; answered \(Int(time.timeIntervalSince(last))) s ago, not again")
            return
        }
        guard let stamp = announceStampValue else {
            log("PATH REQUEST <  for our destination; no announce stamp yet, not answered")
            return
        }
        if sendPathResponse(stamp: stamp, on: interface, at: time) {
            lastPathResponse = time
            log("PATH REQUEST <  for our destination; answered with a path response")
        }
    }

    /// Tells the server of the connection `id` where we are, once per connection: as soon as it
    /// connects, or when the announce stamp is ready.
    ///
    /// A transport node forgets the path to a client when the client's connection ends, and it
    /// restores the path only for a tunnel that carried an announce. An ordinary announce may be
    /// minutes away (`firstAnnounceDelay`), or blocked by the node's rate limit, and a blocked
    /// announce creates no path. A path response that nobody asked for enters the node's path
    /// table, is not rebroadcast to other nodes, and does not count for the rate limit
    /// (`Transport.inbound` of RNS 1.6.2). It leaves `lastPathResponse` alone: a path request that
    /// follows, maybe on another server, still gets its answer.
    func presentOwnPath(on id: InterfaceID) {
        guard configuration.presentsPathOnConnect, connections[id]?.ownPathPresented == false,
              let stamp = announceStampValue else { return }
        if sendPathResponse(stamp: stamp, on: id, at: now()) {
            connections[id]?.ownPathPresented = true
        }
    }

    /// Queues our announce, marked as a path response, on one server. Returns whether it was queued.
    private func sendPathResponse(stamp: Data, on interface: InterfaceID, at time: Date) -> Bool {
        do {
            let response = try LXMFDeliveryAnnounce.prepare(
                identity: identity, displayName: displayName.isEmpty ? nil : displayName, stamp: stamp,
                linkCost: configuration.linkCost, emitted: nextAnnounceEmission(at: time), pathResponse: true
            )
            return enqueue(response.packet, purpose: .pathResponse, on: [interface])
        } catch {
            log("PATH RESPONSE cannot be built: \(error)")
            return false
        }
    }

    /// The emission time for our next announce: now, or one second after the previous one when
    /// the device clock went back. A node drops an announce whose emission time is older than
    /// one it already holds for the destination.
    func nextAnnounceEmission(at time: Date) -> Date {
        let emitted = lastAnnounceEmission.map { max(time, $0.addingTimeInterval(1)) } ?? time
        lastAnnounceEmission = emitted
        return emitted
    }
}
