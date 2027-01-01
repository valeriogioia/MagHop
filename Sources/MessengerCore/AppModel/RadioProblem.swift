// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit

/// Why a radio is away, in one sentence, and the one thing the user can do about it
/// (design/radio/README.md, Radio problems).
public struct RadioProblem: Equatable, Sendable {
    /// What the button under the sentence does.
    public enum Action: Equatable, Sendable, CaseIterable {
        /// Opens the permission for Bluetooth in the settings of the system.
        case openSettings
        /// Opens the permission for the local network there.
        case openLocalNetwork
        /// Connects the same radio again.
        case tryAgain
        case reconnect
        /// Opens the setup, to add the radio again.
        case addRadio
        /// Opens the setup, to choose another radio.
        case chooseRadio
        /// Opens Radio settings with the settings that were refused.
        case reviewSettings
        /// Opens the address of a saved radio behind Wi-Fi that never answered there. Continuing with the
        /// same address tries it again.
        case editAddress

        /// Whether the action connects the radio, so that it waits while an attempt runs.
        public var connects: Bool {
            self == .tryAgain || self == .reconnect
        }
    }

    /// The sentence under the radio.
    public let text: String
    /// The one action; nil when the radio goes on by itself.
    public let action: Action?
    /// The status of the radio while a new attempt runs.
    public let progress: String

    /// The status of an attempt without a word of its own.
    static let connecting = "Connecting…"

    #if os(macOS)
    /// The name of the settings of the system.
    static let systemSettings = "System Settings"
    #else
    /// The name of the settings of the system.
    static let systemSettings = "Settings"
    #endif

    /// Describes a failure.
    ///
    /// - Parameters:
    ///   - isNewAddress: Whether the radio is reached over Wi-Fi and never was before, so its address may
    ///     be wrong.
    ///   - isSaved: Whether that radio is the saved one, and not one that is being set up: the form with the
    ///     address is not on the screen then, and is where the user goes.
    ///   - isFirst: Whether no radio was on yet: while one is searched, and after the first attempt. There
    ///     is nothing to connect again then.
    ///   - systemSettings: What the settings of the system are called on this device.
    init(
        _ failure: RadioFailure, isNewAddress: Bool = false, isSaved: Bool = false, isFirst: Bool = false,
        systemSettings: String = RadioProblem.systemSettings
    ) {
        var progress = Self.connecting
        switch failure {
        case .transport(.bluetoothOff) where isFirst:
            (text, action) = ("Bluetooth is off. Turn it on to find nearby radios.", nil)
        case .transport(.bluetoothOff):
            (text, action) = ("Bluetooth is off. Turn it on to reconnect.", nil)
        case .transport(.notAllowed):
            (text, action) = ("Allow MagHop to use Bluetooth to connect to this radio.", .openSettings)
        case .transport(.pairingFailed):
            (text, action) = ("Couldn’t pair with the radio. Check the code and try again.", .tryAgain)
            progress = "Pairing…"
        case .transport(.pairingRemoved):
            text = "The radio forgot this device. In \(systemSettings) → Bluetooth, forget this radio. Then add it again in MagHop."
            action = .addRadio
        case .transport(.notARadio):
            (text, action) = ("This device isn’t an RNode. Choose a different radio.", .chooseRadio)
        case .transport(.unreachable(let reason?)) where ConnectionPhase.isLocalNetworkDenial(reason):
            (text, action) = ("Allow MagHop to use the local network to connect to this radio.", .openLocalNetwork)
        case .transport(.unreachable) where isNewAddress:
            (text, action) = ("Can’t reach the radio. Check its address and port.", isSaved ? .editAddress : .tryAgain)
        case .transport(.unreachable) where isFirst, .transport(.lost) where isFirst, .transport(.overflow) where isFirst,
             .session(.silent) where isFirst, .session(.restarted) where isFirst, .session(.radioOff) where isFirst:
            (text, action) = ("Couldn’t connect to the radio. Check that it’s on and within range.", .tryAgain)
        case .transport(.unreachable), .transport(.lost), .transport(.overflow),
             .session(.silent), .session(.restarted), .session(.radioOff):
            (text, action) = ("The radio stopped responding. Check that it’s on and within range.", .reconnect)
        case .session(.notDetected):
            (text, action) = ("MagHop couldn’t detect an RNode.", .tryAgain)
        case .session(.firmwareTooOld) where isFirst:
            (text, action) = ("MagHop needs newer radio firmware. Update the radio and try again.", .tryAgain)
        case .session(.firmwareTooOld):
            (text, action) = ("MagHop needs newer radio firmware. Update the radio, then reconnect.", .reconnect)
        case .session(.settingsRejected), .session(.invalidSettings):
            (text, action) = ("The radio rejected these settings. Review them and try again.", .reviewSettings)
        case .session(.settingsNotConfirmed), .session(.settingsChanged):
            (text, action) = ("The radio didn’t confirm the settings.", .tryAgain)
            progress = "Checking…"
        case .session(.hardware) where isFirst:
            (text, action) = ("The radio reported a hardware error. Restart it and try again.", .tryAgain)
        case .session(.hardware):
            (text, action) = ("The radio reported a hardware error. Restart it before reconnecting.", .reconnect)
        }
        self.progress = progress
    }
}

extension RadioModel {
    /// Why the radio is away, with what the user can do; nil while nothing is wrong.
    public var problem: RadioProblem? {
        failure.map { RadioProblem($0, isNewAddress: isNewAddress, isSaved: true, isFirst: !isConfirmed) }
    }

    /// Why the radio did not take new settings over, while it goes on with the earlier ones.
    public var applyProblem: RadioProblem? {
        applyFailure.map { RadioProblem($0) }
    }

    /// Why the radio on trial did not come on; nil while it is being connected.
    public var candidateProblem: RadioProblem? {
        guard let candidate, let failure = candidate.failure else { return nil }
        switch candidate.configuration.way {
        case .wifi:
            return RadioProblem(failure, isNewAddress: true, isFirst: true)
        case .bluetooth(let id, _):
            // The radio in use may only have been asked for other settings.
            if case .bluetooth(id, _)? = configuration?.way, isConfirmed { return RadioProblem(failure) }
            return RadioProblem(failure, isFirst: true)
        }
    }

    /// Whether the radio is reached over Wi-Fi and was never on at this address.
    private var isNewAddress: Bool {
        if case .wifi = configuration?.way { !isConfirmed } else { false }
    }
}
