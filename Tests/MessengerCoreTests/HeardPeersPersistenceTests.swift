// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@MainActor
@Suite("Active peers across relaunches")
struct HeardPeersPersistenceTests {
    static let heardAt = Date(timeIntervalSince1970: 1_800_000_000)

    /// A model on `directory` whose clock reads `now`, as after a relaunch.
    static func model(_ directory: TemporaryDirectory, now: Date) throws -> (MessengerModel, MessengerStore) {
        let store = try MessengerStore(directory: directory.url)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
        return (MessengerModel(engine: engine, store: store, now: { now }), store)
    }

    /// Hears peer 1 on the primary server at `heardAt`, saves, and returns the server id.
    static func hearAndSave(_ directory: TemporaryDirectory) async throws -> UUID {
        let (model, store) = try model(directory, now: heardAt)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        try store.flush()
        let server = model.settings.servers.servers[0].id
        model.handle(.peer(Fixture.announce(Fixture.destination(1), name: "A", heardAt: heardAt)))
        model.handle(.heard(destination: Fixture.destination(1), server: server, at: heardAt))
        model.sceneDidEnterBackground()
        return server
    }

    @Test("A peer heard 10 minutes before a relaunch counts on its connected server and in the total")
    func restoredWithinWindow() async throws {
        let directory = try TemporaryDirectory()
        let server = try await Self.hearAndSave(directory)
        let now = Self.heardAt.addingTimeInterval(10 * 60)
        let (model, _) = try Self.model(directory, now: now)
        let servers = ServersModel(model: model)
        await model.launch()
        // Not connected yet: neither the row nor the total counts it.
        #expect(servers.activePeers(now: now).isEmpty)
        #expect(!servers.status(of: server).isConnected)

        model.handle(.serverStatus(id: server, .connected))
        model.handle(.connection(.connected))
        #expect(servers.activePeerCount(on: server, now: now) == 1)
        #expect(servers.activePeers(now: now).map(\.destination) == [Fixture.destination(1)])
        #expect(servers.lastHeard(Fixture.destination(1)) == Self.heardAt)
    }

    @Test("A peer heard 40 minutes before a relaunch is not restored")
    func expiredNotRestored() async throws {
        let directory = try TemporaryDirectory()
        let server = try await Self.hearAndSave(directory)
        let now = Self.heardAt.addingTimeInterval(40 * 60)
        let (model, _) = try Self.model(directory, now: now)
        let servers = ServersModel(model: model)
        await model.launch()
        model.handle(.serverStatus(id: server, .connected))
        model.handle(.connection(.connected))
        #expect(servers.activePeerCount(on: server, now: now) == 0)
        #expect(servers.activePeers(now: now).isEmpty)
        #expect(model.heardOn.isEmpty)
    }

    @Test("Removing a server drops its saved peers")
    func removedServerForgotten() async throws {
        let directory = try TemporaryDirectory()
        _ = try await Self.hearAndSave(directory)
        let now = Self.heardAt.addingTimeInterval(60)
        let (model, store) = try Self.model(directory, now: now)
        let servers = ServersModel(model: model)
        await model.launch()
        _ = await servers.add(ServerDraft(name: "", host: "rns.example.org"))
        let first = servers.servers[0].id
        #expect(model.heardOn[first] != nil)
        #expect(await servers.remove(first).isSaved)
        #expect(model.heardOn[first] == nil)
        #expect(store.heardPeers[first] == nil)

        let (relaunched, _) = try Self.model(directory, now: now)
        #expect(relaunched.heardOn[first] == nil)
    }

    @Test("Announces are written in one batch, not one write each")
    func writesAreCoalesced() async throws {
        let directory = try TemporaryDirectory()
        let (model, store) = try Self.model(directory, now: Self.heardAt)
        model.heardSaveInterval = 0.2
        let server = model.settings.servers.servers[0].id
        for index in 1...50 {
            model.handle(.heard(destination: Fixture.destination(UInt8(index)), server: server, at: Self.heardAt))
        }
        #expect(store.heardPeersWrites == 0)
        // The write comes once the interval has passed; a loaded machine may run it late.
        let deadline = Date().addingTimeInterval(30)
        while store.heardPeersWrites == 0, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        #expect(store.heardPeersWrites == 1)
        #expect(store.heardPeers[server]?.count == 50)
    }
}
