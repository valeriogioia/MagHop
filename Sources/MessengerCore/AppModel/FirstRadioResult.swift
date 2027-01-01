// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit

/// How the first setup with a radio ends, on Connection (design/radio/README.md, First setup with a
/// radio): the radio with its actual state, a sentence about it, and the actions in their order.
public struct FirstRadioResult: Equatable, Sendable {
    /// What a button does.
    public enum Action: Hashable, Sendable {
        /// The one thing that helps against the problem of the radio.
        case recover(RadioProblem.Action)
        /// Opens the settings of a radio that may only receive.
        case editSettings
        /// Opens the choice of the connection again.
        case chooseServer
        /// Ends the setup.
        case openChats
    }

    /// The radio, as Connection shows it.
    public let presentation: RadioPresentation
    /// What stands under the radio in its card; nil when everything is well, or while it connects for the
    /// first time.
    public let note: String?
    /// The buttons, the first one being the main one. Open chats is always there.
    public let actions: [Action]
    /// Whether an attempt runs, so that another one would only cut it short.
    public let isTrying: Bool

    /// The sentence below a radio that carries messages.
    public static let readyNote = "You’re using your radio. You can add a TCP server later in Connection."
    /// The sentence about a radio that may only receive.
    public static let listeningNote = "You can receive messages, but you can’t send on this frequency."

    /// Describes a radio; `isTrying` tells whether an attempt runs.
    init(_ presentation: RadioPresentation, isTrying: Bool) {
        self.presentation = presentation
        self.isTrying = isTrying
        if let problem = presentation.problem {
            note = problem.text
            actions = [problem.action.map(Action.recover), .chooseServer, .openChats].compactMap(\.self)
            return
        }
        switch presentation.ending {
        case .listenOnly: (note, actions) = (Self.listeningNote, [.editSettings, .chooseServer, .openChats])
        // Turned off by the user before the identity was replaced.
        case .reconnect, .disconnected: (note, actions) = (nil, [.recover(.reconnect), .chooseServer, .openChats])
        case .connected, .connecting: (note, actions) = (nil, [.openChats])
        }
    }
}

extension MessengerModel {
    /// The end of the setup while the radio is the only way into the network; nil with a server, when
    /// Connection shows both, and without a radio.
    public var firstRadioResult: FirstRadioResult? {
        guard settings.servers.isEmpty, let radio, let presentation = radio.presentation else { return nil }
        return FirstRadioResult(presentation, isTrying: radio.state == .connecting)
    }

    /// Whether a server and a radio are saved, whatever their states. The first setup then ends on the
    /// regular Connection with both (`first-both`), and only Open chats leaves it: a server that connects
    /// does not.
    public var hasBothRoutes: Bool {
        hasSavedRadio && !settings.servers.isEmpty
    }
}
