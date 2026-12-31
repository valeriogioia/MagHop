// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import RNSKit

/// What the engine says about radio settings, before and after they are applied
/// (design/radio/README.md, Frequency and power). None of it says that a setting is legal, and neither
/// does its absence.
public enum RadioAdvice: Equatable, Sendable {
    /// The radio receives and never sends on this channel, whatever the message or the traffic.
    /// `isAlarm` says whether the reason is a part of the band for alarms. If not, the channel is too
    /// wide for its band or hangs over its end.
    case listenOnly(isAlarm: Bool)
    /// The transmit power is above the European limit for this frequency, in dBm. It blocks nothing.
    case highPower(limit: Int)

    /// The advice for settings, typed or confirmed; nil when there is none. Listen only comes first:
    /// without sending the power does not matter.
    public init?(_ settings: RNodeSettings) {
        if RadioBand.dutyCycle(for: settings) == 0 {
            self = .listenOnly(isAlarm: RadioBand.touchesAlarms(settings))
        } else if let limit = RadioBand.power(for: settings), Int(settings.txPower) > limit {
            self = .highPower(limit: limit)
        } else {
            return nil
        }
    }

    /// Whether the radio may only receive.
    public var isListenOnly: Bool {
        if case .listenOnly = self { true } else { false }
    }
}

extension RadioModel {
    /// The advice for the settings that the radio confirmed; nil while it is not on.
    public var advice: RadioAdvice? {
        guard case .connected(let settings) = state else { return nil }
        return RadioAdvice(settings)
    }

    /// Whether the radio is on and can carry what is sent.
    public var canSend: Bool {
        isReady && advice?.isListenOnly != true
    }
}
