// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

@testable import MessengerCore
import RNSKit
import Testing

/// The words of design/radio/README.md, Radio problems.
@Suite("Why a radio is away")
struct RadioProblemTests {
    private static let gone = "The radio stopped responding. Check that it’s on and within range."
    private static let rejected = "The radio rejected these settings. Review them and try again."
    private static let unconfirmed = "The radio didn’t confirm the settings."

    /// Each failure has its sentence, at most one action, and its word for a new attempt.
    @Test(arguments: [
        (.transport(.bluetoothOff), "Bluetooth is off. Turn it on to reconnect.", nil, "Connecting…"),
        (.transport(.notAllowed), "Allow MagHop to use Bluetooth to connect to this radio.", .openSettings, "Connecting…"),
        (.transport(.pairingFailed), "Couldn’t pair with the radio. Check the code and try again.", .tryAgain, "Pairing…"),
        (.transport(.notARadio), "This device isn’t an RNode. Choose a different radio.", .chooseRadio, "Connecting…"),
        (.transport(.unreachable("timeout")), gone, .reconnect, "Connecting…"),
        (.transport(.lost(nil)), gone, .reconnect, "Connecting…"),
        (.transport(.overflow), gone, .reconnect, "Connecting…"),
        (.session(.silent), gone, .reconnect, "Connecting…"),
        (.session(.restarted), gone, .reconnect, "Connecting…"),
        (.session(.radioOff), gone, .reconnect, "Connecting…"),
        (.session(.notDetected), "MagHop couldn’t detect an RNode.", .tryAgain, "Connecting…"),
        (
            .session(.firmwareTooOld(.init(major: 1, minor: 40))),
            "MagHop needs newer radio firmware. Update the radio, then reconnect.", .reconnect, "Connecting…"
        ),
        (.session(.settingsRejected([.txPower])), rejected, .reviewSettings, "Connecting…"),
        (.session(.invalidSettings([.frequency])), rejected, .reviewSettings, "Connecting…"),
        (.session(.settingsNotConfirmed), unconfirmed, .tryAgain, "Checking…"),
        (.session(.settingsChanged([.frequency])), unconfirmed, .tryAgain, "Checking…"),
        (.session(.hardware(1)), "The radio reported a hardware error. Restart it before reconnecting.", .reconnect, "Connecting…"),
    ] as [(RadioFailure, String, RadioProblem.Action?, String)])
    func explains(_ failure: RadioFailure, text: String, action: RadioProblem.Action?, progress: String) {
        let problem = RadioProblem(failure)
        #expect(problem.text == text)
        #expect(problem.action == action)
        #expect(problem.progress == progress)
    }

    /// The settings of the system have another name on the Mac.
    @Test func namesTheSettingsOfTheSystem() {
        let phone = RadioProblem(.transport(.pairingRemoved), systemSettings: "Settings")
        #expect(phone.text == "The radio forgot this device. In Settings → Bluetooth, forget this radio. Then add it again in MagHop.")
        #expect(phone.action == .addRadio)
        #if os(macOS)
        #expect(RadioProblem(.transport(.pairingRemoved)).text.contains("In System Settings → Bluetooth, forget"))
        #else
        #expect(RadioProblem(.transport(.pairingRemoved)) == phone)
        #endif
    }

    /// Before a radio was found there is nothing to reconnect.
    @Test func asksForBluetoothToSearch() {
        let problem = RadioProblem(.transport(.bluetoothOff), isFirst: true)
        #expect(problem.text == "Bluetooth is off. Turn it on to find nearby radios." && problem.action == nil)
    }

    /// After a first attempt nothing can be connected again, so no text and no button says so.
    @Test(arguments: [
        (.transport(.unreachable("timeout")), first), (.transport(.lost(nil)), first), (.session(.silent), first),
        (.session(.restarted), first), (.session(.radioOff), first),
        (.session(.hardware(1)), "The radio reported a hardware error. Restart it and try again."),
        (
            .session(.firmwareTooOld(.init(major: 1, minor: 40))),
            "MagHop needs newer radio firmware. Update the radio and try again."
        ),
    ] as [(RadioFailure, String)])
    func explainsTheFirstAttempt(_ failure: RadioFailure, text: String) {
        let problem = RadioProblem(failure, isFirst: true)
        #expect(problem.text == text && problem.action == .tryAgain)
    }

    private static let first = "Couldn’t connect to the radio. Check that it’s on and within range."

    /// An address that never answered may be wrong.
    @Test func doubtsANewAddress() {
        let problem = RadioProblem(.transport(.unreachable(nil)), isNewAddress: true)
        #expect(problem.text == "Can’t reach the radio. Check its address and port." && problem.action == .tryAgain)
        #expect(RadioProblem(.transport(.lost(nil)), isNewAddress: true).text == Self.gone)
        // The form is not on the screen once the radio is saved.
        let saved = RadioProblem(.transport(.unreachable(nil)), isNewAddress: true, isSaved: true)
        #expect(saved.text == problem.text && saved.action == .editAddress && saved.action?.connects == false)
        #expect(RadioProblem(.transport(.unreachable(nil)), isSaved: true).action == .reconnect)
        let denied = RadioProblem(.transport(.unreachable("-65570: PolicyDenied")), isNewAddress: true, isSaved: true)
        #expect(denied.action == .openLocalNetwork)
    }
}
