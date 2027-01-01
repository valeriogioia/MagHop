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
        /// Opens the address of a radio behind Wi-Fi that never answered there.
        case editAddress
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

    /// Describes a radio. `failure` is why it is away, which tells an address that may be wrong.
    init(_ presentation: RadioPresentation, failure: RadioFailure? = nil) {
        self.presentation = presentation
        var isTrying = false
        if case .connecting = presentation.ending { isTrying = true }
        self.isTrying = isTrying
        if let problem = presentation.problem {
            note = problem.text
            var recovery = problem.action.map(Action.recover)
            if presentation.isWiFi, case .transport(.unreachable) = failure, problem.action == .tryAgain { recovery = .editAddress }
            actions = [recovery, .chooseServer, .openChats].compactMap(\.self)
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
        return FirstRadioResult(presentation, failure: radio.failure)
    }
}
