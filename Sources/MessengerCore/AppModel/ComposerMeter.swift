// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The length ring of the composer (`mvp-draft-*` and `mvp-access-*` boards), measured in exact
/// UTF-8 bytes of the text that will be sent, whitespace and line breaks included.
///
/// With the limit of 16 000 bytes: through 12 799 bytes only the field and Send show; from
/// 12 800 (`MessageLimits.lengthRingVisibleFraction`) a neutral ring fills clockwise; from 15 200
/// (`MessageLimits.lengthRingWarningFraction`) through exactly 16 000 it is amber with an
/// exclamation mark and Send stays enabled; from 16 001 it is a closed red ring with a cross,
/// Send is disabled and the composer asks to remove an exact number of trailing characters.
public struct ComposerMeter: Equatable, Sendable {
    /// How close the draft is to the limit.
    public enum Band: Equatable, Sendable {
        /// Below the visible threshold: no ring.
        case quiet
        /// From the visible threshold: a neutral ring.
        case neutral
        /// From the warning threshold through the limit itself: an amber ring with `!`.
        case warning
        /// Over the limit: a red ring with a cross; Send is disabled.
        case over
    }

    /// Size of the text that will be sent, in UTF-8 bytes.
    public let byteCount: Int
    /// Largest text the engine accepts, in UTF-8 bytes.
    public let limit: Int
    /// Whole characters to remove from the end so that the text fits; zero when it fits.
    public let excessCharacters: Int

    /// Creates the meter of a draft.
    public init(draft: MessageDraft) {
        self.init(text: draft.text, limit: draft.limit)
    }

    /// Creates the meter of a text against a limit.
    public init(text: String, limit: Int) {
        byteCount = text.utf8.count
        self.limit = limit
        excessCharacters = byteCount > limit ? Self.excessCharacters(in: text, limit: limit) : 0
    }

    /// Creates the meter of a byte count against a limit, without the text: the excess in
    /// characters is unknown and reported as zero.
    public init(byteCount: Int, limit: Int) {
        self.byteCount = byteCount
        self.limit = limit
        excessCharacters = 0
    }

    /// The smallest size, in bytes, at which the ring is shown for `limit`:
    /// `ceil(limit × MessageLimits.lengthRingVisibleFraction)` (12 800 for 16 000).
    public static func visibleThreshold(limit: Int) -> Int {
        threshold(limit: limit, fraction: MessageLimits.lengthRingVisibleFraction)
    }

    /// The smallest size, in bytes, at which the ring warns for `limit`:
    /// `ceil(limit × MessageLimits.lengthRingWarningFraction)` (15 200 for 16 000).
    public static func warningThreshold(limit: Int) -> Int {
        threshold(limit: limit, fraction: MessageLimits.lengthRingWarningFraction)
    }

    /// `ceil(limit × fraction)`, robust to the binary representation of the fraction.
    private static func threshold(limit: Int, fraction: Double) -> Int {
        guard limit > 0 else { return 0 }
        return Int((Double(limit) * fraction - 1e-9).rounded(.up))
    }

    /// The number of whole characters (extended grapheme clusters) to remove from the end of
    /// `text` so that its UTF-8 encoding fits in `limit` bytes: the characters after the longest
    /// prefix that ends at a character boundary and fits. Zero when the text fits.
    public static func excessCharacters(in text: String, limit: Int) -> Int {
        guard text.utf8.count > limit else { return 0 }
        var used = 0
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let size = text.utf8.distance(from: index, to: next)
            if used + size > limit { break }
            used += size
            index = next
        }
        return text[index...].count
    }

    /// The band of the current size.
    public var band: Band {
        if byteCount > limit { return .over }
        if byteCount >= Self.warningThreshold(limit: limit) { return .warning }
        if byteCount >= Self.visibleThreshold(limit: limit) { return .neutral }
        return .quiet
    }

    /// Whether the ring is shown.
    public var isVisible: Bool {
        band != .quiet
    }

    /// Whether the text is too long to send.
    public var isOver: Bool {
        band == .over
    }

    /// How much of the ring is filled, from 0 to 1 (a closed ring at and above the limit).
    public var fraction: Double {
        guard limit > 0 else { return 1 }
        return min(1, max(0, Double(byteCount) / Double(limit)))
    }

    /// The size as a whole percentage of the limit, rounded down (16 001 of 16 000 is 100).
    public var percent: Int {
        guard limit > 0 else { return 100 }
        return byteCount * 100 / limit
    }

    /// The repair instruction while over the limit, for example "Remove 1 character" or
    /// "Remove 42 characters"; nil when the text fits.
    public var repairText: String? {
        guard isOver else { return nil }
        let count = max(1, excessCharacters)
        return count == 1 ? "Remove 1 character" : "Remove \(count) characters"
    }

    /// The VoiceOver label of the ring.
    public static let accessibilityLabel = "Message length"

    /// The VoiceOver value of the ring, read on demand: "85% of the limit.",
    /// "95% of the limit. Approaching the limit.", "100% of the limit. At the limit.",
    /// "Over 100% of the limit." or "101% of the limit. Message too long."
    public var accessibilityValue: String {
        let base = "\(percent)% of the limit."
        switch band {
        case .quiet, .neutral:
            return base
        case .warning:
            return byteCount == limit ? "\(base) At the limit." : "\(base) Approaching the limit."
        case .over:
            return percent <= 100 ? "Over 100% of the limit." : "\(base) Message too long."
        }
    }

    /// What VoiceOver announces when the band changed from `previous`, or nil when nothing
    /// should be said. Called when the band changes, it speaks only on crossing above 95% from
    /// below ("Approaching the message limit.") and on crossing above 100% ("Message too long.
    /// Remove N characters."). A paste that crosses both boundaries only announces the
    /// overflow; returning from overflow to the warning band, or moving within a band, stays
    /// quiet.
    public func announcement(from previous: Band) -> String? {
        let current = band
        guard current != previous else { return nil }
        switch current {
        case .over:
            return "Message too long. \(repairText ?? "Remove 1 character")."
        case .warning:
            return previous == .over ? nil : "Approaching the message limit."
        case .neutral, .quiet:
            return nil
        }
    }
}
