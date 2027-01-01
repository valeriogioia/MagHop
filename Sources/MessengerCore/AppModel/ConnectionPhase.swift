// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The connection as the screens present it, derived from the engine's `ConnectionStatus` and
/// from what happened earlier in this run.
///
/// "First attempt failed" and "connection lost" are told apart by whether this run ever
/// connected to the current server; "local access off" by the local network denial that
/// Network.framework reports (`kDNSServiceErr_PolicyDenied`, -65570).
public enum ConnectionPhase: Equatable, Sendable {
    /// Not started, or disconnected by the user.
    case off
    /// The first attempt to connect is in progress.
    case connecting
    /// A public hub waits on purpose before it connects, at `until`, to protect the short
    /// sessions the hub tolerates from the user's address (`PublicHubDelay`); `reason` is
    /// `ConnectionStatus.publicHubDelayReason` or `publicHubSpacingReason`. Not a failure.
    case delayed(until: Date, reason: String)
    /// Connected and listening.
    case connected
    /// A working connection dropped; the engine retries at `retryAt` (nil while retrying now).
    case lost(retryAt: Date?, reason: String)
    /// The server was never reached in this run; the engine retries at `retryAt`.
    case unreachable(retryAt: Date?, reason: String)
    /// iOS blocks local network access for the app.
    case localNetworkDenied

    /// Classifies the engine's status.
    ///
    /// - Parameters:
    ///   - status: The latest status reported by the engine.
    ///   - hasConnected: Whether this run connected to the current server at least once.
    ///   - lastFailure: The reason of the latest failed or dropped connection since the last
    ///     successful one, kept while the engine tries again; nil when there was none.
    public static func classify(status: ConnectionStatus, hasConnected: Bool, lastFailure: String?) -> ConnectionPhase {
        switch status {
        case .disconnected:
            return .off
        case .connected:
            return .connected
        case .waitingToReconnect(let retryAt, let reason) where ConnectionStatus.isPublicHubDelayReason(reason):
            return .delayed(until: retryAt, reason: reason)
        case .waitingToReconnect(let retryAt, let reason):
            return failure(reason: reason, retryAt: retryAt, hasConnected: hasConnected)
        case .connecting:
            guard let lastFailure else { return .connecting }
            return failure(reason: lastFailure, retryAt: nil, hasConnected: hasConnected)
        }
    }

    /// The failure phase of a reason.
    private static func failure(reason: String, retryAt: Date?, hasConnected: Bool) -> ConnectionPhase {
        if isLocalNetworkDenial(reason) {
            return .localNetworkDenied
        }
        return hasConnected ? .lost(retryAt: retryAt, reason: reason) : .unreachable(retryAt: retryAt, reason: reason)
    }

    /// Whether an engine reason reports that iOS denied local network access: the
    /// `kDNSServiceErr_PolicyDenied` (-65570) error of Network.framework, by code or by name.
    public static func isLocalNetworkDenial(_ reason: String) -> Bool {
        let lowered = reason.lowercased()
        return lowered.contains("-65570") || lowered.contains("policydenied") || lowered.contains("policy denied")
            || lowered.contains("local network")
    }

    /// A short plain-language reason for a connection failure reported by the engine.
    public static func shortReason(_ reason: String) -> String {
        let lowered = reason.lowercased()
        if isLocalNetworkDenial(reason) {
            return "Local network access is off."
        }
        if lowered.contains("no data from the node") {
            return "The server stopped responding."
        }
        if lowered.contains("timed out") {
            return "The server did not respond."
        }
        if lowered.contains("host name not found") {
            return "The server name was not found."
        }
        if ConnectionStatus.isHubBlockedReason(reason) {
            return "Blocked by the hub."
        }
        if ConnectionStatus.isPausedReason(reason) {
            return "Paused to protect your network address."
        }
        if reason.hasPrefix(ConnectionStatus.publicHubsRefusedReason) {
            return "Public hubs are off in the simulator."
        }
        if ConnectionStatus.isPublicHubDelayReason(reason) {
            return reason
        }
        if ConnectionStatus.isRefusedReason(reason) {
            return "The server keeps closing the connection."
        }
        if lowered.contains("refused") {
            return "The server refused the connection."
        }
        if lowered.contains("closed the connection") {
            return "The server closed the connection."
        }
        if lowered.contains("unreachable") || lowered.contains("no route") || lowered.contains("network is down")
            || lowered.contains("dns lookup failed") {
            return "The server can't be reached."
        }
        return "The connection was interrupted."
    }

    /// "Blocked by the hub until 21:40": the status of a hub that blocks this network
    /// (`ConnectionStatus.hubBlockedReason`), with the local time the engine tries again.
    ///
    /// - Parameters:
    ///   - until: When the block ends and the engine tries again.
    ///   - timeZone: The time zone of the clock time.
    public static func hubBlockedText(until: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return "Blocked by the hub until \(formatter.string(from: until))"
    }

    /// "Paused until 21:40": the status of a server the engine pauses itself after short
    /// sessions (`ConnectionStatus.pausedReason`), with the local time it tries again.
    ///
    /// - Parameters:
    ///   - until: When the pause ends and the engine tries again.
    ///   - timeZone: The time zone of the clock time.
    public static func pausedText(until: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return "Paused until \(formatter.string(from: until))"
    }

    /// "Next attempt at 09:49.": when the engine tries again by itself, or "Retrying now…" while an
    /// attempt runs.
    ///
    /// - Parameters:
    ///   - retryAt: When the engine tries again; nil while it is trying now.
    ///   - timeZone: The time zone of the clock time.
    public static func nextAttemptText(at retryAt: Date?, timeZone: TimeZone = .current) -> String {
        guard let retryAt else { return retryCountdown(retryAt: nil, now: .distantPast) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return "Next attempt at \(formatter.string(from: retryAt))."
    }

    /// Whether the phase is a wait of the hub guard: a pause of the engine's own or a block by
    /// the hub, rather than a server that failed. Such a server shows when it resumes instead of
    /// "Server unreachable".
    public var isGuardWait: Bool {
        switch self {
        case .lost(_, let reason), .unreachable(_, let reason):
            return ConnectionStatus.isPausedReason(reason) || ConnectionStatus.isHubBlockedReason(reason)
        case .off, .connecting, .delayed, .connected, .localNetworkDenied:
            return false
        }
    }

    /// "Paused until HH:MM" or "Blocked by the hub until HH:MM" for a wait of the hub guard,
    /// "Connecting…" while the attempt past it runs; nil for other phases.
    private var guardWaitLabel: String? {
        switch self {
        case .lost(let retryAt, let reason), .unreachable(let retryAt, let reason):
            guard isGuardWait else { return nil }
            guard let retryAt else { return "Connecting…" }
            return ConnectionStatus.isHubBlockedReason(reason)
                ? Self.hubBlockedText(until: retryAt) : Self.pausedText(until: retryAt)
        case .off, .connecting, .delayed, .connected, .localNetworkDenied:
            return nil
        }
    }

    /// The notice of a server that was never reached in this run.
    public static let unreachableNotice =
        "The server did not respond. Check the address and port, and make sure the server is running."

    /// The notice of a server iOS blocks because local network access is off.
    #if os(macOS)
    public static let localNetworkNotice =
        "Allow Local Network for MagHop in System Settings → Privacy & Security to reach this server, or choose another server."
    #else
    public static let localNetworkNotice =
        "Allow Local Network in iOS Settings to reach this server, or choose another server."
    #endif

    /// The countdown to the next attempt: `Retrying in 8 s`, `Retrying in 4 min` from a
    /// minute on (rounded up), or `Retrying now…` when the attempt is due or running
    /// (`retryAt` is nil).
    ///
    /// - Parameters:
    ///   - retryAt: When the engine tries again; nil while it is trying now.
    ///   - now: The time the countdown is measured from.
    public static func retryCountdown(retryAt: Date?, now: Date) -> String {
        guard let retryAt else { return "Retrying now…" }
        let seconds = max(0, Int(retryAt.timeIntervalSince(now).rounded(.up)))
        if seconds >= 60 {
            return "Retrying in \((seconds + 59) / 60) min"
        }
        return seconds > 0 ? "Retrying in \(seconds) s" : "Retrying now…"
    }

    /// The short reason and the countdown of a dropped connection, for example
    /// `The server stopped responding. Retrying in 8 s.`
    ///
    /// - Parameters:
    ///   - reason: The engine's reason for the failure.
    ///   - retryAt: When the engine tries again; nil while it is trying now.
    ///   - now: The time the countdown is measured from.
    public static func retryText(reason: String, retryAt: Date?, now: Date) -> String {
        if ConnectionStatus.isHubBlockedReason(reason), let retryAt {
            return hubBlockedText(until: retryAt) + "."
        }
        if ConnectionStatus.isPausedReason(reason), let retryAt {
            return pausedText(until: retryAt) + " to protect your network address."
        }
        if reason.hasPrefix(ConnectionStatus.publicHubsRefusedReason) {
            return shortReason(reason)
        }
        let countdown = retryCountdown(retryAt: retryAt, now: now)
        return "\(shortReason(reason)) \(countdown)\(countdown.hasSuffix("…") ? "" : ".")"
    }

    /// The countdown of a public hub that waits on purpose: `Connecting in 25 s`,
    /// `Connecting in 2 min` from a minute on (rounded up), or `Connecting…` once the wait is
    /// over.
    ///
    /// - Parameters:
    ///   - until: When the hub connects.
    ///   - now: The time the countdown is measured from.
    public static func delayCountdown(until: Date, now: Date) -> String {
        let seconds = max(0, Int(until.timeIntervalSince(now).rounded(.up)))
        if seconds >= 60 {
            return "Connecting in \((seconds + 59) / 60) min"
        }
        return seconds > 0 ? "Connecting in \(seconds) s" : "Connecting…"
    }

    /// The status line next to the colored dot, at the current time.
    public var label: String {
        label(now: Date())
    }

    /// The status line next to the colored dot, with the countdown of a delayed public hub
    /// measured from `now`.
    ///
    /// - Parameter now: The time the countdown is measured from.
    public func label(now: Date) -> String {
        if let guardWaitLabel {
            return guardWaitLabel
        }
        switch self {
        case .off: return "Disconnected"
        case .connecting: return "Connecting…"
        case .delayed(let until, _): return Self.delayCountdown(until: until, now: now)
        case .connected: return "Connected"
        case .lost: return "Connection lost"
        case .unreachable: return "Server unreachable"
        case .localNetworkDenied: return "Local access off"
        }
    }

    /// The three-word status of the Chats header: Connected, Reconnecting, or Disconnected.
    public var summary: ConnectionSummary {
        ConnectionSummary(self)
    }

    /// The short status of the Chats header: "Connected", "Reconnecting", or "Disconnected".
    public var compactLabel: String {
        summary.label
    }

    /// Whether the phase is a failure (lost, unreachable, or local access off).
    public var isProblem: Bool {
        switch self {
        case .lost, .unreachable, .localNetworkDenied: return true
        case .off, .connecting, .delayed, .connected: return false
        }
    }

    /// The sentence VoiceOver says once when the phase changes from `previous` to this phase, or
    /// nil when the change is not worth announcing (for example a new retry time).
    public func announcement(from previous: ConnectionPhase) -> String? {
        switch (previous, self) {
        case (.connected, .lost):
            return "Connection lost."
        case (.lost, .connected), (.unreachable, .connected), (.localNetworkDenied, .connected):
            return "Connection restored."
        case (.connecting, .unreachable) where isGuardWait:
            return label + "."
        case (.connecting, .unreachable):
            return "Server unreachable."
        case (let old, .localNetworkDenied) where old != .localNetworkDenied:
            return "Local network access is off."
        default:
            return nil
        }
    }
}

/// The connection reduced to the states of the Chats header (`mvp-inbox-*` boards).
///
/// The model's `connectionPhase` already combines every server in use (connected when any is
/// connected, else connecting, else waiting to retry), so the summary of several servers is the
/// summary of that combined phase.
public enum ConnectionSummary: Equatable, Sendable {
    /// Connected and listening.
    case connected
    /// Our radio is being connected for the first time while nothing else works
    /// (`MessengerModel.isConnectingToRadio`). Servers alone never have this state.
    case connecting
    /// Not connected, and the engine is trying again: a dropped connection, an attempt in
    /// progress, or a public hub that waits a few seconds before it connects.
    case reconnecting
    /// Not connected and no working connection to resume: off, the server was never reached
    /// in this run (the design's "first attempt failed"), or local network access is off.
    /// Connection explains why and when the next attempt runs.
    case disconnected
    /// No server is connected, and our radio may only receive (`MessengerModel.isListeningOnly`).
    case listenOnly

    /// Reduces a connection phase to its state; connecting and listening depend on the radio, not on the phase.
    public init(_ phase: ConnectionPhase) {
        switch phase {
        case .connected: self = .connected
        case .connecting, .delayed, .lost: self = .reconnecting
        case .off, .unreachable, .localNetworkDenied: self = .disconnected
        }
    }

    /// "Connected", "Connecting", "Reconnecting", "Disconnected", or "Listen only".
    public var label: String {
        switch self {
        case .connected: return "Connected"
        case .connecting: return "Connecting"
        case .reconnecting: return "Reconnecting"
        case .disconnected: return "Disconnected"
        case .listenOnly: return "Listen only"
        }
    }
}
