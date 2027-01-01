// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The setup of a radio: the method, the radio or its address, its settings, and the review before it
/// is connected (design/radio/README.md, Connection). It adds the first radio, and changes the method or
/// the radio of a saved one, which stays until the new one is on.
@MainActor
@Observable
public final class RadioSetupModel {
    /// The screens, in their order.
    public enum Step: Hashable, Sendable {
        case method
        case bluetooth
        case wifi
        case settings
        case review
    }

    @ObservationIgnored public let radio: RadioModel
    /// The radios found nearby, in the order they were found.
    public private(set) var nearby: [NearbyRadio] = []
    /// Why Bluetooth can’t be used; nil while it can, or while that is not known yet.
    public private(set) var searchProblem: RadioProblem?
    /// The address as typed.
    public var host = "" { didSet { if host != oldValue { hostError = nil } } }
    /// The port as typed.
    public var port = String(TCPRadioTransport.defaultPort) { didSet { if port != oldValue { portError = nil } } }
    /// What is wrong with the address, after `submitAddress()`.
    public private(set) var hostError: String?
    public private(set) var portError: String?
    /// The chosen way to the radio.
    public private(set) var way: RadioConfiguration.Way?
    /// The settings that the radio will be asked for.
    public private(set) var form: RadioSettingsModel
    /// Counts the radios that came on, for the screens to close.
    public private(set) var finished = 0
    /// Whether VoiceOver should go to the row of the radio once Connection is back on the screen.
    public private(set) var returnsToRow = false
    /// Whether the user went away to allow the local network, so that the return starts one attempt.
    @ObservationIgnored private var checksOnReturn = false
    /// Whether an attempt was started here and is neither on nor given up.
    private var isAsked = false
    /// How many times each screen is on the display.
    @ObservationIgnored private var screens: [Step: Int] = [:]
    /// Seconds between two screens that belong to one setup: during a push, and while a fold or a new
    /// window size builds the screens again.
    @ObservationIgnored var pauseBetweenScreens: TimeInterval = 1

    /// Creates the setup for the radio of this device.
    public init(radio: RadioModel) {
        self.radio = radio
        form = RadioSettingsModel(newOn: radio)
    }

    /// Starts again, without what was typed and chosen before.
    public func begin() {
        cancel()
        (nearby, searchProblem, way) = ([], nil, nil)
        returnsToRow = false
        (host, port) = ("", String(TCPRadioTransport.defaultPort))
        form = RadioSettingsModel(newOn: radio)
    }

    /// Starts with the address of the present radio, to change it.
    public func beginWithAddress() {
        begin()
        guard case .wifi(let host, let port) = radio.configuration?.way else { return }
        (self.host, self.port) = (host, String(port))
    }

    // MARK: - The radio

    /// Whether radios can be found over Bluetooth here.
    public var hasBluetooth: Bool { radio.search != nil }

    /// Looks for radios nearby until the task is cancelled. The system may ask for the permission.
    public func findRadios() async {
        guard let search = radio.search else { return }
        nearby = []
        for await event in search() {
            switch event {
            case .availability(.on), .availability(.unknown): searchProblem = nil
            case .availability(.off):
                nearby = []
                searchProblem = RadioProblem(.transport(.bluetoothOff), isFirst: true)
            case .availability(.notAllowed):
                nearby = []
                searchProblem = RadioProblem(.transport(.notAllowed))
            case .found(let radio):
                if let place = nearby.firstIndex(where: { $0.id == radio.id }) { nearby[place] = radio } else { nearby.append(radio) }
            }
        }
    }

    /// Chooses a radio that was found.
    public func choose(_ radio: NearbyRadio) {
        choose(.bluetooth(id: radio.id, name: radio.name))
    }

    /// Checks the typed address and chooses it. A pasted `tcp://host:port` is split into the two fields,
    /// and an empty port is that of the firmware.
    ///
    /// - Returns: Whether both fields are right; if not, their errors are set and the text stays.
    public func submitAddress() -> Bool {
        let (host, port) = Self.split(host, port: port)
        (self.host, self.port) = (host, port)
        hostError = ServerList.hostSyntaxError(host) == nil ? nil : "Enter a local name or IP address."
        let number = ServerDraft(host: host, port: port).portNumber
        portError = number == nil ? "Enter a port from 1 to 65535." : nil
        guard hostError == nil, let number else { return false }
        // The system takes an IPv6 address without brackets.
        let isBracketed = host.hasPrefix("[") && host.hasSuffix("]")
        choose(.wifi(host: isBracketed ? String(host.dropFirst().dropLast()) : host, port: number))
        return true
    }

    /// Splits a pasted endpoint. An IPv6 address needs brackets to have a port.
    nonisolated static func split(_ host: String, port: String) -> (host: String, port: String) {
        var host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var port = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.lowercased().hasPrefix("tcp://") { host = String(host.dropFirst(6)) }
        if let colon = host.lastIndex(of: ":") {
            let (name, number) = (host[..<colon], host[host.index(after: colon)...])
            let isAddress = name.hasPrefix("[") ? name.hasSuffix("]") : !name.isEmpty && !name.contains(":")
            if isAddress, !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) { (host, port) = (String(name), String(number)) }
        }
        return (host, port.isEmpty ? String(TCPRadioTransport.defaultPort) : port)
    }

    /// Sets the way, and forgets why an earlier one failed.
    private func choose(_ way: RadioConfiguration.Way) {
        cancel()
        self.way = way
    }

    // MARK: - The connection

    /// Whether the settings are complete.
    public var hasSettings: Bool { form.settings != nil }

    /// Whether the review can come at once, over the settings: with those that the present radio confirmed.
    /// A radio that was never on goes through Radio settings each time.
    public var skipsSettings: Bool { hasSettings && radio.isConfirmed }

    /// What the radio will be asked for, or was and refused; nil while something is missing.
    public var configuration: RadioConfiguration? {
        guard let way, let settings = form.typedSettings else { return nil }
        return RadioConfiguration(way: way, settings: settings)
    }

    /// Whether everything is there that the radio will be asked for.
    public var canConnect: Bool { configuration != nil && form.settings != nil }

    /// Connects the first radio of the device. There is none to go back to, so it is saved at once, and a
    /// failure that may pass is tried again also after the setup.
    ///
    /// - Returns: Whether it was saved.
    public func connectFirst() -> Bool {
        guard let configuration, canConnect else { return false }
        radio.use(configuration)
        return true
    }

    /// Connects the radio. The one before is saved until this one is on.
    public func connect() {
        guard let configuration, canConnect, !isConnecting else { return }
        isAsked = true
        radio.replace(with: configuration)
    }

    /// Whether the radio is being connected.
    public var isConnecting: Bool { radio.candidate?.isTrying == true }

    /// Why the radio did not come on; nil once something else would be asked for.
    public var problem: RadioProblem? {
        radio.candidate?.configuration == configuration ? radio.candidateProblem : nil
    }

    /// Forgets why an earlier attempt failed, for a review that starts afresh.
    public func reviewAgain() {
        if !isConnecting { cancel() }
    }

    /// The app is left while the review is on the screen, perhaps to allow the local network. The system
    /// does not tell when that is done.
    public func appLeft() {
        if problem?.action == .openLocalNetwork { checksOnReturn = true }
    }

    /// The app is back: asks once more for a permission that was missing.
    public func appReturned() {
        radio.checkPermission()
        guard checksOnReturn else { return }
        checksOnReturn = false
        if problem?.action == .openLocalNetwork { connect() }
    }

    /// Why the typed address can’t be reached, for the form with the address; nil once it is edited.
    public var addressProblem: String? {
        guard case .wifi(let host, let port) = radio.candidate?.configuration.way, let problem, problem.action == .tryAgain,
              case .transport(.unreachable) = radio.candidate?.failure else { return nil }
        let typed = Self.split(self.host, port: self.port)
        return typed.host.trimmingCharacters(in: ["[", "]"]) == host && typed.port == String(port) ? problem.text : nil
    }

    /// Follows the radio. The screens call it when its state changes.
    public func follow() {
        guard isAsked, radio.candidate == nil else { return }
        isAsked = false
        guard radio.isReady else { return }
        finished += 1
        returnsToRow = true
    }

    /// Disconnects the present radio from its details, which then close.
    public func disconnect() {
        radio.disconnect()
        returnsToRow = true
    }

    /// What the user should know before the radio goes. `hasServers` says whether another way into the
    /// network is left.
    public func removalWarning(hasServers: Bool) -> String {
        guard hasServers else {
            return "MagHop will have no connection until you add a radio or a server. Your chats and contacts stay on this device."
        }
        return "MagHop will stop using \(radio.presentation?.name ?? "this radio"). Your chats and contacts stay on this device."
    }

    /// Forgets the radio from its details, which then close. The pairing of the system stays.
    public func remove() {
        radio.remove()
        returnsToRow = true
    }

    /// Whether the row of the radio takes the focus now. True once for each return.
    public func takeReturn() -> Bool {
        defer { returnsToRow = false }
        return returnsToRow
    }

    /// Whether a screen of the setup is on the display. It tells the news of the radio itself.
    public var isOpen: Bool { screens.values.contains { $0 > 0 } }

    /// A screen of the setup came.
    public func enter(_ step: Step) {
        screens[step, default: 0] += 1
    }

    /// A screen of the setup went. An attempt ends with its review, and what is left of a failed one with
    /// the last screen: the form with the address still shows its reason.
    public func leave(_ step: Step) {
        screens[step, default: 1] -= 1
        Task {
            try? await Task.sleep(for: .seconds(pauseBetweenScreens))
            let isLeft = screens.values.allSatisfy { $0 <= 0 }
            if isLeft || isConnecting && screens[.review, default: 0] <= 0 { cancel() }
        }
    }

    /// Gives up the radio on trial.
    public func cancel() {
        checksOnReturn = false
        isAsked = false
        radio.cancelReplacement()
    }
}
