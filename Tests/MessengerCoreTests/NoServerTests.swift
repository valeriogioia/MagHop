// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// A radio alone, without a saved server (design/radio/README.md, Managing the last connection).
@Suite("Without a saved server")
@MainActor
struct NoServerTests {
    /// An app with a radio whose answers the test gives.
    @MainActor
    final class Bench {
        let folder: TemporaryDirectory
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 200)
        let store: MessengerStore
        let radio: RadioModel
        let model: MessengerModel
        private let lines: Lines
        /// How many connections to the radio were opened.
        var attempts: Int { lines.open.count }

        /// The connections of the radio.
        @MainActor
        private final class Lines {
            var open: [AsyncStream<RadioStatus>.Continuation] = []
        }

        /// Creates the app, not launched yet.
        init(_ settings: AppSettings, usesRadio: Bool = true) throws {
            folder = try TemporaryDirectory()
            store = try MessengerStore(directory: folder.url.appendingPathComponent("data"))
            store.updateSettings(settings)
            let lines = Lines()
            self.lines = lines
            radio = RadioModel(directory: folder.url.appendingPathComponent("radio"), delays: [3600]) { _ in
                let (stream, continuation) = AsyncStream<RadioStatus>.makeStream()
                lines.open.append(continuation)
                return stream
            } stop: {}
            model = MessengerModel(engine: engine, store: store)
            if usesRadio { model.radio = radio }
        }

        /// Chooses the radio and lets it answer.
        func turnOn(_ settings: RNodeSettings = NoServerTests.radioSettings) async {
            let earlier = lines.open.count
            radio.use(RadioConfiguration(way: .bluetooth(id: UUID(), name: "RNode Alba"), settings: settings))
            #expect(await until { self.lines.open.count > earlier })
            await say(.on(settings))
            #expect(await until { self.radio.isReady })
        }

        /// The latest connection reports `status`, and ends with a failure.
        func say(_ status: RadioStatus) async {
            #expect(await until { !self.lines.open.isEmpty })
            lines.open.last?.yield(status)
            if case .off = status { lines.open.last?.finish() }
        }

        /// How often the engine was started and stopped.
        var starts: Int { engine.calls.count { if case .start = $0 { true } else { false } } }
        var stops: Int { engine.calls.count { $0 == .stop } }
    }

    static let radioSettings = RNodeSettings(
        frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5
    )
    private static let home = ServerEntry(name: "Home", host: "127.0.0.1", port: 4242)

    /// Settings with one server, or with none by choice.
    private static func settings(_ servers: ServerList = ServerList(home), name: String = "Me") -> AppSettings {
        AppSettings(servers: servers, displayName: name)
    }

    // MARK: - What is saved

    /// An empty list is saved and read as such. Only a list that was saved empty counts: a missing or
    /// unreadable one falls back to the single server of earlier versions, as before.
    @Test func savesAnEmptyList() throws {
        let data = try JSONEncoder().encode(Self.settings(.none))
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded == Self.settings(.none) && decoded.servers.isEmpty && decoded.servers.summary == "None saved")
        #expect(!decoded.isComplete && decoded.hasName && !AppSettings().servers.isEmpty)
        #expect(ServerList(servers: []) == nil)
        for servers in [#"[{"host":"","port":4242}]"#, #""broken""#, "null"] {
            let json = #"{"servers":\#(servers),"endpoint":{"host":"192.0.2.10","port":4242},"displayName":"Me"}"#
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(settings.servers.count == 1 && settings.endpoint.host == "192.0.2.10", "\(servers)")
        }
    }

    /// MagHop 1.1.0 refuses an empty list and reads the single server beside it, which has no address: it
    /// keeps the name and the chats, and asks for a server.
    @Test func survivesAnEarlierVersion() throws {
        let data = try JSONEncoder().encode(Self.settings(.none))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((object["servers"] as? [Any])?.isEmpty == true)
        #expect((object["endpoint"] as? [String: Any])?["host"] as? String == "")
        #expect((object["endpoint"] as? [String: Any])?["port"] as? Int == 4242 && object["nodeName"] as? String == "")
        object["servers"] = nil
        let earlier = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(earlier.displayName == "Me" && !earlier.isComplete && earlier.servers.count == 1)
        // The server chosen there comes back with the update.
        var chosen = earlier
        chosen.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(chosen))
        #expect(back.isComplete && back.servers.count == 1)
    }

    /// The forms and the settings of a single server work on an empty list, and none adds a server by
    /// itself.
    @Test func editsWithoutAServer() throws {
        var settings = Self.settings(.none)
        #expect(settings.endpoint.host.isEmpty && settings.nodeName.isEmpty && settings.nodeLabel.isEmpty)
        settings.nodeName = "Home"
        settings.endpoint = NodeEndpoint(host: "", port: 1)
        #expect(settings.servers.isEmpty)
        var form = SettingsForm(settings: settings)
        form.displayName = "Maya"
        // Still what tells that no server is saved.
        #expect(form.hostError != nil && form.isValid)
        let renamed = try #require(form.settings(basedOn: settings))
        #expect(renamed.displayName == "Maya" && renamed.servers.isEmpty)
        (form.host, form.nodeName) = ("192.0.2.10", "Home")
        let chosen = try #require(form.settings(basedOn: settings))
        #expect(chosen.servers.count == 1 && chosen.nodeName == "Home" && chosen.isComplete)
        form.displayName = " "
        #expect(form.settings(basedOn: settings) == nil)
        // Before the first choice an address is still asked for.
        var first = SettingsForm(settings: AppSettings())
        first.displayName = "Maya"
        #expect(first.hostError != nil && first.settings(basedOn: AppSettings()) == nil)
    }

    // MARK: - Without a radio nothing changes

    /// Where no radio can be used, as in every release build before the radio ships: the last server
    /// stays, and an empty list, left by a version with a radio, asks for a server and starts nothing.
    @Test func changesNothingWithoutARadio() async throws {
        let bench = try Bench(Self.settings(), usesRadio: false)
        await bench.model.launch()
        let servers = ServersModel(model: bench.model)
        #expect(!servers.canRemoveServers && !bench.model.needsSetup)
        #expect(await servers.remove(Self.home.id) == .failed("You need at least one server. You can disconnect it instead."))
        #expect(servers.servers.count == 1 && bench.starts == 1)

        let empty = try Bench(Self.settings(.none), usesRadio: false)
        await empty.model.launch()
        #expect(empty.model.needsSetup && !empty.model.canRunInBackground && empty.model.engineServers.isEmpty)
        await empty.model.connect()
        await empty.model.retryConnection()
        await empty.model.sceneDidBecomeActive()
        #expect(empty.starts == 0)
        let setup = FirstServerSetup(model: empty.model)
        #expect(!setup.hasSavedServer)
        setup.choice = .custom
        (setup.draft.host, setup.draft.name) = ("192.0.2.10", "Home")
        #expect(await setup.connect())
        #expect(!empty.model.needsSetup && empty.model.settings.nodeName == "Home" && empty.starts == 1)
        #expect(empty.engine.startedServers.map(\.endpoint.host) == ["192.0.2.10"])
    }

    /// Where a radio can be used and none is saved, the last server stays too.
    @Test func keepsTheLastServerWithoutASavedRadio() async throws {
        let bench = try Bench(Self.settings())
        await bench.model.launch()
        let servers = ServersModel(model: bench.model)
        #expect(!servers.canRemoveServers)
        #expect(await !servers.remove(Self.home.id).isSaved)
        // The radio went while the question was open.
        await bench.turnOn()
        #expect(servers.canRemoveServers)
        bench.radio.remove()
        #expect(await !servers.remove(Self.home.id).isSaved)
        #expect(servers.servers == [Self.home])
    }

    /// The question before the last server goes tells how the radio that is left stands. While another
    /// server is saved, or no radio is, there is no such question.
    @Test func warnsByTheStateOfTheRadio() async throws {
        let cabin = ServerEntry(name: "", host: "cabin.example")
        let bench = try Bench(Self.settings(try #require(ServerList(servers: [Self.home, cabin]))))
        await bench.model.launch()
        let servers = ServersModel(model: bench.model)
        await bench.turnOn()
        #expect(servers.lastServerWarning(for: cabin.id) == nil)
        #expect(await servers.remove(Self.home.id).isSaved)
        // A server without a name is told by its host.
        let start = "Without cabin.example, MagHop will rely on your radio. "
        #expect(servers.lastServerWarning(for: cabin.id) == start + "If it disconnects, you’ll be offline.")
        await bench.say(.off(.session(.silent)))
        let away = start + "Your radio is disconnected. You’ll be offline until it reconnects or you add a server."
        #expect(await until { servers.lastServerWarning(for: cabin.id) == away })
        var settings = Self.radioSettings
        settings.frequency = 868_650_000
        await bench.turnOn(settings)
        let listening = start + "Your radio is set to listen only. You won’t be able to send messages."
        #expect(await until { servers.lastServerWarning(for: cabin.id) == listening })
        bench.radio.remove()
        #expect(servers.lastServerWarning(for: cabin.id) == nil)
    }

    // MARK: - A radio alone

    /// The last server goes while the radio stays on: the engine keeps running, nothing of the server is
    /// left, and a server that is added later connects at once.
    @Test func goesOnWithTheRadio() async throws {
        let bench = try Bench(Self.settings())
        let model = bench.model
        await model.launch()
        await bench.turnOn()
        model.handle(.serverStatus(id: Self.home.id, .connected))
        model.handle(.connection(.connected))
        #expect(await ServersModel(model: model).remove(Self.home.id).isSaved)
        #expect(bench.engine.startedServers.isEmpty && bench.stops == 0 && bench.starts == 1)
        // A late report about the server that is gone.
        model.handle(.serverStatus(id: Self.home.id, .connected))
        model.handle(.connection(.connected))
        #expect(model.connection == .disconnected && model.serverStatuses.isEmpty && model.connectedServerCount == (0, 0))
        #expect(model.overallPhase == .connected && model.canAnnounce && !model.needsSetup && model.canRunInBackground)
        #expect(bench.store.settings.servers.isEmpty && bench.store.settings.connectionEnabled)
        // Nothing that acts on servers ends or restarts it.
        await model.disconnect()
        await model.connect()
        await model.retryConnection()
        await ServersModel(model: model).connectAll()
        await model.sceneDidBecomeActive()
        #expect(bench.starts == 1 && bench.stops == 0 && model.settings.servers.isEmpty && model.settings.connectionEnabled)

        #expect(await ServersModel(model: model).add(ServerDraft(name: "Home", host: "192.0.2.10")).isSaved)
        #expect(bench.engine.startedServers.map(\.endpoint.host) == ["192.0.2.10"] && bench.starts == 1)
    }

    /// Without a server none has a problem and none is there to edit: the forms start empty, and only what
    /// the user saves in them is added.
    @Test func hasNoServerToRepair() async throws {
        let bench = try Bench(Self.settings())
        let model = bench.model
        await model.launch()
        await bench.turnOn()
        #expect(await ServersModel(model: model).remove(Self.home.id).isSaved)
        let failed = ConnectionStatus.waitingToReconnect(retryAt: Date(), reason: "timed out")
        model.handle(.serverStatus(id: Self.home.id, failed))
        model.handle(.connection(failed))
        #expect(model.connectionIssue == nil && model.engineServers.isEmpty)
        let empty = model.serverToRepair
        #expect(empty.host.isEmpty && empty.name.isEmpty && empty.id != Self.home.id)
        let setup = FirstServerSetup(model: model)
        setup.prepareToEdit()
        #expect(setup.choice == .custom && setup.draft == ServerDraft() && !setup.draft.isValid)
        #expect(await !setup.connect())
        #expect(model.settings.servers.isEmpty)
        // Edit server and Choose another server, left open while the last server went.
        let draft = ServerDraft(name: "Cabin", host: "192.0.2.10")
        #expect(await ServersModel(model: model).updateAndConnect(empty.id, with: draft).isSaved)
        #expect(model.settings.servers.servers.map(\.name) == ["Cabin"])
        #expect(await ServersModel(model: model).remove(model.settings.servers.primary.id).isSaved)
        #expect(await ServersModel(model: model).useDefaultServer(insteadOf: model.serverToRepair.id).isSaved)
        #expect(model.settings.servers.servers.map(\.address) == [DefaultServer.address])
    }

    /// Servers that the user had disconnected are gone with the last one, and so is the disconnection.
    @Test func forgetsTheDisconnection() async throws {
        let bench = try Bench(Self.settings())
        await bench.model.launch()
        await bench.turnOn()
        await bench.model.disconnect()
        #expect(!bench.model.settings.connectionEnabled)
        #expect(await ServersModel(model: bench.model).remove(Self.home.id).isSaved)
        #expect(bench.model.settings.connectionEnabled && bench.stops == 0)
        #expect(await ServersModel(model: bench.model).add(ServerDraft(host: "192.0.2.10")).isSaved)
        #expect(bench.engine.startedServers.count == 1)
    }

    /// A relaunch with an empty list goes on with the radio, without the setup, and the name can change.
    @Test func launchesWithTheRadioAlone() async throws {
        let bench = try Bench(Self.settings(.none))
        let model = bench.model
        bench.radio.use(RadioConfiguration(way: .wifi(host: "alba.local", port: 7633), settings: Self.radioSettings))
        await model.launch()
        #expect(await until { bench.starts == 1 })
        #expect(!model.needsSetup && bench.engine.startedServers.isEmpty)
        #expect(model.overallPhase == .connecting)
        await bench.say(.on(Self.radioSettings))
        #expect(await until { model.overallPhase == .connected })
        var form = SettingsForm(settings: model.settings)
        form.displayName = "Maya"
        #expect(await model.apply(form))
        #expect(bench.engine.calls.contains(.setDisplayName("Maya")) && model.settings.servers.isEmpty && bench.starts == 1)
        // A connection that worked is restored; that is said until the attempt ends.
        await bench.say(.off(.session(.silent)))
        #expect(await until { bench.radio.failure != nil })
        #expect(model.overallPhase == .connecting && model.overallSummary == .reconnecting)
        #expect(model.overallLabel(now: Date()) == "Reconnecting to radio…")
    }

    /// A radio that may only receive is no connection for messages, also as the only route.
    @Test func listensAlone() async throws {
        var settings = Self.radioSettings
        settings.frequency = 868_650_000
        let bench = try Bench(Self.settings(.none))
        await bench.model.launch()
        await bench.turnOn(settings)
        #expect(bench.model.overallLabel(now: Date()) == "Listen only" && !bench.model.canAnnounce)
    }

    /// The radio alone can announce us. That is not an announce that was received.
    @Test func announcesByRadioAlone() async throws {
        let bench = try Bench(Self.settings(.none))
        let model = bench.model
        await model.launch()
        #expect(!model.canAnnounce)
        await bench.turnOn()
        #expect(await until { model.canAnnounce })
        await model.announceNow()
        #expect(bench.engine.calls.contains(.announce) && model.lastAnnounceAt == nil)
        let heard = Date(timeIntervalSince1970: 1_800_000_000)
        model.handle(.peer(PeerAnnouncement(
            destination: Fixture.destination(0x21), displayName: "Nina", identityHash: Data(repeating: 0x21, count: 16),
            heardAt: heard, hops: 1, rawPacket: Data("announce".utf8)
        )))
        #expect(model.lastAnnounceAt == heard)
        await model.announceNow()
        #expect(model.lastAnnounceAt == heard)
    }

    /// Without the only radio nothing is left: the engine stops, the app says Disconnected and does not
    /// start the setup again, also after a relaunch. The first server then connects at once.
    @Test func hasNoRouteAtAll() async throws {
        let bench = try Bench(Self.settings(.none))
        let model = bench.model
        await model.launch()
        await bench.turnOn()
        #expect(await until { bench.starts == 1 })
        bench.radio.remove()
        #expect(await until { bench.stops == 1 })
        #expect(!model.needsSetup && model.overallPhase == .off && !model.canRunInBackground && !model.canAnnounce)
        let again = MessengerModel(engine: bench.engine, store: try MessengerStore(directory: bench.store.directory))
        again.radio = bench.radio
        await again.launch()
        #expect(!again.needsSetup && bench.starts == 1)
        #expect(await ServersModel(model: model).add(ServerDraft(host: "192.0.2.10")).isSaved)
        #expect(bench.starts == 2 && bench.engine.startedServers.count == 1)
    }

    /// Deleting an identity keeps the empty list and clears the name, which opens the setup.
    @Test func keepsTheChoiceWithoutTheIdentity() async throws {
        let kept = IdentityRemoval.settingsKept(from: Self.settings(.none))
        #expect(kept.servers.isEmpty && kept.displayName.isEmpty && kept.connectionEnabled)
        let bench = try Bench(kept)
        #expect(bench.model.needsSetup)
    }

    /// The choice of a relay stays for a later server. Until then none can be used.
    @Test func keepsTheRelayChoice() async throws {
        let bench = try Bench(Self.settings())
        await bench.model.launch()
        await bench.turnOn()
        await bench.model.chooseRelay(Fixture.destination(7), collectPrevious: false)
        #expect(await ServersModel(model: bench.model).remove(Self.home.id).isSaved)
        #expect(bench.model.relayChoice.specific == Fixture.destination(7) && bench.model.settings.servers.isEmpty)
        #expect(bench.model.offlineDeliverySummary(now: Date()) == "Manual · No relay available")
        #expect(bench.model.relayNotice(now: Date()) == nil && bench.model.offlineDeliveryNeedsServer)
    }

    /// By radio alone nothing promises a relay or asks for one: no check of the inbox is offered, asked or
    /// left running, and a relay known from before is not shown as the current one.
    @Test func promisesNoRelay() async throws {
        let bench = try Bench(Self.settings())
        let model = bench.model
        await model.launch()
        await bench.turnOn()
        model.handle(.connection(.connected))
        model.handle(.relay(RelaySelection(destination: Fixture.destination(7), name: "North Ridge", hops: 1)))
        model.handle(.inboxSync(.failed(.unreachable)))
        #expect(model.usableRelay != nil && model.canUseRelays && model.chatsSyncStatus(now: Date()).canCheck)
        // The server is away: the overall state is Connected by radio, and still nothing can be checked.
        model.handle(.connection(.waitingToReconnect(retryAt: Date().addingTimeInterval(60), reason: "timed out")))
        #expect(model.overallPhase == .connected && !model.chatsSyncStatus(now: Date()).canCheck)

        #expect(await ServersModel(model: model).remove(Self.home.id).isSaved)
        #expect(model.usableRelay == nil && model.currentRelayDestination == nil && !model.canUseRelays)
        #expect(model.offlineDeliverySummary(now: Date()) == "Automatic · No relay available")
        let status = model.chatsSyncStatus(now: Date())
        #expect(status.phase == .off && !status.canCheck && !status.isActive && status.problem == nil && status.label == "Connected")
        let mobile = model.mobileChatsSyncStatus(now: Date())
        #expect(!mobile.usesRelays && !mobile.canCheck && !mobile.showsCheck && mobile.recovery == .none)
        let checks = bench.engine.calls.count { $0 == .checkForMessages }
        #expect(await model.retryInboxSync() == .offline && !model.canRefreshInbox)
        await model.sceneDidBecomeActive()
        #expect(bench.engine.calls.count { $0 == .checkForMessages } == checks)
        #expect(!model.canRefreshInBackground && model.canRunInBackground)
        #expect(await BackgroundRefresh(host: model).run() == .skipped)
        #expect(RelayPresentation.radioNote == "Large files may not send. Offline delivery needs a server.")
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
