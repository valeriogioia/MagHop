// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the time of a known path means (RM-082): when it was created, when a proven delivery
/// renewed it, or either of them.
public enum PathTimestampKind: Equatable, Sendable {
    /// The announce or path response that created the path arrived then ("Learned").
    case learned
    /// A proven delivery renewed the path then ("Last confirmed").
    case confirmed
    /// The path was learned or renewed then; which one is not known ("Last updated").
    case updated
}

/// An unexpired path to a contact on the current session of its interface, as the engine's
/// path table records it. Nothing here is inferred from an announce of the contact.
public struct KnownDeliveryPath: Equatable, Sendable {
    /// The hop count of the path entry, the destination included; nil when unavailable. Zero
    /// is a known value.
    public var hops: Int?
    /// The server whose connection heard the path, or nil for an interface without a server
    /// (a local network). The server adds no hop.
    public var server: ServerEndpoint?
    /// The transport id of the next hop (16 bytes), when the destination is behind at least one
    /// transport node and the path entry names it; nil otherwise.
    public var nextHop: Data?
    /// The name announced by a destination of the same identity as the next hop, if any.
    public var nextHopName: String?
    /// Whether the server's signed presentation proved it is the next hop itself.
    public var serverIsNextHop: Bool
    /// When the path was learned or renewed (see `timestampKind`).
    public var timestamp: Date
    /// What `timestamp` means.
    public var timestampKind: PathTimestampKind
    /// When the path stops being used.
    public var expires: Date

    /// Creates a known path.
    public init(
        hops: Int?, server: ServerEndpoint?, nextHop: Data? = nil, nextHopName: String? = nil, serverIsNextHop: Bool = false,
        timestamp: Date, timestampKind: PathTimestampKind = .learned, expires: Date
    ) {
        self.hops = hops
        self.server = server
        self.nextHop = nextHop
        self.nextHopName = nextHopName
        self.serverIsNextHop = serverIsNextHop
        self.timestamp = timestamp
        self.timestampKind = timestampKind
        self.expires = expires
    }
}

/// The current delivery path to a contact, read from the engine without any network traffic.
public enum DeliveryPathState: Equatable, Sendable {
    /// An unexpired path learned on the current session of its interface.
    case known(KnownDeliveryPath)
    /// The path table still holds the path, and it expired at `at`; `server` is the server it
    /// was heard through, if any.
    case expired(at: Date, server: ServerEndpoint?)
    /// No current path: a confirmed cache miss, or a path left from an earlier session.
    case noPath
    /// No interface is connected: this device cannot look for a path now.
    case notConnected
    /// The path table could not be read: the engine does not report paths, or is not running.
    case unavailable
}

/// What the Delivery path screen shows about the network: the path and the open contact link.
public struct DeliveryPathReport: Equatable, Sendable {
    /// The current path.
    public var path: DeliveryPathState
    /// The round-trip time measured on the established direct link to the contact, while one is
    /// open and measured; nil otherwise.
    public var linkRoundTrip: TimeInterval?
    /// While an established direct link to the contact is open: the hops it was opened over,
    /// or `.some(nil)` when unknown. nil when no link is open. The link can be open while the
    /// path table holds no current path (see `DeliveryPathLookup.directLink`).
    public var linkHops: Int??

    /// Creates a report.
    public init(path: DeliveryPathState, linkRoundTrip: TimeInterval? = nil, linkHops: Int?? = nil) {
        self.path = path
        self.linkRoundTrip = linkRoundTrip
        self.linkHops = linkHops
    }

    /// The report of an engine that cannot read its path table.
    public static let unavailable = DeliveryPathReport(path: .unavailable)
}

/// How the engine took a manual Find a new path.
public enum PathLookupStart: Equatable, Sendable {
    /// A path request was queued at `at`; another may be sent from `eligibleAt`.
    case sent(at: Date, eligibleAt: Date)
    /// A path request for the destination is already in flight since `since` (sent by the engine
    /// itself or by an earlier lookup): the lookup waits for it, and another request may be sent
    /// from `eligibleAt`.
    case pending(since: Date, eligibleAt: Date)
    /// No interface is connected: nothing was sent.
    case notConnected
    /// The engine cannot look up paths, is not running, or refused the destination.
    case unavailable
}

/// An engine that reports the full delivery path to a contact and takes manual path lookups
/// (RM-082).
///
/// Optional on top of `MessengerEngine`. `deliveryPathReport(to:)` reads the engine's tables
/// only. `lookUpPath(for:)` is the only call that sends something, and only through the
/// engine's own path request gate and pacing.
public protocol DeliveryPathInspecting: MessengerEngine {
    /// The current path to `destination` and the round-trip time of an open contact link.
    func deliveryPathReport(to destination: Data) async -> DeliveryPathReport

    /// Asks the network once for a fresh path to `destination`, unless a request for it is
    /// already in flight within the path request gate.
    func lookUpPath(for destination: Data) async -> PathLookupStart
}

/// The diagram of a known path (`mvp-path-hops-*`): the steps from this device to the contact,
/// the sentence VoiceOver reads for it, and the note under it.
///
/// The server describes the interface and adds no hop. With N hops and a known next hop, the
/// next hop and the contact account for two hops and the other N − 2 are one dashed gap. No
/// intermediate node is ever invented, and the server and the next hop are combined only when
/// the server proved its identity.
public struct DeliveryPathRoute: Equatable, Sendable {
    /// One step of the route.
    public struct Step: Equatable, Sendable {
        /// What the step stands for.
        public enum Kind: Equatable, Sendable {
            /// This device.
            case device
            /// The server of the interface (possibly also the next hop).
            case server
            /// The next transport node.
            case transport
            /// Steps that are only counted.
            case gap
            /// The contact.
            case contact
        }

        /// What the step stands for.
        public var kind: Kind
        /// The name, the short hash, "+1 more hop", or the contact's name.
        public var title: String
        /// The short hash under a named node; nil otherwise.
        public var detail: String?
        /// "Your server", "Next hop", "Server · Next hop", "Unknown", "Local network"; nil for the
        /// contact.
        public var role: String?
        /// Whether the title is a hash, shown in a monospaced font.
        public var titleIsHash: Bool
    }

    /// "3 hops", "0 hops", or "Hop count unavailable".
    public let countText: String
    /// The steps, from this device to the contact.
    public let steps: [Step]
    /// The route as one sentence, for VoiceOver.
    public let sentence: String
    /// The explanation under the diagram.
    public let note: String

    /// The note when the route has a dashed gap.
    public static let gapNote = "Reticulum shares only the next hop and count."

    /// Builds the route of a known path.
    ///
    /// - Parameters:
    ///   - path: The path entry.
    ///   - contactName: The contact's name as the screens show it.
    ///   - serverName: The name of the path's server, when it has one.
    public init(path: KnownDeliveryPath, contactName: String, serverName: String?) {
        let hops = path.hops
        countText = Self.countText(hops)
        let isLocal = path.server == nil
        let nextHop = path.nextHop.flatMap { $0.isEmpty ? nil : $0 }
        let hasTransport = (hops ?? 0) > 1
        let merged = hasTransport && !isLocal && path.serverIsNextHop && nextHop != nil
        var steps: [Step] = []
        var spoken: [String] = []

        steps.append(Step(kind: .device, title: "You", detail: nil, role: isLocal ? "Local network" : nil, titleIsHash: false))
        let serverTitle = serverName ?? "Your server"
        if isLocal {
            spoken.append("You over the local network")
        } else if merged, let nextHop {
            let hash = Self.shortHash(nextHop)
            steps.append(Step(kind: .server, title: serverTitle, detail: hash, role: "Server · Next hop", titleIsHash: false))
            spoken.append("You via your server \(serverTitle), also the next hop, \(Self.spokenHash(nextHop))")
        } else {
            steps.append(Step(kind: .server, title: serverTitle, detail: nil, role: "Your server", titleIsHash: false))
            spoken.append("You via your server \(serverTitle)")
        }
        var hidden = 0
        if hasTransport, let nextHop, let hops {
            if !merged {
                let hash = Self.shortHash(nextHop)
                if let name = path.nextHopName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    steps.append(Step(kind: .transport, title: name, detail: hash, role: "Next hop", titleIsHash: false))
                    spoken.append("next hop \(name), \(Self.spokenHash(nextHop))")
                } else {
                    steps.append(Step(kind: .transport, title: hash, detail: nil, role: "Next hop", titleIsHash: true))
                    spoken.append("next hop \(Self.spokenHash(nextHop))")
                }
            }
            hidden = hops - 2
        }
        if hidden > 0 {
            let more = hidden == 1 ? "1 more hop" : "\(hidden) more hops"
            steps.append(Step(kind: .gap, title: "+\(more)", detail: nil, role: "Unknown", titleIsHash: false))
            spoken.append("\(more) without node details")
        }
        steps.append(Step(kind: .contact, title: contactName, detail: nil, role: nil, titleIsHash: false))
        spoken.append(contactName)
        self.steps = steps
        sentence = "\(countText). \(spoken.joined(separator: ", then "))."
        if hidden > 0 {
            note = Self.gapNote
        } else if isLocal {
            note = "This device can reach the contact on the local network."
        } else if hops == nil {
            note = "The network did not provide a hop count."
        } else if hops == 1 {
            note = "The contact is the next hop. The server is your connection to the network."
        } else {
            note = "The count includes the contact."
        }
    }

    /// "3 hops", "1 hop", "0 hops", or "Hop count unavailable".
    public static func countText(_ hops: Int?) -> String {
        guard let hops, hops >= 0 else { return "Hop count unavailable" }
        return hops == 1 ? "1 hop" : "\(hops) hops"
    }

    /// The first and last four hexadecimal digits, for example `a3f9…12c0`.
    public static func shortHash(_ hash: Data) -> String {
        let hex = hash.hex
        guard hex.count > 8 else { return hex }
        return "\(hex.prefix(4))…\(hex.suffix(4))"
    }

    /// The short hash as VoiceOver reads it, digit by digit: "a 3 f 9, ending in 1 2 c 0".
    public static func spokenHash(_ hash: Data) -> String {
        let hex = hash.hex
        let spell: (Substring) -> String = { $0.map(String.init).joined(separator: " ") }
        guard hex.count > 8 else { return spell(Substring(hex)) }
        return "\(spell(hex.prefix(4))), ending in \(spell(hex.suffix(4)))"
    }
}

/// The facts under the route: the timestamp row, the expiry, and the direct link.
public enum DeliveryPathText {
    /// "Learned", "Last confirmed", or "Last updated".
    public static func timestampLabel(_ kind: PathTimestampKind) -> String {
        switch kind {
        case .learned: return "Learned"
        case .confirmed: return "Last confirmed"
        case .updated: return "Last updated"
        }
    }

    /// "Today at 09:37", "Yesterday at 23:50", or "8 Dec 2026 at 09:37".
    public static func time(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        MessageInfo.describe(date, now: now, explicitDate: false, calendar: calendar, locale: locale)
    }

    /// The time of a recent delivery: "09:32" today, else with the day, "Dec 8, 09:32".
    public static func deliveryTime(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        guard !calendar.isDate(date, inSameDayAs: now) else { return time }
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        return "\(date.formatted(style)), \(time)"
    }

    /// "In 6 days", "In 5 h", "In 12 min", "In less than a minute", or "Expired" once past.
    public static func expiry(_ date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        guard seconds > 0 else { return "Expired" }
        if seconds < 60 { return "In less than a minute" }
        if seconds < 3600 { return "In \(Int(seconds / 60)) min" }
        if seconds < 86_400 { return "In \(Int(seconds / 3600)) h" }
        let days = Int(seconds / 86_400)
        return days == 1 ? "In 1 day" : "In \(days) days"
    }

    /// The exact expiry for VoiceOver, for example "Expires Dec 17, 2026 at 9:37 AM".
    public static func exactExpiry(_ date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        "Expires " + date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    /// The card of the Delivery path screen while a direct link is open but no current path
    /// is cached: it never says "No known path" next to Connected.
    public static let linkOpenTitle = "Direct link open"
    /// The sentence of that card.
    public static let linkOpenMessage = "Messages go over the open link. No current path is cached for this contact."

    /// The hops an open link was opened over, for example "2 hops", or "Unknown".
    public static func linkHops(_ hops: Int?) -> String {
        hops.map { ContactFormatting.hops($0) } ?? "Unknown"
    }

    /// The Direct link row: "Open · 240 ms round trip", "Open", or "Closed".
    public static func directLink(isOpen: Bool, roundTrip: TimeInterval?) -> String {
        guard isOpen else { return "Closed" }
        guard let roundTrip, roundTrip.isFinite, roundTrip >= 0 else { return "Open" }
        return "Open · \(Int((roundTrip * 1000).rounded())) ms round trip"
    }
}

/// One row of Recent deliveries: how one of our messages left, as recorded when it did. The
/// message content is never shown.
public struct RecentDelivery: Equatable, Identifiable, Sendable {
    /// The recorded method.
    public enum Method: Equatable, Sendable {
        /// One packet sent straight to the contact (opportunistic).
        case direct
        /// Over a direct link.
        case directLink
        /// Accepted by the relay at this full propagation address.
        case storedOnRelay(Data)
        /// Sent, without a recorded method (messages of earlier versions).
        case notRecorded
    }

    /// The message id.
    public var id: UUID
    /// The recorded method.
    public var method: Method
    /// The time of the delivery: when the relay accepted it, or the latest transmission.
    public var date: Date

    /// "Direct", "Direct link", "Stored on relay", or "Not recorded".
    public var title: String {
        switch method {
        case .direct: return "Direct"
        case .directLink: return "Direct link"
        case .storedOnRelay: return "Stored on relay"
        case .notRecorded: return "Not recorded"
        }
    }

    /// The most recent deliveries of our messages to a contact, newest first: messages sent,
    /// delivered, or stored on a relay. Messages still in progress, failed, or stopped are left
    /// out; a missing route reads Not recorded.
    ///
    /// - Parameters:
    ///   - messages: The conversation with the contact.
    ///   - limit: The most rows returned.
    public static func list(from messages: [StoredMessage], limit: Int = 3) -> [RecentDelivery] {
        var rows: [RecentDelivery] = []
        for message in messages where message.direction == .outbound {
            let method: Method
            let date: Date
            switch message.delivery {
            case .storedForDelivery(let at)?:
                guard let relay = message.storedOnRelay else {
                    method = .notRecorded
                    date = at
                    break
                }
                method = .storedOnRelay(relay)
                date = message.storedOnRelayAt ?? at
            case .sent(let at)?:
                method = Self.method(of: message)
                date = message.storedOnRelayAt ?? message.lastAttemptAt ?? at
            case .delivered?:
                method = Self.method(of: message)
                date = message.storedOnRelayAt ?? message.lastAttemptAt ?? message.date
            default:
                continue
            }
            rows.append(RecentDelivery(id: message.id, method: method, date: date))
        }
        return Array(rows.sorted { $0.date > $1.date }.prefix(max(0, limit)))
    }

    /// The recorded method of a message that left.
    private static func method(of message: StoredMessage) -> Method {
        switch message.route {
        case .opportunistic?: return .direct
        case .direct?: return .directLink
        case .propagated?: return message.storedOnRelay.map { .storedOnRelay($0) } ?? .notRecorded
        case nil: return .notRecorded
        }
    }
}
