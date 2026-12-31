// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

@Suite("The radio of this device")
@MainActor
struct RadioModelTests {
    /// SF8 at 125 kHz in the band of 1 %, without a limit in the radio.
    private static let settings = RNodeSettings(frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5)
    private static let way = RadioConfiguration.Way.wifi(host: "radio.local", port: 7633)

    /// A model with pretended connections, and those it made.
    @MainActor
    private final class Bench {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("radio-model-\(UUID().uuidString)")
        let store = RadioStore()
        let clock = ManualClock()
        private(set) var lines: [FakeLine] = []

        /// Creates a model as at a start of the app.
        func model() -> RadioModel {
            let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now)
            return RadioModel(engine: engine, directory: directory, store: store, delays: [0.05]) { [unowned self] _ in
                let line = FakeLine(clock: clock)
                lines.append(line)
                return line
            }
        }

        /// Waits until the connection `number` was made and started, and turns its radio on.
        func turnOn(_ number: Int) async {
            guard await until({ self.lines.count == number }) else {
                Issue.record("\(lines.count) connections instead of \(number)")
                return
            }
            let line = lines[number - 1]
            #expect(await until { line.state.withLock { $0.continuation != nil } })
            line.say(.session(.ready(RadioModelTests.settings)))
        }

        /// Removes the files.
        func finish() { try? FileManager.default.removeItem(at: directory) }
    }

    /// The limit of the band goes to the radio too.
    @Test func limitsTheRadioByItsBand() {
        var configuration = RadioConfiguration(way: Self.way, settings: Self.settings)
        #expect(configuration.settings.longAirtimeLimit == 100)
        configuration.settings.frequency = 869_525_000
        #expect(configuration.settings.longAirtimeLimit == 1000)
        configuration.settings.frequency = 864_000_000
        #expect(configuration.settings.longAirtimeLimit == 10)
        // A part for alarms: zero would switch the limit off.
        configuration.settings.frequency = 868_650_000
        #expect(configuration.settings.longAirtimeLimit == 1)
    }

    /// The choice is remembered, connected again after a restart, and gone once removed.
    @Test func remembersTheRadio() async {
        let bench = Bench()
        let first = bench.model()
        first.connectSaved()
        #expect(first.state == .off)
        first.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { first.state == .connected(Self.settings) })

        let second = bench.model()
        #expect(second.configuration == first.configuration)
        second.connectSaved()
        await bench.turnOn(2)
        #expect(await until { second.state == .connected(Self.settings) })
        second.remove()
        #expect(second.state == .off)
        #expect(await until { bench.lines.dropFirst(1).first?.reading == nil })
        #expect(bench.model().configuration == nil)
        bench.finish()
    }

    /// A broken connection is made again; one the user has to do something about is not.
    @Test func connectsAgainOnlyWhenItHelps() async throws {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.state == .connected(Self.settings) })
        bench.lines.dropFirst(0).first?.say(.closed(.lost(nil)))
        await bench.turnOn(2)
        #expect(await until { model.state == .connected(Self.settings) })
        bench.lines.dropFirst(1).first?.say(.closed(.pairingRemoved))
        #expect(await until { model.state == .failed(.transport(.pairingRemoved), retryAt: nil) })
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.lines.count == 2)
        bench.finish()
    }

    /// The row of each state, and the note with a time only while that time is ahead.
    @Test func describesTheRadio() {
        let bluetooth = RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings)
        let connected = RadioPresentation(bluetooth, state: .connected(Self.settings))
        #expect(connected.name == "RNode 1A2B" && connected.detail == "Bluetooth LE · SF8" && connected.status == "Connected")
        let wifi = RadioConfiguration(way: Self.way, settings: Self.settings)
        #expect(RadioPresentation(wifi, state: .connecting).status == "Connecting…")
        let lost = RadioPresentation(wifi, state: .failed(.transport(.lost(nil)), retryAt: Date()))
        #expect(lost.detail == "Wi-Fi · Disconnected" && lost.status == "Reconnect" && lost.spoken == "radio.local, Wi-Fi · Disconnected")

        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let unknown = "Radio send limit reached. Sending resumes automatically."
        #expect(RadioPresentation.limitNote(.init(until: nil), now: noon).text == unknown)
        #expect(RadioPresentation.limitNote(.init(until: noon), now: noon).text == unknown)
        let later = RadioPresentation.limitNote(.init(until: noon.addingTimeInterval(900)), now: noon)
        #expect(later.time.map { later.text == "Radio send limit reached. Sending resumes automatically at \($0)." } == true)
        let tomorrow = RadioPresentation.limitNote(.init(until: noon.addingTimeInterval(13 * 3600)), now: noon)
        #expect(tomorrow.text.contains("automatically tomorrow"))
        #expect(RadioPresentation.powerNote(.init(requested: 20, confirmed: 17)) == "The radio reduced transmit power from 20 to 17 dBm.")
    }

    /// With the radio alone the app is connected, can announce, and shows who was heard by radio;
    /// without it nothing of that remains.
    @Test func countsAsAConnection() async throws {
        let bench = Bench()
        let radio = bench.model()
        let peer = Fixture.destination(1)
        let directory = try TemporaryDirectory()
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
        let model = MessengerModel(engine: engine, store: try MessengerStore(directory: directory.url))
        model.radio = radio
        let servers = ServersModel(model: model)
        model.handle(.peer(Fixture.announce(peer, name: "Maya", heardAt: Date())))
        model.handle(.heard(destination: peer, server: RadioModel.route, at: Date()))
        #expect(model.overallPhase == model.connectionPhase && model.overallPhase != .connected)
        #expect(servers.activePeers(now: Date()).isEmpty)
        radio.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.overallPhase == .connected })
        #expect(model.connectionPhase != .connected && model.connectedServerCount.connected == 0)
        #expect(servers.activePeers(now: Date()).map(\.destination) == [peer])
        radio.remove()
        #expect(model.overallPhase != .connected && servers.activePeers(now: Date()).isEmpty)
        bench.finish()
    }

    /// The servers go and the radio stays: the engine runs on, also after a restart of the app, and stops
    /// when the radio is forgotten too.
    @Test func outlivesTheServers() async throws {
        let bench = Bench()
        let directory = try TemporaryDirectory()
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
        let store = try MessengerStore(directory: directory.url)
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: 4242), displayName: "Me"))
        let model = MessengerModel(engine: engine, store: store)
        let radio = bench.model()
        model.radio = radio
        await model.launch()
        radio.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.overallPhase == .connected })
        let servers = ServersModel(model: model)
        await servers.disconnectAll()
        #expect(model.isEngineRunning && !model.settings.connectionEnabled)
        #expect(engine.calls.last == .updateServers([]))
        #expect(model.overallPhase == .connected && model.connectionPhase != .connected)
        // A new name is told by radio too.
        var form = SettingsForm(settings: model.settings)
        form.displayName = "Maya"
        #expect(await model.apply(form))
        #expect(engine.calls.suffix(2) == [.setDisplayName("Maya"), .announce])

        let again = MessengerModel(engine: engine, store: store)
        again.radio = radio
        await again.launch()
        #expect(again.isEngineRunning)
        #expect(engine.calls.contains { if case .start(let endpoint, _, _) = $0 { endpoint.host.isEmpty } else { false } })
        await ServersModel(model: again).connectAll()
        #expect(again.settings.connectionEnabled)
        #expect(engine.calls.contains { if case .start(let endpoint, _, _) = $0 { !endpoint.host.isEmpty } else { false } })
        await ServersModel(model: again).disconnectAll()
        radio.remove()
        #expect(await until { !again.isEngineRunning })
        bench.finish()
    }

    /// A file asks before it goes by radio, only while no server is connected and only when it can go at
    /// all. The answer is kept with the message.
    @Test func asksBeforeFiles() async throws {
        let bench = Bench()
        let directory = try TemporaryDirectory()
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 200)
        let store = try MessengerStore(directory: directory.url)
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: 4242), displayName: "Me"))
        let model = MessengerModel(engine: engine, store: store)
        let radio = bench.model()
        model.radio = radio
        model.serverGraceTime = 3600
        await model.launch()
        /// A draft with a file of `size` bytes.
        func draft(_ size: Int) -> AttachmentDraft {
            var draft = AttachmentDraft()
            draft.addFile(name: "a.bin", data: Data(count: size))
            return draft
        }
        #expect(model.radioFileQuestion(caption: "", draft: draft(2000)) == nil)
        radio.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { radio.isReady })
        // The first seconds after the start belong to the servers.
        #expect(model.radioFileQuestion(caption: "", draft: draft(2000)) == nil)
        model.serverGraceTime = 0.05
        model.restartServerGrace()
        #expect(await until { model.isWithoutServer })
        let question = try #require(model.radioFileQuestion(caption: "", draft: draft(2000)))
        #expect(question.item == .file && question.hasServer)
        let size = AttachmentSizeText.amount(model.limitDecision(caption: "", draft: draft(2000)).total)
        #expect(question.message == "MagHop can’t estimate how long it will take to send this file (\(size)). You can wait up to 24 hours for a server instead.")
        let large = try #require(model.radioFileQuestion(caption: "", draft: draft(40_000)))
        #expect(!question.isTooLarge && question.hint == "Radio time unavailable")
        #expect(large.isTooLarge && large.title == "File too large for radio" && large.hint == "Too large for radio")
        #expect(large.message == "The transfer would time out while the radio is paused. MagHop can wait up to 24 hours for a server.")
        let alone = RadioFileQuestion(item: .file, size: 40_000, isTooLarge: true, hasServer: false)
        #expect(alone.cancelTitle == "Back to draft" && alone.message.hasSuffix("Your draft is saved."))
        // Seconds after Send it still says 24 hours.
        for (seconds, words) in [
            (86_390, "24 hours"), (65_000, "18 hours"), (5_000, "1 hour"), (3_590, "59 minutes"), (61, "1 minute"), (5, "1 minute")
        ] {
            let sent = RadioFileQuestion(item: .file, size: 2_000, isTooLarge: false, hasServer: true, remaining: TimeInterval(seconds))
            #expect(sent.message.hasSuffix("You can wait up to \(words) for a server instead."))
        }
        #expect(model.radioFileQuestion(caption: "", draft: AttachmentDraft()) == nil)

        let peer = Fixture.destination(1)
        for byRadio in [true, false] {
            #expect(await model.send("", attachments: draft(2000), sendDirectly: false, byRadio: byRadio, to: peer) == .sent)
            #expect(store.messages(with: peer).last?.radioChoice == RadioChoice(isByRadio: byRadio, settings: byRadio ? Self.settings : nil))
        }
        let again = try MessengerStore(directory: directory.url)
        #expect(again.messages(with: peer).map(\.radioChoice?.isByRadio) == [true, false])
        // Try again asks again, and the new answer counts.
        let first = try #require(store.messages(with: peer).first).id
        #expect(await model.stopSending(messageID: first))
        let retried = try #require(model.radioFileQuestion(retrying: first))
        #expect(retried.isRetry && !retried.isTooLarge && retried.size != nil && retried.item == .file)
        #expect(await model.retry(messageID: first, byRadio: false))
        #expect(store.messages(with: peer).first?.radioChoice == RadioChoice(isByRadio: false))
        let old = RadioFileQuestion(item: .file, size: 40_000, isTooLarge: true, hasServer: false, isRetry: true)
        #expect(old.cancelTitle == "Back to chat" && !old.message.contains("draft"))
        model.handle(.connection(.connected))
        #expect(model.radioFileQuestion(caption: "", draft: draft(2000)) == nil)
        // A short interruption asks nothing, neither for a new file nor for Try again.
        model.serverGraceTime = 3600
        model.handle(.connection(.connecting))
        #expect(model.radioFileQuestion(caption: "", draft: draft(2000)) == nil)
        #expect(model.radioFileQuestion(retrying: first) == nil)
        bench.finish()
    }

    /// Discarding the model turns the radio off: the engine of another identity needs it.
    @Test func letsGoOfTheRadio() async {
        let bench = Bench()
        var model: RadioModel? = bench.model()
        model?.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model?.state == .connected(Self.settings) })
        model = nil
        #expect(await until { bench.lines.dropFirst(0).first?.reading == nil })
        bench.finish()
    }
}

/// Polls a condition on the main actor for up to two minutes: in the complete suite many tests want
/// that actor at the same time.
@MainActor
private func until(_ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(120)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
