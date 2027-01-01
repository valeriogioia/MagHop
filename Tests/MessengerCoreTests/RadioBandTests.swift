// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Limits of the radio bands")
struct RadioBandTests {
    /// The share of an hour for a channel, by its center and width in Hz.
    private func share(_ frequency: UInt32, _ bandwidth: UInt32) -> Double {
        RadioBand.dutyCycle(for: RNodeSettings(
            frequency: frequency, bandwidth: bandwidth, txPower: 14, spreadingFactor: 8, codingRate: 5
        ))
    }

    /// Both edges of each band: a channel of 20 kHz that touches the edge from inside, then one that
    /// crosses it by 1 Hz.
    @Test(arguments: [
        // Center at the lower edge + 10 kHz: inside. 1 Hz lower: across.
        (433_060_000, 0.01, 0), (862_010_000, 0.001, 0), (863_010_000, 0.001, 0.001), (865_010_000, 0.01, 0.001),
        (868_010_000, 0.01, 0.01), (868_710_000, 0.001, 0), (869_410_000, 0.1, 0), (869_710_000, 0.01, 0),
    ] as [(UInt32, Double, Double)])
    func lowerEdges(center: UInt32, inside: Double, across: Double) {
        #expect(share(center, 20_000) == inside)
        #expect(share(center - 1, 20_000) == across)
    }

    /// See `lowerEdges`.
    @Test(arguments: [
        (434_780_000, 0.01, 0), (862_990_000, 0.001, 0.001), (864_990_000, 0.001, 0.001), (867_990_000, 0.01, 0.01),
        (868_590_000, 0.01, 0), (869_190_000, 0.001, 0), (869_640_000, 0.1, 0), (869_990_000, 0.01, 0.01),
    ] as [(UInt32, Double, Double)])
    func upperEdges(center: UInt32, inside: Double, across: Double) {
        #expect(share(center, 20_000) == inside)
        #expect(share(center + 1, 20_000) == across)
    }

    /// A channel may fill its band: the usual one of 250 kHz sends, and would not some Hz beside. So the
    /// session keeps the frequency asked for, see `RNodeSession`.
    @Test func fillsItsBand() {
        #expect(share(869_525_000, 250_000) == 0.1)
        #expect(share(869_524_939, 250_000) == 0)
    }

    /// The example of the design for a channel over the edge of its band: 434.790 MHz only listens at both
    /// widths, while 867.200 MHz sends.
    @Test(arguments: [125_000, 250_000] as [UInt32])
    func listensOverTheEdge(bandwidth: UInt32) {
        #expect(share(434_790_000, bandwidth) == 0)
        let settings = RNodeSettings(frequency: 434_790_000, bandwidth: bandwidth, txPower: 10, spreadingFactor: 8, codingRate: 5)
        #expect(RadioAdvice(settings) == .listenOnly)
        #expect(share(867_200_000, 125_000) == 0.01)
    }

    /// Nothing is sent inside the parts for alarms.
    @Test(arguments: [868_650_000, 869_300_000, 869_675_000, 868_600_000, 869_400_000] as [UInt32])
    func leavesAlarmsAlone(center: UInt32) {
        #expect(share(center, 20_000) == 0)
        #expect(share(center, 125_000) == 0)
    }

    /// Across two bands the stricter one counts, and a channel that reaches over a whole part for
    /// alarms does not send either.
    @Test func takesTheStricterBand() {
        #expect(share(865_000_000, 125_000) == 0.001)
        #expect(share(868_000_000, 125_000) == 0.01)
        #expect(share(863_000_000, 125_000) == 0.001)
        #expect(share(868_650_000, 500_000) == 0)
        #expect(share(869_525_000, 500_000) == 0)
        #expect(share(870_000_000, 125_000) == 0.01)
    }

    /// Below 863 MHz a channel may not be wider than 350 kHz.
    @Test func limitsTheWidth() {
        #expect(share(862_500_000, 250_000) == 0.001)
        #expect(share(862_500_000, 500_000) == 0)
        #expect(share(864_000_000, 500_000) == 0.001)
    }

    /// Everywhere else there is the courtesy limit.
    @Test(arguments: [
        (915_000_000, 125_000, 0.01), (871_000_000, 125_000, 0.01), (861_000_000, 125_000, 0.01), (432_000_000, 125_000, 0.01),
        (2_400_000_000, 812_500, 0.01), (0, 125_000, 0), (UInt32.max, UInt32.max, 0.01),
    ] as [(UInt32, UInt32, Double)])
    func elsewhere(frequency: UInt32, bandwidth: UInt32, share expected: Double) {
        if frequency == .max { _ = share(frequency, bandwidth) } else { #expect(share(frequency, bandwidth) == expected) }
    }

    /// The power of the strictest band, and none where we have no rule.
    @Test func knowsThePower() {
        /// The power for a channel of 125 kHz.
        func power(_ frequency: UInt32) -> Int? {
            RadioBand.power(for: RNodeSettings(frequency: frequency, bandwidth: 125_000, txPower: 22, spreadingFactor: 8, codingRate: 5))
        }
        #expect(power(867_200_000) == 14 && power(869_525_000) == 27 && power(433_775_000) == 10)
        #expect(power(869_400_000) == 27 && power(915_000_000) == nil && power(0) == nil)
    }

    /// What the screens are told: Listen only before the power.
    @Test func givesAdvice() {
        /// The advice for a channel of 125 kHz.
        func advice(_ frequency: UInt32, _ power: UInt8) -> RadioAdvice? {
            RadioAdvice(RNodeSettings(frequency: frequency, bandwidth: 125_000, txPower: power, spreadingFactor: 8, codingRate: 5))
        }
        #expect(advice(867_200_000, 14) == nil && advice(915_000_000, 30) == nil)
        #expect(advice(867_200_000, 20) == .highPower(limit: 14))
        #expect(advice(868_650_000, 20) == .listenOnly)
        #expect(advice(862_000_000, 14) == .listenOnly)
        #expect(advice(868_650_000, 20)?.isListenOnly == true && advice(867_200_000, 20)?.isListenOnly == false)
    }

    /// The bands are in order, without holes between 862 and 870 MHz.
    @Test func hasNoHoles() {
        let bands = RadioBand.all.dropFirst()
        #expect(zip(bands, bands.dropFirst()).allSatisfy { $0.high == $1.low })
        #expect(RadioBand.all.allSatisfy { $0.low < $0.high })
    }
}
