// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Protection of the user's IP address against the fast-flapping block of Python backbones.
///
/// A `BackboneInterface` (RNS 1.6) counts every session from an address that lasts less than
/// 20 s, whichever side closes it, and, after the sixth, refuses the address for 12 hours,
/// counted from the latest short session; the count never goes down otherwise. The block hits
/// every client on the same network. The engine avoids short sessions of its own
/// (`minimumSessionDuration` keeps a connection it closes open long enough) and counts the ones
/// it cannot avoid: the server closed the connection, or the process ended with the socket open
/// (counted at the next start, see `EngineCore+HubGuard`). A session lost on our side (a network
/// change, a socket reclaimed while the app was suspended, a timeout) is not counted: the
/// backbone sees no close until its own TCP timeout of 24 s or more, so it is no short session
/// there. After `shortSessionLimit` of them on one host (`shortSessionLimitPublic` on a public
/// hub) it pauses that host for `shortSessionPauseInitial`, growing up to
/// `shortSessionPauseMaximum`. A host that already blocks the address (`noteBlockSignature`) is
/// left alone for `hubBlockDuration`.
extension EngineCore {
    /// The reason shown while a host is paused.
    static let shortSessionPauseReason = ConnectionStatus.pausedReason + ": the server closed several connections within seconds"

    /// Why and until when automatic connections to a host wait.
    struct ServerPause: Equatable {
        /// When connections may resume.
        var until: Date
        /// Whether the hub blocks our address (rather than a pause of the engine's own).
        var blockedByHub: Bool

        /// The reason reported in the server's status.
        var reason: String {
            blockedByHub ? ConnectionStatus.hubBlockedReason : EngineCore.shortSessionPauseReason
        }
    }

    /// The reason a connection ends with when the server closes it in order (end of stream).
    static let serverClosedReason = "The node closed the connection"

    /// Whether a connection that ended with `reason` was closed by the server: an end of stream
    /// (`serverClosedReason`) or a reset sent by it. Other ends (the network went away, a socket
    /// reclaimed while the app was suspended, a timeout, a failed write) happen on our side; the
    /// server notices them only after its own TCP timeout, so they say nothing about the server
    /// and are not short sessions for it.
    static func isServerClose(_ reason: String) -> Bool {
        reason == serverClosedReason || reason.localizedCaseInsensitiveContains("reset by peer")
    }

    /// The keys a host is counted under: the host, and the address it last resolved to.
    func pauseKeys(for endpoint: NodeEndpoint) -> [String] {
        let host = EnginePacing.hostKey(for: endpoint)
        var keys = [host]
        if let address = hostAddresses[host], address != host {
            keys.append(address)
        }
        return keys
    }

    /// The short-session limit of a host or address key, by its scope; zero turns it off.
    func shortSessionLimit(forKey key: String) -> Int {
        scope(ofKey: key) == .public ? configuration.shortSessionLimitPublic : configuration.shortSessionLimit
    }

    /// When automatic connections to `endpoint` may resume, or nil when they need not wait.
    /// A block by the hub wins over a short-session pause; both the host's own records and the
    /// records of the address it last resolved to apply.
    func connectionPause(for endpoint: NodeEndpoint) -> ServerPause? {
        let keys = pauseKeys(for: endpoint)
        let waiver = waiverWait(forHost: EnginePacing.hostKey(for: endpoint))
        let time = now()
        var changed = false
        var blockedUntil: Date?
        for key in keys {
            guard let until = hubBlocks[key] else { continue }
            if time >= until {
                hubBlocks[key] = nil
                changed = true
            } else {
                blockedUntil = max(blockedUntil ?? until, until)
            }
        }
        var resumeAt: Date?
        let ownKey = ownServerKey(forHost: endpoint.host)
        if configuration.minimumSessionDuration > 0, let ownKey {
            resumeAt = ownServerPause(forKey: ownKey)
        } else if configuration.minimumSessionDuration > 0 {
            for key in keys {
                guard let record = shortSessions[key] else { continue }
                let expiry = record.last.addingTimeInterval(configuration.shortSessionMemory)
                let limit = shortSessionLimit(forKey: key)
                if time >= expiry {
                    shortSessions[key] = nil
                    changed = true
                } else if limit > 0, record.count >= limit {
                    // A short pause, growing with the sessions past the limit: never the whole
                    // memory of the count, which only sets how soon the next one pauses again.
                    let until = min(expiry, record.last.addingTimeInterval(shortSessionPause(count: record.count, limit: limit)))
                    if time < until {
                        resumeAt = max(resumeAt ?? until, until)
                    }
                }
            }
        }
        if changed {
            emitPacingIfChanged()
            persistHubGuard()
        }
        // Only the user cuts the wait of our own servers short: any other waiver skips a block alone.
        let ownWaitHolds = ownKey != nil && resumeAt != nil
            && pauseWaivers[EnginePacing.hostKey(for: endpoint)]?.cause != .user
        if waiver.waived, !ownWaitHolds {
            // One careful attempt: at once, or after the delay of a public hub.
            return waiver.until.map { ServerPause(until: $0, blockedByHub: blockedUntil != nil) }
        }
        if let blockedUntil, !waiver.waived {
            return ServerPause(until: blockedUntil, blockedByHub: true)
        }
        return resumeAt.map { ServerPause(until: $0, blockedByHub: false) }
    }

    /// The pause of a host with `count` short sessions and a limit of `limit`:
    /// `shortSessionPauseInitial`, doubled for each session past the limit, at most
    /// `shortSessionPauseMaximum`.
    func shortSessionPause(count: Int, limit: Int) -> TimeInterval {
        let maximum = max(0, configuration.shortSessionPauseMaximum)
        let doublings = min(16, max(0, count - limit))
        return min(maximum, max(0, configuration.shortSessionPauseInitial) * Double(1 << doublings))
    }

    /// How long a block sign keeps a host blocked: `hubBlockDuration`, and never longer than
    /// `shortSessionPauseMaximum` for a local host.
    func blockDuration(forKey key: String) -> TimeInterval {
        let duration = max(0, configuration.hubBlockDuration)
        return scope(ofKey: key) == .public ? duration : min(duration, max(0, configuration.shortSessionPauseMaximum))
    }

    /// When automatic connections to `endpoint` may resume after short sessions or a block, or
    /// nil when they need not wait.
    func shortSessionPause(for endpoint: NodeEndpoint) -> Date? {
        connectionPause(for: endpoint)?.until
    }

    /// Counts a session that ended without the engine closing it, when it was short: under
    /// the host, and under the server address the connection used, which is what a backbone
    /// counts (several host names may lead to one address). Only one of our servers also counts
    /// the sessions that ended without a close by the server (`closedByServer` false).
    func noteSessionEnded(on endpoint: NodeEndpoint, address: String?, lasted: TimeInterval, closedByServer: Bool) {
        guard closedByServer || configuration.isOwnServer(host: endpoint.host) else { return }
        let threshold = configuration.minimumSessionDuration
        guard threshold > 0, lasted < threshold else { return }
        addShortSession(
            host: EnginePacing.hostKey(for: endpoint), address: closedByServer ? address : nil,
            endedAt: now(), lasted: lasted, note: nil
        )
    }

    /// Adds one short session to the records of `host` and `address`, ended at `endedAt`, and
    /// logs it (`SHORT SESSION <count> on <key> (<seconds> s[, <note>])`).
    ///
    /// With `escalates` false (a session cut by the end of the process) the count of a local
    /// key rises to its limit at most: a process death alone never pauses a LAN node for longer
    /// than `shortSessionPauseInitial`.
    func addShortSession(host: String, address: String?, endedAt: Date, lasted: TimeInterval, note: String?, escalates: Bool = true) {
        var keys = [host]
        if let ownKey = ownServerKey(forHost: host) {
            countOwnServerSession(key: ownKey, host: host, endedAt: endedAt, lasted: lasted, note: note)
            keys = []
        }
        if let address, address != host {
            keys.append(address)
        }
        for key in keys {
            var record = shortSessions[key] ?? EnginePacing.ShortSessions(count: 0, last: endedAt)
            if endedAt.timeIntervalSince(record.last) > configuration.shortSessionMemory {
                record.count = 0
            }
            if escalates || scope(ofKey: key) == .public {
                record.count += 1
            } else {
                record.count = max(record.count, min(record.count + 1, max(1, shortSessionLimit(forKey: key))))
            }
            record.last = max(record.last, endedAt)
            shortSessions[key] = record
            let suffix = note.map { ", \($0)" } ?? ""
            log(String(format: "SHORT SESSION %d on %@ (%.1f s%@)", record.count, key, max(0, lasted), suffix))
        }
        emitPacingIfChanged()
        persistHubGuard()
    }

    /// Remembers the address a host resolved to for a connection that just became ready.
    func noteAddress(_ address: String?, of endpoint: NodeEndpoint) {
        guard let address else { return }
        let host = EnginePacing.hostKey(for: endpoint)
        guard hostAddresses[host] != address else { return }
        hostAddresses[host] = address
        emitPacingIfChanged()
        persistHubGuard()
    }

    /// Reports the pause of a host and waits until it ends, the run ends, or the host leaves
    /// the list. Checks again at least every minute, so a restored or changed record counts.
    func waitOutShortSessionPause(_ pause: ServerPause, server id: InterfaceID, run: Int) async {
        let status = ConnectionStatus.waitingToReconnect(retryAt: pause.until, reason: pause.reason)
        let unchanged = statuses[id] == status
        setServerStatus(id, status)
        if !unchanged { log(String(format: "Not connecting to %@ until %@: %@", id.rawValue, clock.string(from: pause.until), pause.reason)) }
        // Checks again every few seconds, so a waiver ("Retry now", a new network) is seen soon.
        let wait = min(5, max(0.05, pause.until.timeIntervalSince(now())))
        try? await Task.sleep(for: .seconds(wait))
    }
}
