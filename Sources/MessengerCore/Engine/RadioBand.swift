// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit

/// The share of an hour a radio may transmit on a channel, from the European rules for short-range
/// devices: ERC Recommendation 70-03, annexes 1 and 7, and Decision 2006/771/EC as amended by
/// (EU) 2025/105.
///
/// The app does not know the country. It keeps these limits everywhere, and never says that a setting
/// is legal: frequency, power and country are up to the owner of the radio.
struct RadioBand: Equatable, Sendable {
    /// The lower edge in Hz. A channel may touch both edges.
    let low: UInt64
    /// The upper edge in Hz.
    let high: UInt64
    /// The share of an hour, or nil in the parts that belong to alarms: nothing may be sent there.
    let dutyCycle: Double?
    /// The most effective radiated power in dBm. With an antenna of more than 2.15 dBi the radio has
    /// to stay below it.
    let power: Int?
    /// The widest channel in Hz, when it is less than the band.
    var widestChannel: UInt64?

    /// The limit for a frequency we have no rule for, as a courtesy to the others there.
    static let courtesyDutyCycle = 0.01

    /// The bands, by frequency.
    static let all: [RadioBand] = [
        // Europe allows 10 % here, but elsewhere the band has other rules.
        RadioBand(low: 433_050_000, high: 434_790_000, dutyCycle: courtesyDutyCycle, power: 10),
        RadioBand(low: 862_000_000, high: 863_000_000, dutyCycle: 0.001, power: 14, widestChannel: 350_000),
        RadioBand(low: 863_000_000, high: 865_000_000, dutyCycle: 0.001, power: 14),
        RadioBand(low: 865_000_000, high: 868_000_000, dutyCycle: 0.01, power: 14),
        RadioBand(low: 868_000_000, high: 868_600_000, dutyCycle: 0.01, power: 14),
        RadioBand(low: 868_600_000, high: 868_700_000, dutyCycle: nil, power: nil),
        RadioBand(low: 868_700_000, high: 869_200_000, dutyCycle: 0.001, power: 14),
        RadioBand(low: 869_200_000, high: 869_400_000, dutyCycle: nil, power: nil),
        RadioBand(low: 869_400_000, high: 869_650_000, dutyCycle: 0.1, power: 27),
        RadioBand(low: 869_650_000, high: 869_700_000, dutyCycle: nil, power: nil),
        RadioBand(low: 869_700_000, high: 870_000_000, dutyCycle: 0.01, power: 14),
    ]

    /// The share of an hour a radio with these settings may transmit; zero when it may only listen.
    ///
    /// The whole channel counts, not only its center. Across bands that touch, the strictest one
    /// decides. A channel that reaches into a part for alarms, that is too wide for its band, or that
    /// hangs over the lower or upper end of the bands never sends; above 870 MHz the courtesy limit goes on.
    static func dutyCycle(for settings: RNodeSettings) -> Double {
        // Twice the frequencies, so that half a bandwidth stays a whole number.
        let center = UInt64(settings.frequency) * 2
        let width = UInt64(settings.bandwidth)
        guard center >= width else { return 0 }
        let (low, high) = (center - width, center + width)
        let touched = bands(for: settings)
        guard let first = touched.first, let last = touched.last else { return courtesyDutyCycle }
        guard low >= first.low * 2, high <= last.high * 2 || last.high == all.last?.high else { return 0 }
        return touched.reduce(high > last.high * 2 ? courtesyDutyCycle : 1) { share, band in
            guard let dutyCycle = band.dutyCycle, width <= band.widestChannel ?? width else { return 0 }
            return min(share, dutyCycle)
        }
    }

    /// The most power in dBm for a channel, or nil where we have no rule. The app only warns about more:
    /// it does not know the antenna.
    static func power(for settings: RNodeSettings) -> Int? {
        bands(for: settings).compactMap(\.power).min()
    }

    /// Whether a channel reaches into a part for alarms.
    static func touchesAlarms(_ settings: RNodeSettings) -> Bool {
        bands(for: settings).contains { $0.dutyCycle == nil }
    }

    /// The bands that a channel reaches into.
    private static func bands(for settings: RNodeSettings) -> [RadioBand] {
        let center = Int64(settings.frequency) * 2
        let width = Int64(settings.bandwidth)
        return all.filter { Int64($0.low) * 2 < center + width && Int64($0.high) * 2 > center - width }
    }
}
