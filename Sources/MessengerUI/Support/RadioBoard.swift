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
    /// Radio settings with a channel over the edge of its band.
    case bandEdge = "radio-band-edge"
    /// Radio settings with a frequency that is no number, and with one that the radio refused.
    case invalidFrequency = "radio-invalid-frequency"
    case unsupportedFrequency = "radio-unsupported-frequency"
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
    /// Connection without a radio, and the steps of its setup.
    case none = "radio-connection"
    case choose = "radio-choose"
    case searching = "radio-scan-empty"
    case nearby = "radio-scan"
    case searchOff = "radio-scan-off"
    case address = "radio-wifi"
    case wrongAddress = "radio-wifi-invalid"
    /// The address after an attempt that reached nothing.
    case noAnswer = "radio-wifi-error"
    case newSettings = "radio-new-settings"
    /// The settings of a new Wi-Fi radio, filled in.
    case setup = "radio-setup"
    case review = "radio-review"
    case reviewWiFi = "radio-review-wifi"
    case connecting = "radio-review-connecting"
    /// The review after the code was wrong.
    case reviewProblem = "radio-review-problem"
    /// The review of a radio that may only receive, and one without access to the local network.
    case reviewListening = "radio-review-listen-only"
    case reviewDenied = "radio-wifi-denied"
    /// Radio settings of a radio that is away, and the question before it is removed.
    case awaySettings = "radio-away-settings"
    case remove = "radio-remove"
    /// Only the radio, with no server saved, and the empty list of the servers.
    case noServers = "radio-no-servers"
    case emptyServers = "radio-empty-servers"
    /// Remove last server?, with a radio that is ready, may only receive, or is away.
    case removeLast = "radio-remove-last"
    case removeLastListening = "radio-remove-last-listening"
    case removeLastAway = "radio-remove-last-away"
    /// Remove radio?, with no server saved, and Connection after it.
    case removeOnlyRadio = "radio-remove-only-radio"
    case noRoutes = "radio-no-routes"
    /// The first setup: Choose a connection with Prometheus One and with LoRa radio selected, the methods,
    /// and the three ways a radio alone ends it.
    case firstChoice = "radio-first-choice"
    case firstRadio = "radio-first-radio"
    case firstMethod = "radio-first-method"
    case firstConnected = "radio-first-connected"
    case firstFailed = "radio-first-failed"
    case firstListening = "radio-first-listen"
    /// The same failure with a known cause: Bluetooth off, access denied, and an address without an answer.
    case firstBluetoothOff = "radio-first-bt-off"
    case firstNotAllowed = "radio-first-bt-denied"
    case firstWiFiFailed = "radio-first-wifi-failed"
    /// The end with a server that failed and a radio that is on.
    case firstBoth = "radio-first-both"
    /// Connection with a server that failed: beside a radio that is on, one that is still being connected, and
    /// one that failed too.
    case serverFailed = "radio-server-failed"
    case connectingAlone = "radio-connecting"
    case bothFailed = "radio-both-failed"

    /// What Radio settings opens with.
    @MainActor static var edit: (@MainActor (RadioSettingsModel) -> Void)?
    /// Whether the details open with the question before the radio, or the last server, is removed.
    @MainActor static var confirmsRemoval = false
    /// Whether Radio settings asks it once the board has removed its servers.
    @MainActor static var confirmsOnlyRadio = false

    /// The settings of the boards.
    static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    /// The board named by a `--screen` value, if any.
    init?(screen: String?) {
        guard let screen, let value = Self(rawValue: screen) else { return nil }
        self = value
    }

    /// The screens over Connection. `server` is the first server of the demo.
    func routes(server: UUID) -> [MainRoute] {
        switch self {
        case .emptyServers: [.servers]
        case .removeLast, .removeLastListening, .removeLastAway: [.serverDetail(server)]
        case .listenOnly, .bandEdge, .invalidFrequency, .unsupportedFrequency, .powerWarning, .power, .refused, .wifiSettings, .awaySettings, .remove, .removeOnlyRadio: [.radio]
        case .choose: steps(.method)
        case .searching, .nearby, .searchOff: steps(.method, .bluetooth)
        case .address, .wrongAddress, .noAnswer: steps(.method, .wifi)
        case .newSettings: steps(.method, .bluetooth, .settings)
        case .setup: steps(.method, .wifi, .settings)
        case .review, .connecting, .reviewProblem, .reviewListening: steps(.method, .bluetooth, .settings, .review)
        case .reviewWiFi, .reviewDenied: steps(.method, .wifi, .settings, .review)
        default: []
        }
    }

    /// Steps of the setup.
    private func steps(_ steps: RadioSetupModel.Step...) -> [MainRoute] { steps.map(MainRoute.radioSetup) }

    /// The boards of Remove last server?.
    private static let lastServer: [RadioBoard] = [.removeLast, .removeLastListening, .removeLastAway]

    /// Whether the board has no server saved.
    var isWithoutServers: Bool {
        [.noServers, .emptyServers, .removeOnlyRadio, .noRoutes].contains(self) || isFirstSetup && !isWithoutRadio && self != .firstBoth
    }

    /// Whether the board has one server, which failed.
    var hasFailedServer: Bool { [.firstBoth, .serverFailed, .connectingAlone, .bothFailed].contains(self) }

    /// The servers that the board starts with: three, or the one that failed.
    var servers: ServerList? {
        let servers = DemoNetwork.boardServers
        return hasFailedServer ? servers.flatMap { ServerList(servers: [$0.primary]) } : servers
    }

    /// The story of those servers.
    var scenario: DemoScenario { hasFailedServer ? .unreachable : .servers }

    /// Whether the board is a step of the first setup.
    var isFirstSetup: Bool { rawValue.hasPrefix("radio-first-") }

    /// Whether the board starts without a radio.
    var isWithoutRadio: Bool {
        switch self {
        case .none, .choose, .searching, .nearby, .searchOff, .address, .wrongAddress, .noAnswer, .newSettings, .review,
             .setup, .reviewWiFi, .connecting, .reviewProblem, .reviewListening, .reviewDenied, .firstChoice, .firstRadio, .firstMethod: true
        default: false
        }
    }

    /// Fills in what the steps before the board's would have.
    @MainActor
    func prepare(_ setup: RadioSetupModel) {
        guard isWithoutRadio else { return }
        if self != .newSettings {
            setup.form.frequency = "867.200"
            (setup.form.bandwidth, setup.form.spreadingFactor) = (Self.settings.bandwidth, Self.settings.spreadingFactor)
        }
        switch self {
        case .wrongAddress:
            (setup.host, setup.port) = ("alba local", "99999")
            _ = setup.submitAddress()
        case .noAnswer, .setup, .reviewWiFi, .reviewDenied:
            setup.host = "192.168.1.50"
            _ = setup.submitAddress()
            if self == .noAnswer || self == .reviewDenied { setup.connect() }
        case .newSettings, .review, .connecting, .reviewProblem, .reviewListening:
            if self == .reviewListening { setup.form.frequency = "868.650" }
            setup.choose(Self.radios[0])
            if self == .connecting || self == .reviewProblem { setup.connect() }
        default: break
        }
    }

    /// The radios nearby.
    static let radios = [
        NearbyRadio(id: UUID(), name: "RNode Alba", rssi: -58), NearbyRadio(id: UUID(), name: "RNode 3A9F", rssi: -81),
    ]

    /// What the search of the board finds.
    private var found: [RadioScanEvent] {
        switch self {
        case .searching: [.availability(.on)]
        case .searchOff: [.availability(.off)]
        default: [.availability(.on)] + Self.radios.map(RadioScanEvent.found)
        }
    }

    /// Disconnects the servers for the board without them, and connects them again for the others: the
    /// choice is remembered between launches.
    @MainActor
    func prepare(_ model: MessengerModel) async {
        if let setup = model.radioSetup { prepare(setup) }
        if hasFailedServer {
            guard self == .firstBoth || self == .serverFailed else { return }
            // Heard by the radio; a new start of the servers would reach them.
            if let peer = DemoNetwork.boardPeers.first {
                let heardAt = Date().addingTimeInterval(-peer.heardSecondsAgo)
                model.handle(.peer(DemoNetwork.announcement(of: peer, heardAt: heardAt)))
                model.handle(.heard(destination: peer.destination, server: RadioModel.route, at: heardAt))
            }
            return
        }
        let servers = ServersModel(model: model)
        if isWithoutServers {
            for server in servers.servers { _ = await servers.remove(server.id) }
            if self == .noRoutes { model.radio?.remove() }
            return
        }
        if Self.lastServer.contains(self) {
            for server in servers.servers.dropFirst() { _ = await servers.remove(server.id) }
        }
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
        case .bluetoothOff, .firstBluetoothOff: .transport(.bluetoothOff)
        case .notAllowed, .firstNotAllowed: .transport(.notAllowed)
        case .pairing: .transport(.pairingFailed)
        case .forgotten: .transport(.pairingRemoved)
        case .notARadio: .transport(.notARadio)
        case .notDetected: .session(.notDetected)
        case .firmware: .session(.firmwareTooOld(.init(major: 1, minor: 40)))
        case .rejected: .session(.settingsRejected([.txPower]))
        case .unconfirmed: .session(.settingsNotConfirmed)
        case .hardware: .session(.hardware(0x01))
        case .unresponsive: .session(.silent)
        case .unreachable, .noAnswer, .firstWiFiFailed: .transport(.unreachable(nil))
        case .reviewProblem: .transport(.pairingFailed)
        case .reviewDenied: .transport(.unreachable("-65570: PolicyDenied"))
        case .awaySettings, .removeLastAway, .firstFailed, .bothFailed: .session(.silent)
        default: nil
        }
    }

    /// The radio of the board, connecting. It also sets `edit`.
    @MainActor
    func radio() -> RadioModel {
        var settings = Self.settings
        let isWiFi = [.unreachable, .wifi, .wifiSettings, .firstWiFiFailed].contains(self)
        if [.listening, .listeningAlone, .removeLastListening, .firstListening].contains(self) { settings.frequency = 868_650_000 }
        // Where 17 dBm has no warning, which would come before the note about the lower power.
        if self == .power { settings.frequency = 869_525_000 }
        Self.edit = switch self {
        case .listenOnly: { $0.frequency = "868.650" }
        case .bandEdge: { ($0.frequency, $0.bandwidth) = ("434.790", 250_000) }
        case .invalidFrequency: { $0.frequency = "867..2" }
        case .unsupportedFrequency: { form in
            form.frequency = "915.000"
            Task {
                try? await Task.sleep(for: .seconds(1))
                form.apply()
            }
        }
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
        Self.confirmsRemoval = self == .remove || Self.lastServer.contains(self)
        Self.confirmsOnlyRadio = self == .removeOnlyRadio
        let way: RadioConfiguration.Way = isWiFi ? .wifi(host: "192.168.1.50", port: 7633) : .bluetooth(id: UUID(), name: "RNode Alba")
        let chosen = isWithoutRadio ? nil : RadioConfiguration(way: way, settings: settings)
        let radio = RadioModel.demo(chosen, isConfirmed: self != .unreachable && !isFirstSetup, delay: 1) { [self] number, asked in
            if self == .connecting || self == .connectingAlone { return [] }
            if number == 0, let failure { return [.off(failure)] }
            if self == .refused, asked.spreadingFactor == 6 { return [.off(.session(.settingsRejected([.spreadingFactor])))] }
            if self == .unsupportedFrequency, asked.frequency == 915_000_000 { return [.off(.session(.settingsRejected([.frequency])))] }
            var confirmed = asked
            confirmed.txPower = self == .power ? min(asked.txPower, 17) : asked.txPower
            var statuses = [RadioStatus.on(confirmed)]
            if confirmed.txPower < asked.txPower {
                statuses.append(.powerReduced(.init(requested: asked.txPower, confirmed: confirmed.txPower)))
            }
            if self == .limit { statuses.append(.waitingForAirtime(until: Date().addingTimeInterval(25 * 60))) }
            return statuses
        }
        radio.search = { [found] in
            let (stream, continuation) = AsyncStream<RadioScanEvent>.makeStream()
            for event in found { continuation.yield(event) }
            return stream
        }
        return radio
    }
}
#endif
