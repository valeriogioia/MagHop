// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@MainActor
@Suite("Server list view model")
struct ServerListModelTests {
    typealias Harness = StoreModelTests.Harness

    /// A draft for `host`.
    func draft(_ host: String, name: String = "") -> ServerDraft {
        ServerDraft(name: name, host: host)
    }

    @Test("Adding a server saves it, turned on, without restarting the engine")
    func add() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        let result = await servers.add(draft("rns.example.org", name: "Public"))
        #expect(result.isSaved)
        #expect(servers.servers.count == 2)
        #expect(servers.servers[1].label == "Public")
        #expect(servers.servers[1].isEnabled)
        #expect(harness.starts.count == 1, "the engine is updated, not restarted")
        #expect(harness.engine.calls.last == .updateServers(servers.servers.map { ServerEndpoint(id: $0.id, endpoint: $0.endpoint) }))
        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.settings.servers.count == 2)

        let duplicate = await servers.add(draft("RNS.example.org"))
        #expect(duplicate == .failed("This server is already in your list."))
        #expect(await servers.add(draft("bad host")) == .failed("Check the address and port."))
    }

    @Test("Status, active peers, and the last announce are per server")
    func perServerStatus() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(draft("rns.example.org"))
        let primary = servers.servers[0].id
        let second = servers.servers[1].id

        harness.model.handle(.serverStatus(id: primary, .connected))
        harness.model.handle(.serverStatus(id: second, .waitingToReconnect(retryAt: Date(), reason: "Connection refused")))
        harness.model.handle(.connection(.connected))
        #expect(servers.status(of: primary) == .connection(.connected))
        #expect(servers.status(of: second) == .connection(harness.model.connectionPhase(of: second)))
        #expect(servers.status(of: second) != .connection(.connected))
        #expect(harness.model.connectedServerCount == (1, 2))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(1), name: "A", heardAt: now)))
        harness.model.handle(.heard(destination: Fixture.destination(1), server: primary, at: now))
        #expect(servers.activePeers(on: primary, now: now).count == 1)
        #expect(servers.activePeers(on: second, now: now).isEmpty)
        #expect(servers.lastAnnounce(on: primary) == now)
        #expect(servers.lastAnnounce(on: second) == nil)

        harness.model.handle(.serverStatus(id: second, .connected))
        harness.model.handle(.heard(destination: Fixture.destination(1), server: second, at: now.addingTimeInterval(1)))
        #expect(servers.status(of: second) == .connection(.connected))
        #expect(servers.activePeers(on: second, now: now).count == 1)
        #expect(harness.model.connectedServerCount == (2, 2))

        await harness.model.disconnect()
        #expect(servers.status(of: primary) == .disconnected)
        #expect(servers.status(of: second) == .disconnected)
    }

    @Test("A server row counts exactly the peers its details list, and both age out together")
    func rowCountMatchesDetails() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        let only = servers.servers[0].id
        harness.model.handle(.serverStatus(id: only, .connected))
        harness.model.handle(.connection(.connected))

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let window = MessengerModel.activePeerWindow
        let fresh = Fixture.destination(1)
        let stale = Fixture.destination(2)
        let relay = Fixture.destination(3)
        let unknown = Fixture.destination(4)
        let own = harness.model.ownDestination
        // A delivery peer heard through the server now.
        harness.model.handle(.peer(Fixture.announce(fresh, name: "Fresh", heardAt: now)))
        harness.model.handle(.heard(destination: fresh, server: only, at: now))
        // A delivery peer whose stored announce is recent but was heard here past the window.
        harness.model.handle(.peer(Fixture.announce(stale, name: "Stale", heardAt: now)))
        harness.model.handle(.heard(destination: stale, server: only, at: now.addingTimeInterval(-window - 1)))
        // A propagation node and an unknown destination: heard, but never delivery peers.
        harness.model.handle(.heard(destination: relay, server: only, at: now))
        harness.model.handle(.heard(destination: unknown, server: only, at: now))
        // Our own announce echoed back by the server.
        harness.model.handle(.peer(Fixture.announce(own, name: "Tester", heardAt: now)))
        harness.model.handle(.heard(destination: own, server: only, at: now))

        let detail = servers.activePeers(on: only, now: now)
        #expect(detail.map(\.destination) == [fresh])
        #expect(servers.activePeerCount(on: only, now: now) == detail.count)

        let later = now.addingTimeInterval(window + 1)
        #expect(servers.activePeers(on: only, now: later).isEmpty)
        #expect(servers.activePeerCount(on: only, now: later) == 0)
    }

    @Test("The Connection total is the union of the server rows, without peers heard before a relaunch")
    func activePeerTotalIsUnionOfRows() async throws {
        let harness = try Harness()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let both = Fixture.destination(1)
        let onlyA = Fixture.destination(2)
        let seeded = Fixture.destination(3)
        // Heard a few minutes before the relaunch: its saved last-heard time is recent.
        harness.store.recordAnnouncement(Fixture.announce(seeded, name: "Before relaunch", heardAt: now.addingTimeInterval(-120)))
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(draft("rns.example.org"))
        let serverA = servers.servers[0].id
        let serverB = servers.servers[1].id
        harness.model.handle(.serverStatus(id: serverA, .connected))
        harness.model.handle(.serverStatus(id: serverB, .connected))
        harness.model.handle(.connection(.connected))

        harness.model.handle(.peer(Fixture.announce(both, name: "Both", heardAt: now.addingTimeInterval(-10))))
        harness.model.handle(.heard(destination: both, server: serverA, at: now.addingTimeInterval(-10)))
        harness.model.handle(.heard(destination: both, server: serverB, at: now.addingTimeInterval(-5)))
        harness.model.handle(.peer(Fixture.announce(onlyA, name: "Only A", heardAt: now.addingTimeInterval(-60))))
        harness.model.handle(.heard(destination: onlyA, server: serverA, at: now.addingTimeInterval(-60)))

        #expect(harness.model.peers.contains { $0.destination == seeded })
        #expect(servers.activePeerCount(on: serverA, now: now) == 2)
        #expect(servers.activePeerCount(on: serverB, now: now) == 1)
        let total = servers.activePeers(now: now)
        #expect(total.map(\.destination) == [both, onlyA], "each peer once, newest first, seeded peer left out")
        #expect(servers.lastHeard(both) == now.addingTimeInterval(-5))
        #expect(servers.lastHeard(seeded) == nil)

        // A server that is no longer connected leaves the total with its row count.
        harness.model.handle(.serverStatus(id: serverA, .waitingToReconnect(retryAt: now, reason: "Connection refused")))
        #expect(servers.activePeers(now: now).map(\.destination) == [both])
        // And peers age out of the total with the rows.
        let later = now.addingTimeInterval(MessengerModel.activePeerWindow + 1)
        #expect(servers.activePeers(now: later).isEmpty)
    }

    @Test("Disconnecting the primary server moves the connection to the next one")
    func disconnectPrimary() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(draft("rns.example.org"))
        let primary = servers.servers[0].id

        await servers.disconnect(primary)
        #expect(servers.status(of: primary) == .disconnected)
        #expect(harness.model.settings.connectionEnabled)
        #expect(harness.starts.count == 1, "the engine is updated, not restarted")
        #expect(harness.engine.calls.last == .updateServers([
            ServerEndpoint(id: servers.servers[1].id, endpoint: NodeEndpoint(host: "rns.example.org", port: 4242))
        ]))

        await servers.connect(primary)
        #expect(harness.model.settings.endpoint == Harness.endpoint)
        #expect(servers.status(of: primary) != .disconnected)
    }

    @Test("Disconnecting the last server that is on disconnects the app; connecting turns it on")
    func disconnectLast() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        let only = servers.servers[0].id

        await servers.disconnect(only)
        #expect(!harness.model.settings.connectionEnabled)
        #expect(harness.engine.calls.last == .stop)
        #expect(servers.status(of: only) == .disconnected)

        await servers.connect(only)
        #expect(harness.model.settings.connectionEnabled)
        #expect(servers.servers[0].isEnabled)
        #expect(harness.model.isEngineRunning)
    }

    @Test("Connect in Settings turns the first server on when all are off")
    func connectAll() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        await servers.disconnect(servers.servers[0].id)
        #expect(!servers.list.hasEnabledServer)

        await servers.connectAll()
        #expect(servers.list.hasEnabledServer)
        #expect(harness.model.settings.connectionEnabled)
        #expect(harness.model.isEngineRunning)

        await servers.disconnectAll()
        #expect(!harness.model.settings.connectionEnabled)
        #expect(servers.list.hasEnabledServer, "which servers are on is kept")
    }

    @Test("The last server cannot be removed; others can, and the engine follows the primary")
    func remove() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        #expect(!servers.canRemoveServers)
        #expect(await servers.remove(servers.servers[0].id) == .failed(ServerListError.lastServer.message))

        _ = await servers.add(draft("rns.example.org"))
        #expect(servers.canRemoveServers)
        let removed = await servers.remove(servers.servers[0].id)
        #expect(removed.isSaved)
        #expect(servers.servers.map(\.host) == ["rns.example.org"])
        #expect(harness.engine.calls.last == .updateServers([
            ServerEndpoint(id: servers.servers[0].id, endpoint: NodeEndpoint(host: "rns.example.org", port: 4242))
        ]))
    }

    @Test("Removing the only server that is on disconnects instead of using one that is off")
    func removeOnlyEnabled() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(draft("rns.example.org"))
        await servers.disconnect(servers.servers[1].id)
        let startsBefore = harness.starts.count

        #expect(await servers.remove(servers.servers[0].id).isSaved)
        #expect(!harness.model.settings.connectionEnabled)
        #expect(harness.starts.count == startsBefore)
        #expect(servers.status(of: servers.servers[0].id) == .disconnected)
    }

    @Test("Editing a server's address updates the engine without a restart; renaming changes nothing")
    func edit() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        let id = servers.servers[0].id

        var renamed = ServerDraft(server: servers.servers[0])
        renamed.name = "Living room"
        #expect(await servers.update(id, with: renamed).isSaved)
        #expect(harness.model.settings.nodeName == "Living room")
        #expect(harness.starts.count == 1)

        var moved = renamed
        moved.host = "10.0.0.9"
        let callsBefore = harness.engine.calls.count
        #expect(await servers.update(id, with: moved).isSaved)
        #expect(harness.starts.count == 1)
        #expect(harness.engine.calls.count == callsBefore + 1)
        #expect(harness.engine.calls.last == .updateServers([ServerEndpoint(id: id, endpoint: NodeEndpoint(host: "10.0.0.9", port: 4242))]))
        #expect(servers.servers[0].id == id)
        #expect(await servers.update(UUID(), with: moved) == .failed(ServerListError.notFound.message))
    }

    @Test("Local servers need the Mac's explanation once")
    func localNetworkRationale() async throws {
        let harness = try Harness()
        let servers = ServersModel(model: harness.model)
        #expect(servers.needsLocalNetworkRationale(for: draft("10.0.0.5")))
        #expect(!servers.needsLocalNetworkRationale(for: draft("rns.example.org")))
        servers.markLocalNetworkRationaleShown()
        #expect(!servers.needsLocalNetworkRationale(for: draft("10.0.0.5")))
    }
}
