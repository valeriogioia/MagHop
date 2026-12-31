// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import MessengerCore
import RNSKit

/// The radio settings as typed in the radio trial. Debug builds only.
struct RadioTrialForm: Codable, Equatable {
    /// Frequency in MHz.
    var frequency = ""
    /// Bandwidth in kHz.
    var bandwidth = ""
    var spreadingFactor = ""
    /// Denominator of the coding rate, 5 to 8.
    var codingRate = ""
    /// Transmit power in dBm, with what most European bands allow at first. What is typed stays.
    var txPower = "14"

    /// The settings, or nil while a value is missing, is no number or is out of range. Nothing but
    /// the power is filled in: a wrong guess would only look like a radio that hears nothing. The
    /// airtime limit is 1 % of an hour here, and that of the band when the radio is used for messages.
    var settings: RNodeSettings? {
        guard let frequency = Self.number(frequency, times: 1_000_000), let bandwidth = Self.number(bandwidth, times: 1000),
              let power = Self.number(txPower), let factor = Self.number(spreadingFactor), let rate = Self.number(codingRate)
        else { return nil }
        guard let frequency = UInt32(exactly: frequency), let bandwidth = UInt32(exactly: bandwidth), let power = UInt8(exactly: power),
              let factor = UInt8(exactly: factor), let rate = UInt8(exactly: rate) else { return nil }
        let settings = RNodeSettings(
            frequency: frequency, bandwidth: bandwidth, txPower: power, spreadingFactor: factor, codingRate: rate, longAirtimeLimit: 100
        )
        return settings.invalidFields.isEmpty ? settings : nil
    }

    /// Reads a number with a point or a comma, multiplied and rounded to a whole one.
    private static func number(_ text: String, times factor: Double = 1) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite else { return nil }
        let product = value * factor
        // Without a factor a fraction is a mistake, not something to round.
        return factor == 1 ? product : product.rounded()
    }
}

/// What the radio trial has seen: a plain record of events, without a radio or a screen.
struct RadioTrialReport: Equatable {
    /// Most lines kept.
    static let maximumLines = 200

    var status = "Not connected"
    var device: RNodeSession.Device?
    /// The settings the radio confirmed.
    var confirmed: RNodeSettings?
    var packets = 0
    /// Packets with an interface access code: a network with a name or passphrase sends these.
    var packetsWithAccessCode = 0
    var lastPacket: String?
    /// What happened, the newest line last.
    private(set) var lines: [String] = []

    /// Adds a line with its time.
    mutating func log(_ line: String, at now: Date) {
        lines.append("\(now.formatted(.iso8601.time(includingFractionalSeconds: true))) \(line)")
        if lines.count > Self.maximumLines { lines.removeFirst(lines.count - Self.maximumLines) }
    }

    /// Takes an event of the connection. `reported` are the values the radio last told.
    mutating func take(_ event: RadioConnection.Event, reported: RNodeSettings?, at now: Date) {
        switch event {
        case .session(.detected(let device)):
            self.device = device
            status = "Radio found, setting it"
            log("RNode firmware \(device.firmware), board \(Self.hex(device.board)), platform \(Self.hex(device.platform))", at: now)
        case .session(.ready(let settings)):
            confirmed = settings
            status = "Ready, listening"
            log("Radio confirmed \(Self.text(settings))", at: now)
        case .session(.powerReduced(let reduction)):
            log("The radio reduced transmit power from \(reduction.requested) to \(reduction.confirmed) dBm.", at: now)
        case .session(.packet(let packet, let reception)):
            packets += 1
            // The highest bit of the first byte marks an access code.
            if let first = packet.first, first & 0x80 != 0 { packetsWithAccessCode += 1 }
            let signal = reception.rssi.map { "\($0) dBm" } ?? "no signal value"
            let ratio = reception.snr.map { ", SNR \($0) dB" } ?? ""
            lastPacket = "\(packet.count) bytes, \(signal)\(ratio)"
            log("Heard \(lastPacket ?? "")", at: now)
        case .session(.warning(let code)):
            log("Warning \(Self.hex(code)) of the radio", at: now)
        case .session(.failed(let failure)):
            status = "Failed: \(failure)"
            log(status, at: now)
            if let reported { log("Radio reported \(Self.text(reported))", at: now) }
        case .closed(let failure):
            if let failure { status = "Closed: \(failure)" } else if !status.hasPrefix("Failed") { status = "Not connected" }
            log(failure.map { "Closed: \($0)" } ?? "Closed", at: now)
        }
    }

    /// The settings in one line.
    static func text(_ settings: RNodeSettings) -> String {
        "\(Double(settings.frequency) / 1_000_000) MHz, \(Double(settings.bandwidth) / 1000) kHz, SF\(settings.spreadingFactor), "
            + "CR 4/\(settings.codingRate), \(settings.txPower) dBm, airtime limit \(Double(settings.longAirtimeLimit) / 100) % per hour"
    }

    /// Where the radio for messages stands, in one line.
    static func text(_ state: RadioModel.State) -> String {
        switch state {
        case .off: "Off"
        case .connecting: "Connecting"
        case .connected(let settings): "On, \(settings.txPower) dBm"
        case .failed(let failure, let retryAt):
            "Failed: \(failure)" + (retryAt.map { ", again at \($0.formatted(date: .omitted, time: .standard))" } ?? "")
        }
    }

    /// A code in hexadecimal.
    private static func hex(_ code: UInt8?) -> String {
        code.map { String(format: "0x%02X", $0) } ?? "unknown"
    }
}

/// Finds a radio, sets it, and listens. It never hands a packet to the radio, and nothing it hears
/// reaches the messaging engine; for messages the screen hands the radio to `RadioModel` instead.
/// Debug builds only.
@MainActor
@Observable
final class RadioTrial {
    /// Where the typed values are kept between runs.
    private static let formKey = "debug.radioTrial.form"

    var form: RadioTrialForm {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(form), forKey: Self.formKey) }
    }
    private(set) var report = RadioTrialReport()
    private(set) var radios: [NearbyRadio] = []
    private(set) var bluetooth = BLERadioLink.Availability.unknown
    private(set) var isSearching = false
    private(set) var isConnected = false
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var connection: RadioConnection?

    /// Creates a trial with the values typed last time.
    init() {
        let saved = UserDefaults.standard.data(forKey: Self.formKey)
        form = saved.flatMap { try? JSONDecoder().decode(RadioTrialForm.self, from: $0) } ?? RadioTrialForm()
    }

    /// Searches for Bluetooth radios until `stopSearch()`. The system asks for the permission at the
    /// first search.
    func startSearch() {
        stopSearch()
        radios = []
        isSearching = true
        let events = nearby().search()
        search = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                switch event {
                case .availability(let availability): bluetooth = availability
                case .found(let radio):
                    if let index = radios.firstIndex(where: { $0.id == radio.id }) {
                        radios[index] = radio
                    } else {
                        radios.append(radio)
                    }
                }
            }
        }
    }

    /// Ends the search.
    func stopSearch() {
        search?.cancel()
        search = nil
        isSearching = false
    }

    /// Connects to a radio over Bluetooth. The first time the system asks for the code on its display.
    func connect(to radio: NearbyRadio) {
        connect(nearby().transport(to: radio.id), name: radio.name)
    }

    /// Connects to a radio over Wi-Fi, by its address on the local network.
    func connect(host: String) {
        connect(TCPRadioTransport(host: host.trimmingCharacters(in: .whitespaces)), name: "the radio over Wi-Fi")
    }

    /// Turns the radio off and disconnects.
    func disconnect() {
        connection?.stop()
    }

    /// The access to Bluetooth, which asks the system at the first use.
    private func nearby() -> BluetoothRadios { EngineFactory.bluetoothRadios }

    /// The radio `way` leads to, with the typed values, for messages.
    func configuration(_ way: RadioConfiguration.Way) -> RadioConfiguration? {
        form.settings.map { RadioConfiguration(way: way, settings: $0) }
    }

    /// Sets the radio on this transport and follows it to the end.
    private func connect(_ transport: any RadioTransport, name: String) {
        guard !isConnected, let settings = form.settings else { return }
        stopSearch()
        report = RadioTrialReport()
        report.status = "Connecting"
        report.log("Connecting to \(name), asking for \(RadioTrialReport.text(settings))", at: Date())
        isConnected = true
        let connection = RadioConnection(settings: settings, transport: transport)
        self.connection = connection
        let events = connection.start()
        Task { [weak self] in
            for await event in events {
                self?.report.take(event, reported: connection.snapshot.reportedSettings, at: Date())
            }
            self?.isConnected = false
            self?.connection = nil
        }
    }
}
#endif
