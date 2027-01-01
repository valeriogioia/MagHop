// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
@testable import MessengerCore
@testable import MessengerUI
import RNSKit
import Testing

/// The radio boards of `--screen radio-…`.
@Suite("Radio boards")
@MainActor
struct RadioBoardTests {
    /// Every board opens on the three servers, or on the one that failed, and only with the mock engine.
    @Test(arguments: RadioBoard.allCases)
    func opens(_ board: RadioBoard) {
        let options = MessengerLaunchOptions(arguments: ["MagHop", "--mock-engine", "--screen", board.rawValue])
        #expect(options.mockScenario == (board.hasFailedServer ? .unreachable : .servers))
        #expect(board.servers?.count == (board.hasFailedServer ? 1 : 3))
        #expect(MessengerLaunchOptions(arguments: ["MagHop", "--screen", board.rawValue]).mockScenario == .normal)
        #expect(options.opensSetup == board.rawValue.hasPrefix("radio-first"))
    }

    /// Every board of a problem shows its sentence, and its action brings the radio back.
    @Test(arguments: RadioBoard.allCases.filter { $0.failure != nil && !$0.isWithoutRadio })
    func recovers(_ board: RadioBoard) async throws {
        let radio = board.radio()
        #expect(await until { radio.problem != nil })
        let presentation = try #require(radio.presentation)
        #expect(presentation.status == "Disconnected" && !presentation.detail.contains("SF"))
        #expect(presentation.symbol == ([.unreachable, .firstWiFiFailed].contains(board) ? "wifi" : "antenna.radiowaves.left.and.right"))
        radio.reconnect()
        #expect(radio.problem != nil)
        #expect(await until { radio.isReady && radio.problem == nil })
    }

    /// The boards of Radio settings show their note or their reason.
    @Test func guides() async {
        for (board, note) in [
            (RadioBoard.listenOnly, "Listen only. MagHop won’t transmit on this frequency."),
            (.bandEdge, "Listen only. MagHop won’t transmit on this frequency."),
            (.powerWarning, "This power may exceed the limit for this frequency in Europe. Check local rules and your antenna gain."),
            (.power, "The radio reduced transmit power from 20 to 17 dBm."),
        ] {
            let radio = board.radio()
            // Another test may set it while this one waits.
            let edit = RadioBoard.edit
            #expect(await until { radio.isReady })
            let form = RadioSettingsModel(radio: radio)
            edit?(form)
            #expect(await until { form.follow(); return (form.frequencyNote ?? form.powerNote)?.text == note }, "\(board)")
        }
        for (board, issue) in [(RadioBoard.invalidFrequency, RadioSettingsModel.FrequencyError.invalid), (.unsupportedFrequency, .unsupported)] {
            let radio = board.radio()
            let edit = RadioBoard.edit
            #expect(await until { radio.isReady })
            let form = RadioSettingsModel(radio: radio)
            edit?(form)
            #expect(await until { form.follow(); return radio.isReady && form.frequencyIssue == issue }, "\(board)")
        }
        let refused = RadioBoard.refused.radio()
        let edit = RadioBoard.edit
        #expect(await until { refused.isReady })
        let form = RadioSettingsModel(radio: refused)
        edit?(form)
        #expect(await until { refused.isReady && form.problem?.action == .reviewSettings })
        // The first setup ends in its three ways, and only a radio that was never on fails for the first time.
        for (board, note) in [
            (RadioBoard.firstConnected, nil), (.firstListening, FirstRadioResult.listeningNote),
            (.firstFailed, "Couldn’t connect to the radio. Check that it’s on and within range."),
        ] as [(RadioBoard, String?)] {
            let radio = board.radio()
            #expect(await until { radio.isReady || radio.problem != nil })
            #expect(radio.problem?.text == (board == .firstListening ? nil : note), "\(board)")
            #expect(radio.canSend == (board == .firstConnected), "\(board)")
        }
        #expect(RadioBoard.unresponsive.failure == RadioBoard.firstFailed.failure)
        let alone = RadioBoard.listeningAlone.radio()
        #expect(await until { alone.presentation?.status == "Listen only" })
    }

    /// The question names the radio, in the words of the design, and tells when nothing else is left.
    @Test func asksBeforeARemoval() {
        let setup = RadioSetupModel(radio: RadioBoard.bluetooth.radio())
        #expect(setup.removalWarning(hasServers: true) == "MagHop will stop using RNode Alba. Your chats and contacts stay on this device.")
        #expect(setup.removalWarning(hasServers: false) == "MagHop will have no connection until you add a radio or a server. "
            + "Your chats and contacts stay on this device.")
    }

    /// Polls a condition for at least two minutes and 200 turns.
    private func until(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(120)
        // In a full run the main actor can be so busy that two minutes are only a few turns.
        var turns = 0
        while Date() < deadline || turns < 200 {
            if condition() { return true }
            turns += 1
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }
}
#endif
