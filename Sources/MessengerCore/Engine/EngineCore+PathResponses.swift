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

    /// Tells the server of the connection `id` where we are: as soon as it connects, or when the
    /// announce stamp is ready, and with several servers in the list once more after
    /// `pathPresentationRepeat` (`repeatOwnPath`).
    ///
    /// A transport node forgets the path to a client when the client's connection ends, and it
    /// restores the path only for a tunnel that carried an announce. An ordinary announce may be
    /// minutes away (`firstAnnounceDelay`), or blocked by the node's rate limit, and a blocked
    /// announce creates no path. A path response that nobody asked for enters the node's path
    /// table, is not rebroadcast to other nodes, and does not count for the rate limit
    /// (`Transport.inbound` of RNS 1.6.2). It leaves `lastPathResponse` alone: a path request that
    /// follows, maybe on another server, still gets its answer.
    ///
    /// It must not look newer than the announce that other nodes go by. A node prefers the path
    /// with the latest emission time, so a server told our path a moment ago would send what is
    /// for us to our connection there even when that is gone and another server still has us, and
    /// it would hand that path to nodes that ask. With several servers in the list the path
    /// response therefore carries the emission time of our latest announce (`presentedEmission`):
    /// it fills an empty path table and replaces nothing as recent.
    func presentOwnPath(on id: InterfaceID) {
        guard configuration.presentsPathOnConnect, connections[id]?.ownPathPresented == false,
              let stamp = announceStampValue else { return }
        let time = now()
        let emitted = presentedEmission()
        if sendPathResponse(stamp: stamp, on: id, at: time, emitted: emitted) {
            connections[id]?.ownPathPresented = true
            if emitted == nil {
                latestPathEmission = lastAnnounceEmission
            }
            if servers.count > 1 {
                connections[id]?.ownPathRepeatAt = time.addingTimeInterval(configuration.pathPresentationRepeat)
            }
        }
    }

    /// Sends the path responses whose repeat is due. The first one, which looks no newer than our
    /// latest announce, is refused by a node that still holds the path of our previous connection;
    /// when that path is dropped, nothing else would tell the node where we are. The time is part
    /// of the connection, so nothing is repeated on another one.
    func repeatOwnPath(at time: Date) {
        for id in onlineInterfaces {
            guard let due = connections[id]?.ownPathRepeatAt, time >= due, let stamp = announceStampValue else { continue }
            connections[id]?.ownPathRepeatAt = nil
            _ = sendPathResponse(stamp: stamp, on: id, at: time, emitted: latestAnnounceEmission)
        }
    }

    /// The emission time for a path response that nobody asked for: that of our latest announce
    /// with several servers in the list, nil (a new one) with a single server, where no other
    /// server can hold a better path, or when we never announced.
    private func presentedEmission() -> Date? {
        servers.count > 1 ? latestAnnounceEmission : nil
    }

    /// Queues our announce, marked as a path response, on one server, and records the time for
    /// `latestPathWentToLostServer`. `emitted` is its emission time; nil takes the next one.
    ///
    /// One with an earlier emission time leaves our status out: that announce may have carried another
    /// text, and nobody could tell which of the two is newer.
    /// Returns whether it was queued.
    private func sendPathResponse(stamp: Data, on interface: InterfaceID, at time: Date, emitted: Date? = nil) -> Bool {
        do {
            let response = try prepareAnnounce(
                name: displayName.isEmpty ? nil : displayName, stamp: stamp, emitted: emitted ?? nextAnnounceEmission(at: time),
                pathResponse: true, status: emitted == nil ? announcedStatus.element(at: time) : .absent
            )
            guard enqueue(response.packet, purpose: .pathResponse, on: [interface]) else { return false }
            if let key = announceKey(of: interface) {
                ownPathResponseTimes[key] = time
                emitPacingIfChanged()
            }
            return true
        } catch {
            log("PATH RESPONSE cannot be built: \(error)")
            return false
        }
    }

    /// The emission time for our next announce: now, or one second after the previous one when
    /// the device clock went back. A node drops an announce whose emission time is older than
    /// one it already holds for the destination, also when that one came by our radio.
    func nextAnnounceEmission(at time: Date) -> Date {
        let last = [lastAnnounceEmission, latestRadioEmission(at: time)].compactMap { $0 }.max()
        let emitted = last.map { max(time, $0.addingTimeInterval(1)) } ?? time
        lastAnnounceEmission = emitted
        return emitted
    }
}
