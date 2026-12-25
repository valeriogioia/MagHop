// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The allowance of short sessions on the servers we run (`EngineConfiguration.ownServerDomain`).
///
/// Those servers block an address after 30 short sessions, for 10 minutes, instead of after 5 for
/// 12 hours, so the rules of public hubs (`PublicHubDelay`, `shortSessionLimitPublic`) do not
/// apply: a launch, a return to the foreground and a reconnect add no wait to protect the server.
/// Many phones may share one address, though, so an app that is cut again and again slows down:
///
/// - A session shorter than `backboneFlapThreshold` counts when the server closed it or the
///   process ended with it, as on every server. One lost on our side does not: the reconnect
///   backoff alone paces those.
/// - Below `ownServerShortSessionLimit` there is no wait. From there on the next socket waits 1
///   minute, then `ownServerPauseMaximum` (2 minutes), from the end of the latest one; from
///   `ownServerLoopLimit` on, `ownServerForgetInterval` (10 minutes).
/// - One short session is forgotten for each `ownServerForgetInterval` without a new one.
/// - A return to the foreground and a change of the network do not cut that wait short; only
///   a request of the user does ("Retry now", or adding the server again).
///
/// So a phone in a loop makes at most 11 short sessions in 10 minutes and 19 in the first hour, then
/// 6 an hour. The 10 minutes also let the server forget a phone that is alone on its address. The
/// signs of a block by the hub (`noteBlockSignature`) apply here as everywhere.
///
/// The count is kept with the other short sessions, under a key of its own (`ownServerKey`), so
/// the records of earlier versions, kept for 12 hours, do not hold these servers back.
extension EngineCore {
    /// The key under which the short sessions of one of our servers are counted: by its name in
    /// lowercase without the trailing dot, whatever the port. Nil for every other host.
    func ownServerKey(forHost host: String) -> String? {
        configuration.isOwnServer(host: host) ? "own/" + EngineConfiguration.normalizedName(host) : nil
    }

    /// The short sessions of a record that still count at `time`: one less for each
    /// `ownServerForgetInterval` since the latest.
    func ownServerCount(_ record: EnginePacing.ShortSessions?, at time: Date) -> Int {
        guard let record else { return 0 }
        let interval = max(1, configuration.ownServerForgetInterval)
        let forgotten = max(0, time.timeIntervalSince(record.last)) / interval
        return max(0, record.count - Int(min(forgotten, 1_000_000)))
    }

    /// Until when the next socket to one of our servers waits after short sessions, or nil when it
    /// may open now.
    func ownServerPause(forKey key: String) -> Date? {
        let time = now()
        let limit = configuration.ownServerShortSessionLimit
        let count = ownServerCount(shortSessions[key], at: time)
        guard limit > 0, count >= limit, let record = shortSessions[key] else { return nil }
        var wait = max(0, configuration.shortSessionPauseInitial) * Double(1 << min(16, count - limit))
        wait = min(max(0, configuration.ownServerPauseMaximum), wait)
        if count >= max(limit, configuration.ownServerLoopLimit) {
            wait = max(wait, configuration.ownServerForgetInterval)
        }
        let until = record.last.addingTimeInterval(wait)
        return time < until ? until : nil
    }

    /// Counts a session of one of our servers that ended at `endedAt`, when it was short for the
    /// backbone, and logs it like `addShortSession`.
    func countOwnServerSession(key: String, host: String, endedAt: Date, lasted: TimeInterval, note: String?) {
        guard lasted < configuration.backboneFlapThreshold else { return }
        let last = max(shortSessions[key]?.last ?? endedAt, endedAt)
        let count = ownServerCount(shortSessions[key], at: endedAt) + 1
        shortSessions[key] = EnginePacing.ShortSessions(count: count, last: last)
        // "no wait" tells the activity log that this one pauses nothing.
        let waits = configuration.ownServerShortSessionLimit > 0 && count >= configuration.ownServerShortSessionLimit
        let suffix = (note.map { ", \($0)" } ?? "") + (waits ? "" : ", no wait")
        log(String(format: "SHORT SESSION %d on %@ (%.1f s%@)", count, host, max(0, lasted), suffix))
    }

    /// Logs, once per stay in the foreground, that one of our servers connects without a wait.
    func logOwnServerDecision(for endpoint: NodeEndpoint, key: String) {
        guard publicHubDecisionsLogged.insert(EnginePacing.hostKey(for: endpoint)).inserted else { return }
        let count = ownServerCount(shortSessions[key], at: now())
        log("PUBLIC HUB \(endpoint.host):\(endpoint.port) connecting now"
            + " (own server, short sessions \(count) of \(configuration.ownServerShortSessionLimit))")
    }
}
