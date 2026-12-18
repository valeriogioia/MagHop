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
        do {
            let answer = try LXMFDeliveryAnnounce.prepare(
                identity: identity, displayName: displayName.isEmpty ? nil : displayName, stamp: stamp,
                linkCost: configuration.linkCost, emitted: nextAnnounceEmission(at: time), pathResponse: true
            )
            if enqueue(answer.packet, purpose: .announce, on: [interface]) {
                lastPathResponse = time
                log("PATH REQUEST <  for our destination; answered with a path response")
            }
        } catch {
            log("PATH RESPONSE cannot be built: \(error)")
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
