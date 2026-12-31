// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// Why the radio is gone.
public enum RadioFailure: Equatable, Sendable {
    case session(RNodeSession.Failure)
    case transport(RadioTransportFailure)

    /// Whether connecting again by itself may help. It does not when the user has to do something,
    /// and asking the system again would only show its questions again.
    public var isTemporary: Bool {
        switch self {
        case .session(let failure):
            switch failure {
            case .settingsNotConfirmed, .radioOff, .restarted, .silent: true
            case .invalidSettings, .notDetected, .firmwareTooOld, .settingsRejected, .settingsChanged, .hardware: false
            }
        case .transport(let failure):
            switch failure {
            case .unreachable, .lost, .overflow, .bluetoothOff: true
            case .notAllowed, .notARadio, .pairingFailed, .pairingRemoved: false
            }
        }
    }
}

/// What the app should know about the radio it uses for messages.
public enum RadioStatus: Equatable, Sendable {
    /// The radio is on with these settings.
    case on(RNodeSettings)
    /// The radio took over a lower transmit power than asked for.
    case powerReduced(RNodeSession.PowerReduction)
    /// Packets wait because of the airtime. The time is given only when it is known.
    case waitingForAirtime(until: Date?)
    /// Packets go on.
    case resumed
    /// The connection ended: by a failure, or because it was stopped. The last status.
    case off(RadioFailure?)
}

extension LXMFMessengerEngine {
    /// Uses a radio for messages beside the servers, in place of an earlier one.
    ///
    /// - Parameters:
    ///   - connection: A connection that was not started yet.
    ///   - store: Where the airtime is kept across restarts.
    /// - Returns: What happens to the radio, until it is gone.
    public func useRadio(_ connection: RadioConnection, store: RadioStore) async -> AsyncStream<RadioStatus> {
        await core.useRadio(connection, store: store)
    }

    /// Opens a new set of attempts by radio for a message that the user sends again (Try again). Call it
    /// before the message is sent, and never for one that is sent again without the user.
    func renewRadioAttempts(of id: UUID, to destination: Data) async {
        await core.renewRadioAttempts(of: id, to: destination)
    }

    /// Turns the radio off for good, after the identity was deleted or replaced.
    func retireRadio() async {
        await core.retireRadio()
    }

    /// Turns the radio off. Its texts wait for the servers.
    public func stopRadio() async {
        await core.stopRadio()
    }
}
