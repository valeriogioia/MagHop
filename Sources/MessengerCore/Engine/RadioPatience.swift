// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// How long to wait for the answer to a packet that went out by radio, before the next copy.
///
/// On a server an answer takes parts of a second, by radio it takes as long as the settings and the
/// hops ask for. So nothing here is a fixed number of seconds, apart from the shortest wait.
struct RadioPatience: Equatable, Sendable {
    /// The shortest wait in seconds.
    static let minimumWait: TimeInterval = 15
    /// How many times the calculated time a wait is, until an answer was measured.
    static let calculatedFactor = 3.0
    /// How many times the slowest recent answer a wait is.
    static let measuredFactor = 2.0
    /// Answers kept.
    static let answersKept = 5
    /// Most hops that count: more is a wrong number, or a contact that no radio reaches.
    static let maximumHops = 8
    /// The random extra of a repeated packet, as a part of the wait: two radios that sent at the
    /// same time must not do so again.
    static let spread = 0 ... 0.3
    /// Slots of the channel an RNode waits at most before it sends on a quiet channel: 2 fixed and
    /// up to 14 at random.
    static let channelSlots = 16.0
    /// Symbols of one slot.
    static let slotSymbols = 12.0
    /// The limits of the length of a slot, in seconds.
    static let slotRange = 0.024 ... 0.1

    /// Seconds the latest answers took, the newest last.
    private(set) var answers: [TimeInterval] = []

    /// Creates a patience that has measured nothing.
    init() {}

    /// Notes how long an answer took, from the moment the radio had sent the packet.
    mutating func noteAnswer(after seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        answers.append(seconds)
        if answers.count > Self.answersKept { answers.removeFirst() }
    }

    /// Seconds an RNode waits at most for a free channel, when nobody else sends.
    static func channelWait(for settings: RNodeSettings) -> TimeInterval? {
        settings.symbolTime.map { channelSlots * min(max($0 * slotSymbols, slotRange.lowerBound), slotRange.upperBound) }
    }

    /// Seconds to wait for the answer of `answerLength` bytes to a packet of `length` bytes.
    ///
    /// - Parameter hops: How many radios pass the packet on, 1 for a direct neighbor.
    /// - Returns: Nil for settings or lengths an RNode does not take.
    func wait(length: Int, answerLength: Int, hops: Int, settings: RNodeSettings) -> TimeInterval? {
        guard let packet = settings.airtime(ofPacket: length), let answer = settings.airtime(ofPacket: answerLength),
              let channel = Self.channelWait(for: settings) else { return nil }
        if let slowest = answers.max() { return max(slowest * Self.measuredFactor, Self.minimumWait) }
        let hops = Double(min(max(hops, 1), Self.maximumHops))
        return max((packet + answer + 2 * channel) * hops * Self.calculatedFactor, Self.minimumWait)
    }

    /// When the copy after `transmissions` earlier ones may go, in seconds after the last of them:
    /// one wait after the first, two after the second, each with a random extra. Nil after the third.
    static func delay(afterTransmissions transmissions: Int, wait: TimeInterval, extra: Double = .random(in: spread)) -> TimeInterval? {
        guard (1 ... 2).contains(transmissions) else { return nil }
        return wait * Double(transmissions) * (1 + min(max(extra, spread.lowerBound), spread.upperBound))
    }
}
