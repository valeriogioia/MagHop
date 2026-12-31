// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The fields of Radio settings, on radios that exist only here.
@Suite("Radio settings")
@MainActor
struct RadioSettingsModelTests {
    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)

    /// A radio that is on, which has at most 17 dBm and refuses SF6.
    private func radio(_ settings: RNodeSettings = Self.settings) async -> RadioModel {
        let model = RadioModel.demo(RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode"), settings: settings), delay: 0) { _, asked in
            guard asked.spreadingFactor != 6 else { return [.off(.session(.settingsRejected([.spreadingFactor])))] }
            var confirmed = asked
            confirmed.txPower = min(asked.txPower, 17)
            return [.on(confirmed)] + (asked.txPower > 17 ? [.powerReduced(.init(requested: asked.txPower, confirmed: 17))] : [])
        }
        #expect(await until { model.isReady })
        return model
    }

    /// Listen only comes under the frequency at once, takes the power away and keeps its value; another
    /// frequency gives it back. The radio changes only with Apply.
    @Test func guidesTheFrequency() async {
        let radio = await radio()
        let form = RadioSettingsModel(radio: radio)
        #expect(form.frequency == "867.200" && form.frequencyNote == nil && form.powerNote == nil && !form.offersApply)
        form.txPower = 20
        #expect(form.powerNote?.spoken == "This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain.")
        #expect(form.canApply && form.allowsPower)
        form.frequency = "868,65"
        #expect(form.frequencyNote?.spoken == "Listen only. MagHop won’t transmit on this alarm frequency.")
        #expect(form.powerNote == nil && !form.allowsPower && form.txPower == 20 && form.canApply)
        #expect(radio.advice == nil && radio.canSend)
        form.frequency = "867.2"
        #expect(form.frequencyNote == nil && form.allowsPower && form.powerNote == .highPower)
        form.frequency = "868.650"
        form.apply()
        #expect(await until { radio.advice?.isListenOnly == true })
        form.follow()
        #expect(!radio.canSend && form.frequencyNote == .listenOnly(isAlarm: true) && !form.offersApply)
        #expect(radio.presentation?.status == "Listen only")
    }

    /// A channel that hangs over the end of its band is no alarm frequency.
    @Test func namesNoAlarmsWithoutThem() async {
        let form = RadioSettingsModel(radio: await radio())
        form.frequency = "862.000"
        #expect(form.frequencyNote?.spoken == "Listen only. MagHop won’t transmit on this frequency.")
    }

    /// The power that the radio confirmed takes the place of the chosen one, with a note until the next
    /// edit. Opened again, only the value is there.
    @Test func showsTheConfirmedPower() async {
        let radio = await radio()
        let form = RadioSettingsModel(radio: radio)
        form.frequency = "869.525"
        form.txPower = 20
        #expect(form.powerNote == nil)
        form.apply()
        #expect(form.isWaiting && !form.canApply)
        #expect(await until { radio.powerReduction != nil })
        form.follow()
        #expect(form.txPower == 17 && radio.configuration?.settings.txPower == 17 && !form.offersApply)
        #expect(form.powerNote == .reducedPower("The radio reduced transmit power from 20 to 17 dBm."))
        #expect(radio.presentation?.settingsDetail == "Bluetooth LE · SF8 · 17 dBm")
        #expect(RadioSettingsModel(radio: radio).powerNote == nil)
        form.txPower = 10
        #expect(form.powerNote == nil)
        form.txPower = 17
        #expect(form.powerNote == nil)
    }

    /// Refused values stay in the fields with the reason, also when the screen is opened again, and the
    /// radio goes on with the earlier ones.
    @Test func keepsRefusedValues() async {
        let radio = await radio()
        let form = RadioSettingsModel(radio: radio)
        form.spreadingFactor = 6
        form.apply()
        #expect(await until { radio.applyFailure != nil && radio.isReady })
        form.follow()
        #expect(form.spreadingFactor == 6 && form.offersApply && form.canApply)
        #expect(form.problem?.text == "The radio rejected these settings. Review them and try again.")
        #expect(radio.presentation?.detail == "Bluetooth LE · SF8" && radio.problem == nil)
        let again = RadioSettingsModel(radio: radio)
        #expect(again.spreadingFactor == 6 && again.problem != nil)
        again.spreadingFactor = 7
        again.apply()
        #expect(await until { radio.isReady && radio.configuration?.settings.spreadingFactor == 7 })
        again.follow()
        #expect(again.problem == nil && !again.offersApply)
    }

    /// Frequencies are read with a point or a comma and shown with at least three decimals; what is no
    /// frequency cannot be applied.
    @Test func readsAndShowsNumbers() async {
        #expect(RadioSettingsModel.megahertz(868_650_000) == "868.650" && RadioSettingsModel.megahertz(869_462_500) == "869.4625")
        #expect(RadioSettingsModel.megahertz(915_000_000) == "915.000")
        #expect(RadioSettingsModel.hertz("869,4625") == 869_462_500 && RadioSettingsModel.hertz(" 915 ") == 915_000_000)
        #expect(RadioSettingsModel.kilohertz(62_500) == "62.5 kHz" && RadioSettingsModel.kilohertz(125_000) == "125 kHz")
        #expect(RadioSettingsModel.kilohertz(31_250) == "31.25 kHz")
        let form = RadioSettingsModel(radio: await radio())
        for text in ["", "abc", "-867.2", "1e40", "nan", "99", "4000", "868650000"] {
            form.frequency = text
            #expect(!form.canApply && form.hasWrongFrequency == !text.isEmpty, "\(text)")
        }
        form.bandwidth = 203_125
        #expect(form.bandwidths.contains(203_125) && form.bandwidths == form.bandwidths.sorted())
    }

    /// Polls a condition for at least two minutes and 200 turns.
    private func until(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(120)
        // In a full run the main actor can be so busy that two minutes are only a few turns.
        var turns = 0
        while Date() < deadline || turns < 200 {
            if condition() { return true }
            turns += 1
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
#endif
