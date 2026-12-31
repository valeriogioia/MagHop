// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The LoRa settings of an RNode radio. Two radios hear each other only when frequency,
/// bandwidth and spreading factor are equal.
public struct RNodeSettings: Sendable, Equatable, Codable {
    /// Center frequency in Hz.
    public var frequency: UInt32
    /// Bandwidth in Hz.
    public var bandwidth: UInt32
    /// Transmit power in dBm.
    public var txPower: UInt8
    /// Spreading factor, 5 to 12.
    public var spreadingFactor: UInt8
    /// Denominator of the coding rate, 5 to 8 for 4/5 to 4/8.
    public var codingRate: UInt8
    /// Most airtime over about 15 seconds, in hundredths of a percent. The radio holds its
    /// packets back at the limit. Zero sets no limit.
    public var shortAirtimeLimit: UInt16
    /// Most airtime over an hour, in hundredths of a percent, so 100 is 1 %. Zero sets no limit.
    public var longAirtimeLimit: UInt16

    /// A setting outside the range an RNode accepts, or that it did not take over.
    public enum Field: Sendable, Hashable, CaseIterable {
        case frequency
        case bandwidth
        case txPower
        case spreadingFactor
        case codingRate
        case shortAirtimeLimit
        case longAirtimeLimit
    }

    /// Accepted frequencies in Hz, as in the reference `RNodeInterface`.
    public static let frequencyRange: ClosedRange<UInt32> = 137_000_000 ... 3_000_000_000
    /// Accepted bandwidths in Hz, as in the reference.
    public static let bandwidthRange: ClosedRange<UInt32> = 7_800 ... 1_625_000
    /// Accepted transmit powers in dBm, as in the reference. A radio may reach less.
    public static let txPowerRange: ClosedRange<UInt8> = 0 ... 37
    /// Accepted spreading factors.
    public static let spreadingFactorRange: ClosedRange<UInt8> = 5 ... 12
    /// Accepted denominators of the coding rate.
    public static let codingRateRange: ClosedRange<UInt8> = 5 ... 8
    /// Accepted airtime limits, in hundredths of a percent. The firmware takes 100 % as no limit.
    public static let airtimeLimitRange: ClosedRange<UInt16> = 0 ... 9_999

    /// Creates settings. Nothing is checked: see `invalidFields`.
    public init(
        frequency: UInt32, bandwidth: UInt32, txPower: UInt8, spreadingFactor: UInt8, codingRate: UInt8,
        shortAirtimeLimit: UInt16 = 0, longAirtimeLimit: UInt16 = 0
    ) {
        self.frequency = frequency
        self.bandwidth = bandwidth
        self.txPower = txPower
        self.spreadingFactor = spreadingFactor
        self.codingRate = codingRate
        self.shortAirtimeLimit = shortAirtimeLimit
        self.longAirtimeLimit = longAirtimeLimit
    }

    /// The settings outside their range, in the order of `Field`.
    public var invalidFields: [Field] {
        Field.allCases.filter { field in
            switch field {
            case .frequency: !Self.frequencyRange.contains(frequency)
            case .bandwidth: !Self.bandwidthRange.contains(bandwidth)
            case .txPower: !Self.txPowerRange.contains(txPower)
            case .spreadingFactor: !Self.spreadingFactorRange.contains(spreadingFactor)
            case .codingRate: !Self.codingRateRange.contains(codingRate)
            case .shortAirtimeLimit: !Self.airtimeLimitRange.contains(shortAirtimeLimit)
            case .longAirtimeLimit: !Self.airtimeLimitRange.contains(longAirtimeLimit)
            }
        }
    }

    // MARK: - Airtime

    /// Bytes of one LoRa frame. An RNode puts one header byte in front of each.
    private static let loRaFrameLength = 255
    /// The low data rate optimization starts here, in seconds per symbol: the firmware compares
    /// whole milliseconds with 16, so 16.4 ms (SF11 at 125 kHz) still goes without it.
    private static let lowDataRateSymbol = 0.017

    /// Seconds one symbol takes, or nil for settings outside their range.
    public var symbolTime: TimeInterval? {
        guard invalidFields.isEmpty else { return nil }
        return Double(UInt32(1) << UInt32(spreadingFactor)) / Double(bandwidth)
    }

    /// Bits per second on the air while the payload is sent, without preamble, header and pauses;
    /// nil for settings outside their range. Real transfers are always slower.
    public var nominalBitrate: Double? {
        symbolTime.map { Double(spreadingFactor) * 4 / Double(codingRate) / $0 }
    }

    /// The preamble the RNode firmware uses with these settings, in symbols: 24 ms, or 6 ms above
    /// 30 kbit/s, and at least 18 symbols. Nil for settings outside their range.
    public var expectedPreambleSymbols: Int? {
        guard let symbolTime, let nominalBitrate else { return nil }
        return max(18, Int(((nominalBitrate > 30_000 ? 0.006 : 0.024) / symbolTime).rounded(.up)))
    }

    /// Seconds the radio transmits for a packet of `length` bytes, by Semtech's formula (AN1200.13,
    /// SX1262 data sheet) for an explicit header and a checksum. A packet over 254 bytes leaves as
    /// two LoRa frames. The wait for a free channel is not included.
    ///
    /// - Parameter preambleSymbols: The preamble the radio reported, or nil for the expected one.
    /// - Returns: Nil for settings outside their range, or a length an RNode does not send.
    public func airtime(ofPacket length: Int, preambleSymbols: Int? = nil) -> TimeInterval? {
        guard (1 ... KISS.Deframer.maximumValueLength).contains(length), let symbolTime,
              let preamble = preambleSymbols ?? expectedPreambleSymbols else { return nil }
        let firstPart = min(length, Self.loRaFrameLength - 1)
        var symbols = symbolCount(ofFrame: firstPart + 1, symbolTime: symbolTime, preamble: preamble)
        if length > firstPart {
            symbols += symbolCount(ofFrame: length - firstPart + 1, symbolTime: symbolTime, preamble: preamble)
        }
        return symbols * symbolTime
    }

    /// Symbols of one LoRa frame of `length` bytes, its preamble included.
    private func symbolCount(ofFrame length: Int, symbolTime: TimeInterval, preamble: Int) -> Double {
        let factor = Int(spreadingFactor)
        let isShort = factor < 7
        let usesLowDataRate = !isShort && symbolTime >= Self.lowDataRateSymbol
        let bits = 8 * length + 16 - 4 * factor + (isShort ? 20 : 28)
        let bitsPerBlock = 4 * (factor - (usesLowDataRate ? 2 : 0))
        let blocks = bits > 0 ? (bits + bitsPerBlock - 1) / bitsPerBlock : 0
        return Double(preamble) + (isShort ? 6.25 : 4.25) + 8 + Double(blocks * Int(codingRate))
    }
}
