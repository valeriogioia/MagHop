// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Airtime of our radio")
struct RadioBudgetTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)
    private static let contact = RadioBudget.Use.confirmation(.contact(Data(repeating: 7, count: 16)))
    private static let stranger = RadioBudget.Use.confirmation(.stranger)
    /// 1 % of an hour: 36 s.
    private static let narrow = RadioBudget.defaultLimit

    /// Hands packets of 0.4 s to the radio as long as the budget allows, one every 10 s for an hour,
    /// and returns the airtime.
    private func flood(_ budget: inout RadioBudget, _ use: RadioBudget.Use) -> TimeInterval {
        var sent: TimeInterval = 0
        for step in 0 ..< 350 {
            let now = Self.start.addingTimeInterval(Double(step) * 10)
            guard budget.decision(for: use, airtime: 0.4, limit: Self.narrow, at: now) == .now else { continue }
            budget.record(use, airtime: 0.4, at: now)
            sent += 0.4
        }
        return sent
    }

    /// 10 % only when the whole channel is inside that band; 1 % for everything else.
    @Test(arguments: [
        (867_200_000, 125_000, 0.01), (868_100_000, 125_000, 0.01), (869_525_000, 125_000, 0.1), (869_525_000, 250_000, 0.1),
        (869_525_000, 500_000, 0.01), (869_450_000, 125_000, 0.01), (869_462_500, 125_000, 0.1), (915_000_000, 125_000, 0.01),
        (0, 125_000, 0.01),
    ] as [(UInt32, UInt32, Double)])
    func followsTheBand(frequency: UInt32, bandwidth: UInt32, limit: Double) {
        let settings = RNodeSettings(frequency: frequency, bandwidth: bandwidth, txPower: 14, spreadingFactor: 8, codingRate: 5)
        #expect(RadioBudget.limit(for: settings) == limit)
    }

    /// Each use stops at its share, and leaves the rest to the more important ones.
    @Test func keepsTheShares() {
        var budget = RadioBudget()
        let sent = flood(&budget, .background)
        #expect(abs(sent - 18) < 0.41)
        let later = Self.start.addingTimeInterval(3500)
        #expect(abs(budget.used(at: later) - sent) < 0.001)
        #expect(budget.decision(for: .background, airtime: 0.4, limit: Self.narrow, at: later) != .now)
        #expect(budget.decision(for: .transfer, airtime: 10, limit: Self.narrow, at: later) == .now)
        #expect(budget.decision(for: .transfer, airtime: 12, limit: Self.narrow, at: later) != .now)
        #expect(budget.decision(for: .text, airtime: 16, limit: Self.narrow, at: later) == .now)
        #expect(budget.decision(for: .text, airtime: 17, limit: Self.narrow, at: later) != .now)
        budget.record(.text, airtime: 16, at: later)
        #expect(budget.decision(for: .text, airtime: 0.8, limit: Self.narrow, at: later) != .now)
        #expect(budget.decision(for: Self.contact, airtime: 0.8, limit: Self.narrow, at: later) == .now)
    }

    /// Nobody uses up the budget by writing to us, neither one contact nor all strangers together.
    @Test func limitsConfirmationsPerSender() {
        var budget = RadioBudget()
        let one = flood(&budget, Self.contact)
        #expect(abs(one - 7.2) < 0.41)
        let strangers = flood(&budget, Self.stranger)
        #expect(abs(strangers - 3.6) < 0.41)
        let later = Self.start.addingTimeInterval(3500)
        #expect(budget.decision(for: Self.contact, airtime: 0.4, limit: Self.narrow, at: later) != .now)
        // Another contact has a share of its own, up to 60 % for all.
        for number in 0 ..< 5 {
            _ = flood(&budget, .confirmation(.contact(Data(repeating: UInt8(100 + number), count: 16))))
        }
        let total = budget.used(at: later)
        #expect(total <= 0.6 * 36 + 0.001)
        #expect(total > 0.6 * 36 - 0.41)
        #expect(budget.decision(for: .text, airtime: 5, limit: Self.narrow, at: later) == .now)
    }

    /// The next try is the moment when enough airtime is an hour old, and then it does go.
    @Test func knowsTheNextTry() {
        var budget = RadioBudget()
        for minute in 0 ..< 10 {
            budget.record(.text, airtime: 3.4, at: Self.start.addingTimeInterval(Double(minute) * 60))
        }
        let now = Self.start.addingTimeInterval(600)
        // 34 s are used, 34.2 are allowed: 1 s needs the first entry gone, 5 s the first two.
        #expect(budget.decision(for: .text, airtime: 0.1, limit: Self.narrow, at: now) == .now)
        #expect(budget.decision(for: .text, airtime: 1, limit: Self.narrow, at: now) == .later(Self.start.addingTimeInterval(3600)))
        let next = Self.start.addingTimeInterval(3660)
        #expect(budget.decision(for: .text, airtime: 5, limit: Self.narrow, at: now) == .later(next))
        #expect(budget.decision(for: .text, airtime: 5, limit: Self.narrow, at: next) == .now)
        // A packet that is too long for the whole share has no next try.
        #expect(budget.decision(for: .text, airtime: 35, limit: Self.narrow, at: now) == .later(nil))
    }

    /// The higher count applies. When it is the radio's, nobody knows the next try.
    @Test func believesTheRadioWhenItCountsMore() {
        var budget = RadioBudget()
        budget.record(.text, airtime: 1, at: Self.start)
        var radio = RadioBudget.RadioReport(longAirtime: 0.0094)
        #expect(budget.decision(for: .text, airtime: 1, limit: Self.narrow, radio: radio, at: Self.start) == .later(nil))
        #expect(budget.decision(for: Self.contact, airtime: 1, limit: Self.narrow, radio: radio, at: Self.start) == .now)
        // After a restart of the board it counts from zero, we do not.
        budget.record(.text, airtime: 33, at: Self.start.addingTimeInterval(20))
        radio.longAirtime = 0
        let time = Self.start.addingTimeInterval(60)
        #expect(budget.decision(for: .text, airtime: 1, limit: Self.narrow, radio: radio, at: time) == .later(Self.start.addingTimeInterval(3600)))
        radio.isAtLimit = true
        #expect(budget.decision(for: Self.contact, airtime: 0.1, limit: Self.narrow, radio: radio, at: time) == .later(nil))
    }

    /// On a busy channel only the background waits.
    @Test func leavesABusyChannelToMessages() {
        let radio = RadioBudget.RadioReport(channelLoad: 0.3)
        let budget = RadioBudget()
        #expect(budget.decision(for: .background, airtime: 0.4, limit: Self.narrow, radio: radio, at: Self.start) == .later(nil))
        #expect(budget.decision(for: .text, airtime: 0.4, limit: Self.narrow, radio: radio, at: Self.start) == .now)
    }

    /// A restart of the app forgets nothing, an hour later everything is free, and a clock that was
    /// set back blocks for an hour at most.
    @Test func survivesRestartsAndClocks() throws {
        var budget = RadioBudget()
        budget.record(.text, airtime: 20, at: Self.start)
        budget.record(Self.contact, airtime: 2, at: Self.start.addingTimeInterval(5))
        var restored = try JSONDecoder().decode(RadioBudget.self, from: JSONEncoder().encode(budget))
        #expect(restored == budget)
        #expect(restored.used(at: Self.start.addingTimeInterval(60)) == 22)
        #expect(restored.used(at: Self.start.addingTimeInterval(3605)) == 0)
        let earlier = Self.start.addingTimeInterval(-86400)
        restored.prune(at: earlier)
        #expect(restored.used(at: earlier) == 22)
        #expect(restored.used(at: earlier.addingTimeInterval(3600)) == 0)
    }

    /// Many short packets are few entries, nothing of their airtime is lost, and a stream without a
    /// pause still grows old.
    @Test func mergesBursts() throws {
        var budget = RadioBudget()
        for step in 0 ..< 1000 {
            budget.record(.transfer, airtime: 0.01, at: Self.start.addingTimeInterval(Double(step) * 0.1))
        }
        let end = Self.start.addingTimeInterval(100)
        budget.record(.text, airtime: .nan, at: end)
        budget.record(.text, airtime: -1, at: end)
        #expect(abs(budget.used(at: end) - 10) < 0.001)
        #expect(try JSONEncoder().encode(budget).count < 4000)
        #expect(abs(budget.used(at: Self.start.addingTimeInterval(3650)) - 5) < 1.1)
    }
}

@Suite("Waiting for answers by radio")
struct RadioPatienceTests {
    /// SF8 at 125 kHz, coding rate 4/5.
    private static let fast = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)
    /// SF12 at 125 kHz.
    private static let slow = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 12, codingRate: 5)

    /// Slow settings and more hops wait longer, and nothing waits less than 15 s.
    @Test func followsTheSettings() throws {
        let patience = RadioPatience()
        #expect(patience.wait(length: 200, answerLength: 115, hops: 1, settings: Self.fast) == RadioPatience.minimumWait)
        let slow = try #require(patience.wait(length: 200, answerLength: 115, hops: 1, settings: Self.slow))
        let packet = try #require(Self.slow.airtime(ofPacket: 200))
        let answer = try #require(Self.slow.airtime(ofPacket: 115))
        #expect(abs(slow - 3 * (packet + answer + 3.2)) < 0.001)
        let far = try #require(patience.wait(length: 200, answerLength: 115, hops: 3, settings: Self.slow))
        #expect(abs(far - 3 * slow) < 0.001)
        let farthest = try #require(patience.wait(length: 200, answerLength: 115, hops: 255, settings: Self.slow))
        #expect(abs(farthest - 8 * slow) < 0.001)
        #expect(patience.wait(length: 0, answerLength: 115, hops: 1, settings: Self.slow) == nil)
    }

    /// Measured answers replace the calculation, the slowest of the last five.
    @Test func learnsFromAnswers() {
        var patience = RadioPatience()
        for seconds in [100, 4, 12, 3, 5] { patience.noteAnswer(after: TimeInterval(seconds)) }
        #expect(patience.wait(length: 200, answerLength: 115, hops: 1, settings: Self.slow) == 200)
        patience.noteAnswer(after: 6)
        #expect(patience.wait(length: 200, answerLength: 115, hops: 1, settings: Self.slow) == 24)
        patience.noteAnswer(after: -1)
        patience.noteAnswer(after: .infinity)
        #expect(patience.answers == [4, 12, 3, 5, 6])
    }

    /// Two more copies at most, further and further apart, and not at the same moment as others.
    @Test func spreadsTheCopies() {
        #expect(RadioPatience.delay(afterTransmissions: 1, wait: 20, extra: 0) == 20)
        #expect(RadioPatience.delay(afterTransmissions: 2, wait: 20, extra: 0.3) == 52)
        #expect(RadioPatience.delay(afterTransmissions: 3, wait: 20) == nil)
        #expect(RadioPatience.delay(afterTransmissions: 0, wait: 20) == nil)
        let delays = Set((0 ..< 20).compactMap { _ in RadioPatience.delay(afterTransmissions: 1, wait: 20) })
        #expect(delays.count > 1)
        #expect(delays.allSatisfy { (20 ... 26.01).contains($0) })
    }
}
