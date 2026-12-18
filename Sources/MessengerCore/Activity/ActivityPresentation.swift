// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The texts of the activity log: summaries with names, times, day headings and hints.
public enum ActivityPresentation {
    /// The retention note at the end of the log and in the empty state.
    public static let retentionNote = "Only on this device. The log keeps up to 7 days or 5,000 events, whichever comes first. Older events are removed automatically."

    /// A hash shortened as in the log: the first four and the last two digits ("4b1f…e2").
    public static func shortHash(_ hex: String) -> String {
        guard hex.count > 8 else { return hex }
        return "\(hex.prefix(4))…\(hex.suffix(2))"
    }

    /// The summary with its placeholders replaced: contact and relay names, else short hashes;
    /// the server's name, else its host. Long hashes left in the text are shortened.
    public static func summary(of event: ActivityEvent, context: ActivityContext) -> String {
        var text = event.summary
        if text.contains("{peer}") {
            let peer = event.destination.map { context.peerName($0) ?? shortHash($0.hex) } ?? "a peer"
            text = text.replacingOccurrences(of: "{peer}", with: peer)
        }
        if text.contains("{relay}") {
            let relay = event.relay.map { context.relayName($0) ?? shortHash($0.hex) } ?? "the relay"
            text = text.replacingOccurrences(of: "{relay}", with: relay)
        }
        if text.contains("{server}") {
            let server = context.server(event)?.name ?? event.server ?? "the server"
            text = text.replacingOccurrences(of: "{server}", with: server)
        }
        return shortenHashes(in: text)
    }

    /// The summary for VoiceOver announcements: unresolved peers and relays are named "a
    /// contact" and "a relay" instead of reading out address digits.
    public static func spokenSummary(of event: ActivityEvent, context: ActivityContext) -> String {
        var spoken = event
        spoken.summary = spoken.summary
            .replacingOccurrences(of: "{peer}", with: event.destination.flatMap(context.peerName) ?? "a contact")
            .replacingOccurrences(of: "{relay}", with: event.relay.flatMap(context.relayName) ?? "a relay")
        var text = summary(of: spoken, context: context)
        for run in ActivityClassifier.hexRuns(in: text) {
            text = text.replacingOccurrences(of: run, with: "an address")
        }
        return text.replacingOccurrences(of: #"[0-9a-fA-F]{4}…[0-9a-fA-F]{2}"#, with: "an address", options: .regularExpression)
    }

    /// The text with every hash of 16 digits or more shortened ("4b1f…e2").
    static func shortenHashes(in text: String) -> String {
        var result = text
        for run in ActivityClassifier.hexRuns(in: text).reversed() {
            result.replaceSubrange(run.startIndex..<run.endIndex, with: shortHash(String(run)))
        }
        return result
    }

    /// The summary split into plain text and address fragments ("4b1f…e2"), which the log
    /// shows in monospaced text.
    public static func segments(of summary: String) -> [(text: String, isCode: Bool)] {
        var segments: [(String, Bool)] = []
        var rest = Substring(summary)
        while let range = rest.range(of: #"[0-9a-fA-F]{4}…[0-9a-fA-F]{2}"#, options: .regularExpression) {
            if range.lowerBound > rest.startIndex {
                segments.append((String(rest[..<range.lowerBound]), false))
            }
            segments.append((String(rest[range]), true))
            rest = rest[range.upperBound...]
        }
        if !rest.isEmpty {
            segments.append((String(rest), false))
        }
        return segments
    }

    /// "Today", "Yesterday", or the local date ("Sat 12 Dec") heading a day of events.
    public static func dayTitle(of date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let formatter = cachedFormatter(template: "EEEdMMM", calendar: calendar, locale: locale)
        return formatter.string(from: date)
    }

    /// The time of an event to the second ("09:40:51"), in the locale's hour style.
    public static func time(of date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = cachedFormatter(template: "jjmmss", calendar: calendar, locale: locale)
        return formatter.string(from: date)
    }

    /// A clock time without seconds ("09:48"), for hints.
    public static func shortTime(of date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = cachedFormatter(template: "jjmm", calendar: calendar, locale: locale)
        return formatter.string(from: date)
    }

    /// The exact time of the details: "14 Dec 2026 at 09:40:33 · UTC+01:00".
    public static func exactTime(of date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = cachedFormatter(template: "dMMMyyyy", calendar: calendar, locale: locale)
        return "\(formatter.string(from: date)) at \(time(of: date, calendar: calendar, locale: locale)) · \(utcOffset(at: date, timeZone: calendar.timeZone))"
    }

    /// The UTC offset of a time zone at a date: "UTC+01:00".
    public static func utcOffset(at date: Date, timeZone: TimeZone) -> String {
        let seconds = timeZone.secondsFromGMT(for: date)
        let sign = seconds < 0 ? "-" : "+"
        let minutes = abs(seconds) / 60
        return String(format: "UTC%@%02d:%02d", sign, minutes / 60, minutes % 60)
    }

    /// The original line with its local date and time, as Copy and the export write it:
    /// "2026-12-14 09:40:33  INBOX failed: …".
    public static func stampedLine(_ line: String, at date: Date, timeZone: TimeZone = .current) -> String {
        "\(stamp(date, timeZone: timeZone))  \(line)"
    }

    /// "2026-12-14 09:40:33" in the time zone.
    public static func stamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = cachedFormatter(key: "stamp|\(timeZone.identifier)") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter
        }
        return formatter.string(from: date)
    }

    /// Shared date formatters by template, calendar, time zone and locale: creating a
    /// `DateFormatter` per row made the log slow to draw.
    private nonisolated(unsafe) static var formatters: [String: DateFormatter] = [:]
    /// Guards `formatters`.
    private static let formattersLock = NSLock()

    /// The shared formatter for a localized template in the calendar's time zone and the locale.
    private static func cachedFormatter(template: String, calendar: Calendar, locale: Locale) -> DateFormatter {
        let key = "\(template)|\(calendar.identifier)|\(calendar.timeZone.identifier)|\(locale.identifier)"
        return cachedFormatter(key: key) {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter
        }
    }

    /// The formatter stored under the key, made once with `make`.
    private static func cachedFormatter(key: String, make: () -> DateFormatter) -> DateFormatter {
        formattersLock.lock()
        defer { formattersLock.unlock() }
        if let formatter = formatters[key] {
            return formatter
        }
        let formatter = make()
        formatters[key] = formatter
        return formatter
    }

    /// "1 warning in the last hour", "2 warnings in the last hour"; nil at zero.
    public static func warningSubtitle(count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: "1 warning in the last hour"
        default: "\(count) warnings in the last hour"
        }
    }

    /// The one-line hint shown under an event.
    public static func hintLine(_ hint: ActivityHint) -> String {
        switch hint {
        case .noRelayAnswered: "Direct chats still work."
        case .retriesPaused: "Retries paused briefly."
        case .blockedByHub: "This hub has blocked this network for a while. Other servers still work."
        }
    }

    /// The explanation of Learn more. Retry times are only quoted when the engine recorded
    /// them.
    ///
    /// - Parameters:
    ///   - hint: The hint.
    ///   - serverName: The server of a pause, when known.
    ///   - count: How many short connections the server closed.
    ///   - retryAt: When the engine said it would try again.
    ///   - otherServers: Whether other servers are saved.
    public static func explanation(
        _ hint: ActivityHint,
        serverName: String?,
        count: Int?,
        retryAt: Date?,
        otherServers: Bool,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let retry = retryAt.map { shortTime(of: $0, calendar: calendar, locale: locale) }
        switch hint {
        case .noRelayAnswered:
            var text = "The app couldn’t check for messages stored while you were away. You can still chat directly with reachable contacts."
            if let retry {
                text += " The next check was scheduled for \(retry)."
            }
            return text
        case .retriesPaused:
            let server = serverName ?? "The server"
            let times = count.map { $0 > 1 ? "\($0) connections" : "a connection" } ?? "several connections"
            var text = "\(server) closed \(times) in quick succession. MagHop slowed down retries to avoid overloading the server."
            if let retry {
                text += " The next attempt was scheduled for \(retry)."
            }
            if otherServers {
                text += " Other servers can still connect."
            }
            return text
        case .blockedByHub:
            let server = serverName ?? "The hub"
            var text = "\(server) stopped accepting connections from this network, after too many short connections from it"
                + " (from this device or others on the same network). MagHop leaves it alone until the block ends."
            if let retry {
                text += " It tries again at \(retry)."
            }
            text += " Other servers still work."
            return text
        }
    }

    /// The VoiceOver label of a row: "09:40:51, Connection, Warning, Server closed 3
    /// connections quickly".
    public static func accessibilityLabel(of event: ActivityEvent, context: ActivityContext, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var parts = [time(of: event.date, calendar: calendar, locale: locale), event.category.title]
        if event.severity != .info {
            parts.append(event.severity.title)
        }
        parts.append(spokenSummary(of: event, context: context))
        return parts.joined(separator: ", ")
    }

    /// Events grouped by local day, newest day first, newest event first within a day.
    public static func days(of events: [ActivityEvent], calendar: Calendar = .current) -> [(day: Date, events: [ActivityEvent])] {
        var days: [(day: Date, events: [ActivityEvent])] = []
        for event in events.sorted(by: newestFirst) {
            let day = calendar.startOfDay(for: event.date)
            if let last = days.last, last.day == day {
                days[days.count - 1].events.append(event)
            } else {
                days.append((day, [event]))
            }
        }
        return days
    }

    /// Newest first; equal times by capture sequence, the latest first.
    public static func newestFirst(_ lhs: ActivityEvent, _ rhs: ActivityEvent) -> Bool {
        lhs.date == rhs.date ? lhs.id > rhs.id : lhs.date > rhs.date
    }
}
