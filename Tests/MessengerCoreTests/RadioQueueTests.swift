// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@Suite("Packets that wait for our radio")
struct RadioQueueTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let quiet = RadioBudget.RadioReport()
    private static let stranger = RadioBudget.Use.confirmation(.stranger)

    /// Takes everything that may go at `now`, in order, and counts it.
    private func drain(_ queue: inout RadioQueue, _ budget: inout RadioBudget, at now: Date = start) -> [UInt8] {
        var sent: [UInt8] = []
        while case .send(let item) = queue.next(budget: budget, limit: 0.01, radio: Self.quiet, at: now) {
            budget.record(item.use, airtime: item.airtime, at: now)
            queue.remove(item.id)
            sent.append(item.packet[0])
        }
        return sent
    }

    /// The most urgent packet goes first, and those of one kind keep their order.
    @Test func ordersByUrgency() {
        var queue = RadioQueue()
        var budget = RadioBudget()
        let uses: [RadioBudget.Use] = [.background, .transfer, .text, .pathRequest, Self.stranger, .text, .confirmation(.contact(Data([1])))]
        for (number, use) in uses.enumerated() {
            queue.add(Data([UInt8(number)]), for: use, airtime: 0.1, at: Self.start)
        }
        #expect(drain(&queue, &budget) == [4, 6, 2, 5, 3, 1, 0])
        #expect(queue.next(budget: budget, limit: 0.01, radio: Self.quiet, at: Self.start) == .empty)
    }

    /// A text that waits for room is not passed by a smaller packet that would take the room, and
    /// goes at the time that was given.
    @Test func keepsThePlaceOfAText() {
        var queue = RadioQueue()
        var budget = RadioBudget()
        budget.record(.text, airtime: 20, at: Self.start)
        budget.record(.text, airtime: 13.5, at: Self.start.addingTimeInterval(60))
        let now = Self.start.addingTimeInterval(120)
        queue.add(Data([1]), for: .text, airtime: 2, at: now)
        queue.add(Data([2]), for: .pathRequest, airtime: 0.1, at: now)
        let next = Self.start.addingTimeInterval(3600)
        #expect(queue.next(budget: budget, limit: 0.01, radio: Self.quiet, at: now) == .wait(until: next))
        // A confirmation still passes.
        queue.add(Data([3]), for: Self.stranger, airtime: 0.4, at: now)
        #expect(drain(&queue, &budget, at: now) == [3])
        #expect(drain(&queue, &budget, at: next) == [1, 2])
    }

    /// Confirmations beyond the share of strangers hold up nothing, and do not wait for an hour.
    @Test func dropsConfirmationsWithoutRoom() {
        var queue = RadioQueue()
        var budget = RadioBudget()
        budget.record(Self.stranger, airtime: 3.5, at: Self.start)
        queue.add(Data([1]), for: Self.stranger, airtime: 0.4, at: Self.start)
        queue.add(Data([2]), for: .text, airtime: 0.4, at: Self.start)
        #expect(drain(&queue, &budget) == [2])
        #expect(queue.items.count == 1)
        #expect(queue.next(budget: budget, limit: 0.01, radio: Self.quiet, at: Self.start.addingTimeInterval(60)) == .empty)
    }

    /// A delayed packet waits its time and lets others pass.
    @Test func waitsBeforeAnswers() {
        var queue = RadioQueue()
        var budget = RadioBudget()
        queue.add(Data([1]), for: .background, airtime: 0.4, delay: 2, at: Self.start)
        #expect(queue.next(budget: budget, limit: 0.01, radio: Self.quiet, at: Self.start) == .wait(until: Self.start.addingTimeInterval(2)))
        queue.add(Data([2]), for: .background, airtime: 0.4, at: Self.start)
        #expect(drain(&queue, &budget) == [2])
        #expect(drain(&queue, &budget, at: Self.start.addingTimeInterval(2)) == [1])
    }

    /// Without a time that is known, none is given.
    @Test func givesNoTimeAtTheLimitOfTheRadio() {
        var queue = RadioQueue()
        queue.add(Data([1]), for: .text, airtime: 0.4, at: Self.start)
        let radio = RadioBudget.RadioReport(isAtLimit: true)
        #expect(queue.next(budget: RadioBudget(), limit: 0.01, radio: radio, at: Self.start) == .wait(until: nil))
    }

    /// A flood of requests does not grow the queue, and drops no packet of another kind.
    @Test func staysSmall() {
        var queue = RadioQueue()
        queue.add(Data([1]), for: .text, airtime: 0.4, at: Self.start)
        var dropped = 0
        for _ in 0 ..< 200 where queue.add(Data([2]), for: .background, airtime: 0.4, at: Self.start) != nil {
            dropped += 1
        }
        #expect(queue.items.count == RadioQueue.maximumItems + 1)
        #expect(dropped == 200 - RadioQueue.maximumItems)
        #expect(queue.items.first?.packet == Data([1]))
    }
}
