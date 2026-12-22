// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@MainActor
@Suite("Choose a server at first launch")
struct FirstServerSetupTests {
    typealias Harness = StoreModelTests.Harness

    /// A harness with nothing saved, and its setup with a name typed.
    func firstRun() async throws -> (Harness, FirstServerSetup) {
        let harness = try Harness(displayName: nil)
        await harness.model.launch()
        return (harness, FirstServerSetup(model: harness.model, name: "Tester"))
    }

    @Test("Prometheus One is selected, the custom form is empty, and nothing is saved")
    func initialState() async throws {
        let (harness, setup) = try await firstRun()
        #expect(DefaultServer.name == "Prometheus One")
        #expect(DefaultServer.address == "1.maghop.app:4242")
        #expect(!DefaultServer.endpoint.isLocalNetwork)
        #expect(setup.choice == .defaultServer)
        #expect(setup.choice.actionTitle == "Connect")
        #expect(setup.draft == ServerDraft(name: "", host: "", port: "4242"))
        #expect(!setup.hasSavedServer)
        #expect(setup.nameForm.displayName == "Tester")
        #expect(harness.model.needsSetup)
        #expect(harness.model.settings.endpoint.host.isEmpty)
    }

    @Test("Selecting and typing neither save nor connect")
    func selectionOnly() async throws {
        let (harness, setup) = try await firstRun()
        let saved = harness.model.settings
        setup.choice = .custom
        #expect(setup.choice.actionTitle == "Continue")
        setup.draft.host = "rns.example.org"
        setup.choice = .defaultServer
        #expect(harness.model.settings == saved)
        #expect(harness.engine.calls.isEmpty)
        #expect(setup.draft.host == "rns.example.org")
    }

    @Test("Connect saves Prometheus One with its name and starts the engine")
    func connectDefault() async throws {
        let (harness, setup) = try await firstRun()
        setup.draft = ServerDraft(name: "Draft", host: "rns.example.org")
        #expect(await setup.connect())
        let reloaded = try MessengerStore(directory: harness.directory.url).settings
        #expect(reloaded.servers.count == 1)
        #expect(reloaded.servers.primary.name == "Prometheus One")
        #expect(reloaded.servers.primary.endpoint == NodeEndpoint(host: "1.maghop.app", port: 4242))
        #expect(reloaded.displayName == "Tester")
        #expect(!reloaded.localNetworkRationaleShown)
        #expect(harness.starts == [.start(endpoint: DefaultServer.endpoint, displayName: "Tester", knownPeerCount: 0)])
        #expect(setup.draft.host == "rns.example.org", "the custom draft is kept")
        #expect(!harness.model.needsSetup)
    }

    @Test("Connect on a custom server saves it at once, also on the local network")
    func connectCustom() async throws {
        let (harness, setup) = try await firstRun()
        setup.choice = .custom
        #expect(await !setup.connect(), "the empty form is not valid")
        #expect(harness.engine.calls.isEmpty)
        setup.draft = ServerDraft(name: " Home ", host: " node.local ", port: "4965")
        #expect(await setup.connect())
        #expect(harness.model.settings.servers.count == 1)
        #expect(harness.model.settings.servers.primary.name == "Home")
        #expect(harness.model.settings.endpoint == NodeEndpoint(host: "node.local", port: 4965))
        #expect(harness.starts.count == 1)
        #expect(!harness.model.settings.localNetworkRationaleShown)
    }

    @Test("After a failure, another choice replaces the server; the same one is tried again")
    func correctAfterFailure() async throws {
        let (harness, setup) = try await firstRun()
        #expect(await setup.connect())
        let id = harness.model.settings.servers.primary.id
        harness.model.handle(.connection(.waitingToReconnect(retryAt: Date(), reason: "Connection timed out after 10 seconds")))
        #expect(harness.model.connectionPhase.isProblem)
        #expect(await setup.connect())
        #expect(harness.starts.count == 2)

        setup.choice = .custom
        setup.draft.host = "rns.example.org"
        #expect(await setup.connect())
        #expect(harness.model.settings.servers.servers == [ServerEntry(id: id, name: "", host: "rns.example.org", port: 4242)])
    }

    @Test("Servers kept from an earlier identity are not touched")
    func savedServers() async throws {
        let harness = try Harness()
        var settings = harness.store.settings
        settings.displayName = ""
        try settings.servers.add(ServerEntry(name: "Off", host: "rns.example.org", isEnabled: false))
        harness.store.updateSettings(settings)
        let model = MessengerModel(engine: harness.engine, store: harness.store)
        let setup = FirstServerSetup(model: model, name: "New name")
        #expect(setup.hasSavedServer)
        #expect(await setup.connectToSavedServers())
        #expect(model.settings.servers == settings.servers)
        #expect(model.settings.displayName == "New name")
        #expect(harness.starts.count == 1)
    }

    @Test("Editing a server that is off keeps it off, and a duplicate is refused under any name")
    func editing() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(ServerDraft(name: "Local", host: "10.0.0.5"))
        let id = servers.servers[1].id
        await servers.disconnect(id)
        #expect(await servers.update(id, with: ServerDraft(name: "Moved", host: "10.0.0.6")).isSaved)
        #expect(servers.server(id)?.isEnabled == false)
        #expect(!servers.isActive(id))
        let duplicate = ServerDraft(name: "Another name", host: "10.0.0.6")
        let primary = servers.list.primary
        #expect(await servers.updateAndConnect(primary.id, with: duplicate) == .failed("This server is already in your list."))
        #expect(servers.server(primary.id) == primary)
    }

    @Test("Connect on a failed server keeps its id and name, and tries the same address again")
    func updateAndConnect() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        let id = servers.list.primary.id
        let same = ServerDraft(name: "Home", host: Harness.endpoint.host)
        #expect(await servers.updateAndConnect(id, with: same).isSaved)
        #expect(servers.server(id)?.name == "Home")
        #expect(harness.starts.count == 2)
        #expect(await servers.updateAndConnect(id, with: ServerDraft(name: "Home", host: "10.0.0.6")).isSaved)
        #expect(harness.starts.count == 2, "a new address connects by the change itself")
        #expect(servers.server(id)?.host == "10.0.0.6")
    }

    @Test("Coming back to the app tries a server again after a denial, not after a timeout")
    func recheckAfterDenial() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let id = harness.model.settings.servers.primary.id
        let later = Date(timeIntervalSince1970: 1_800_000_600)
        for reason in ["Connection timed out after 10 seconds", "Host unreachable: local network access is off"] {
            let status = ConnectionStatus.waitingToReconnect(retryAt: later, reason: reason)
            harness.model.handle(.serverStatus(id: id, status))
            harness.model.handle(.connection(status))
            let isDenied = ConnectionPhase.isLocalNetworkDenial(reason)
            #expect((harness.model.connectionPhase == .localNetworkDenied) == isDenied)
            await harness.model.sceneDidBecomeActive()
            #expect(harness.starts.count == (isDenied ? 2 : 1))
        }
        #expect(harness.model.settings.servers.primary.endpoint == Harness.endpoint)
    }
}
