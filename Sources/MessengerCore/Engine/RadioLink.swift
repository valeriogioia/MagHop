// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The time of a link by radio. It stands still while packets of the link wait for their turn, for
/// airtime, or are still on the air.
///
/// The timers of a link measure how long the other side takes. By radio our own packets can take much
/// longer than its answer, and the airtime limit can hold them for minutes: none of that is silence of
/// the other side, and nothing may be given up or sent again because of it.
///
/// The packets that measure the round trip are different: their airtime counts, as it does for every
/// other program on the network. The keepalives and the end of the link follow from that value, and
/// without the airtime a link would be kept alive every few seconds.
struct RadioLinkClock: Equatable, Sendable {
    /// Packets that did not leave yet, and whether each measures the round trip.
    private var waiting: [UUID: Bool] = [:]
    /// When the clock stopped, or nil while it runs.
    private var stoppedAt: Date?
    /// When the last packet has left the radio, once no other one waits.
    private var startsAt: Date?
    /// Seconds the clock stood still so far.
    private var stopped: TimeInterval = 0

    /// Whether packets still wait or are on the air.
    var isStopped: Bool { stoppedAt != nil }

    /// The time of the link.
    mutating func time(at now: Date) -> Date {
        if let stoppedAt, let startsAt, startsAt <= now {
            stopped += max(startsAt.timeIntervalSince(stoppedAt), 0)
            self.stoppedAt = nil
            self.startsAt = nil
        }
        return (stoppedAt ?? now).addingTimeInterval(-stopped)
    }

    /// Notes that a packet waits. `measures` says whether its airtime counts.
    mutating func wait(for packet: UUID, measures: Bool = false, at now: Date) {
        _ = time(at: now)
        waiting[packet] = measures
        stoppedAt = stoppedAt ?? now
        startsAt = nil
    }

    /// Notes that the radio took a packet at `taken` and that it will have left at `date`, or that it
    /// never will.
    ///
    /// - Returns: Whether the packet is one of this link.
    @discardableResult
    mutating func leave(_ packet: UUID, taken: Date, at date: Date) -> Bool {
        guard let measures = waiting.removeValue(forKey: packet) else { return false }
        if waiting.isEmpty { startsAt = max(measures ? min(taken, date) : date, stoppedAt ?? taken) }
        return true
    }
}

/// The one link we have by radio, to a contact.
struct RadioLink {
    let destination: Data
    var initiator: LinkInitiator
    var clock = RadioLinkClock()
    /// The message on it.
    var message: UUID?
    var transfer: LXMFDirectTransfer?
    /// When it last carried something.
    var lastUse: Date
}

/// The way of a message that needs a link by radio.
enum RadioLinkStep: Equatable {
    /// It waits for the link: for airtime, for another message, or until this time after a failure.
    case waiting(notBefore: Date?)
    /// The link is being opened for it.
    case opening
    /// It is on the link.
    case sending
}

/// The airtime of a message over a link by radio, before anything is sent.
enum RadioLinkEstimate {
    /// Bytes of a link request, its proof, the packet that measures the link, and the offer of a
    /// resource, each rounded up.
    static let requestLength = 120
    static let proofLength = 130
    static let measureLength = 100
    static let offerLength = 280
    /// Seconds that our radio transmits for a message of `size` bytes on a new link, without
    /// compression, or nil for settings an RNode does not take.
    static func airtime(size: Int, settings: RNodeSettings) -> TimeInterval? {
        let mtu = LinkRequest.defaultMTU
        guard let request = settings.airtime(ofPacket: requestLength), let measure = settings.airtime(ofPacket: measureLength),
              let offer = settings.airtime(ofPacket: offerLength), let full = settings.airtime(ofPacket: mtu) else { return nil }
        let partSize = max(1, LinkPacket.resourcePartSize(mtu: mtu))
        // One packet, or an offer and the parts.
        let content = size <= LinkPacket.mdu(mtu: mtu) ? full : offer + full * Double((size + 128 + partSize - 1) / partSize)
        // The last packet closes the link.
        return request + 2 * measure + content
    }

    /// Whether a message of `size` bytes takes longer with other settings than with those that the user
    /// chose the radio with, so that the choice does not count any more.
    static func isLonger(size: Int, with settings: RNodeSettings, than chosen: RNodeSettings) -> Bool {
        guard let now = airtime(size: size, settings: settings), let then = airtime(size: size, settings: chosen) else { return true }
        return now > then
    }
}
