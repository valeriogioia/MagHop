// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Flow control of a resource receiver: how many parts to ask for in one
/// request (the window), and how long to wait for them before asking again.
///
/// This is MagHop's own design. The protocol fixes only the request format
/// and the range of windows a sender accepts; the controller chooses within
/// that range from three estimates:
///
/// - **Round-trip time.** An exponentially weighted moving average (EWMA)
///   of the delay from a request to the first part that answers it, with
///   gain `rttGain` (1/8), and an EWMA of its mean deviation with gain
///   `deviationGain` (1/4), as TCP does (RFC 6298). It starts from the RTT
///   of the link.
/// - **Throughput.** An EWMA, with gain `throughputGain` (1/4), of the bytes
///   received per second in each completed round, measured from the request
///   to the last part of the round. It starts from the throughput of the
///   previous transfer on the link, or from the link establishment.
/// - **Window.** A slow start: every round in which all requested parts
///   arrived grows the window by a quarter of it (at least one part) until
///   the first loss, which halves it. From then on the window is the size
///   that delivers the most, judged by how many rounds of each size lost parts
///   and by the wait each loss cost (`ResourceLossHistory`). It grows by one
///   size per round at most.
///
/// The window is capped by a **ceiling expressed in throughput terms**: the
/// number of parts the measured throughput delivers in `targetRoundDuration`.
/// Because a round of `w` parts at throughput `x` lasts `w * partSize / x`,
/// the window keeps growing while a round lasts less than the target and
/// stops once it reaches it. On a fast link the window reaches the protocol
/// maximum; on a slow one each round stays short, so a lost round costs
/// little. The ceiling never goes below `ResourceTransfer.initialWindow`
/// nor above `ResourceTransfer.maximumWindowFast`, the largest window a
/// sender searches for requested parts; the window itself never goes below
/// `ResourceTransfer.minimumWindow`.
///
/// With parts longer than those of a default link, a window at the protocol
/// maximum holds more than a megabyte, and everything else on a slow
/// connection waits behind it. The rounds of such parts aim for only
/// `largePartRoundDuration` plus two round trips, and the window comes back
/// down to the ceiling, to as little as `ResourceTransfer.minimumWindow`,
/// about as many bytes as the largest window of small parts.
///
/// The timeout for a request is the expected delivery time of its parts
/// (smoothed RTT, plus four mean deviations, plus the outstanding bytes at
/// the estimated throughput), times a safety factor (larger before the
/// first RTT sample), plus an allowance for a hashmap update, plus a linear
/// back-off per retry already used. Senders keep a resource for a minute or
/// more without requests, so these timeouts only decide how fast a lost
/// round is asked for again.
///
/// Once parts of a round arrived, their own rhythm shows sooner that the rest
/// is lost (`silenceTimeout`): a silence of several times the longest gap
/// between two parts, plus one round trip and the time the missing parts need. It follows
/// the measured arrival, so a slow or radio link, whose parts come seconds
/// apart, waits longer. On a fast link the parts come in bursts and the gaps say
/// nothing about a pause of the network, so the silence is never shorter than
/// `timeoutFloor` plus the spread of the round trip. A part that arrives twice shows
/// that a repeat came too early: that loss is taken back, the number of gaps to wait
/// for doubles, and for some rounds no wait is shorter than twice the pause.
public struct ResourceWindowController: Sendable, Equatable {
    /// Gain of the RTT average.
    public static let rttGain = 1.0 / 8
    /// Gain of the RTT mean-deviation average.
    public static let deviationGain = 1.0 / 4
    /// Gain of the throughput average.
    public static let throughputGain = 1.0 / 4
    /// Duration of a round that the window aims for, in seconds.
    public static let targetRoundDuration: TimeInterval = 2.5
    /// The same for parts longer than those of a default link, in seconds, plus two round trips.
    public static let largePartRoundDuration: TimeInterval = 0.5
    /// Throughput assumed for timeouts when nothing is known yet, in bytes per second (1 kbit/s).
    public static let fallbackThroughput = 125.0
    /// Safety factor of the timeout before the first RTT sample.
    public static let initialSafetyFactor = 4.0
    /// Safety factor of the timeout once the RTT is measured.
    public static let measuredSafetyFactor = 2.0
    /// Fixed allowance added to every timeout, in seconds.
    public static let timeoutFloor: TimeInterval = 0.25
    /// Extra wait for each retry already used, in seconds.
    public static let backoffPerRetry: TimeInterval = 0.5
    /// Longest gaps between two parts that a silence lasts before the missing parts count as lost.
    public static let silenceGaps = 4.0
    /// The most such gaps, after repeats that came too early.
    public static let maximumSilenceGaps = 64.0
    /// The shortest silence once the last part of a request arrived, in seconds: it only allows for
    /// parts that overtook each other.
    public static let overtakingAllowance: TimeInterval = 0.05
    /// The longest pause remembered from a repeat that came too early, in seconds.
    public static let longestPause: TimeInterval = 30
    /// Gaps to measure before the silence counts.
    public static let minimumGapSamples = 3

    /// Parts to ask for in the next request.
    public private(set) var window: Int
    /// Smoothed round-trip time, in seconds.
    public private(set) var smoothedRTT: TimeInterval
    /// Mean deviation of the round-trip time, in seconds.
    public private(set) var rttDeviation: TimeInterval
    /// Estimated throughput, in bytes per second, when there is one.
    public private(set) var throughput: Double?
    /// Whether the window still grows multiplicatively (no loss seen yet).
    public private(set) var inSlowStart = true
    /// Whether the RTT was measured at least once in this transfer.
    public private(set) var hasRTTSample = false
    /// How often rounds of each size lost parts, kept by the link for the next transfer.
    public private(set) var losses: ResourceLossHistory
    /// The longest gap between two parts of a round lately, in seconds.
    public private(set) var longestGap: TimeInterval = 0
    /// Bytes per second at which the parts of a round follow each other, when measured.
    public private(set) var arrivalRate: Double?
    /// Longest gaps a silence lasts now before the missing parts count as lost.
    public private(set) var silenceGaps = Self.silenceGaps
    /// The shortest wait now, in seconds, after a pause that was taken for a loss; it fades with every
    /// complete round.
    public private(set) var patience: TimeInterval = 0
    /// Gaps measured so far.
    private var gapSamples = 0

    /// Size of one part, in bytes.
    private let partSize: Int
    /// The RTT of the link when the transfer started, in seconds.
    private let linkRTT: TimeInterval
    /// Whether the parts are longer than those of a default link.
    private var hasLargeParts: Bool { partSize > LinkPacket.resourcePartSize(mtu: LinkRequest.defaultMTU) }

    /// Creates a controller for one transfer.
    ///
    /// - Parameters:
    ///   - partSize: Size of one part on the link, in bytes.
    ///   - linkRTT: The RTT of the link, in seconds.
    ///   - initialWindow: The window to start from, for example the one the previous transfer on the link ended with.
    ///   - initialThroughput: The throughput to start from, in bytes per second, if known.
    ///   - losses: The losses of the previous transfer on the link. With any, there is no slow start.
    public init(
        partSize: Int, linkRTT: TimeInterval, initialWindow: Int? = nil, initialThroughput: Double? = nil,
        losses: ResourceLossHistory = ResourceLossHistory()
    ) {
        self.losses = losses
        inSlowStart = !losses.hasLosses
        self.partSize = max(1, partSize)
        self.linkRTT = max(0, linkRTT)
        smoothedRTT = max(0, linkRTT)
        rttDeviation = max(0, linkRTT) / 2
        window = Self.clamp(initialWindow ?? ResourceTransfer.initialWindow,
                            ResourceTransfer.minimumWindow, ResourceTransfer.maximumWindowFast)
        if let initialThroughput, initialThroughput.isFinite, initialThroughput > 0 {
            throughput = initialThroughput
        }
    }

    /// Largest window the current throughput estimate allows.
    public var ceiling: Int {
        guard let throughput else { return max(window, ResourceTransfer.initialWindow) }
        let target = hasLargeParts
            ? Self.largePartRoundDuration + 2 * min(linkRTT, smoothedRTT) : Self.targetRoundDuration
        let parts = throughput * target / Double(partSize)
        let bounded = min(parts, Double(ResourceTransfer.maximumWindowFast))
        let lowest = hasLargeParts ? ResourceTransfer.minimumWindow : ResourceTransfer.initialWindow
        return Self.clamp(Int(bounded), lowest, ResourceTransfer.maximumWindowFast)
    }

    /// Takes one RTT sample: the delay from a request to the first part answering it.
    ///
    /// - Parameter sample: The delay, in seconds.
    public mutating func recordRTT(_ sample: TimeInterval) {
        guard sample.isFinite, sample >= 0 else { return }
        if hasRTTSample {
            let error = sample - smoothedRTT
            smoothedRTT += Self.rttGain * error
            rttDeviation += Self.deviationGain * (abs(error) - rttDeviation)
        } else {
            smoothedRTT = sample
            rttDeviation = sample / 2
            hasRTTSample = true
        }
    }

    /// Takes a completed round: every part of the last request arrived.
    /// Updates the throughput and the window.
    ///
    /// - Parameters:
    ///   - bytes: Bytes of the parts received in the round.
    ///   - duration: Seconds from the request to the last part of the round.
    ///   - parts: Parts asked for; the whole window when nil.
    public mutating func recordCompletedRound(bytes: Int, duration: TimeInterval, parts: Int? = nil) {
        if duration > 0, bytes > 0 {
            let sample = Double(bytes) / duration
            if let current = throughput {
                throughput = current + Self.throughputGain * (sample - current)
            } else {
                throughput = sample
            }
        }
        patience *= 7.0 / 8
        losses.recordCompletedRound(window: parts ?? window)
        let limit = hasLargeParts ? ceiling : max(ceiling, window)
        if inSlowStart {
            window = min(window + max(1, window / 4), limit)
        } else {
            window = bestWindow(upTo: min(ResourceLossHistory.next(after: window), limit))
        }
    }

    /// Takes a loss: the parts of the last request did not all arrive in time.
    /// The first one halves the window and ends the slow start, and so does a round of
    /// which nothing arrived: it says nothing about the size. Otherwise the window
    /// becomes the best size up to the present one.
    ///
    /// - Parameters:
    ///   - parts: Parts asked for; the whole window when nil.
    ///   - arrived: Those among them that arrived.
    ///   - wait: The silence after them, in seconds.
    public mutating func recordLoss(parts: Int? = nil, arrived: Int = 0, wait: TimeInterval = 0) {
        let isFirst = inSlowStart
        inSlowStart = false
        if arrived > 0 { losses.recordLoss(window: parts ?? window, wait: wait) }
        window = isFirst || arrived == 0 ? max(ResourceTransfer.minimumWindow, window / 2) : bestWindow(upTo: window)
    }

    /// The best window up to `limit` for the losses so far.
    private func bestWindow(upTo limit: Int) -> Int {
        losses.bestWindow(upTo: limit, partSize: partSize, rtt: smoothedRTT, rate: arrivalRate ?? throughput ?? Self.fallbackThroughput)
    }

    /// Takes the gap between two parts of one round.
    ///
    /// - Parameter gap: The time between them, in seconds.
    public mutating func recordGap(_ gap: TimeInterval) {
        guard gap.isFinite, gap >= 0 else { return }
        gapSamples = min(gapSamples + 1, Self.minimumGapSamples)
        // The longest one fades by an eighth with each part.
        longestGap = max(longestGap * 7 / 8, gap)
    }

    /// Takes the rhythm of a round: how long the parts after the first one took.
    ///
    /// - Parameters:
    ///   - bytes: Bytes of the parts after the first one.
    ///   - duration: Seconds from the first part to the last.
    public mutating func recordArrival(bytes: Int, duration: TimeInterval) {
        guard bytes > 0, duration > 0 else { return }
        let sample = Double(bytes) / duration
        arrivalRate = arrivalRate.map { $0 + Self.throughputGain * (sample - $0) } ?? sample
    }

    /// Takes a repeat that came too early, as a part shows that arrives twice. Nothing was lost, so the
    /// window and the losses are what they were before.
    ///
    /// - Parameters:
    ///   - pause: The silence that was taken for a loss, in seconds.
    ///   - previous: The controller before that loss.
    public mutating func recordEarlyRepeat(after pause: TimeInterval = 0, before previous: ResourceWindowController? = nil) {
        silenceGaps = min(silenceGaps * 2, Self.maximumSilenceGaps)
        if pause.isFinite { patience = max(patience, 2 * min(max(pause, 0), Self.longestPause)) }
        if let previous {
            window = previous.window
            inSlowStart = previous.inSlowStart
            losses = previous.losses
        }
    }

    /// Seconds without a part after which the missing ones of a round count as lost, once some arrived.
    /// Nil as long as too few gaps were measured. Never longer than `timeout`, which holds as well.
    ///
    /// - Parameters:
    ///   - outstandingBytes: Bytes of the missing parts.
    ///   - lastPartArrived: Whether the last part of the request arrived. A sender sends them in order,
    ///     so the missing ones are not behind it.
    ///   - needsRhythm: False by radio: a few long parts show no rhythm, but behind the last one nothing
    ///     comes any more, so too few gaps do not matter then.
    public func silenceTimeout(outstandingBytes: Int, lastPartArrived: Bool, needsRhythm: Bool = true) -> TimeInterval? {
        let gaps = silenceGaps * longestGap
        guard gapSamples >= Self.minimumGapSamples else {
            return !needsRhythm && lastPartArrived && hasRTTSample ? max(smoothedRTT, patience, Self.overtakingAllowance) : nil
        }
        guard !lastPartArrived else { return max(gaps, patience, Self.overtakingAllowance) }
        let silence = gaps + smoothedRTT + Double(max(0, outstandingBytes)) / max(throughput ?? Self.fallbackThroughput, 1)
        return max(silence, patience, Self.timeoutFloor + 4 * rttDeviation)
    }

    /// Seconds to wait for the outstanding parts of a request before asking again.
    ///
    /// - Parameters:
    ///   - outstandingBytes: Bytes of the parts requested and not yet received.
    ///   - awaitingHashmap: Whether a hashmap update is expected as well.
    ///   - retriesUsed: Retries already used since the last progress.
    /// - Returns: The timeout, in seconds.
    public func timeout(outstandingBytes: Int, awaitingHashmap: Bool, retriesUsed: Int) -> TimeInterval {
        let rate = max(throughput ?? Self.fallbackThroughput, 1)
        let delivery = smoothedRTT + 4 * rttDeviation + Double(max(0, outstandingBytes)) / rate
        let hashmapAllowance = awaitingHashmap ? smoothedRTT + Double(partSize) / rate : 0
        let safety = hasRTTSample ? Self.measuredSafetyFactor : Self.initialSafetyFactor
        let wait = safety * (delivery + hashmapAllowance) + Self.timeoutFloor + Double(max(0, retriesUsed)) * Self.backoffPerRetry
        return max(wait, patience)
    }

    /// Clamps `value` to `low...high`.
    private static func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        min(max(value, low), high)
    }
}
