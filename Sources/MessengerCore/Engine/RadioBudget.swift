// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How much of an hour our own radio may transmit, and what for.
///
/// The radio is shared with everybody around, and in Europe the law limits how long one device may
/// send. The budget counts the calculated airtime of every packet handed to the radio over the last
/// 60 minutes. It is saved, so that a restart of the app does not forget it. Small things may use
/// only a part of it, so they never keep a message or its confirmation from going out.
///
/// It decides and counts; it knows no radio and has no clock of its own. The times it gets come from
/// one clock that nobody sets (`RadioStore.time(at:)`).
struct RadioBudget: Codable, Equatable, Sendable {
    /// Whose message a confirmation is for.
    enum Sender: Codable, Hashable, Sendable {
        /// A contact, by the destination hash that a valid signature confirmed.
        case contact(Data)
        /// Anybody else, and any sender whose signature is not checked: the address alone is only
        /// claimed, so it must not use up the share of a contact.
        case stranger
    }

    /// What a packet is for.
    enum Use: Codable, Hashable, Sendable {
        /// The confirmation of a message we received.
        case confirmation(Sender)
        /// The first copy of a text.
        case text
        /// A path request for a text that waits.
        case pathRequest
        /// A file, a long text over a link, or a message left on a relay.
        case transfer
        /// Everything else: announces, path answers, second and third transmissions, reactions.
        case background

        /// Up to which part of the hour's budget a packet of this use may still go.
        var share: Double {
            switch self {
            case .confirmation: 1
            case .text, .pathRequest: 0.95
            case .transfer: 0.8
            case .background: 0.5
            }
        }
    }

    /// Whether a packet may go now.
    enum Decision: Equatable, Sendable {
        case now
        /// Not yet. The time is given only when it is known: when our own count is what holds the
        /// packet back, and enough of it is an hour old by then.
        case later(Date?)
    }

    /// What the radio says about the last hour and the channel, or nil while it said nothing.
    struct RadioReport: Equatable, Sendable {
        /// Share of the last hour that the radio transmitted, 0 to 1.
        var longAirtime: Double?
        /// Share of about the last 15 seconds that the channel was in use by anybody, 0 to 1.
        var channelLoad: Double?
        /// Whether the radio holds its packets back at one of its own limits.
        var isAtLimit = false
    }

    /// Airtime handed to the radio. Packets of one use within `mergeTime` are one entry.
    private struct Entry: Codable, Equatable, Sendable {
        /// When the first packet went out.
        var startedAt: Date
        /// When the last one did. This time counts for all of them: too long rather than too short.
        var at: Date
        var airtime: TimeInterval
        let use: Use
    }

    /// The time the budget is for.
    static let period: TimeInterval = 3600
    /// The limit in the band from 869.4 to 869.65 MHz.
    static let wideLimit = 0.1
    /// The limit everywhere else, also for a frequency we know nothing about.
    static let defaultLimit = 0.01
    /// The part of the budget for confirmations to one contact.
    static let contactShare = 0.2
    /// The part for confirmations to everybody who is no contact, together.
    static let strangerShare = 0.1
    /// The part for all confirmations.
    static let confirmationShare = 0.6
    /// Above this channel load the background waits.
    static let busyChannel = 0.25
    /// Longest time that one entry covers, in seconds.
    static let mergeTime: TimeInterval = 10

    private var entries: [Entry] = []

    /// Creates a budget of which nothing is used.
    init() {}

    /// A budget with nothing left for an hour, whatever the band.
    static func usedUp(at now: Date) -> RadioBudget {
        var budget = RadioBudget()
        budget.record(.background, airtime: wideLimit * period, at: now)
        return budget
    }

    /// The share of time a radio with these settings may transmit. The whole channel must lie
    /// inside the band of 10 %, not only its center.
    static func limit(for settings: RNodeSettings) -> Double {
        let center = UInt64(settings.frequency) * 2
        let width = UInt64(settings.bandwidth)
        guard center >= width else { return defaultLimit }
        return center - width >= 2 * 869_400_000 && center + width <= 2 * 869_650_000 ? wideLimit : defaultLimit
    }

    /// Seconds of airtime counted in the last hour.
    func used(at now: Date) -> TimeInterval {
        sum(at: now) { _ in true }
    }

    /// Says whether a packet of `airtime` seconds may go now.
    ///
    /// - Parameter limit: See `limit(for:)`.
    func decision(for use: Use, airtime: TimeInterval, limit: Double, radio: RadioReport = RadioReport(), at now: Date) -> Decision {
        let budget = limit * Self.period
        // These have no time that we know: they depend on the radio and on others.
        if radio.isAtLimit { return .later(nil) }
        if use == .background, let load = radio.channelLoad, load > Self.busyChannel { return .later(nil) }
        if let reported = radio.longAirtime, reported.isFinite {
            let seconds = reported * Self.period
            if seconds > used(at: now), seconds + airtime > use.share * budget { return .later(nil) }
        }
        var latest = now
        for (part, matches) in Self.rules(for: use) {
            guard let time = firstTime(airtime, within: part * budget, at: now, matches) else { return .later(nil) }
            latest = max(latest, time)
        }
        return latest <= now ? .now : .later(latest)
    }

    /// Whether a packet of `airtime` seconds can go for this use at all, with nothing used yet.
    static func fits(_ airtime: TimeInterval, for use: Use, limit: Double) -> Bool {
        rules(for: use).allSatisfy { airtime <= $0.part * limit * period }
    }

    /// Counts a packet that was handed to the radio.
    mutating func record(_ use: Use, airtime: TimeInterval, at now: Date) {
        guard airtime.isFinite, airtime > 0 else { return }
        prune(at: now)
        if let index = entries.lastIndex(where: { $0.use == use }), now.timeIntervalSince(entries[index].startedAt) < Self.mergeTime {
            entries[index].airtime += airtime
            entries[index].at = now
        } else {
            entries.append(Entry(startedAt: now, at: now, airtime: airtime, use: use))
        }
    }

    /// Forgets what is older than an hour. When the clock was set back, entries from the future
    /// count from now on, or else they would block the radio for as long as the clock was wrong.
    mutating func prune(at now: Date) {
        entries = entries.compactMap { entry in
            guard entry.at > now.addingTimeInterval(-Self.period) else { return nil }
            var entry = entry
            entry.startedAt = min(entry.startedAt, now)
            entry.at = min(entry.at, now)
            return entry
        }
    }

    /// Whether an entry is from the future, so that `prune(at:)` has to correct it.
    func isAhead(of now: Date) -> Bool {
        entries.contains { $0.at > now }
    }

    /// Moves every entry by `seconds`, to go on with another clock.
    mutating func move(by seconds: TimeInterval) {
        for index in entries.indices {
            entries[index].startedAt.addTimeInterval(seconds)
            entries[index].at.addTimeInterval(seconds)
        }
    }

    // MARK: - Counting

    /// The parts of the budget a use must fit into, each with the entries that count for it.
    private static func rules(for use: Use) -> [(part: Double, matches: (Use) -> Bool)] {
        let all: (part: Double, matches: (Use) -> Bool) = (use.share, { _ in true })
        guard case .confirmation(let sender) = use else { return [all] }
        return [
            all,
            (confirmationShare, { if case .confirmation = $0 { true } else { false } }),
            (sender == .stranger ? strangerShare : contactShare, { $0 == use }),
        ]
    }

    /// Seconds of the last hour that match.
    private func sum(at now: Date, _ matches: (Use) -> Bool) -> TimeInterval {
        let start = now.addingTimeInterval(-Self.period)
        return entries.reduce(0) { $1.at > start && matches($1.use) ? $0 + $1.airtime : $0 }
    }

    /// The first time at which `airtime` more seconds fit into `allowed`: now, or when enough of
    /// the counted entries are an hour old. Nil when they never fit.
    private func firstTime(_ airtime: TimeInterval, within allowed: TimeInterval, at now: Date, _ matches: (Use) -> Bool) -> Date? {
        guard airtime <= allowed else { return nil }
        var used = sum(at: now, matches)
        if used + airtime <= allowed { return now }
        let start = now.addingTimeInterval(-Self.period)
        for entry in entries.filter({ $0.at > start && matches($0.use) }).sorted(by: { $0.at < $1.at }) {
            used -= entry.airtime
            if used + airtime <= allowed { return min(entry.at, now).addingTimeInterval(Self.period) }
        }
        // Only rounding is left.
        return now.addingTimeInterval(Self.period)
    }
}
