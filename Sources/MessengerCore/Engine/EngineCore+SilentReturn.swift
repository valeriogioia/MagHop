// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What tells an absence during which a connection still looked open.
struct SilentAbsence: Sendable {
    /// When a server was last heard before a connection ended; nil once another one stands.
    var heardAt: Date?
    /// When the latest return from such an absence was.
    var returnedAt: Date?

    /// What a new connection is.
    enum Return: Sendable {
        /// No server was silent for long, or none was lost.
        case none
        /// A return less than `automaticSyncInterval` after another one.
        case early
        /// A return that checks the relay at once.
        case full
    }
}

/// Returns after a silence.
///
/// A phone that leaves the reach of its Wi-Fi while the app is open keeps a connection that carries
/// nothing any more, for up to half a minute until TCP gives up. Messages for it go to its relay
/// meanwhile. The break between that end and the next connection takes a second or two, and with
/// several servers there may be none at all, because another dead connection still looks open. So an
/// absence counts from the last sign of life of any server, not from the end of the connection:
/// after `returnAbsence` of silence, the next connection is a return and checks the relay.
///
/// A server that closed the connection itself was there until then, so one that closes again and
/// again causes no further checks. A server may also be quiet because nothing happens on its network;
/// such a return therefore counts only once in `automaticSyncInterval`. The next one within that time
/// gets its check too, when the interval since the last check is over, as every automatic check.
extension EngineCore {
    /// Seconds since a connection last received anything, or since it opened.
    func silentTime(of connection: Connection) -> TimeInterval {
        let last = max(connection.wallConnectedAt, connection.interface.statistics.lastByteReceivedAt ?? .distantPast)
        return max(0, wallClock().timeIntervalSince(last))
    }

    /// Remembers when a server was last heard, as a connection has just been taken out of `connections`.
    func noteConnectionEnded(_ connection: Connection, closedByServer: Bool) {
        if contactPaths.preparing?.servers.values.contains(connection.number) == true {
            cancelContactPathRequest()
        }
        let own = closedByServer ? 0 : silentTime(of: connection)
        let quiet = connections.values.reduce(own) { min($0, silentTime(of: $1)) }
        silentAbsence.heardAt = max(silentAbsence.heardAt ?? .distantPast, now().addingTimeInterval(-quiet))
    }

    /// Whether a connection that opens at `time`, not in `connections` yet, ends a silence of all
    /// servers, after the loss of one. Each loss is asked about once, and not `afterBreak`: the time
    /// without any connection was a return in itself.
    func takeSilentReturn(at time: Date, afterBreak: Bool) -> SilentAbsence.Return {
        let heardAt = silentAbsence.heardAt
        silentAbsence.heardAt = nil
        guard let lost = heardAt, !afterBreak else { return .none }
        let heard = connections.values.reduce(lost) { max($0, time.addingTimeInterval(-silentTime(of: $1))) }
        guard time.timeIntervalSince(heard) >= configuration.returnAbsence else { return .none }
        if let last = silentAbsence.returnedAt, (0 ..< configuration.automaticSyncInterval).contains(time.timeIntervalSince(last)) {
            return .early
        }
        silentAbsence.returnedAt = time
        return .full
    }

    /// Forgets the route to the relay when it leads through a server that has been silent, so that the
    /// check on the new connection `id` does not wait for it, and asks for the relay's path. A link in
    /// use stays: what runs on it shows whether it still works.
    func leaveSilentRoute(to relay: Data?, for id: InterfaceID, at time: Date) {
        guard let relay, !relaysAreOff, let path = router.path(to: relay, at: time), path.interface != id else { return }
        for (linkID, link) in links where link.purpose == .relay(relay) && link.interface != id && link.initiator.isActive && !isInUse(linkID) {
            closeLink(linkID, reason: "its server has been silent")
        }
        router.removePath(to: relay)
        requestPath(for: relay)
    }
}
