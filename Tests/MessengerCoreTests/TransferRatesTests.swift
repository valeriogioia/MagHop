// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// A contact's destination hash made of one byte.
private func contact(_ byte: UInt8) -> Data { Data(repeating: byte, count: 16) }

private let home = TransferRates.Route(server: "home:4242", hops: 2)
private let internet = TransferRates.Route(server: "far:4242", hops: 3)

@Suite("Measured file speeds")
struct TransferRatesTests {
    @Test("The newest speed counts at least half, and more when the others are old")
    func weights() throws {
        var rates = TransferRates()
        rates.add(100_000, .sent, to: contact(1), on: home, day: 100)
        #expect(rates.record(to: contact(1), on: home, day: 100)?.sent?.bytesPerSecond == 100_000)
        rates.add(300_000, .sent, to: contact(1), on: home, day: 100)
        #expect(rates.record(to: contact(1), on: home, day: 100)?.sent?.bytesPerSecond == 200_000)
        // Four days later the old value has a quarter of its weight.
        rates.add(100_000, .sent, to: contact(1), on: home, day: 104)
        #expect(try #require(rates.record(to: contact(1), on: home, day: 104)?.sent?.bytesPerSecond) == 120_000)
        #expect(rates.record(to: contact(1), on: home, day: 104)?.received == nil)
        #expect(rates.record(to: contact(1), on: internet, day: 104) == nil)
    }

    @Test("Values expire after 14 days, each on its own")
    func expiry() {
        var rates = TransferRates()
        rates.add(100_000, .sent, to: contact(1), on: home, day: 100)
        rates.add(50_000, .received, to: contact(1), on: home, day: 110)
        #expect(rates.record(to: contact(1), on: home, day: 113)?.sent != nil)
        #expect(rates.record(to: contact(1), on: home, day: 114)?.sent == nil)
        #expect(rates.record(to: contact(1), on: home, day: 114)?.received != nil)
        #expect(rates.record(to: contact(1), on: home, day: 124) == nil)
        // A clock set back does not throw anything away.
        #expect(rates.record(to: contact(1), on: home, day: 90)?.sent != nil)
    }

    @Test("A speed measured beside another file only raises a known one, and is no first one")
    func shared() {
        var rates = TransferRates()
        rates.add(90_000, .sent, to: contact(1), on: home, day: 1, isShared: true)
        #expect(rates.record(to: contact(1), on: home, day: 1) == nil)
        rates.add(100_000, .sent, to: contact(1), on: home, day: 1)
        rates.add(10_000, .sent, to: contact(1), on: home, day: 1, isShared: true)
        #expect(rates.record(to: contact(1), on: home, day: 1)?.sent?.bytesPerSecond == 100_000)
        rates.add(200_000, .sent, to: contact(1), on: home, day: 1, isShared: true)
        #expect(rates.record(to: contact(1), on: home, day: 1)?.sent?.bytesPerSecond == 150_000)
    }

    @Test("Values that make no sense are not taken", arguments: [0, -5, .nan, .infinity, -.infinity] as [Double])
    func nonsense(rate: Double) {
        var rates = TransferRates()
        rates.add(rate, .sent, to: contact(1), on: home, day: 1)
        #expect(rates.records.isEmpty)
    }

    @Test("Contacts and routes are bounded, and the oldest go first")
    func bounds() {
        var rates = TransferRates()
        for byte in 0 ..< 200 {
            rates.add(1000, .sent, to: contact(UInt8(byte)), on: home, day: 100 + byte / 20)
        }
        #expect(rates.records.count == TransferRates.maximumContacts)
        #expect(rates.records[contact(199)] != nil && rates.records[contact(0)] == nil)
        for hops in 1 ... 10 {
            rates.add(1000, .sent, to: contact(199), on: TransferRates.Route(server: "a:1", hops: hops), day: 110 + hops)
        }
        #expect(rates.records[contact(199)]?.count == TransferRates.maximumRoutes)
        #expect(rates.records[contact(199)]?[TransferRates.Route(server: "a:1", hops: 10)] != nil)
        #expect(rates.saved(day: 120).count <= EnginePacing.maximumTransferRates)
    }

    @Test("A larger MTU and a quick answer promise more")
    func guesses() {
        #expect(TransferRates.guess(mtu: 500, answer: nil) == 100_000)
        #expect(TransferRates.guess(mtu: 16_384, answer: 0.1) == 500_000)
        #expect(TransferRates.guess(mtu: 1024, answer: nil) > 200_000)
        #expect(TransferRates.guess(mtu: 500, answer: 3) == 12_500)
        #expect(TransferRates.guess(mtu: .max, answer: .nan) == 500_000)
        #expect(TransferRates.guess(mtu: .min, answer: 0) > 0)
    }

    @Test("Another route needs a clear advantage in the same direction, and must save time")
    func comparison() {
        /// Whether 10 MB should go where `other` is expected.
        func faster(_ other: TransferRates.Estimate, _ present: TransferRates.Estimate, size: Int = 10_000_000) -> Bool {
            TransferRates.isClearlyFaster(other, than: present, size: size, saving: 1)
        }
        /// An estimate with a guess of 100 KB/s.
        func estimate(sent: Double? = nil, received: Double? = nil, guess: Double = 100_000) -> TransferRates.Estimate {
            TransferRates.Estimate(sent: sent, received: received, guess: guess)
        }
        #expect(faster(estimate(sent: 160_000), estimate(sent: 100_000)))
        #expect(!faster(estimate(sent: 140_000), estimate(sent: 100_000)))
        #expect(!faster(estimate(sent: 100_000), estimate(sent: 160_000)))
        // Received speeds only against each other, or as the better guess.
        #expect(faster(estimate(received: 160_000), estimate(sent: 500_000, received: 100_000)))
        #expect(!faster(estimate(received: 160_000), estimate(sent: 100_000)))
        #expect(faster(estimate(received: 210_000), estimate(sent: 100_000)))
        #expect(faster(estimate(guess: 500_000), estimate(sent: 10_000)))
        #expect(!faster(estimate(guess: 500_000), estimate(sent: 300_000)))
        #expect(!faster(estimate(), estimate()))
        // 200 KB would arrive 0.8 s sooner.
        #expect(!faster(estimate(sent: 500_000), estimate(sent: 166_000), size: 200_000))
        #expect(faster(estimate(sent: 500_000), estimate(sent: 100_000), size: 200_000))
    }

    @Test("The speeds survive a launch")
    func savedAndRestored() throws {
        var rates = TransferRates()
        rates.add(160_000, .sent, to: contact(1), on: internet, day: 100)
        rates.add(9_500, .received, to: contact(1), on: home, day: 101)
        rates.noteTry(to: contact(2), on: internet, day: 99)
        let pacing = EnginePacing(identity: contact(9), transferRates: rates.saved(day: 101))
        let read = try JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(pacing))
        #expect(read == pacing)
        var restored = TransferRates()
        restored.restore(read.transferRates, day: 101)
        #expect(restored.records == rates.records)
        // What this launch measured already stays.
        var newer = TransferRates()
        newer.add(200_000, .sent, to: contact(1), on: internet, day: 101)
        newer.restore(read.transferRates, day: 101)
        #expect(newer.record(to: contact(1), on: internet, day: 101)?.sent?.bytesPerSecond == 200_000)
        #expect(rates.saved(day: 200).isEmpty)
    }

    @Test("A damaged file never crashes and brings no impossible value", arguments: [Int.min, -1, 0, 256, 1_000_001, Int.max])
    func damaged(value: Int) {
        var rates = TransferRates()
        let entries = [
            EnginePacing.TransferRate(destination: contact(1), server: "a:1", hops: value, sent: 5, sentDay: 10),
            EnginePacing.TransferRate(destination: contact(2), server: "a:1", hops: 2, sent: value, sentDay: 10),
            EnginePacing.TransferRate(destination: contact(3), server: "a:1", hops: 2, sent: 5, sentDay: value),
            EnginePacing.TransferRate(destination: contact(4), server: "a:1", hops: 2, received: value, receivedDay: value, triedDay: value),
            EnginePacing.TransferRate(destination: Data(count: 3), server: "a:1", hops: 2, sent: 5, sentDay: 10),
            EnginePacing.TransferRate(destination: contact(5), server: String(repeating: "x", count: 301), hops: 2, sent: 5, sentDay: 10),
            EnginePacing.TransferRate(destination: contact(6), server: "a:1", hops: 2, sent: 5),
        ]
        rates.restore(entries, day: 12)
        #expect(rates.records.keys.allSatisfy { $0.count == 16 })
        #expect(rates.records[contact(5)] == nil && rates.records[contact(6)] == nil)
        for route in rates.records.values.flatMap(\.self) {
            #expect((0 ... 255).contains(route.key.hops) && (0 ... 12).contains(route.value.day))
            #expect([route.value.sent, route.value.received].compactMap(\.self).allSatisfy { (1 ... TransferRates.maximumRate).contains($0.bytesPerSecond) })
        }
        rates.add(1000, .sent, to: contact(3), on: TransferRates.Route(server: "a:1", hops: 2), day: 12)
        _ = rates.saved(day: 12)
    }

    @Test("Speeds that cannot be read cost nothing else of the state", arguments: ["1e300", "\"x\"", "9223372036854775808", "1.5"])
    func unreadable(value: String) throws {
        let pacing = EnginePacing(
            identity: contact(9), answerTimes: [.init(destination: contact(1), server: "a:1", hops: 2, seconds: 0.2)],
            transferRates: [.init(destination: contact(1), server: "a:1", hops: 77, sent: 5, sentDay: 10)]
        )
        let text = try #require(String(data: JSONEncoder().encode(pacing), encoding: .utf8))
        let damaged = text.replacingOccurrences(of: "\"hops\":77", with: "\"hops\":\(value)")
        #expect(damaged != text)
        let read = try JSONDecoder().decode(EnginePacing.self, from: Data(damaged.utf8))
        #expect(read.transferRates.isEmpty && read.answerTimes == pacing.answerTimes)
        // A file from before the speeds has none.
        let old = text.replacingOccurrences(of: "transferRates", with: "somethingElse")
        #expect(try JSONDecoder().decode(EnginePacing.self, from: Data(old.utf8)).transferRates.isEmpty)
    }

    @Test("Days are counted from 1970 and stay in bounds")
    func days() {
        #expect(TransferRates.day(of: Date(timeIntervalSince1970: 86_400 * 3 - 1)) == 2)
        #expect(TransferRates.day(of: Date(timeIntervalSince1970: 1e300)) == 1_000_000)
        #expect(TransferRates.day(of: Date(timeIntervalSince1970: -5)) == 0)
        #expect(TransferRates.day(of: Date(timeIntervalSince1970: .infinity)) == 0)
    }
}
