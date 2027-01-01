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
        /// What each connection asked for.
        private(set) var asked: [RNodeSettings] = []

        /// Creates a model as at a start of the app.
        func model() -> RadioModel {
            let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now)
            return RadioModel(engine: engine, directory: directory, store: store, delays: [0.05]) { [unowned self] configuration in
                let line = FakeLine(clock: clock)
                lines.append(line)
                asked.append(configuration.settings)
                return line
            }
        }

        /// Waits until the connection `number` was made and started, and turns its radio on.
        func turnOn(_ number: Int, with settings: RNodeSettings = RadioModelTests.settings) async {
            await say(.session(.ready(settings)), on: number)
        }

        /// Waits until the connection `number` was made and started, and lets an event happen on it.
        func say(_ event: RadioConnection.Event, on number: Int) async {
            guard await until({ self.lines.count >= number }) else {
                Issue.record("\(lines.count) connections instead of \(number)")
                return
            }
            let line = lines[number - 1]
            #expect(await until { line.state.withLock { $0.continuation != nil } })
            line.say(event)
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

    /// Another radio takes the place of the first one only once it is on, and not before.
    @Test func replacesTheRadioOnceTheNewOneIsOn() async {
        let bench = Bench()
        let model = bench.model()
        var choices = 0
        model.onChoice = { choices += 1 }
        let first = RadioConfiguration(way: Self.way, settings: Self.settings)
        let second = RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings)
        model.use(first)
        await bench.turnOn(1)
        #expect(await until { model.isReady })
        choices = 0
        model.replace(with: second)
        #expect(model.configuration == first && model.candidate?.isTrying == true && !model.isApplying)
        #expect(bench.model().configuration == first)
        #expect(await until { bench.lines.first?.reading == nil })
        await bench.turnOn(2)
        #expect(await until { model.isReady && model.candidate == nil })
        #expect(model.configuration == second && choices == 1)
        #expect(bench.model().configuration == second)
        bench.finish()
    }

    /// A radio that does not come on leaves the earlier one, which is connected again. The reason stays
    /// until the attempt is given up.
    @Test func goesBackToTheEarlierRadio() async {
        let bench = Bench()
        let model = bench.model()
        let first = RadioConfiguration(way: Self.way, settings: Self.settings)
        let second = RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings)
        model.use(first)
        await bench.turnOn(1)
        #expect(await until { model.isReady })
        model.replace(with: second)
        await bench.say(.closed(.pairingFailed), on: 2)
        #expect(await until { model.candidate?.failure == .transport(.pairingFailed) })
        await bench.turnOn(3)
        #expect(await until { model.isReady })
        #expect(model.configuration == first && model.problem == nil)
        #expect(model.candidateProblem?.action == .tryAgain)
        model.cancelReplacement()
        #expect(model.candidate == nil && model.isReady && bench.lines.count == 3)

        // Given up while it is being connected: the earlier one is connected again.
        model.replace(with: second)
        #expect(await until { bench.lines.count == 4 })
        model.cancelReplacement()
        await bench.turnOn(5)
        #expect(await until { model.isReady })
        #expect(model.configuration == first && bench.model().configuration == first)
        bench.finish()
    }

    /// The first radio is not saved until it was on, and leaves nothing behind when it fails. Bluetooth
    /// that comes back tries it again.
    @Test func savesTheFirstRadioOnceItIsOn() async throws {
        let bench = Bench()
        let model = bench.model()
        let radio = RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings)
        model.replace(with: radio)
        #expect(model.presentation == nil)
        await bench.say(.closed(.bluetoothOff), on: 1)
        #expect(await until { model.candidate?.failure == .transport(.bluetoothOff) && model.state == .off })
        #expect(model.configuration == nil && model.presentation == nil && bench.model().configuration == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.lines.count == 1)
        model.bluetoothReturned()
        await bench.turnOn(2)
        #expect(await until { model.isReady })
        #expect(model.configuration == radio && bench.model().configuration == radio)

        model.remove()
        model.replace(with: radio)
        #expect(await until { bench.lines.count == 3 })
        model.cancelReplacement()
        #expect(model.state == .off && model.configuration == nil)
        #expect(await until { bench.lines[2].reading == nil })
        bench.finish()
    }

    /// A radio that the user disconnected stays chosen and off, also after a restart and when Bluetooth
    /// comes back, until it is asked for. Another one on trial does not bring it back either.
    @Test func staysDisconnected() async {
        let bench = Bench()
        let model = bench.model()
        var choices = 0
        model.onChoice = { choices += 1 }
        let radio = RadioConfiguration(way: Self.way, settings: Self.settings)
        model.use(radio)
        await bench.turnOn(1)
        #expect(await until { model.isReady })
        choices = 0
        model.disconnect()
        #expect(model.state == .off && model.configuration == radio && !model.isInUse && choices == 1)
        #expect(model.presentation?.ending == .reconnect)
        #expect(await until { bench.lines[0].reading == nil })
        model.bluetoothReturned()
        model.checkPermission()
        let again = bench.model()
        again.connectSaved()
        #expect(again.state == .off && again.configuration == radio && again.isConfirmed)

        model.replace(with: RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings))
        await bench.say(.closed(.pairingFailed), on: 2)
        #expect(await until { model.candidate?.failure == .transport(.pairingFailed) })
        #expect(model.state == .off && bench.lines.count == 2)
        model.cancelReplacement()
        #expect(model.state == .off)

        model.reconnect()
        #expect(model.isInUse && choices == 2)
        await bench.turnOn(3)
        #expect(await until { model.isReady })
        #expect(bench.model().isInUse)
        bench.finish()
    }

    /// The firmware may answer over Wi-Fi only a moment after Bluetooth ended, so that change is tried
    /// twice.
    @Test func triesWiFiTwiceAfterBluetooth() async {
        let bench = Bench()
        let model = bench.model()
        model.pauseAfterBluetooth = 0.01
        let wifi = RadioConfiguration(way: Self.way, settings: Self.settings)
        model.use(RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.isReady })
        model.replace(with: wifi)
        await bench.say(.session(.failed(.notDetected)), on: 2)
        bench.lines[1].say(.closed(nil))
        #expect(await until { bench.lines.count == 3 })
        #expect(model.candidate?.isTrying == true)
        await bench.turnOn(3)
        #expect(await until { model.isReady && model.configuration == wifi })
        bench.finish()
    }

    /// The row of each state, and the note with a time only while that time is ahead.
    @Test func describesTheRadio() {
        let bluetooth = RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings)
        let connected = RadioPresentation(bluetooth, state: .connected(Self.settings))
        #expect(connected.name == "RNode 1A2B" && connected.detail == "Bluetooth LE · SF8" && connected.status == "Connected")
        let wifi = RadioConfiguration(way: Self.way, settings: Self.settings)
        #expect(RadioPresentation(wifi, state: .connecting).status == "Connecting…")
        let again = RadioPresentation(wifi, state: .connecting, problem: RadioProblem(.session(.silent)), isRecovering: true)
        #expect(again.status == "Reconnecting…")
        let check = RadioProblem(.session(.settingsNotConfirmed))
        #expect(RadioPresentation(wifi, state: .connecting, problem: check, isRecovering: true).status == "Checking…")
        let lost = RadioPresentation(wifi, state: .failed(.transport(.lost(nil)), retryAt: Date()))
        #expect(lost.detail == "Wi-Fi" && lost.status == "Disconnected" && lost.spoken == "radio.local, Wi-Fi, Disconnected")
        let off = RadioPresentation(wifi, state: .off)
        #expect(off.detail == "Wi-Fi · Disconnected" && off.status == "Reconnect" && off.spoken == "radio.local, Wi-Fi · Disconnected")
        #expect(connected.settingsDetail == "Bluetooth LE · SF8 · 14 dBm" && lost.settingsDetail == "Wi-Fi")
        var alarm = Self.settings
        alarm.frequency = 868_650_000
        let listening = RadioPresentation(bluetooth, state: .connected(alarm))
        #expect(listening.status == "Listen only" && listening.isOn && listening.settingsDetail == "Bluetooth LE · SF8")
        let pairing = RadioPresentation(bluetooth, state: .connecting, problem: RadioProblem(.transport(.pairingFailed)))
        #expect(pairing.status == "Pairing…")
        #expect(pairing.announcement == "RNode 1A2B, Bluetooth LE, Pairing…. Couldn’t pair with the radio. Check the code and try again.")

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

    /// The overall status with a server and a radio (answers of the designer, 1 January 2027): the radio's first
    /// attempt, both away, and each of them back.
    @Test func namesTheOverallStatus() async throws {
        let bench = Bench()
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: 4242), displayName: "Me"))
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20), store: store
        )
        let radio = bench.model()
        model.radio = radio
        let failed = ConnectionStatus.waitingToReconnect(retryAt: Date().addingTimeInterval(30), reason: "timed out")
        /// The status in words.
        func label() -> String { model.overallLabel(now: Date()) }
        model.handle(.connection(.connecting))
        #expect(label() == "Connecting…")
        model.handle(.connection(failed))
        #expect(label() == "Server unreachable" && !model.isWithoutAnyRoute, "no radio is saved")
        #expect(model.overallStatus.announcement(from: OverallStatus(phase: .connecting, route: nil)) == "Server unreachable.")
        var heard = model.overallStatus
        /// What VoiceOver says about the status since the last time.
        func news() -> String? {
            defer { heard = model.overallStatus }
            return model.overallStatus.announcement(from: heard)
        }

        radio.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        #expect(label() == "Connecting to radio…" && model.overallPhase == .connecting && !model.isWithoutAnyRoute)
        #expect(model.overallSummary == .connecting && model.overallSummary.label == "Connecting", "a failed server is no radio that dropped")
        #expect(model.chatsSyncStatus(now: Date()).label == "Connecting" && news() == "Connecting to radio." && news() == nil)
        await bench.say(.closed(.pairingRemoved), on: 1)
        #expect(await until { radio.failure != nil && radio.state != .connecting })
        #expect(label() == "Disconnected" && model.overallSummary == .disconnected && model.isWithoutAnyRoute)
        #expect(model.overallPhase == model.connectionPhase, "the actions are those of the server")
        #expect(news() == "Disconnected.")
        // The server tries again, and the radio too: both are still away.
        model.handle(.connection(.connecting))
        radio.reconnect()
        #expect(radio.state == .connecting && label() == "Disconnected" && news() == nil)
        await bench.turnOn(2)
        #expect(await until { radio.isReady })
        #expect(label() == "Connected" && model.connectionPhase != .connected)
        #expect(news() == "Connection restored.")
        await bench.say(.closed(.pairingRemoved), on: 2)
        #expect(await until { model.isWithoutAnyRoute })
        model.handle(.connection(.connected))
        #expect(label() == "Connected" && !model.isWithoutAnyRoute)
        // A connection that was lost a moment ago.
        model.handle(.connection(failed))
        #expect(label() == "Disconnected" && model.overallSummary == .disconnected)
        radio.disconnect()
        #expect(label() == "Connection lost" && model.overallSummary == .reconnecting, "the radio is only turned off")
        radio.reconnect()
        #expect(label() == "Connecting to radio…" && model.overallSummary == .connecting, "nothing dropped")
        var alarm = Self.settings
        alarm.frequency = 868_650_000
        await bench.turnOn(3, with: alarm)
        #expect(await until { radio.isReady })
        #expect(label() == "Listen only" && !model.isWithoutAnyRoute)
        radio.remove()
        #expect(label() == "Connection lost")
        bench.finish()
    }

    /// A radio that worked and dropped is being restored until the attempt ends. Then the status is
    /// Disconnected, and the attempts that follow by themselves do not change it, until the user asks for one.
    @Test(arguments: [false, true])
    func restoresADroppedRadio(hasServer: Bool) async throws {
        let bench = Bench()
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.updateSettings(hasServer
            ? AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: 4242), displayName: "Me") : AppSettings(servers: .none, displayName: "Me"))
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20), store: store
        )
        let radio = bench.model()
        model.radio = radio
        if hasServer { model.handle(.connection(.waitingToReconnect(retryAt: Date().addingTimeInterval(30), reason: "timed out"))) }
        radio.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        #expect(model.overallSummary == .connecting)
        await bench.turnOn(1)
        #expect(await until { radio.isReady })
        var heard = [model.overallStatus]
        /// Notes the status when it changed, as the screens do.
        func follow() { if model.overallStatus != heard.last { heard.append(model.overallStatus) } }

        await bench.say(.closed(.lost(nil)), on: 1)
        #expect(await until { radio.failure != nil })
        follow()
        #expect(radio.isRestoring && model.isReconnectingToRadio && !model.isConnectingToRadio && !model.isWithoutAnyRoute)
        #expect(model.overallSummary == .reconnecting && model.overallLabel(now: Date()) == "Reconnecting to radio…")
        #expect(radio.presentation?.status == "Reconnecting…" && radio.problem?.action == .reconnect)
        #expect(await until { radio.state == .connecting })
        follow()
        #expect(model.isReconnectingToRadio && radio.presentation?.status == "Reconnecting…")
        await bench.say(.closed(.lost(nil)), on: 2)
        #expect(await until { !radio.isRestoring })
        follow()
        #expect(model.overallSummary == .disconnected && model.overallLabel(now: Date()) == "Disconnected")
        // The next attempts by themselves: only the row of the radio says so.
        #expect(await until { bench.lines.count == 3 && radio.state == .connecting })
        follow()
        #expect(model.overallLabel(now: Date()) == "Disconnected" && radio.presentation?.status == "Reconnecting…")
        await bench.say(.closed(.pairingRemoved), on: 3)
        #expect(await until { radio.state == .failed(.transport(.pairingRemoved), retryAt: nil) })
        follow()
        #expect(radio.presentation?.status == "Disconnected")
        radio.reconnect()
        follow()
        #expect(model.overallLabel(now: Date()) == "Reconnecting to radio…")
        await bench.turnOn(4)
        #expect(await until { radio.isReady })
        follow()
        #expect(model.overallSummary == .connected && !radio.isRestoring)
        let said = zip(heard, heard.dropFirst()).compactMap { $1.announcement(from: $0) }
        #expect(said == ["Reconnecting to radio.", "Disconnected.", "Reconnecting to radio.", "Connection restored."])

        // A working server keeps Connected, without one the radio is being restored, and nothing comes back by itself while Bluetooth is off.
        if hasServer { model.handle(.connection(.connected)) }
        await bench.say(.closed(.lost(nil)), on: 4)
        #expect(await until { radio.isRestoring })
        #expect(model.overallSummary == (hasServer ? .connected : .reconnecting) && radio.presentation?.status == "Reconnecting…")
        await bench.turnOn(5)
        #expect(await until { radio.isReady })
        await bench.say(.closed(.bluetoothOff), on: 5)
        #expect(await until { radio.failure == .transport(.bluetoothOff) })
        #expect(!radio.isRestoring)
        radio.remove()
        bench.finish()
    }

    /// A radio alone reads the same while it is being connected.
    @Test func namesARadioAlone() async throws {
        let bench = Bench()
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.updateSettings(AppSettings(servers: .none, displayName: "Me"))
        let model = MessengerModel(
            engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20), store: store
        )
        let radio = bench.model()
        model.radio = radio
        #expect(model.overallLabel(now: Date()) == "Disconnected")
        radio.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        #expect(model.overallLabel(now: Date()) == "Connecting to radio…")
        await bench.say(.closed(.pairingRemoved), on: 1)
        #expect(await until { radio.failure != nil })
        #expect(model.overallLabel(now: Date()) == "Disconnected")
        bench.finish()
    }

    /// The servers go and the radio stays: the engine runs on, also after a restart of the app, and stops
    /// when the radio is disconnected or forgotten too.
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
        radio.disconnect()
        #expect(await until { !again.isEngineRunning })
        radio.reconnect()
        #expect(await until { again.isEngineRunning })
        radio.remove()
        #expect(await until { !again.isEngineRunning })
        bench.finish()
    }

    /// The reason stays while the radio is tried again, and goes when it is on.
    @Test func keepsTheReasonWhileItTriesAgain() async {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.say(.closed(.unreachable(nil)), on: 1)
        #expect(await until { model.failure == .transport(.unreachable(nil)) })
        #expect(model.problem?.text == "Can’t reach the radio. Check its address and port." && model.problem?.action == .editAddress)
        #expect(await until { bench.lines.count == 2 && model.state == .connecting })
        #expect(model.problem != nil && model.presentation?.status == "Connecting…")
        // An attempt that runs is not cut short.
        model.reconnect()
        await bench.turnOn(2)
        #expect(await until { model.state == .connected(Self.settings) })
        #expect(model.problem == nil && bench.lines.count == 2)
        // The address was right once.
        bench.lines.dropFirst(1).first?.say(.closed(.unreachable(nil)))
        #expect(await until { model.problem?.text == "The radio stopped responding. Check that it’s on and within range." })
        model.remove()
        #expect(model.problem == nil)
        bench.finish()
    }

    /// A change is saved once it is confirmed, with the power that the radio has.
    @Test func savesConfirmedSettings() async {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.isConfirmed })
        var change = Self.settings
        (change.spreadingFactor, change.txPower) = (9, 20)
        model.apply(change)
        #expect(model.isApplying && model.configuration?.settings.spreadingFactor == 8)
        change.txPower = 17
        await bench.turnOn(2, with: change)
        #expect(await until { model.state == .connected(change) })
        #expect(bench.asked.last?.txPower == 20 && !model.isApplying && model.draft == nil)
        #expect(model.configuration?.settings.spreadingFactor == 9 && model.configuration?.settings.txPower == 17)
        #expect(bench.model().configuration == model.configuration && bench.model().isConfirmed)
        bench.finish()
    }

    /// A radio that refuses a change, or does not confirm it, goes on with the earlier settings; the
    /// change stays as a draft with the reason.
    @Test(arguments: [RNodeSession.Failure.settingsRejected([.spreadingFactor]), .settingsNotConfirmed])
    func goesBackToConfirmedSettings(after failure: RNodeSession.Failure) async {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.turnOn(1)
        #expect(await until { model.isConfirmed })
        var change = Self.settings
        change.spreadingFactor = 6
        model.apply(change)
        await bench.say(.session(.failed(failure)), on: 2)
        await bench.say(.closed(nil), on: 2)
        await bench.turnOn(3)
        #expect(await until { model.state == .connected(Self.settings) })
        #expect(bench.asked.map(\.spreadingFactor) == [8, 6, 8])
        #expect(model.draft?.spreadingFactor == 6 && model.applyFailure == .session(failure) && model.problem == nil)
        #expect(model.configuration?.settings.spreadingFactor == 8 && model.isConfirmed)
        bench.finish()
    }

    /// Settings that were never confirmed and are refused are not asked for again by themselves.
    @Test func neverRepeatsRefusedSettings() async throws {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: Self.way, settings: Self.settings))
        await bench.say(.session(.failed(.settingsRejected([.txPower]))), on: 1)
        await bench.say(.closed(nil), on: 1)
        #expect(await until { model.problem?.action == .reviewSettings })
        var change = Self.settings
        change.txPower = 10
        model.apply(change)
        await bench.say(.session(.failed(.settingsRejected([.txPower]))), on: 2)
        await bench.say(.closed(nil), on: 2)
        #expect(await until { model.state == .failed(.session(.settingsRejected([.txPower])), retryAt: nil) })
        try await Task.sleep(for: .milliseconds(200))
        #expect(bench.lines.count == 2 && model.configuration?.settings.txPower == 10)
        bench.finish()
    }

    /// Bluetooth that comes back connects a radio that waited for it, and no other.
    @Test func goesOnWithBluetooth() async {
        let bench = Bench()
        let model = bench.model()
        model.use(RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode 1A2B"), settings: Self.settings))
        await bench.say(.closed(.notAllowed), on: 1)
        #expect(await until { model.problem?.action == .openSettings })
        model.checkPermission()
        #expect(model.state == .connecting)
        await bench.say(.closed(.pairingRemoved), on: 2)
        #expect(await until { model.problem?.action == .addRadio })
        model.bluetoothReturned()
        model.checkPermission()
        #expect(model.state == .failed(.transport(.pairingRemoved), retryAt: nil))
        model.reconnect()
        await bench.say(.closed(.notAllowed), on: 3)
        #expect(await until { model.state == .failed(.transport(.notAllowed), retryAt: nil) })
        model.bluetoothReturned()
        #expect(model.state == .connecting)
        bench.finish()
    }

    /// A radio that may only receive is no connection for messages: the overall status says so, nothing
    /// can be announced, and who it hears is shown.
    @Test func listensOnly() async throws {
        let bench = Bench()
        let radio = bench.model()
        let peer = Fixture.destination(1)
        let directory = try TemporaryDirectory()
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
        let store = try MessengerStore(directory: directory.url)
        store.updateSettings(AppSettings(endpoint: NodeEndpoint(host: "127.0.0.1", port: 4242), displayName: "Me"))
        let model = MessengerModel(engine: engine, store: store)
        model.radio = radio
        await model.launch()
        var alarm = Self.settings
        alarm.frequency = 868_650_000
        radio.use(RadioConfiguration(way: Self.way, settings: alarm))
        await bench.turnOn(1, with: alarm)
        #expect(await until { radio.isReady })
        #expect(model.isListeningOnly && model.overallPhase != .connected)
        #expect(model.overallLabel(now: Date()) == "Listen only" && model.overallSummary == .listenOnly)
        #expect(model.chatsSyncStatus(now: Date()).label == "Listen only")
        #expect(!model.canAnnounce)
        model.handle(.peer(Fixture.announce(peer, name: "Maya", heardAt: Date())))
        model.handle(.heard(destination: peer, server: RadioModel.route, at: Date()))
        let contacts = ContactsModel(messenger: model, store: ContactStore(file: directory.url.appendingPathComponent("contacts.json")))
        let search = ActivePeerSearchModel(contacts: contacts)
        #expect(search.results(now: Date()).total == 1)
        radio.apply(Self.settings)
        await bench.turnOn(2)
        #expect(await until { model.canAnnounce })
        #expect(!model.isListeningOnly && model.overallLabel(now: Date()) == "Connected")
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
        #expect(question.reason == "MagHop can’t estimate how long it will take to send this file (\(size)).")
        #expect(question.advice(now: Date()) == "You can wait up to 24 hours for a server instead." && question.cancelTitle == "Cancel")
        let large = try #require(model.radioFileQuestion(caption: "", draft: draft(40_000)))
        #expect(!question.isTooLarge && question.hint == "Radio time unavailable")
        #expect(large.isTooLarge && large.title == "File too large for radio" && large.hint == "Too large for radio")
        #expect(large.reason == "The transfer would time out while the radio is paused.")
        #expect(large.advice(now: Date()) == "MagHop can wait up to 24 hours for a server.")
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
        #expect(old.cancelTitle == "Back to chat" && !old.advice(now: Date()).contains("draft"))
        model.handle(.connection(.connected))
        #expect(model.radioFileQuestion(caption: "", draft: draft(2000)) == nil)
        // A short interruption asks nothing, neither for a new file nor for Try again.
        model.serverGraceTime = 3600
        model.handle(.connection(.connecting))
        #expect(model.radioFileQuestion(caption: "", draft: draft(2000)) == nil)
        #expect(model.radioFileQuestion(retrying: first) == nil)
        bench.finish()
    }

    /// The words of the question before and after Send, with a server saved and without one: a radio may be
    /// the only thing a person ever adds.
    @Test func wordsOfTheQuestion() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
        let locale = Locale(identifier: "en_GB")
        let sent = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 14, minute: 6)))
        /// The question about a file sent then, or still a draft.
        func question(large: Bool, server: Bool, sent isSent: Bool) -> RadioFileQuestion {
            var question = RadioFileQuestion(item: .file, size: 680_000, isTooLarge: large, hasServer: server)
            if isSent { question.deadline = sent.addingTimeInterval(24 * 3600) }
            return question
        }
        /// What can be done, some hours after it was sent.
        func advice(_ question: RadioFileQuestion, after hours: Double) -> String {
            question.advice(now: sent.addingTimeInterval(hours * 3600), calendar: calendar, locale: locale)
        }
        for large in [false, true] {
            let waiting = question(large: large, server: true, sent: true)
            #expect(advice(waiting, after: 0) == "MagHop will use a server if one connects before 14:06 tomorrow.")
            #expect(advice(waiting, after: 15) == "MagHop will use a server if one connects before 14:06 today.")
            #expect(waiting.cancelTitle == "Decide later")
            #expect(waiting.receiptText == (large ? "Too large for radio" : "Send by radio?"))
            #expect(question(large: large, server: true, sent: false).cancelTitle == "Cancel")
        }
        #expect(advice(question(large: false, server: false, sent: false), after: 0) == "Your radio may be busy during the transfer.")
        #expect(question(large: false, server: false, sent: false).cancelTitle == "Cancel")
        #expect(question(large: false, server: false, sent: true).cancelTitle == "Decide later")
        let draft = question(large: true, server: false, sent: false)
        #expect(advice(draft, after: 0) == "Choose a smaller file or add a server in Connection. Your draft is saved.")
        #expect(draft.cancelTitle == "Back to draft")
        let old = question(large: true, server: false, sent: true)
        #expect(advice(old, after: 0) == "Add a server in Connection to send this file." && old.cancelTitle == "Decide later")
        let retried = RadioFileQuestion(item: .file, size: 680_000, isTooLarge: true, hasServer: false, isRetry: true)
        #expect(advice(retried, after: 0) == "Choose a smaller file in a new message or add a server in Connection.")
        #expect(retried.cancelTitle == "Back to chat")
        var named = old
        #expect(named.reviewLabel == "Review delivery options for this file")
        named.name = "Trail map.pdf"
        #expect(named.reviewLabel == "Review delivery options for Trail map.pdf")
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
