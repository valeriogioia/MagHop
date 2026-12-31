// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The packets that wait for our radio, the most urgent first.
///
/// The radio itself holds only a packet or two, so that a newer and more urgent one can still pass
/// here. Each packet leaves only when the `RadioBudget` has room for it. While one waits for room,
/// no less urgent one passes it, or else small packets would take the room again and again.
/// Confirmations are the exception: one that finds no room holds up nothing, and is dropped after
/// a while, since its sender has sent the message again by then.
struct RadioQueue: Sendable {
    /// A packet that waits.
    struct Item: Equatable, Sendable {
        let id: UUID
        let packet: Data
        let use: RadioBudget.Use
        /// Calculated airtime in seconds.
        let airtime: TimeInterval
        let addedAt: Date
        /// The packet does not go before this time.
        let notBefore: Date
    }

    /// What to do next.
    enum Step: Equatable, Sendable {
        /// Hand this packet to the radio, then call `remove(_:)`.
        case send(Item)
        /// Nothing may go before this time. Without a time, look again after a while.
        case wait(until: Date?)
        case empty
    }

    /// Seconds a confirmation waits at most.
    static let confirmationLifetime: TimeInterval = 60
    /// Most packets of one urgency. Beyond it the oldest is dropped.
    static let maximumItems = 64
    /// Longest random delay of what many radios send at the same moment, such as path answers.
    static let backgroundSpread = 0 ... 3.0

    private(set) var items: [Item] = []

    /// Creates an empty queue.
    init() {}

    /// Adds a packet after those as urgent as it.
    ///
    /// - Parameter delay: Seconds it waits first; use a random value of `backgroundSpread` for
    ///   announces and path answers.
    /// - Returns: A packet that had to go for it. It was not sent.
    @discardableResult
    mutating func add(
        _ packet: Data, for use: RadioBudget.Use, airtime: TimeInterval, delay: TimeInterval = 0, id: UUID = UUID(), at now: Date
    ) -> Item? {
        let item = Item(id: id, packet: packet, use: use, airtime: airtime, addedAt: now, notBefore: now.addingTimeInterval(max(delay, 0)))
        var dropped: Item?
        let rank = Self.rank(use)
        if items.count(where: { Self.rank($0.use) == rank }) >= Self.maximumItems,
           let oldest = items.firstIndex(where: { Self.rank($0.use) == rank }) {
            dropped = items.remove(at: oldest)
        }
        let index = items.firstIndex { Self.rank($0.use) > rank } ?? items.endIndex
        items.insert(item, at: index)
        return dropped
    }

    /// Whether another packet of this use would push out an earlier one.
    func isFull(for use: RadioBudget.Use) -> Bool {
        let rank = Self.rank(use)
        return items.count { Self.rank($0.use) == rank } >= Self.maximumItems
    }

    /// Drops the confirmations that waited for too long, and says which.
    @discardableResult
    mutating func expire(at now: Date) -> [UUID] {
        let expired = items.filter { item in
            guard case .confirmation = item.use else { return false }
            return now.timeIntervalSince(item.addedAt) >= Self.confirmationLifetime
        }.map(\.id)
        if !expired.isEmpty { items.removeAll { expired.contains($0.id) } }
        return expired
    }

    /// Says what to do next, and drops confirmations that waited for too long.
    mutating func next(budget: RadioBudget, limit: Double, radio: RadioBudget.RadioReport, at now: Date) -> Step {
        expire(at: now)
        guard !items.isEmpty else { return .empty }
        var times: [Date] = []
        // Whether something waits for a moment that nobody knows.
        var isOpen = false
        for item in items {
            if item.notBefore > now {
                times.append(item.notBefore)
                continue
            }
            switch budget.decision(for: item.use, airtime: item.airtime, limit: limit, radio: radio, at: now) {
            case .now: return .send(item)
            case .later(let time):
                if let time { times.append(time) } else { isOpen = true }
                if case .confirmation = item.use { continue }
                return .wait(until: isOpen ? nil : times.min())
            }
        }
        return .wait(until: isOpen ? nil : times.min())
    }

    /// Why a packet waits: `later` when it waits for airtime, else `now`. The time is given only for
    /// a packet that no other one goes before.
    func wait(of id: UUID, budget: RadioBudget, limit: Double, radio: RadioBudget.RadioReport, at now: Date) -> RadioBudget.Decision {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].notBefore <= now else { return .now }
        let earlier = items[..<index].filter { item in
            if case .confirmation = item.use { return false }
            return item.notBefore <= now
        }
        let isHeld = earlier.contains { budget.decision(for: $0.use, airtime: $0.airtime, limit: limit, radio: radio, at: now) != .now }
        if isHeld { return .later(nil) }
        let decision = budget.decision(for: items[index].use, airtime: items[index].airtime, limit: limit, radio: radio, at: now)
        if case .later(_?) = decision, !earlier.isEmpty { return .later(nil) }
        return decision
    }

    /// Forgets a packet that the radio took, or that nobody needs any more.
    mutating func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    /// The order of the uses: the lower number first.
    private static func rank(_ use: RadioBudget.Use) -> Int {
        switch use {
        case .confirmation: 0
        case .text: 1
        case .pathRequest: 2
        case .transfer: 3
        case .background: 4
        }
    }
}
