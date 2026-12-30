// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The latest announce written on a connection, until that connection ends.
struct WrittenAnnounce: Sendable {
    /// What it took from the pacing.
    var booking: EngineCore.AnnounceBooking
    /// When it was written, by the system clock, as `TCPClientInterface.Statistics` counts.
    let writtenAt: Date
    /// Whether the app came back from a suspension after the connection opened: its other end may
    /// have been gone already.
    let followsReturn: Bool
}

/// Announces written to a connection whose other end was gone.
///
/// A write succeeds as soon as the system takes the bytes. After a suspension, or once the network is
/// out of reach, a dead connection still takes them and ends seconds later: nobody got the announce,
/// but its time would make the next connection wait for the rest of the interval. So an announce
/// whose connection ends soon after it, without anything received since, gives its time back, and the
/// next connection announces at once.
///
/// It may have arrived all the same. Three limits keep a connection that ends again and again from
/// causing a burst: an end the server caused counts only on a connection that was open across a
/// suspension, each server gives back at most one announce per interval, and the budget that all
/// servers share is given back only after a suspension. What we count is therefore what the nodes
/// count, or more, except for one announce per interval after suspensions.
extension EngineCore {
    /// Seconds after an announce within which the end of its connection tells that it was lost: more
    /// than `silenceTimeout` and the time TCP takes to give up.
    static let announceLossWindow: TimeInterval = 120
    /// Seconds after the write from which received bytes prove that the other end is there. What
    /// comes sooner may have waited in the system's buffer since before the suspension.
    static let announceProofDelay: TimeInterval = 1

    /// Keeps the announce just written on a connection, to judge it when the connection ends. When
    /// the one before it on that connection is open too, a loss gives both back.
    func keepWritten(_ booking: AnnounceBooking, on id: InterfaceID) {
        guard let connection = connections[id], connection.number == booking.connection else { return }
        var booking = booking
        if let earlier = writtenAnnounces[id], earlier.booking.connection == booking.connection,
           isUnheard(earlier, on: connection) {
            booking.previousTime = earlier.booking.previousTime
            booking.previousRecords[id] = earlier.booking.previousRecords[id]
        }
        writtenAnnounces[id] = WrittenAnnounce(
            booking: booking, writtenAt: wallClock(),
            followsReturn: returnedAt.map { connection.connectedAt < $0 } ?? false
        )
    }

    /// Whether nothing shows that an announce arrived: it is recent, and nothing was received since.
    private func isUnheard(_ announce: WrittenAnnounce, on connection: Connection) -> Bool {
        let received = connection.interface.statistics.lastByteReceivedAt ?? .distantPast
        return received < announce.writtenAt.addingTimeInterval(Self.announceProofDelay)
            && abs(now().timeIntervalSince(announce.booking.time)) <= Self.announceLossWindow
    }

    /// Judges the latest announce of a connection that ended, and gives it back when it was lost.
    ///
    /// - Parameter lost: Whether the connection broke, and neither the server nor the user ended it.
    func settleWrittenAnnounce(of connection: Connection, lost: Bool) {
        let id = connection.server
        guard let announce = writtenAnnounces.removeValue(forKey: id) else { return }
        let booking = announce.booking
        let time = now()
        guard booking.connection == connection.number, lost || announce.followsReturn, isUnheard(announce, on: connection),
              announceReturns[booking.key].map({ abs(time.timeIntervalSince($0)) >= configuration.effectiveReconnectAnnounceGap }) ?? true
        else {
            announcesKeptAt = booking.time
            return
        }
        announceReturns[booking.key] = time
        log("ANNOUNCE probably lost with its connection; the next one announces again")
        let othersHaveIt = announcesKeptAt == booking.time
            || writtenAnnounces.values.contains { $0.booking.time == booking.time }
            || announceBookings.values.contains { $0.time == booking.time }
        giveBack(booking, on: id, shared: announce.followsReturn && !othersHaveIt)
    }
}
