// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How fast the files of each contact travelled lately, by route: the engine sends the next large
/// one where it arrives first (`EngineCore+TransferRates`).
///
/// A route is a server and the hops to the contact behind it. Values come only from files that
/// people sent; nothing is ever sent to measure.
struct TransferRates: Sendable {
    /// A route to a contact.
    typealias Route = DirectAttemptState.Route

    /// A measured rate and the day of the latest transfer in it.
    struct Rate: Sendable, Equatable {
        /// Bytes per second.
        var bytesPerSecond: Double
        /// Days since 1970.
        var day: Int
    }

    /// What is known about one route.
    struct Record: Sendable, Equatable {
        /// The rate of files sent to the contact.
        var sent: Rate?
        /// The rate of files received from the contact.
        var received: Rate?
        /// The day a file asked for a link here although nothing was measured: once in `lifetime`.
        var triedOn: Int?

        /// The latest day in the record.
        var day: Int { max(sent?.day ?? .min, received?.day ?? .min, triedOn ?? .min) }
    }

    /// The direction of a file.
    enum Direction: Sendable {
        case sent, received
    }

    /// What to expect of a route.
    struct Estimate: Sendable, Equatable {
        /// The measured rate of files sent there, in bytes per second.
        var sent: Double?
        /// The measured rate of files received from there.
        var received: Double?
        /// The rate to expect without either.
        var guess: Double

        /// The best knowledge of how fast a file sent there travels.
        var expected: Double { sent ?? received ?? guess }
    }

    /// Days after which a value no longer counts.
    static let lifetime = 14
    /// Days after which a value counts half as much as a new one.
    static let halfLife = 2.0
    /// Most contacts kept.
    static let maximumContacts = 64
    /// Most routes kept for a contact.
    static let maximumRoutes = 4
    /// The fastest rate kept, in bytes per second.
    static let maximumRate = 1e9
    /// How many times faster a route must be when both rates were measured in the same direction.
    static let measuredAdvantage = 1.5
    /// How many times faster a route must be when one of the rates is a guess, or of the other direction.
    static let guessedAdvantage = 2.0

    /// The records by contact and route.
    private(set) var records: [Data: [Route: Record]] = [:]

    /// The day of a date, as days since 1970.
    static func day(of time: Date) -> Int {
        let days = (time.timeIntervalSince1970 / 86_400).rounded(.down)
        return days.isFinite ? Int(min(max(days, 0), 1_000_000)) : 0
    }

    /// What is known about a route on `day`, without the values that are too old.
    func record(to destination: Data, on route: Route, day: Int) -> Record? {
        records[destination]?[route].flatMap { Self.current($0, day: day) }
    }

    /// `record` without the values that are too old on `day`; nil when nothing is left.
    private static func current(_ record: Record, day: Int) -> Record? {
        /// Whether a value of `past` still counts. One from the future (a clock set back) counts as new.
        func counts(_ past: Int) -> Bool { past > day || day - past < lifetime }
        let kept = Record(
            sent: record.sent.flatMap { counts($0.day) ? $0 : nil }, received: record.received.flatMap { counts($0.day) ? $0 : nil },
            triedOn: record.triedOn.flatMap { counts($0) ? $0 : nil }
        )
        return kept == Record() ? nil : kept
    }

    /// Takes the rate of a file that arrived. The new value counts at least as much as all earlier
    /// ones together, and these lose half of their weight every `halfLife` days.
    ///
    /// - Parameters:
    ///   - rate: Bytes per second.
    ///   - direction: Whether the file was sent or received.
    ///   - destination: The contact.
    ///   - route: The route of the link that carried it.
    ///   - day: Today.
    ///   - isShared: Whether other files travelled at the same time. The route is then at least
    ///     this fast, so the value never lowers a known one, and is no first one.
    mutating func add(
        _ rate: Double, _ direction: Direction, to destination: Data, on route: Route, day: Int, isShared: Bool = false
    ) {
        guard rate.isFinite, rate > 0 else { return }
        let rate = min(rate, Self.maximumRate)
        var record = record(to: destination, on: route, day: day) ?? Record()
        let known = direction == .sent ? record.sent : record.received
        if isShared, rate <= known?.bytesPerSecond ?? .infinity { return }
        var updated = Rate(bytesPerSecond: rate, day: day)
        if let known {
            let weight = pow(0.5, Double(max(0, day - known.day)) / Self.halfLife)
            updated.bytesPerSecond = (rate + weight * known.bytesPerSecond) / (1 + weight)
        }
        switch direction {
        case .sent: record.sent = updated
        case .received: record.received = updated
        }
        put(record, to: destination, on: route)
    }

    /// Notes that a file asks for a link on a route without a measured rate.
    mutating func noteTry(to destination: Data, on route: Route, day: Int) {
        var record = record(to: destination, on: route, day: day) ?? Record()
        record.triedOn = day
        put(record, to: destination, on: route)
    }

    /// Keeps a record. The oldest route of the contact, or the contact with the oldest records,
    /// makes room for a new one.
    mutating func put(_ record: Record, to destination: Data, on route: Route) {
        var routes = records[destination] ?? [:]
        if routes[route] == nil, routes.count >= Self.maximumRoutes,
           let oldest = routes.min(by: { ($0.value.day, $0.key.server, $0.key.hops) < ($1.value.day, $1.key.server, $1.key.hops) })?.key {
            routes[oldest] = nil
        }
        routes[route] = record
        if records[destination] == nil, records.count >= Self.maximumContacts,
           let oldest = records.min(by: { (Self.latestDay($0.value), $0.key.hex) < (Self.latestDay($1.value), $1.key.hex) })?.key {
            records[oldest] = nil
        }
        records[destination] = routes
    }

    /// The latest day in the records of a contact.
    private static func latestDay(_ routes: [Route: Record]) -> Int {
        routes.values.map(\.day).max() ?? .min
    }

    /// Forgets everything about a contact.
    mutating func forget(_ destination: Data) {
        records[destination] = nil
    }

    // MARK: Comparing

    /// The rate to expect on a route nobody measured, from the link MTU, the strongest hint, and the
    /// time of an answer: a receiver asks for at most 75 parts per round trip.
    ///
    /// 100 KB/s for packets of 500 bytes lies between a small radio node on Wi-Fi (10 KB/s) and an
    /// internet server (160 to 300 KB/s); larger packets were up to five times faster in the lab.
    static func guess(mtu: Int, answer: TimeInterval?) -> Double {
        let mtu = Double(min(max(mtu, LinkRequest.minimumMTU), LinkRequest.maximumMTU))
        let rate = min(100_000 * mtu / Double(LinkRequest.defaultMTU), 500_000)
        guard let answer, answer.isFinite, answer > 0 else { return rate }
        return min(rate, 75 * mtu / answer)
    }

    /// Whether a file of `size` bytes should take a route with the estimate `other` instead of one with
    /// `present`: only for a clear advantage, so that two similar routes do not take turns, and only
    /// when it saves at least `saving` seconds.
    static func isClearlyFaster(_ other: Estimate, than present: Estimate, size: Int, saving: TimeInterval) -> Bool {
        let rates: (other: Double, present: Double)
        let advantage: Double
        if let sent = other.sent, let presentSent = present.sent {
            (rates, advantage) = ((sent, presentSent), measuredAdvantage)
        } else if let received = other.received, let presentReceived = present.received {
            (rates, advantage) = ((received, presentReceived), measuredAdvantage)
        } else {
            (rates, advantage) = ((other.expected, present.expected), guessedAdvantage)
        }
        guard rates.other > 0, rates.present > 0, rates.other >= advantage * rates.present else { return false }
        return Double(size) / rates.present - Double(size) / rates.other >= saving
    }

    // MARK: Across launches

    /// The records for the next launch, those used last first when there are too many.
    func saved(day: Int) -> [EnginePacing.TransferRate] {
        /// A rate as saved: a whole number of bytes per second.
        func whole(_ rate: Rate?) -> Int? { rate.map { Int(min(max($0.bytesPerSecond, 1), Self.maximumRate).rounded()) } }
        let all = records.flatMap { destination, routes in
            routes.compactMap { route, record -> EnginePacing.TransferRate? in
                guard let record = Self.current(record, day: day) else { return nil }
                return EnginePacing.TransferRate(
                    destination: destination, server: route.server, hops: route.hops, sent: whole(record.sent), sentDay: record.sent?.day,
                    received: whole(record.received), receivedDay: record.received?.day, triedDay: record.triedOn
                )
            }
        }
        return all.sorted { ($1.latestDay, $0.destination.hex, $0.server, $0.hops) < ($0.latestDay, $1.destination.hex, $1.server, $1.hops) }
            .prefix(EnginePacing.maximumTransferRates)
            .sorted { ($0.destination.hex, $0.server, $0.hops) < ($1.destination.hex, $1.server, $1.hops) }
    }

    /// Takes back the records of an earlier launch, except where this one knows the route already.
    /// Every value is checked: the file may be damaged, or from another version.
    mutating func restore(_ saved: [EnginePacing.TransferRate], day: Int) {
        /// A day of the file that is no later than today; nil for one that makes no sense.
        func checked(_ past: Int?) -> Int? { past.flatMap { (0 ... 1_000_000).contains($0) ? min($0, day) : nil } }
        /// A rate of the file with its day; nil unless both make sense.
        func rate(_ value: Int?, _ past: Int?) -> Rate? {
            guard let value, value > 0, let past = checked(past) else { return nil }
            return Rate(bytesPerSecond: min(Double(value), Self.maximumRate), day: past)
        }
        for entry in saved.prefix(EnginePacing.maximumTransferRates)
            where entry.destination.count == RNSHash.truncatedLength && (0 ... 255).contains(entry.hops)
            && !entry.server.isEmpty && entry.server.utf8.count <= 300 {
            let route = Route(server: entry.server, hops: entry.hops)
            guard records[entry.destination]?[route] == nil else { continue }
            let record = Record(
                sent: rate(entry.sent, entry.sentDay), received: rate(entry.received, entry.receivedDay), triedOn: checked(entry.triedDay)
            )
            if let record = Self.current(record, day: day) {
                put(record, to: entry.destination, on: route)
            }
        }
    }
}
