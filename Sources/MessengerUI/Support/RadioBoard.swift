// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import MessengerCore
import RNSKit

/// The radio boards (design/radio/boards) that `--screen radio-…` opens with the mock engine. Their
/// radio exists only on the screen: every action answers after a second, as if the cause were gone.
enum RadioBoard: String, CaseIterable, Sendable {
    case bluetoothOff = "radio-bt-off"
    case notAllowed = "radio-bt-denied"
    case pairing = "radio-pairing"
    case forgotten = "radio-forgotten"
    case notARadio = "radio-not-rnode"
    case notDetected = "radio-not-detected"
    case firmware = "radio-firmware"
    case rejected = "radio-rejected"
    case unconfirmed = "radio-unconfirmed"
    case hardware = "radio-hardware"
    case unresponsive = "radio-unresponsive"
    /// A Wi-Fi radio that never answered at its address.
    case unreachable = "radio-error"
    /// Connected over Bluetooth, and over Wi-Fi.
    case bluetooth = "radio-bluetooth"
    case wifi = "radio-connected"
    case limit = "radio-limit"
    /// Radio settings with an alarm frequency typed, and with 20 dBm chosen.
    case listenOnly = "radio-listen-only"
    case powerWarning = "radio-power-warning"
    /// Radio settings after the radio took over 17 dBm instead of 20.
    case power = "radio-power"
    /// Radio settings after the radio refused a change and went on with the earlier settings.
    case refused = "radio-refused"
    /// Radio settings of a Wi-Fi radio.
    case wifiSettings = "radio-wifi-settings"
    /// Connection after an alarm frequency was applied, with the servers and without them.
    case listening = "radio-listening"
    case listeningAlone = "radio-listening-alone"

    /// What Radio settings opens with.
    @MainActor static var edit: (@MainActor (RadioSettingsModel) -> Void)?

    /// The settings of the boards.
    static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    /// The board named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = Self(rawValue: screen) else { return nil }
        self = value
    }

    /// Whether the board shows Radio settings instead of Connection.
    var showsSettings: Bool {
        switch self {
        case .listenOnly, .powerWarning, .power, .refused, .wifiSettings: true
        default: false
        }
    }

    /// Disconnects the servers for the board without them, and connects them again for the others: the
    /// choice is remembered between launches.
    @MainActor
    func prepare(_ model: MessengerModel) async {
        if self == .listeningAlone {
            // After the demo connected its servers, whose statuses would otherwise follow.
            try? await Task.sleep(for: .seconds(2))
            await ServersModel(model: model).disconnectAll()
        } else if !model.settings.connectionEnabled {
            await ServersModel(model: model).connectAll()
        }
    }

    /// Why the radio of the board is away.
    var failure: RadioFailure? {
        switch self {
        case .bluetoothOff: .transport(.bluetoothOff)
        case .notAllowed: .transport(.notAllowed)
        case .pairing: .transport(.pairingFailed)
        case .forgotten: .transport(.pairingRemoved)
        case .notARadio: .transport(.notARadio)
        case .notDetected: .session(.notDetected)
        case .firmware: .session(.firmwareTooOld(.init(major: 1, minor: 40)))
        case .rejected: .session(.settingsRejected([.txPower]))
        case .unconfirmed: .session(.settingsNotConfirmed)
        case .hardware: .session(.hardware(0x01))
        case .unresponsive: .session(.silent)
        case .unreachable: .transport(.unreachable(nil))
        default: nil
        }
    }

    /// The radio of the board, connecting. It also sets `edit`.
    @MainActor
    func radio() -> RadioModel {
        var settings = Self.settings
        let isWiFi = [.unreachable, .wifi, .wifiSettings].contains(self)
        if [.listening, .listeningAlone].contains(self) { settings.frequency = 868_650_000 }
        // Where 17 dBm has no warning, which would come before the note about the lower power.
        if self == .power { settings.frequency = 869_525_000 }
        Self.edit = switch self {
        case .listenOnly: { $0.frequency = "868.650" }
        case .powerWarning: { $0.txPower = 20 }
        case .power: { form in
            form.txPower = 20
            // Applied once the radio is on.
            Task {
                try? await Task.sleep(for: .seconds(1))
                form.apply()
            }
        }
        case .refused: { form in
            form.spreadingFactor = 6
            Task {
                try? await Task.sleep(for: .seconds(1))
                form.apply()
            }
        }
        default: nil
        }
        let way: RadioConfiguration.Way = isWiFi ? .wifi(host: "192.168.1.50", port: 7633) : .bluetooth(id: UUID(), name: "RNode Alba")
        return .demo(RadioConfiguration(way: way, settings: settings), delay: 1) { [self] number, asked in
            if number == 0, let failure { return [.off(failure)] }
            if self == .refused, asked.spreadingFactor == 6 { return [.off(.session(.settingsRejected([.spreadingFactor])))] }
            var confirmed = asked
            confirmed.txPower = self == .power ? min(asked.txPower, 17) : asked.txPower
            var statuses = [RadioStatus.on(confirmed)]
            if confirmed.txPower < asked.txPower {
                statuses.append(.powerReduced(.init(requested: asked.txPower, confirmed: confirmed.txPower)))
            }
            if self == .limit { statuses.append(.waitingForAirtime(until: Date().addingTimeInterval(25 * 60))) }
            return statuses
        }
    }
}
#endif
