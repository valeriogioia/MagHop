// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What the Message info screen shows for a received message (`mvp-offline-details-*` board):
/// when the sender sent it, when this device received it, its route and its signature.
///
/// Times read "Today at 08:46" or "Yesterday at 23:50" when both fall on the same local day; when
/// the two times fall on different days both show their local date, for example
/// "10 Dec 2026 at 23:50" and "11 Dec 2026 at 00:05", so the day boundary is never hidden.
public struct MessageInfo: Equatable, Sendable {
    /// The value of the Sent row, or nil when the sender's time was unusable.
    public let sent: String?
    /// The value of the "Received on this device" row, or nil when it is unknown (messages
    /// stored by earlier versions).
    public let received: String?
    /// The value of the Route row, for example "Offline delivery".
    public let route: String
    /// The value of the Signature row, for example "Valid signature" or "Couldn’t verify".
    public let signature: String
    /// The explanation under the rows for a signature that is not verified yet or can no
    /// longer be verified; nil otherwise.
    public let signatureHint: String?

    /// The text of the Sent row when the sender's time was unusable.
    public static let unusableSentTime = "Unknown. The time in the message was not usable."

    /// Creates the information of a message.
    ///
    /// - Parameters:
    ///   - message: The received message.
    ///   - now: The current time, for "Today" and "Yesterday".
    ///   - calendar: The calendar and time zone of the displayed times.
    ///   - locale: The locale of the displayed times.
    public init(message: StoredMessage, now: Date, calendar: Calendar = .current, locale: Locale = .current) {
        let sentDate: Date? = message.usesReceiveTime == true ? nil : (message.senderDate ?? message.date)
        let receivedDate = message.receivedAt ?? (message.usesReceiveTime == true ? message.date : nil)
        let crossesDays: Bool
        if let sentDate, let receivedDate {
            crossesDays = !calendar.isDate(sentDate, inSameDayAs: receivedDate)
        } else {
            crossesDays = false
        }
        sent = sentDate.map { Self.describe($0, now: now, explicitDate: crossesDays, calendar: calendar, locale: locale) }
        received = receivedDate.map { Self.describe($0, now: now, explicitDate: crossesDays, calendar: calendar, locale: locale) }
        route = Self.routeText(message.route)
        let notice = SignatureNotice(message)
        signature = notice.infoValue ?? Self.signatureText(message.signature)
        signatureHint = notice.infoHint
    }

    /// "Today at 08:46", "Yesterday at 23:50", or "10 Dec 2026 at 23:50" (always the date when
    /// `explicitDate` is true or the day is older than yesterday).
    public static func describe(_ date: Date, now: Date, explicitDate: Bool, calendar: Calendar, locale: Locale) -> String {
        let time = date.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        )
        if !explicitDate {
            if calendar.isDate(date, inSameDayAs: now) {
                return "Today at \(time)"
            }
            if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
                return "Yesterday at \(time)"
            }
        }
        let day = date.formatted(
            Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated).year()
        )
        return "\(day) at \(time)"
    }

    /// "Today at 14:06", "Tomorrow at 14:06", "Yesterday at 23:50", or "10 Dec 2026 at 23:50"
    /// for other days.
    public static func describeRelative(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            let time = date.formatted(
                Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            )
            return "Tomorrow at \(time)"
        }
        return describe(date, now: now, explicitDate: false, calendar: calendar, locale: locale)
    }

    /// The Route row: "Offline delivery", "Direct link", "Direct", or "Not recorded".
    public static func routeText(_ route: DeliveryRoute?) -> String {
        switch route {
        case .propagated?: return "Offline delivery"
        case .direct?: return "Direct link"
        case .opportunistic?: return "Direct"
        case nil: return "Not recorded"
        }
    }

    /// The Signature row: "Valid signature", "Invalid signature", "Not verified yet", or
    /// "Not recorded".
    public static func signatureText(_ signature: SignatureState?) -> String {
        switch signature {
        case .valid?: return "Valid signature"
        case .invalid?: return "Invalid signature"
        case .unknownSender?: return "Not verified yet"
        case nil: return "Not recorded"
        }
    }

    /// The time label under a received message: its time, prefixed with "Received" when the
    /// sender's time was unusable and the receive time is shown instead.
    public static func timeLabel(for message: StoredMessage, time: String) -> String {
        message.usesReceiveTime == true ? "Received \(time)" : time
    }
}

/// What the Offline delivery row of the connection screen shows (`mvp-offline-details-*`).
public struct RelayStatusPresentation: Equatable, Sendable {
    /// The row's title: "Via North Ridge", "Via an automatic relay", or "Not available".
    public let title: String
    /// The row's explanation.
    public let detail: String
    /// Whether a relay is selected.
    public let isAvailable: Bool

    /// Creates the row for the selected relay and the connection state.
    ///
    /// - Parameters:
    ///   - relay: The relay the engine selected, or nil when none is eligible.
    ///   - isConnected: Whether the app is connected to its server; relays are only known then.
    public init(relay: RelaySelection?, isConnected: Bool) {
        guard isConnected else {
            title = "Not available"
            detail = "Connect to check for a relay."
            isAvailable = false
            return
        }
        guard let relay else {
            title = "Not available"
            detail = "Direct messaging is still available."
            isAvailable = false
            return
        }
        let name = relay.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = name.isEmpty ? "Via an automatic relay" : "Via \(name)"
        detail = "Relay selected automatically."
        isAvailable = true
    }
}
