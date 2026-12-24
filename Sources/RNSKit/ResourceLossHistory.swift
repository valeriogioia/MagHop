// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// How often rounds of each size lost parts on a link, and which size delivers the most.
///
/// Some nodes hold only a few kilobytes for a client and drop what does not fit, whole packets at a
/// time. A window that grows until parts are lost then loses some again and again, and each time the
/// receiver waits before it asks once more. On other routes the losses have nothing to do with the
/// window, and a small one would only make them slower. This type tells the two apart by counting:
/// for every window size it keeps the share of rounds that lost parts, and compares what each size
/// delivers per second with the waits counted in (`bestWindow`).
///
/// Old counts fade, so a size that failed is tried again after some time, and rarely.
public struct ResourceLossHistory: Sendable, Equatable {
    /// The window sizes that are told apart.
    static let sizes = [2, 3, 4, 5, 6, 8, 10, 13, 16, 20, 25, 32, 40, 50, 62, 75]
    /// The share of every count that fades with each round.
    static let fading = 1.0 / 64
    /// How many rounds the expectation from the next smaller size weighs.
    static let expectationWeight = 2.0
    /// The longest wait counted for one loss, in seconds: a longer silence is an outage.
    static let longestWait: TimeInterval = 30

    /// Rounds of each size, fading.
    private var rounds = [Double](repeating: 0, count: sizes.count)
    /// Those among them that lost parts, fading.
    private var losses = [Double](repeating: 0, count: sizes.count)
    /// The average time a loss cost, in seconds; nil before the first one.
    private(set) var wait: TimeInterval?

    /// Creates an empty history.
    public init() {}

    /// Whether any round lost parts.
    public var hasLosses: Bool { wait != nil }

    /// The place in `sizes` of a window: the largest size that is not above it.
    static func index(of window: Int) -> Int {
        sizes.lastIndex { $0 <= window } ?? 0
    }

    /// Notes a round of `window` parts that all arrived.
    mutating func recordCompletedRound(window: Int) {
        record(window: window, isLost: false)
    }

    /// Notes a round of `window` parts of which some were lost.
    ///
    /// - Parameters:
    ///   - window: The parts asked for.
    ///   - wait: The silence before they were asked for again, in seconds.
    mutating func recordLoss(window: Int, wait: TimeInterval) {
        record(window: window, isLost: true)
        let wait = wait.isFinite ? min(max(wait, 0), Self.longestWait) : 0
        self.wait = self.wait.map { $0 + (wait - $0) / 4 } ?? wait
    }

    /// Counts one round.
    private mutating func record(window: Int, isLost: Bool) {
        for index in rounds.indices {
            rounds[index] *= 1 - Self.fading
            losses[index] *= 1 - Self.fading
        }
        let index = Self.index(of: window)
        rounds[index] += 1
        if isLost { losses[index] += 1 }
    }

    /// The window that delivers the most bytes per second, waits after losses included.
    ///
    /// The share of lost rounds of a size with few rounds leans on what the next smaller one makes
    /// expect if parts are lost independently of each other. So growth stops where a larger window
    /// itself causes the losses, and goes on where it does not.
    ///
    /// - Parameters:
    ///   - limit: The largest window allowed.
    ///   - partSize: Bytes of one part.
    ///   - rtt: The time from a request to its first part, in seconds.
    ///   - rate: Bytes per second at which the parts of a round follow each other.
    func bestWindow(upTo limit: Int, partSize: Int, rtt: TimeInterval, rate: Double) -> Int {
        var best = (window: Self.sizes[0], bytesPerSecond: 0.0)
        /// The chance of one part to be lost, from the sizes so far.
        var partLoss = 0.0
        for (index, window) in Self.sizes.enumerated() where index == 0 || window <= limit {
            let expected = 1 - pow(1 - partLoss, Double(window))
            let counted = (losses[index] + Self.expectationWeight * expected) / (rounds[index] + Self.expectationWeight)
            let share = min(max(counted, expected / 2), 0.999)
            partLoss = max(partLoss / 2, 1 - pow(1 - share, 1 / Double(window)))
            let bytes = Double(window * partSize)
            let bytesPerSecond = bytes / max(rtt + bytes / max(rate, 1) + share * (wait ?? 0), 0.001)
            if bytesPerSecond > best.bytesPerSecond { best = (window, bytesPerSecond) }
        }
        return best.window
    }

    /// The largest window to try next to `window`: one size more.
    static func next(after window: Int) -> Int {
        sizes[min(index(of: window) + 1, sizes.count - 1)]
    }
}
