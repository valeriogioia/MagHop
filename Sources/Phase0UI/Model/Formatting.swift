// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Text formatting shared by the screens.
enum Formatting {
    /// Shortens an address to its first and last two bytes, for example `a3f1…9c2e`.
    static func shortAddress(_ hash: Data) -> String {
        middleTruncated(hash.hex, edge: 4)
    }

    /// Keeps `edge` characters at each end of a text and replaces the middle with an ellipsis.
    static func middleTruncated(_ text: String, edge: Int) -> String {
        guard edge > 0, text.count > edge * 2 + 1 else { return text }
        return "\(text.prefix(edge))…\(text.suffix(edge))"
    }

    /// Describes a hop count, for example `1 hop` or `2 hops`.
    static func hops(_ count: Int) -> String {
        count == 1 ? "1 hop" : "\(count) hops"
    }

    /// Describes a size in bytes, for example `167 bytes`.
    static func byteCount(_ count: Int) -> String {
        count == 1 ? "1 byte" : "\(count) bytes"
    }

    /// Describes how long ago something happened in a compact form: `now`, `1 min`, `2 h`, `3 d`.
    static func relativeTime(since date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 {
            return "now"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes) min"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) h"
        }
        return "\(hours / 24) d"
    }

    /// Describes how long ago something happened for VoiceOver, for example `2 minutes ago`.
    static func spokenRelativeTime(since date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 {
            return "just now"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        let days = hours / 24
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    /// Formats a moment with a short date and the time to the second.
    static func timestamp(_ date: Date) -> String {
        date.formatted(date: .numeric, time: .standard)
    }

    /// Cleans a name received from the network: removes control characters,
    /// collapses whitespace, and returns nil when nothing readable is left.
    static func cleanedName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars.map { scalar -> Character in
            CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
        }
        let words = String(scalars).split(whereSeparator: { $0.isWhitespace })
        let cleaned = words.joined(separator: " ")
        return cleaned.isEmpty ? nil : String(cleaned.prefix(120))
    }

    /// Returns up to two initials for a name, taken from its first two words.
    static func initials(for name: String) -> String {
        let letters = name.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }
}
