// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// A radio that answers like the RNode firmware 1.86, for tests of `RNodeSession`.
///
/// It has its own framing, so that an error in `KISS` cannot hide itself.
struct FakeRNode {
    /// What the radio is told to do wrong, or differently.
    struct Behavior {
        var version: [UInt8] = [1, 86]
        /// Commands that get no answer.
        var unanswered: Set<UInt8> = []
        /// The highest power the radio reaches; it reports this one instead of a higher one.
        var maximumPower: UInt8 = 28
        /// Reported instead of the power, whatever was asked for.
        var reportedPower: UInt8?
        /// The power reported, while the radio is on, for any lower one: the start of the
        /// amplifier table of the board.
        var lowestAmplifiedPower: UInt8 = 11
        /// Added to the frequency in the report.
        var frequencyOffset: Int = 0
        /// Whether the radio turns on.
        var turnsOn = true
    }

    var behavior = Behavior()
    var isOn = false
    var frequency: UInt32 = 0
    var bandwidth: UInt32 = 0
    var power: UInt8 = 0xFF
    var spreadingFactor: UInt8 = 0
    var codingRate: UInt8 = 5
    var shortLimit: UInt16 = 0
    var longLimit: UInt16 = 0
    /// Packets the host handed over, in order.
    var packets: [[UInt8]] = []
    /// Every command received, in order.
    var commands: [UInt8] = []
    /// Whether the queue has room, for the answer to `0x0F`.
    var hasRoom = true

    /// Splits complete frames as the host writes them into command and value.
    static func parse(_ bytes: Data) -> [(command: UInt8, value: [UInt8])] {
        bytes.split(separator: 0xC0).map { part in
            var value: [UInt8] = []
            var escaped = false
            for byte in part.dropFirst() {
                if escaped {
                    value.append(byte == 0xDC ? 0xC0 : 0xDB)
                    escaped = false
                } else if byte == 0xDB {
                    escaped = true
                } else {
                    value.append(byte)
                }
            }
            return (part.first!, value)
        }
    }

    /// One frame of the radio.
    static func frame(_ command: UInt8, _ value: [UInt8]) -> Data {
        var out: [UInt8] = [0xC0, command]
        for byte in value {
            switch byte {
            case 0xC0: out += [0xDB, 0xDC]
            case 0xDB: out += [0xDB, 0xDD]
            default: out.append(byte)
            }
        }
        return Data(out + [0xC0])
    }

    /// The four bytes of a number, the highest first.
    private static func four(_ value: UInt32) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
    }

    /// The number in some bytes, the highest first.
    private static func number(_ bytes: [UInt8]) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// The limit as the firmware reports it, computed in fractions with single precision.
    private static func computedLimit(_ limit: UInt16) -> UInt16 {
        UInt16(Float(limit) / (100 * 100) * 100 * 100)
    }

    /// Takes what the host wrote and returns the answers.
    mutating func answer(_ bytes: Data) -> Data {
        var out = Data()
        for (command, value) in Self.parse(bytes) {
            commands.append(command)
            guard !behavior.unanswered.contains(command) else { continue }
            out.append(answer(command, value))
        }
        return out
    }

    /// Returns the answer to one command.
    private mutating func answer(_ command: UInt8, _ value: [UInt8]) -> Data {
        switch command {
        case 0x00:
            packets.append(value)
            return Data()
        case 0x01:
            frequency = Self.number(value)
            return Self.frame(command, Self.four(UInt32(Int(frequency) + behavior.frequencyOffset)))
        case 0x02:
            bandwidth = Self.number(value)
            return Self.frame(command, Self.four(bandwidth))
        case 0x03:
            power = min(value[0], behavior.maximumPower)
            if isOn { power = max(power, behavior.lowestAmplifiedPower) }
            return Self.frame(command, [behavior.reportedPower ?? power])
        case 0x04:
            spreadingFactor = value[0]
            return Self.frame(command, [spreadingFactor])
        case 0x05:
            codingRate = value[0]
            return Self.frame(command, [codingRate])
        case 0x06:
            if value == [0] { isOn = false }
            if value == [1] { isOn = behavior.turnsOn }
            return Self.frame(command, [isOn ? 1 : 0])
        case 0x08:
            return value == [0x73] ? Self.frame(command, [0x46]) : Data()
        case 0x0B:
            shortLimit = Self.computedLimit(UInt16(Self.number(value)))
            return Self.frame(command, [UInt8(shortLimit >> 8), UInt8(shortLimit & 0xFF)])
        case 0x0C:
            longLimit = Self.computedLimit(UInt16(Self.number(value)))
            return Self.frame(command, [UInt8(longLimit >> 8), UInt8(longLimit & 0xFF)])
        case 0x0F:
            return Self.frame(command, [hasRoom ? 1 : 0])
        case 0x47: return Self.frame(command, [0x3F])
        case 0x48: return Self.frame(command, [0x80])
        case 0x49: return Self.frame(command, [0x81])
        case 0x50: return Self.frame(command, behavior.version)
        default: return Data()
        }
    }
}
