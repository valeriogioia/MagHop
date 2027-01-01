// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The status under a contact's name in the conversation title and in contact details
/// (`mvp-contact-links-*` and `mvp-contact-activity-*` boards): Connected while a direct link is
/// open, otherwise how long ago the contact was last heard.
///
/// The tiers use elapsed time, so they cross local midnight and daylight-saving changes without
/// jumping: under 2 hours "Active"; from exactly 2 hours "Heard recently"; from exactly 24 hours
/// "Last heard N days ago" (whole elapsed days); from exactly 7 days "Last heard Nov 29" (with
/// the year for an earlier calendar year); with no observation "Not heard yet".
public enum ContactActivity: Equatable, Sendable {
    /// An established direct link to the contact is open.
    case connected
    /// Heard less than 2 hours ago.
    case active
    /// Heard at least 2 and less than 24 hours ago.
    case heardRecently
    /// Heard at least 1 and less than 7 whole elapsed days ago.
    case daysAgo(Int)
    /// Heard at least 7 days ago, at `Date`.
    case onDate(Date)
    /// Never heard.
    case notHeard

    /// Two hours: the end of Active.
    public static let activeInterval: TimeInterval = 2 * 3600
    /// One day: the end of Heard recently, and the unit of the day tier.
    public static let day: TimeInterval = 24 * 3600
    /// Seven days: the start of the date tier.
    public static let dateTierInterval: TimeInterval = 7 * 24 * 3600

    /// The tier of a contact.
    ///
    /// - Parameters:
    ///   - isLinkOpen: Whether an established direct link to the contact is open.
    ///   - lastHeard: The newest attributable observation of the contact, if any.
    ///   - now: The current time. An observation in the future (clock changes) reads Active.
    public init(isLinkOpen: Bool, lastHeard: Date?, now: Date) {
        if isLinkOpen {
            self = .connected
            return
        }
        guard let lastHeard else {
            self = .notHeard
            return
        }
        let elapsed = max(0, now.timeIntervalSince(lastHeard))
        if elapsed < Self.activeInterval {
            self = .active
        } else if elapsed < Self.day {
            self = .heardRecently
        } else if elapsed < Self.dateTierInterval {
            self = .daysAgo(Int((elapsed / Self.day).rounded(.down)))
        } else {
            self = .onDate(lastHeard)
        }
    }

    /// The subtitle: "Connected", "Active", "Heard recently", "Last heard 3 days ago",
    /// "Last heard Nov 29" (or "Last heard Nov 29, 2025" for an earlier year), "Not heard yet".
    ///
    /// - Parameters:
    ///   - now: The current time, for the year of the date tier.
    ///   - calendar: The calendar and time zone of the date.
    ///   - locale: The locale of the date.
    public func text(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch self {
        case .connected: return "Connected"
        case .active: return "Active"
        case .heardRecently: return "Heard recently"
        case .daysAgo(let days): return days == 1 ? "Last heard 1 day ago" : "Last heard \(days) days ago"
        case .onDate(let date):
            var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
            if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
                style = style.year()
            }
            return "Last heard \(date.formatted(style))"
        case .notHeard: return "Not heard yet"
        }
    }

    /// When the tier of `lastHeard` changes next after `now`, so the screens refresh then and not
    /// on a timer; nil when it cannot change by itself (no observation, or the date tier).
    public static func nextBoundary(lastHeard: Date?, now: Date) -> Date? {
        guard let lastHeard else { return nil }
        let elapsed = now.timeIntervalSince(lastHeard)
        let boundary: TimeInterval
        if elapsed < activeInterval {
            boundary = activeInterval
        } else if elapsed < dateTierInterval {
            boundary = ((elapsed / day).rounded(.down) + 1) * day
        } else {
            return nil
        }
        return lastHeard.addingTimeInterval(boundary)
    }

    /// The VoiceOver value: "direct link open" while connected, else the subtitle.
    public func accessibilityText(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        self == .connected ? "direct link open" : text(now: now, calendar: calendar, locale: locale)
    }
}

/// Which observations of a contact count as network activity.
public enum ContactEvidence {
    /// The newest local observation of a received message that proves the contact was active:
    /// a message with a valid signature. A message received directly counts at its receive time;
    /// one collected from a relay counts at the time the sender put in it, never later than its
    /// download, so a delayed download does not make the sender newly active. Outgoing messages,
    /// unverified or invalid signatures, and messages without a receive time do not count.
    public static func lastInbound(in messages: [StoredMessage]) -> Date? {
        var newest: Date?
        for message in messages where message.direction == .inbound && message.signature == .valid {
            guard let observed = observation(of: message) else { continue }
            if newest.map({ observed > $0 }) ?? true {
                newest = observed
            }
        }
        return newest
    }

    /// The time a valid received message proves the sender was active; see `lastInbound(in:)`.
    static func observation(of message: StoredMessage) -> Date? {
        guard let received = message.receivedAt ?? (message.usesReceiveTime == true ? message.date : nil) else {
            return nil
        }
        guard message.route == .propagated else { return received }
        guard message.usesReceiveTime != true, let sent = message.senderDate else { return nil }
        return min(sent, received)
    }

    /// The newest of an announce time and an inbound-message observation.
    public static func lastHeard(announce: Date?, inbound: Date?) -> Date? {
        switch (announce, inbound) {
        case let (left?, right?): return max(left, right)
        case let (left?, nil): return left
        case let (nil, right?): return right
        case (nil, nil): return nil
        }
    }
}

/// The Network activity and Delivery path sections of contact details (`mvp-contact-links-*`,
/// fifth screen, and `mvp-contact-routes-*`).
public enum ContactNetworkText {
    /// The Last heard row: an exact local date and time, or "Not heard yet".
    public static func lastHeard(_ date: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "Not heard yet" }
        return exact(date, calendar: calendar, locale: locale)
    }

    /// The Last announce row: an exact local date and time with the hops the announce came
    /// over, for example "Dec 8, 2026, 6:41 AM · 1 hop", or "None recorded".
    public static func lastAnnounce(_ date: Date?, hops: Int?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "None recorded" }
        let time = exact(date, calendar: calendar, locale: locale)
        guard let hops else { return time }
        return "\(time) · \(ContactFormatting.hops(hops))"
    }

    /// The Last announce row of the iPad contact pane (`.ins-data` on the iPad boards): the
    /// time for an announce of today, "Yesterday", or the day ("Dec 8", with the year for an
    /// earlier year); "None recorded" when none was heard. The exact value stays available to
    /// VoiceOver through `lastAnnounce(_:hops:calendar:locale:)`.
    public static func compactAnnounce(_ date: Date?, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return "None recorded" }
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return date.formatted(style)
    }

    /// A date and time in the user's locale, for example "Dec 8, 2026, 9:41 AM".
    static func exact(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }
}

/// The Delivery path row of contact details: the cached path, read without network traffic,
/// and the open direct link.
///
/// While a direct link is open the row says "Direct link open", like Connected under the name,
/// and never "No known path": a link can outlive its path entry (opened over a path of an
/// earlier connection or over the announced route), and messages go over it.
public struct DeliveryPathPresentation: Equatable, Sendable {
    /// The row's title: "Direct link open", "Direct path known", "No known path", or "Current
    /// path" when unknown.
    public let title: String
    /// The row's value: the hop count, the relay sentence, or "Unknown"; nil when a known path
    /// or an open link has no hop count.
    public let detail: String?
    /// The short value of the iPad contact pane's Delivery path row: the hop count ("2 hops"),
    /// "Direct link" or "Known" without one, "No known path", or "Unknown".
    public let compactValue: String

    /// The title while a direct link is open.
    public static let linkOpen = "Direct link open"
    /// The sentence when no path is cached and a relay is selected.
    public static let relayFallback = "If direct delivery fails, a relay may be used."
    /// The sentence when no path is cached and no relay is eligible.
    public static let noRelay = "No relay available. Sending can still look for a direct path."
    /// The sentence when no path is cached and relay selection is Off.
    public static let directOnly = "Sending can still look for a direct path."

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - lookup: What the path table says; nil while it was not read yet.
    ///   - relayAvailable: Whether a relay is selected for offline delivery.
    ///   - usesRelays: Whether relay selection is not Off.
    ///   - isLinkOpen: Whether a direct link to the contact is open now (the state behind
    ///     Connected). It wins over the lookup, which is read less often: a lookup that still
    ///     names a link that closed since reads as no known path.
    public init(lookup: DeliveryPathLookup?, relayAvailable: Bool, usesRelays: Bool = true, isLinkOpen: Bool = false) {
        if isLinkOpen {
            title = Self.linkOpen
            switch lookup {
            case .known(let hops)?, .directLink(let hops)?: detail = hops.map { ContactFormatting.hops($0) }
            case .noPath?, .unavailable?, nil: detail = nil
            }
            compactValue = detail ?? "Direct link"
            return
        }
        switch lookup {
        case .known(let hops)?:
            title = "Direct path known"
            detail = hops.map { ContactFormatting.hops($0) }
            compactValue = detail ?? "Known"
        case .noPath?, .directLink?:
            title = "No known path"
            detail = !usesRelays ? Self.directOnly : relayAvailable ? Self.relayFallback : Self.noRelay
            compactValue = title
        case .unavailable?, nil:
            title = "Current path"
            detail = "Unknown"
            compactValue = "Unknown"
        }
    }
}

/// The Route row of Message info for one of our messages: the route recorded for that message,
/// never recalculated from the contact's current link or path.
public enum OutboundRouteText {
    /// "Direct link", "Direct", or "Offline delivery" once the message was sent, delivered, or
    /// stored on a relay; "Pending" while an attempt is in progress without a recorded route;
    /// "Not recorded" otherwise (messages of earlier versions, failed or stopped messages). A message
    /// that is held for one way names it: "Waiting for server", or our radio, also once only that tried it
    /// for 24 hours.
    ///
    /// - Parameters:
    ///   - message: The outbound message.
    ///   - attempt: What the engine does next for it, when it said so.
    ///   - radioWait: What a text waits for when our radio cannot bring it further now.
    ///   - radioName: The name of our radio.
    public static func text(
        for message: StoredMessage, attempt: OutboundAttemptState? = nil, radioWait: RadioTextWait? = nil, radioName: String? = nil
    ) -> String {
        let state = message.delivery ?? .queued
        let radio = radioName.map { "Radio · \($0)" } ?? "Radio"
        // Where more than one way is left, or none, no way is named.
        if let radioWait { return radioWait.isByRadio ? radio : "Pending" }
        switch attempt {
        case .waitingForServer? where state.isInProgress: return "Waiting for server"
        case .waitingForAirtime? where state.isInProgress, .waitingForContact? where state.isInProgress: return radio
        default: break
        }
        if state == .failed(reason: MessengerStore.radioExpiry) { return radio }
        switch state {
        case .storedForDelivery:
            return MessageInfo.routeText(.propagated)
        case .sent, .delivered:
            if let route = message.route {
                return MessageInfo.routeText(route)
            }
            return state.isInProgress ? "Pending" : MessageInfo.routeText(nil)
        default:
            return state.isInProgress ? "Pending" : MessageInfo.routeText(nil)
        }
    }
}
