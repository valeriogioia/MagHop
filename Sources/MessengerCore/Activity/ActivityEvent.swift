// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// One engine log line as the engine wrote it, with the time it was written. The engine hands
/// these to the activity log (`ActivityLog.handler`); they never contain message text or keys.
public struct ActivityCapture: Equatable, Sendable {
    /// When the line was written, by the engine clock.
    public var date: Date
    /// The line, without the time prefix of the debug log.
    public var line: String

    /// Creates a capture.
    public init(date: Date, line: String) {
        self.date = date
        self.line = line
    }
}

/// What an activity event is about, as the category filter of the activity log offers it.
public enum ActivityCategory: String, Codable, CaseIterable, Sendable {
    /// Server connections, retries and pauses.
    case connection
    /// Our announces and those heard from peers and relays.
    case announces
    /// Paths to peers.
    case paths
    /// Outgoing and incoming messages and their delivery.
    case messages
    /// Relays for offline delivery and the check for stored messages.
    case inbox
    /// Links to peers.
    case links
    /// The app moving between foreground and background, and background work.
    case background
    /// Engine failures that belong to no other category.
    case errors

    /// The name shown in the log, the filter menu and the details.
    public var title: String {
        switch self {
        case .connection: "Connection"
        case .announces: "Announces"
        case .paths: "Paths"
        case .messages: "Messages"
        case .inbox: "Inbox/relays"
        case .links: "Links"
        case .background: "Background"
        case .errors: "Errors"
        }
    }
}

/// How serious an activity event is.
public enum ActivitySeverity: String, Codable, CaseIterable, Sendable {
    /// Normal activity.
    case info
    /// Something went wrong and the app recovers on its own.
    case warning
    /// Something failed.
    case error

    /// The label shown next to the category; "Info" is only shown in the details.
    public var title: String {
        switch self {
        case .info: "Info"
        case .warning: "Warning"
        case .error: "Error"
        }
    }

    /// Whether Problems only includes the severity.
    public var isProblem: Bool {
        self != .info
    }
}

/// A short explanation the log shows under an event, with Learn more.
public enum ActivityHint: String, Codable, Sendable {
    /// No relay answered the check for stored messages: "Direct chats still work."
    case noRelayAnswered
    /// A server closed several connections quickly: "Retries paused briefly."
    case retriesPaused
    /// A hub blocks this network's address: "This hub has blocked this network for a while.
    /// Other servers still work."
    case blockedByHub
}

/// A value inside an event's original line that identifies a person, a relay or a network
/// address. Anonymized exports replace each one with a consistent placeholder.
public struct ActivitySensitiveValue: Codable, Hashable, Sendable {
    /// What the value is.
    public enum Kind: String, Codable, Sendable {
        /// A name a peer announced.
        case contactName
        /// A name a relay announced.
        case relayName
        /// A destination, identity, link or packet hash, in hexadecimal.
        case address
    }

    /// What the value is.
    public var kind: Kind
    /// The text as it appears in the line.
    public var value: String

    /// Creates a value.
    public init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }
}

/// One retained entry of the activity log.
///
/// The summary may hold the placeholders `{peer}`, `{relay}` and `{server}`, which the log
/// replaces with the current names of `destination`, `relay` and the server
/// (`ActivityPresentation.summary`).
public struct ActivityEvent: Codable, Equatable, Identifiable, Sendable {
    /// Capture sequence: increases with every recorded event, so equal times keep their order.
    public var id: UInt64
    /// When the event was captured.
    public var date: Date
    /// What the event is about.
    public var category: ActivityCategory
    /// How serious it is.
    public var severity: ActivitySeverity
    /// The sentence shown in the log, with placeholders.
    public var summary: String
    /// The complete, unmodified original line.
    public var line: String
    /// The saved server the event concerns, by its stable id.
    public var serverID: UUID?
    /// The server host, or host and port, named in the line.
    public var server: String?
    /// The peer's full LXMF delivery destination the event concerns.
    public var destination: Data?
    /// The relay's full `lxmf.propagation` destination the event concerns.
    public var relay: Data?
    /// The message the event concerns.
    public var messageID: UUID?
    /// Names and hashes in `line`, marked at capture. Nil for an entry written before the
    /// values were marked, whose line cannot be redacted safely.
    public var sensitive: [ActivitySensitiveValue]?
    /// The explanation shown under the event, if any.
    public var hint: ActivityHint?
    /// When the engine said it would try again, if the line recorded it.
    public var retryAt: Date?
    /// How many times something happened in a row (short sessions), if the line said it.
    public var count: Int?

    /// Creates an event.
    public init(
        id: UInt64,
        date: Date,
        category: ActivityCategory,
        severity: ActivitySeverity,
        summary: String,
        line: String,
        serverID: UUID? = nil,
        server: String? = nil,
        destination: Data? = nil,
        relay: Data? = nil,
        messageID: UUID? = nil,
        sensitive: [ActivitySensitiveValue]? = [],
        hint: ActivityHint? = nil,
        retryAt: Date? = nil,
        count: Int? = nil
    ) {
        self.id = id
        self.date = date
        self.category = category
        self.severity = severity
        self.summary = summary
        self.line = line
        self.serverID = serverID
        self.server = server
        self.destination = destination
        self.relay = relay
        self.messageID = messageID
        self.sensitive = sensitive
        self.hint = hint
        self.retryAt = retryAt
        self.count = count
    }
}
