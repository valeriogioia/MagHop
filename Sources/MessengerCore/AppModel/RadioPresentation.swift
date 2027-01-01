// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What Connection shows for the radio of this device (design/radio/README.md).
public struct RadioPresentation: Equatable, Sendable {
    /// What the end of the row shows.
    public enum Ending: Equatable, Sendable {
        case connected
        /// The radio is on and may only receive.
        case listenOnly
        /// A new attempt runs, with its word: "Connecting…", or "Reconnecting…" for a radio that worked before.
        case connecting(String)
        /// The radio is away; the reason and what to do are in `problem`.
        case disconnected
        /// The radio was turned off without a failure; a tap connects it again.
        case reconnect
    }

    /// The name of the radio, or its address when it is reached over Wi-Fi.
    public let name: String
    /// How it is reached, with the spreading factor once the radio confirmed it: "Bluetooth LE · SF9".
    public let detail: String
    /// The same with the transmit power, for Radio settings. A radio that may only receive has none.
    public let settingsDetail: String
    public let ending: Ending
    /// Whether the radio is reached over Wi-Fi.
    public let isWiFi: Bool
    /// Why the radio is away. It stays while a new attempt runs.
    public let problem: RadioProblem?

    /// The name of a radio, or its address when it is reached over Wi-Fi.
    public static func name(of way: RadioConfiguration.Way) -> String {
        switch way {
        case .bluetooth(_, let name): name
        case .wifi(let host, _): host
        }
    }

    /// How a radio that is still to be connected will be reached: "Bluetooth LE", "Wi-Fi · Port 7633".
    public static func detail(of way: RadioConfiguration.Way) -> String {
        switch way {
        case .bluetooth: "Bluetooth LE"
        case .wifi(_, let port): "Wi-Fi · Port \(String(port))"
        }
    }

    /// Describes a radio in a state.
    ///
    /// - Parameters:
    ///   - problem: Why the radio is away.
    ///   - isRecovering: Whether the radio worked before, so that an attempt connects it again.
    ///   - isRestoring: Whether it is being restored, also in the moment before the attempt starts.
    public init(
        _ configuration: RadioConfiguration, state: RadioModel.State, problem: RadioProblem? = nil,
        isRecovering: Bool = false, isRestoring: Bool = false
    ) {
        let way: String
        switch configuration.way {
        case .bluetooth: (way, isWiFi) = ("Bluetooth LE", false)
        case .wifi: (way, isWiFi) = ("Wi-Fi", true)
        }
        name = Self.name(of: configuration.way)
        self.problem = problem
        switch state {
        case .connected(let settings):
            let isListening = RadioAdvice(settings)?.isListenOnly == true
            let detail = "\(way) · SF\(settings.spreadingFactor)"
            self.detail = detail
            settingsDetail = isListening ? detail : "\(detail) · \(settings.txPower) dBm"
            ending = isListening ? .listenOnly : .connected
        case .failed where isRestoring:
            (detail, settingsDetail, ending) = (way, way, .connecting(Self.reconnecting))
        case .connecting:
            let word = problem?.progress ?? RadioProblem.connecting
            (detail, settingsDetail) = (way, way)
            // Pairing and a check of the settings keep their own words.
            ending = .connecting(isRecovering && word == RadioProblem.connecting ? Self.reconnecting : word)
        case .off:
            (detail, settingsDetail, ending) = ("\(way) · Disconnected", way, .reconnect)
        case .failed:
            (detail, settingsDetail, ending) = (way, way, .disconnected)
        }
    }

    /// The word of an attempt with a radio that worked before.
    private static let reconnecting = "Reconnecting…"

    /// The words at the end of the row.
    public var status: String {
        switch ending {
        case .connected: "Connected"
        case .listenOnly: "Listen only"
        case .connecting(let word): word
        case .disconnected: "Disconnected"
        case .reconnect: "Reconnect"
        }
    }

    /// Whether the radio is on.
    public var isOn: Bool {
        ending == .connected || ending == .listenOnly
    }

    /// The row as VoiceOver reads it.
    public var spoken: String {
        ending == .reconnect ? "\(name), \(detail)" : "\(name), \(detail), \(status)"
    }

    /// What VoiceOver says once when the radio comes or goes: the row, and why the radio is away.
    public var announcement: String {
        problem.map { "\(spoken). \($0.text)" } ?? spoken
    }

    /// The note under the row while the airtime is used up.
    ///
    /// - Returns: The sentence, and the clock time in it when one is known and still ahead.
    public static func limitNote(
        _ wait: RadioModel.AirtimeWait, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> (text: String, time: String?) {
        guard let until = wait.until, until > now else {
            return ("Radio send limit reached. Sending resumes automatically.", nil)
        }
        let time = OutboundRetryText.time(until, now: now, calendar: calendar, locale: locale)
        return (
            "Radio send limit reached. Sending resumes automatically \(time).",
            ConversationLateness.time(until, calendar: calendar, locale: locale)
        )
    }

    /// The note about a lower transmit power that the radio chose.
    public static func powerNote(_ reduction: RNodeSession.PowerReduction) -> String {
        "The radio reduced transmit power from \(reduction.requested) to \(reduction.confirmed) dBm."
    }
}

extension RadioModel {
    /// The route under which peers heard by radio are kept beside those of the servers
    /// (`MessengerModel.heardOn`). It is no server and is never in the server list.
    public nonisolated static let route = UUID(uuidString: "4D487230-5244-4F01-8000-000000000001")!

    /// Whether the radio is on and carries messages.
    public var isReady: Bool {
        if case .connected = state { true } else { false }
    }

    /// The row in Connection; nil without a radio.
    public var presentation: RadioPresentation? {
        configuration.map { RadioPresentation($0, state: state, problem: problem, isRecovering: isRecovering, isRestoring: isRestoring) }
    }
}

extension MessengerModel {
    /// Whether a radio is saved, also one that is away, disconnected or may only listen.
    public var hasSavedRadio: Bool {
        radio?.configuration != nil
    }

    /// The connection over every way into the network, for the overall status: Connected while our
    /// radio is on and may send, Connecting while it is connected for the first time or restored and no server is
    /// connected, else the state of the servers. Without a server that is Disconnected.
    public var overallPhase: ConnectionPhase {
        if radio?.canSend == true { return .connected }
        return isConnectingToRadio || isReconnectingToRadio ? .connecting : connectionPhase
    }

    /// Whether our radio is being connected for the first time while nothing else works, also after a server
    /// failed. An attempt after a failure does not count: the reason is still on the screen, and the status
    /// would change with every attempt. For a radio that worked see `isReconnectingToRadio`.
    public var isConnectingToRadio: Bool {
        guard let radio, connectionPhase != .connected else { return false }
        return radio.state == .connecting && radio.failure == nil
    }

    /// Whether a radio that worked is being restored while nothing else works (`RadioModel.isRestoring`).
    public var isReconnectingToRadio: Bool {
        connectionPhase != .connected && radio?.isRestoring == true
    }

    /// Whether the servers and the saved radio both do not work, so that the overall status names neither:
    /// each says in its own row why. A server that was lost a moment ago still counts as coming back while
    /// the radio is only turned off.
    public var isWithoutAnyRoute: Bool {
        guard let radio, radio.configuration != nil, !radio.canSend, !isListeningOnly, !isConnectingToRadio,
              !isReconnectingToRadio else { return false }
        return switch connectionPhase {
        case .unreachable, .localNetworkDenied: true
        case .lost: radio.failure != nil
        case .off, .connecting, .delayed, .connected: false
        }
    }

    /// Whether the only way into the network is a radio that may only receive
    /// (design/radio/README.md, Frequency and power).
    public var isListeningOnly: Bool {
        overallPhase != .connected && radio?.advice?.isListenOnly == true
    }

    /// The overall status in the Chats header.
    public var overallSummary: ConnectionSummary {
        if isListeningOnly { return .listenOnly }
        if isConnectingToRadio { return .connecting }
        if isReconnectingToRadio { return .reconnecting }
        return isWithoutAnyRoute ? .disconnected : overallPhase.summary
    }

    /// The overall status in words at `now`: "Listen only", "Connecting to radio…", "Reconnecting to
    /// radio…", or that of `overallPhase`. With a saved radio a server that failed reads "Disconnected".
    public func overallLabel(now: Date) -> String {
        if isListeningOnly { return ConnectionSummary.listenOnly.label }
        if isConnectingToRadio { return "Connecting to radio…" }
        if isReconnectingToRadio { return "Reconnecting to radio…" }
        return (isWithoutAnyRoute ? .off : overallPhase).label(now: now)
    }

    /// The overall status as VoiceOver follows it.
    public var overallStatus: OverallStatus {
        let phase = overallPhase
        guard hasSavedRadio else { return OverallStatus(phase: phase, route: nil) }
        let route: OverallStatus.Route = switch overallSummary {
        case .listenOnly: .listenOnly
        case .connected: .connected
        case .disconnected: .disconnected
        case .connecting: .connectingToRadio
        case .reconnecting where isReconnectingToRadio: .reconnectingToRadio
        case .reconnecting: phase.isProblem ? .lost : .connectingToServer
        }
        return OverallStatus(phase: phase, route: route)
    }

    /// Tells the engine who is no stranger by radio: the saved contacts and everybody the user wrote
    /// to, from the saved data. The engine itself leaves out who is blocked.
    func shareKnownContacts() async {
        guard radio != nil, let engine = engine as? LXMFMessengerEngine else { return }
        let writtenTo = peers.lazy.filter(\.hasConversation).map(\.destination).filter { peer in
            self.store.messages(with: peer).contains { $0.direction == .outbound }
        }
        await engine.setKnownContacts(savedContacts.union(writtenTo))
    }
}

/// The overall status as VoiceOver follows it: each change is said once. A new attempt that ends as the one
/// before, and a new retry time, change nothing.
public struct OverallStatus: Equatable, Sendable {
    /// The status with a saved radio.
    enum Route: Equatable, Sendable {
        case connected, listenOnly, disconnected, connectingToRadio, reconnectingToRadio
        /// A server is being connected for the first time.
        case connectingToServer
        /// A connection to the servers dropped, while the radio is only turned off.
        case lost
    }

    let phase: ConnectionPhase
    /// Nil without a saved radio, where the phase of the servers alone counts.
    let route: Route?

    /// The sentence about the change from `previous`; nil when nothing is worth it.
    public func announcement(from previous: OverallStatus) -> String? {
        guard let route else { return phase.announcement(from: previous.phase) }
        guard route != previous.route else { return nil }
        switch route {
        case .connected:
            let isRestored = previous.route == .reconnectingToRadio || previous.route != .listenOnly && previous.phase.isProblem
            return isRestored ? "Connection restored." : previous.phase == .connected ? nil : "Connected."
        case .listenOnly: return "Listen only."
        // Nothing has to be said before the first attempt.
        case .disconnected: return previous.route == nil && previous.phase == .off ? nil : "Disconnected."
        case .connectingToRadio: return "Connecting to radio."
        case .reconnectingToRadio: return "Reconnecting to radio."
        case .lost: return previous.phase == .connected ? "Connection lost." : nil
        case .connectingToServer: return nil
        }
    }
}
