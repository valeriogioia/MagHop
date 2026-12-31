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
        case connecting
        /// The radio is away; a tap connects it again.
        case reconnect
    }

    /// The name of the radio, or its address when it is reached over Wi-Fi.
    public let name: String
    /// How it is reached, with the spreading factor while it is on: "Bluetooth LE · SF9".
    public let detail: String
    public let ending: Ending
    /// Whether the radio is reached over Wi-Fi.
    public let isWiFi: Bool

    /// Describes a radio in a state.
    public init(_ configuration: RadioConfiguration, state: RadioModel.State) {
        let way: String
        switch configuration.way {
        case .bluetooth(_, let name): (self.name, way, isWiFi) = (name, "Bluetooth LE", false)
        case .wifi(let host, _): (name, way, isWiFi) = (host, "Wi-Fi", true)
        }
        switch state {
        case .connected(let settings): (detail, ending) = ("\(way) · SF\(settings.spreadingFactor)", .connected)
        case .connecting: (detail, ending) = (way, .connecting)
        case .off, .failed: (detail, ending) = ("\(way) · Disconnected", .reconnect)
        }
    }

    /// The words at the end of the row.
    public var status: String {
        switch ending {
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .reconnect: "Reconnect"
        }
    }

    /// The row as VoiceOver reads it.
    public var spoken: String {
        ending == .reconnect ? "\(name), \(detail)" : "\(name), \(detail), \(status)"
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
    nonisolated static let route = UUID(uuidString: "4D487230-5244-4F01-8000-000000000001")!

    /// Whether the radio is on and carries messages.
    public var isReady: Bool {
        if case .connected = state { true } else { false }
    }

    /// The row in Connection; nil without a radio.
    public var presentation: RadioPresentation? {
        configuration.map { RadioPresentation($0, state: state) }
    }
}

extension MessengerModel {
    /// The connection over every way into the network, for the overall status: Connected while our
    /// radio is on, else the state of the servers.
    public var overallPhase: ConnectionPhase {
        radio?.isReady == true ? .connected : connectionPhase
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
