// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation
import RNSKit

/// The fields of Radio settings, with the guidance under them (design/radio/README.md, Frequency and
/// power). Nothing changes on the radio before `apply()`.
@MainActor
@Observable
public final class RadioSettingsModel {
    /// A note under a field.
    public enum Note: Equatable, Sendable {
        /// The radio will only receive on the typed frequency.
        case listenOnly(isAlarm: Bool)
        /// The chosen power may be more than is allowed.
        case highPower
        /// The radio took over less power than it was asked for.
        case reducedPower(String)

        /// The bold start of the note, if any.
        public var title: String? {
            if case .listenOnly = self { "Listen only." } else { nil }
        }

        /// The sentence after the title.
        public var text: String {
            switch self {
            case .listenOnly(isAlarm: true): "MagHop won’t transmit on this alarm frequency."
            case .listenOnly(isAlarm: false): "MagHop won’t transmit on this frequency."
            case .highPower: "This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain."
            case .reducedPower(let text): text
            }
        }

        /// The whole note, for VoiceOver.
        public var spoken: String {
            [title, text].compactMap(\.self).joined(separator: " ")
        }
    }

    /// The bandwidths of LoRa chips in Hz.
    nonisolated static let commonBandwidths: [UInt32] = [
        7_800, 10_400, 15_600, 20_800, 31_250, 41_700, 62_500, 125_000, 250_000, 500_000,
    ]

    /// The radio whose settings these are.
    @ObservationIgnored public let radio: RadioModel
    /// The frequency in MHz, as typed.
    public var frequency = "" { didSet { edited(frequency != oldValue) } }
    /// The bandwidth in Hz.
    public var bandwidth: UInt32 = 0 { didSet { edited(bandwidth != oldValue) } }
    public var spreadingFactor: UInt8 = 0 { didSet { edited(spreadingFactor != oldValue) } }
    /// The denominator of the coding rate.
    public var codingRate: UInt8 = 0 { didSet { edited(codingRate != oldValue) } }
    /// The transmit power in dBm.
    public var txPower: UInt8 = 0 { didSet { edited(txPower != oldValue) } }
    /// Whether a lower power that the radio chose still has its note: after Apply, until the next edit.
    private var showsReduction = false
    /// The settings that Apply asked for and that are not answered yet.
    private var asked: RNodeSettings?

    /// Opens the settings of a radio: those that were refused, if there are any, else the present ones.
    public init(radio: RadioModel) {
        self.radio = radio
        if let settings = radio.draft ?? radio.configuration?.settings { show(settings) }
    }

    /// Opens the settings for a radio that is still to be connected: those of the present one, or the
    /// default profile of the design, Medium Fast. The frequency stays empty then: only the user knows
    /// that of the network, and what is allowed there.
    init(newOn radio: RadioModel) {
        self.radio = radio
        if let settings = radio.configuration?.settings {
            show(settings)
        } else {
            (bandwidth, spreadingFactor, codingRate, txPower) = (250_000, 9, 5, 14)
        }
    }

    /// The settings as typed; nil while the frequency is no number or out of range.
    public var settings: RNodeSettings? {
        guard let hertz = Self.hertz(frequency) else { return nil }
        let settings = RNodeSettings(
            frequency: hertz, bandwidth: bandwidth, txPower: txPower, spreadingFactor: spreadingFactor, codingRate: codingRate
        )
        guard settings.invalidFields.isEmpty else { return nil }
        // With the airtime limit of the band.
        return RadioConfiguration(way: .wifi(host: "", port: 0), settings: settings).settings
    }

    /// The bandwidths to choose from, with the present one.
    public var bandwidths: [UInt32] {
        Self.commonBandwidths.contains(bandwidth) ? Self.commonBandwidths : (Self.commonBandwidths + [bandwidth]).sorted()
    }

    // MARK: - Guidance

    /// The note under the frequency.
    public var frequencyNote: Note? {
        guard case .listenOnly(let isAlarm) = settings.flatMap(RadioAdvice.init) else { return nil }
        return .listenOnly(isAlarm: isAlarm)
    }

    /// The note under the transmit power. Listen only comes before it, since nothing is sent then.
    public var powerNote: Note? {
        switch settings.flatMap(RadioAdvice.init) {
        case .listenOnly: return nil
        case .highPower: return .highPower
        case nil:
            guard showsReduction, let reduction = radio.powerReduction else { return nil }
            return .reducedPower(RadioPresentation.powerNote(reduction))
        }
    }

    /// Whether the transmit power can be chosen.
    public var allowsPower: Bool {
        frequencyNote == nil
    }

    /// Whether the typed frequency is wrong. An empty field is not.
    public var hasWrongFrequency: Bool {
        !frequency.trimmingCharacters(in: .whitespaces).isEmpty && settings == nil
    }

    // MARK: - Apply

    /// Whether the fields differ from what the radio has, or from what it confirmed last.
    public var isChanged: Bool {
        guard let settings else { return true }
        return settings != radio.configuration?.settings
    }

    /// Whether Apply is on the screen: something changed, or the radio did not take the settings over.
    public var offersApply: Bool {
        isChanged || problem != nil
    }

    /// Whether Apply can be used.
    public var canApply: Bool {
        settings != nil && !isWaiting
    }

    /// Whether the radio still has to answer.
    public var isWaiting: Bool {
        asked != nil && radio.state == .connecting
    }

    /// Why the radio did not take the settings over: a refused change, or refused settings without
    /// others to go back to.
    public var problem: RadioProblem? {
        if let problem = radio.applyProblem { return problem }
        guard let problem = radio.problem, problem.action == .reviewSettings || asked != nil else { return nil }
        return problem
    }

    /// Asks the radio for the typed settings.
    public func apply() {
        guard canApply, let settings else { return }
        asked = settings
        showsReduction = true
        radio.apply(settings)
    }

    /// Takes over what became of Apply. The screen calls it when the state of the radio changes.
    public func follow() {
        guard asked != nil, !radio.isApplying else { return }
        if case .connected = radio.state {
            asked = nil
            // The power that the radio confirmed; the values it refused stay as typed.
            if radio.draft == nil, let settings = radio.configuration?.settings { show(settings) }
        }
    }

    /// Fills the fields without counting as an edit.
    private func show(_ settings: RNodeSettings) {
        let reduction = showsReduction
        frequency = Self.megahertz(settings.frequency)
        bandwidth = settings.bandwidth
        spreadingFactor = settings.spreadingFactor
        codingRate = settings.codingRate
        txPower = settings.txPower
        showsReduction = reduction
    }

    /// The note about a lower power goes with the next edit.
    private func edited(_ isEdit: Bool) {
        if isEdit, asked == nil { showsReduction = false }
    }

    // MARK: - Numbers

    /// A frequency in MHz with at least three decimals: "868.650".
    public nonisolated static func megahertz(_ hertz: UInt32) -> String {
        let decimals = String(format: "%06d", hertz % 1_000_000)
        let kept = max(3, decimals.count - decimals.reversed().prefix { $0 == "0" }.count)
        return "\(hertz / 1_000_000).\(decimals.prefix(kept))"
    }

    /// Reads a frequency in MHz, with a point or a comma; nil when it is no number.
    nonisolated static func hertz(_ text: String) -> UInt32? {
        let text = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(text), value.isFinite else { return nil }
        return UInt32(exactly: (value * 1_000_000).rounded())
    }

    /// A bandwidth in kHz: "62.5 kHz".
    public nonisolated static func kilohertz(_ hertz: UInt32) -> String {
        let decimals = String(format: "%03d", hertz % 1000)
        let kept = decimals.prefix(decimals.count - decimals.reversed().prefix { $0 == "0" }.count)
        return kept.isEmpty ? "\(hertz / 1000) kHz" : "\(hertz / 1000).\(kept) kHz"
    }
}
