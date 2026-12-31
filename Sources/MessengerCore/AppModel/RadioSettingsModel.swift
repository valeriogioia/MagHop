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
        /// The radio will only receive on this channel.
        case listenOnly
        /// The chosen power may be more than is allowed.
        case highPower
        /// The radio took over less power than it was asked for.
        case reducedPower(String)

        /// The note, also for VoiceOver.
        public var text: String {
            switch self {
            case .listenOnly: "Listen only. MagHop won’t transmit on this frequency."
            case .highPower: "This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain."
            case .reducedPower(let text): text
            }
        }
    }

    /// Why the typed frequency cannot be used.
    public enum FrequencyError: Equatable, Sendable {
        /// The field is empty, or what it holds is no number.
        case invalid
        /// No RNode has this frequency, or this radio refused it.
        case unsupported

        /// The sentence under the field.
        public var text: String {
            switch self {
            case .invalid: "Enter a frequency in MHz, for example 867.200."
            case .unsupported: "This radio doesn’t support that frequency. Choose another."
            }
        }
    }

    /// The bandwidths of LoRa chips in Hz.
    nonisolated static let commonBandwidths: [UInt32] = [
        7_800, 10_400, 15_600, 20_800, 31_250, 41_700, 62_500, 125_000, 250_000, 500_000,
    ]

    /// The radio whose settings these are.
    @ObservationIgnored public let radio: RadioModel
    /// The frequency in MHz, as typed.
    public var frequency = "" {
        didSet {
            edited(frequency != oldValue)
            if frequency != oldValue { mayBeUnfinished = true }
        }
    }
    /// The bandwidth in Hz.
    public var bandwidth: UInt32 = 0 { didSet { edited(bandwidth != oldValue) } }
    public var spreadingFactor: UInt8 = 0 { didSet { edited(spreadingFactor != oldValue) } }
    /// The denominator of the coding rate.
    public var codingRate: UInt8 = 0 { didSet { edited(codingRate != oldValue) } }
    /// The transmit power in dBm.
    public var txPower: UInt8 = 0 { didSet { edited(txPower != oldValue) } }
    /// Whether a lower power that the radio chose still has its note: after Apply, until the next edit.
    private var showsReduction = false
    /// Whether the user may still be typing the frequency, until `finishFrequency()`.
    private var mayBeUnfinished = true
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

    /// The settings to ask the radio for; nil while the frequency cannot be used.
    public var settings: RNodeSettings? {
        frequencyError == nil ? typedSettings : nil
    }

    /// The settings as typed, also with a frequency that this radio refused; nil while they are none.
    var typedSettings: RNodeSettings? {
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
        settings.flatMap(RadioAdvice.init) == .listenOnly ? .listenOnly : nil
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

    /// What is wrong with the typed frequency; nil while it can be used.
    public var frequencyError: FrequencyError? {
        guard let megahertz = Self.number(frequency) else { return .invalid }
        guard let hertz = Self.hertz(megahertz), RNodeSettings.frequencyRange.contains(hertz), hertz != refusedFrequency else {
            return .unsupported
        }
        return nil
    }

    /// The error under the frequency. An empty field and the first digits of a higher number have none
    /// while the user may still be typing.
    public var frequencyIssue: FrequencyError? {
        guard let frequencyError else { return nil }
        let text = frequency.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowest = Double(RNodeSettings.frequencyRange.lowerBound) / 1_000_000
        let isStart = text.allSatisfy(\.isWholeNumber) && Self.number(text) ?? 0 < lowest
        return mayBeUnfinished && isStart ? nil : frequencyError
    }

    /// The user paused, or left the field: what it holds counts as it is.
    public func finishFrequency() {
        mayBeUnfinished = false
    }

    /// The frequency that this radio did not take over, as long as its answer is known.
    private var refusedFrequency: UInt32? {
        let answers = [
            (radio.applyFailure, radio.draft), (radio.candidate?.failure, radio.candidate?.configuration.settings),
            (radio.failure, radio.configuration?.settings),
        ]
        for case (.session(.settingsRejected(let fields))?, let settings?) in answers where fields.contains(.frequency) {
            return settings.frequency
        }
        return nil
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

    /// Reads a number as people type or paste it: digits of any script, and one decimal separator, which
    /// may be a point, a comma or that of the locale.
    nonisolated static func number(_ text: String, locale: Locale = .current) -> Double? {
        let separators = Set(".,٫" + (locale.decimalSeparator ?? ""))
        var plain = ""
        for character in text.trimmingCharacters(in: .whitespacesAndNewlines) {
            if let digit = character.wholeNumberValue, (0 ... 9).contains(digit) {
                plain += String(digit)
            } else if separators.contains(character), !plain.contains(".") {
                plain += "."
            } else {
                return nil
            }
        }
        return Double(plain)
    }

    /// A frequency in Hz; nil when it is too high for a number of 32 bits.
    private nonisolated static func hertz(_ megahertz: Double) -> UInt32? {
        UInt32(exactly: (megahertz * 1_000_000).rounded())
    }

    /// Reads a frequency in MHz; nil when it is no number or far too high.
    nonisolated static func hertz(_ text: String) -> UInt32? {
        number(text).flatMap { hertz($0) }
    }

    /// A bandwidth in kHz: "62.5 kHz".
    public nonisolated static func kilohertz(_ hertz: UInt32) -> String {
        let decimals = String(format: "%03d", hertz % 1000)
        let kept = decimals.prefix(decimals.count - decimals.reversed().prefix { $0 == "0" }.count)
        return kept.isEmpty ? "\(hertz / 1000) kHz" : "\(hertz / 1000).\(kept) kHz"
    }
}
