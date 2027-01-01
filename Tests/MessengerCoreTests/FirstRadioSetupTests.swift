// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The first setup with a radio and no server (design/radio/README.md, First setup with a radio).
@Suite("First setup with a radio")
@MainActor
struct FirstRadioSetupTests {
    typealias Bench = NoServerTests.Bench

    /// An app with nothing saved, and its setup with the name typed.
    private func firstRun(usesRadio: Bool = true) async throws -> (Bench, FirstServerSetup) {
        let bench = try Bench(AppSettings(), usesRadio: usesRadio)
        await bench.model.launch()
        return (bench, FirstServerSetup(model: bench.model, name: "Maya"))
    }

    /// Chooses a radio and its frequency in the steps, as far as the review.
    private func choose(_ setup: FirstServerSetup, megahertz: String = "867.200") throws -> RadioSetupModel {
        let radio = try #require(setup.model.radioSetup)
        setup.choice = .radio
        setup.beginRadio()
        radio.choose(NearbyRadio(id: UUID(), name: "RNode Alba", rssi: -58))
        radio.form.frequency = megahertz
        (radio.form.bandwidth, radio.form.spreadingFactor) = (125_000, 8)
        return radio
    }

    /// The third option is there only where a radio can be used, and the arrow keys stop at the ends.
    @Test func offersARadioWhereOneCanBeUsed() async throws {
        let (_, setup) = try await firstRun()
        #expect(setup.choices == [.defaultServer, .custom, .radio] && setup.choice == .defaultServer)
        #expect(FirstServerChoice.allCases.map(\.actionTitle) == ["Connect", "Continue", "Continue"])
        #expect(FirstServerChoice.custom.neighbor(in: setup.choices, isBelow: true) == .radio)
        #expect(FirstServerChoice.radio.neighbor(in: setup.choices, isBelow: true) == .radio)
        #expect(FirstServerChoice.radio.neighbor(in: setup.choices, isBelow: false) == .custom)
        #expect(FirstServerChoice.defaultServer.neighbor(in: setup.choices, isBelow: false) == .defaultServer)

        let (_, without) = try await firstRun(usesRadio: false)
        #expect(without.choices == [.defaultServer, .custom])
        #expect(FirstServerChoice.custom.neighbor(in: without.choices, isBelow: true) == .custom)
        // Nothing of the radio can be reached, even if it was asked for.
        without.choice = .radio
        #expect(await !without.connect())
        #expect(await !without.connectRadio())
        #expect(without.model.needsSetup && without.model.firstRadioResult == nil)
    }

    /// Selecting, typing and going back save nothing and connect nothing, and every value stays.
    @Test func keepsTheDraft() async throws {
        let (bench, setup) = try await firstRun()
        let saved = bench.model.settings
        let radio = try choose(setup)
        (radio.host, radio.port) = ("alba.local", "7634")
        #expect(await !setup.connect(), "no server is meant")
        setup.choice = .defaultServer
        setup.choice = .radio
        setup.beginRadio()
        #expect(radio.host == "alba.local" && radio.port == "7634" && radio.form.frequency == "867.200")
        #expect(radio.configuration != nil)
        #expect(bench.model.settings == saved && bench.radio.configuration == nil && bench.attempts == 0 && bench.starts == 0)
        radio.form.frequency = ""
        #expect(await !setup.connectRadio())
        #expect(bench.model.settings == saved && bench.attempts == 0)
    }

    /// Connect saves the name and the radio, and no server. The setup ends on the connection, which may
    /// send only once the radio confirmed its settings.
    @Test func connectsWithoutAServer() async throws {
        let (bench, setup) = try await firstRun()
        let model = bench.model
        #expect(model.needsSetup)
        let radio = try choose(setup)
        #expect(await setup.connectRadio())
        #expect(model.settings.servers.isEmpty && model.settings.displayName == "Maya" && !model.needsSetup)
        #expect(try MessengerStore(directory: bench.store.directory).settings.servers.isEmpty)
        #expect(bench.radio.configuration == radio.configuration && !bench.radio.isConfirmed)
        #expect(model.firstRadioResult?.actions == [.openChats] && model.firstRadioResult?.note == nil)
        #expect(!model.canAnnounce && model.overallPhase == .connecting)
        #expect(await until { bench.starts == 1 })
        #expect(bench.engine.startedServers.isEmpty)

        await bench.say(.on(NoServerTests.radioSettings))
        #expect(await until { model.firstRadioResult?.presentation.ending == .connected })
        #expect(model.firstRadioResult?.actions == [.openChats] && model.overallPhase == .connected && bench.radio.isConfirmed)
        #expect(bench.starts == 1 && model.settings.servers.isEmpty)
        // A file asks at once, and there is no server to wait for.
        var draft = AttachmentDraft()
        draft.addFile(name: "a.bin", data: Data(count: 50))
        let question = try #require(model.radioFileQuestion(caption: "", draft: draft))
        #expect(!model.isWithoutServer && !model.hasSavedServer && !question.hasServer)
        #expect(question.title == "Send by radio?" && question.advice(now: Date()) == "Your radio may be busy during the transfer.")
    }

    /// A failed first attempt keeps the radio and goes on trying. A server that is chosen then is added
    /// beside it.
    @Test func goesOnAfterAFailure() async throws {
        let (bench, setup) = try await firstRun()
        let model = bench.model
        _ = try choose(setup)
        #expect(await setup.connectRadio())
        await bench.say(.off(.session(.silent)))
        #expect(await until { model.firstRadioResult?.note != nil })
        let result = try #require(model.firstRadioResult)
        #expect(result.note == "Couldn’t connect to the radio. Check that it’s on and within range.")
        #expect(result.actions == [.recover(.tryAgain), .chooseServer, .openChats] && !result.isTrying)
        #expect(result.presentation.status == "Disconnected" && model.overallPhase == .off && !model.needsSetup)
        guard case .failed(_, retryAt: .some) = bench.radio.state else { Issue.record("no retry"); return }

        bench.radio.reconnect()
        #expect(model.firstRadioResult?.isTrying == true && model.firstRadioResult?.note == result.note)

        setup.choice = .defaultServer
        #expect(await setup.connect())
        #expect(model.settings.servers.servers.map(\.address) == [DefaultServer.address] && bench.radio.configuration != nil)
        #expect(model.firstRadioResult == nil && model.hasBothRoutes, "Connection shows both")
    }

    /// A server whose first Connect failed stays when a radio is chosen after it.
    @Test func keepsAServerThatFailed() async throws {
        let (bench, setup) = try await firstRun()
        let model = bench.model
        #expect(await setup.connect())
        #expect(!model.hasBothRoutes)
        let failed = ConnectionStatus.waitingToReconnect(retryAt: Date().addingTimeInterval(600), reason: "timed out")
        model.handle(.serverStatus(id: model.settings.servers.primary.id, failed))
        model.handle(.connection(failed))
        let radio = try choose(setup)
        #expect(await setup.connectRadio())
        #expect(model.settings.servers.servers.map(\.address) == [DefaultServer.address])
        #expect(bench.radio.configuration != nil && model.firstRadioResult == nil && model.hasBothRoutes)
        // Each has its own state, and the one that works counts for both.
        await bench.say(.on(try #require(radio.configuration?.settings)))
        #expect(await until { model.overallPhase == .connected })
        #expect(model.connectedServerCount.connected == 0 && bench.radio.presentation?.status == "Connected")
        await bench.say(.off(.session(.silent)))
        #expect(await until { bench.radio.presentation?.status != "Connected" })
        model.handle(.serverStatus(id: model.settings.servers.primary.id, .connected))
        model.handle(.connection(.connected))
        #expect(model.overallPhase == .connected && model.connectedServerCount.connected == 1 && model.hasBothRoutes)
        #expect(model.settings.servers.count == 1)
    }

    /// A radio that may only receive ends the setup too, and says what it can’t do.
    @Test func endsListeningOnly() async throws {
        let (bench, setup) = try await firstRun()
        let radio = try choose(setup, megahertz: "868.650")
        #expect(await setup.connectRadio())
        await bench.say(.on(try #require(radio.configuration?.settings)))
        #expect(await until { bench.model.firstRadioResult?.presentation.ending == .listenOnly })
        let result = try #require(bench.model.firstRadioResult)
        #expect(result.note == "You can receive messages, but you can’t send on this frequency.")
        #expect(result.actions == [.editSettings, .chooseServer, .openChats])
        #expect(!bench.model.canAnnounce && bench.model.overallLabel(now: Date()) == "Listen only" && !bench.model.needsSetup)
    }

    /// A known cause has its own text and first action; without one Choose a server comes first.
    @Test(arguments: [
        (.transport(.bluetoothOff), false, "Bluetooth is off. Turn it on to find nearby radios.", nil),
        (.transport(.notAllowed), false, "Allow MagHop to use Bluetooth to connect to this radio.", .recover(.openSettings)),
        (.transport(.notARadio), false, "This device isn’t an RNode. Choose a different radio.", .recover(.chooseRadio)),
        (.transport(.unreachable(nil)), true, "Can’t reach the radio. Check its address and port.", .recover(.editAddress)),
        (
            .transport(.unreachable("-65570: PolicyDenied")), true,
            "Allow MagHop to use the local network to connect to this radio.", .recover(.openLocalNetwork)
        ),
        (.session(.settingsRejected([.txPower])), false, "The radio rejected these settings. Review them and try again.", .recover(.reviewSettings)),
    ] as [(RadioFailure, Bool, String, FirstRadioResult.Action?)])
    func namesTheCause(_ failure: RadioFailure, isWiFi: Bool, text: String, action: FirstRadioResult.Action?) async throws {
        let bench = try Bench(AppSettings(servers: .none, displayName: "Maya"))
        await bench.model.launch()
        let way: RadioConfiguration.Way = isWiFi ? .wifi(host: "alba.local", port: 7633) : .bluetooth(id: UUID(), name: "RNode Alba")
        bench.radio.use(RadioConfiguration(way: way, settings: NoServerTests.radioSettings))
        await bench.say(.off(failure))
        #expect(await until { bench.model.firstRadioResult?.note == text })
        #expect(bench.model.firstRadioResult?.actions == [action, .chooseServer, .openChats].compactMap(\.self))
    }

    /// A radio that was kept after Delete identity skips the choice, whatever its state: only the name is
    /// asked, then it goes on.
    @Test(arguments: [false, true])
    func skipsTheChoiceForAKeptRadio(isDisconnected: Bool) async throws {
        let bench = try Bench(AppSettings(servers: .none, displayName: "Maya"))
        await bench.turnOn()
        if isDisconnected { bench.radio.disconnect() }
        let configuration = bench.radio.configuration
        // The settings of a new identity: without the name, and as on a new device if they were lost.
        for settings in [IdentityRemoval.settingsKept(from: bench.model.settings), AppSettings()] {
            let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x98), maximumContentLength: 200)
            let folder = try TemporaryDirectory()
            let store = try MessengerStore(directory: folder.url)
            store.updateSettings(settings)
            let model = MessengerModel(engine: engine, store: store)
            model.radio = bench.radio
            await model.launch()
            let setup = FirstServerSetup(model: model, name: "Nora")
            #expect(model.needsSetup && setup.hasSavedRoute && !setup.hasSavedServer)
            #expect(await setup.connectToSavedRoutes())
            #expect(!model.needsSetup && model.settings.displayName == "Nora" && model.settings.servers.isEmpty)
            #expect(bench.radio.configuration == configuration)
            #expect(engine.calls.contains { if case .start = $0 { true } else { false } } == !isDisconnected)
            let result = try #require(model.firstRadioResult)
            if isDisconnected {
                #expect(result.actions == [.recover(.reconnect), .chooseServer, .openChats] && result.note == nil)
            } else {
                #expect(result.actions == [.openChats] && result.presentation.ending == .connected)
            }
        }
    }

    /// The address of a radio that never answered is corrected where it was typed, or as it was saved.
    @Test func correctsTheAddress() async throws {
        let (bench, setup) = try await firstRun()
        bench.radio.use(RadioConfiguration(way: .wifi(host: "alba.local", port: 7634), settings: NoServerTests.radioSettings))
        let radio = try #require(bench.model.radioSetup)
        setup.beginRadioAddress()
        #expect(radio.host == "alba.local" && radio.port == "7634")
        radio.host = "other.local"
        setup.beginRadioAddress()
        #expect(radio.host == "other.local")
        // The settings are kept too, and come before the review again. The same address is no error.
        #expect(!radio.skipsSettings)
        #expect(radio.form.settings != nil && radio.form.settings == bench.radio.configuration?.settings)
        radio.host = "alba.local"
        #expect(radio.submitAddress())
        #expect(radio.configuration?.way == .wifi(host: "alba.local", port: 7634))
    }
}

/// Polls a condition for at least two minutes and 200 turns: in a full run the main actor can be so busy
/// that two minutes are only a few turns.
@MainActor
private func until(_ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(120)
    var turns = 0
    while Date() < deadline || turns < 200 {
        if condition() { return true }
        turns += 1
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
