// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@Suite("Server display order")
struct ServerDisplayOrderTests {
    let a = ServerEntry(name: "A", host: "a.example")
    let b = ServerEntry(name: "B", host: "b.example")
    let c = ServerEntry(name: "C", host: "c.example")

    /// A list of the three servers.
    func list() throws -> ServerList {
        try #require(ServerList(servers: [a, b, c]))
    }

    /// Moves a server and checks whether it moved.
    func move(
        _ order: inout ServerDisplayOrder, _ id: UUID, to position: Int, in list: ServerList, expecting expected: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let moved = order.move(id, to: position, in: list)
        #expect(moved == expected, sourceLocation: sourceLocation)
    }

    @Test("Without a saved order the servers show as in the list")
    func untouched() throws {
        let list = try list()
        var order = ServerDisplayOrder()
        #expect(order.servers(of: list) == [a, b, c])
        order.reconcile(with: list)
        #expect(order.ids.isEmpty)
    }

    @Test("A move changes the display only, and moves beyond the ends are refused")
    func moving() throws {
        let list = try list()
        var order = ServerDisplayOrder()
        move(&order, c.id, to: 0, in: list, expecting: true)
        #expect(order.servers(of: list) == [c, a, b])
        move(&order, c.id, to: 2, in: list, expecting: true)
        #expect(order.servers(of: list) == [a, b, c])
        move(&order, c.id, to: 3, in: list, expecting: false)
        move(&order, a.id, to: -1, in: list, expecting: false)
        move(&order, b.id, to: 1, in: list, expecting: false)
        move(&order, UUID(), to: 0, in: list, expecting: false)
        #expect(list.servers == [a, b, c])
        #expect(list.primary == a)
    }

    @Test("New servers go last, edited ones stay, removed ones leave")
    func reconcile() throws {
        var settings = AppSettings(servers: try list())
        try move(&settings.serverOrder, c.id, to: 0, in: list(), expecting: true)

        let added = ServerEntry(name: "D", host: "d.example")
        try settings.servers.add(added)
        #expect(settings.serverOrder.ids == [c.id, a.id, b.id, added.id])

        var edited = a
        edited.host = "a2.example"
        edited.name = "Renamed"
        try settings.servers.update(edited)
        try settings.servers.setEnabled(false, for: b.id)
        #expect(settings.serverOrder.ids == [c.id, a.id, b.id, added.id])
        #expect(settings.serverOrder.servers(of: settings.servers)[1] == edited)

        try settings.servers.remove(c.id)
        #expect(settings.serverOrder.ids == [a.id, b.id, added.id])
    }

    @Test("The order is saved with the settings, and the server list keeps its own")
    func persistence() throws {
        var settings = AppSettings(servers: try list())
        try move(&settings.serverOrder, b.id, to: 0, in: list(), expecting: true)
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved == settings)
        #expect(saved.serverOrder.ids == [b.id, a.id, c.id])
        #expect(saved.servers.servers == [a, b, c])
        #expect(IdentityRemoval.settingsKept(from: settings).serverOrder == settings.serverOrder)
    }

    @Test("Files without an order, or with a damaged one, keep their servers")
    func lenientDecoding() throws {
        var settings = AppSettings(servers: try list(), displayName: "Ada")
        try move(&settings.serverOrder, b.id, to: 0, in: list(), expecting: true)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])

        /// Decodes the settings with `order` as the saved order.
        func decoded(_ order: Any?) throws -> AppSettings {
            object["serverOrder"] = order
            return try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
        }
        for order: Any? in [nil, "x", 3, [1, 2], NSNull()] {
            let saved = try decoded(order)
            #expect(saved.serverOrder.ids.isEmpty)
            #expect(saved.servers.servers == [a, b, c])
            #expect(saved.displayName == "Ada")
        }
        // Unknown and repeated ids are dropped, missing ones appended.
        let mixed = try decoded([UUID().uuidString, c.id.uuidString, "nonsense", c.id.uuidString, a.id.uuidString])
        #expect(mixed.serverOrder.ids == [c.id, a.id, b.id])
    }

    @Test("A neighbor gives way when the leading edge crosses its midpoint")
    func dragTargets() throws {
        // Tops 0, 80, 180; midpoints 40, 130, 210.
        let heights: [CGFloat] = [80, 100, 60]
        let first = try #require(ServerDragLayout(heights: heights, source: 0))
        #expect(first.target(for: 0) == 0)
        #expect(first.target(for: 50) == 0)
        #expect(first.target(for: 51) == 1)
        #expect(first.target(for: 130) == 1)
        #expect(first.target(for: 131) == 2)
        #expect(first.clamped(500) == 160)
        #expect(first.clamped(-20) == 0)
        #expect(first.target(for: 500) == 2)

        let last = try #require(ServerDragLayout(heights: heights, source: 2))
        #expect(last.target(for: -50) == 2)
        #expect(last.target(for: -51) == 1)
        #expect(last.target(for: -140) == 1)
        #expect(last.target(for: -141) == 0)
        #expect(last.target(for: -999) == 0)
        #expect(ServerDragLayout(heights: heights, source: 3) == nil)
    }

    @Test("Neighbors fill the place of the dragged row, and the line marks the free slot")
    func dragShifts() throws {
        let heights: [CGFloat] = [80, 100, 60]
        let first = try #require(ServerDragLayout(heights: heights, source: 0))
        #expect((0..<3).map { first.shift(of: $0, target: 2) } == [160, -80, -80])
        #expect((0..<3).map { first.shift(of: $0, target: 0) } == [0, 0, 0])
        #expect(first.slotTop(target: 2) == 160)
        let last = try #require(ServerDragLayout(heights: heights, source: 2))
        #expect((0..<3).map { last.shift(of: $0, target: 1) } == [0, 60, -100])
        #expect(last.slotTop(target: 1) == 80)
        #expect(ServerDragLayout.row(at: -1, heights: heights) == nil)
        #expect(ServerDragLayout.row(at: 0, heights: heights) == 0)
        #expect(ServerDragLayout.row(at: 80, heights: heights) == 1)
        #expect(ServerDragLayout.row(at: 240, heights: heights) == nil)
    }

    @Test("The hint plays once per device, with two servers and with motion")
    func hint() throws {
        let name = "server-order-hint-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let hint = ServerOrderHint(defaults: defaults)
        #expect(!hint.shouldPlay(serverCount: 1, reduceMotion: false))
        #expect(!hint.shouldPlay(serverCount: 2, reduceMotion: true))
        // Skipped under Reduce Motion or never played to its end, it stays eligible.
        #expect(hint.shouldPlay(serverCount: 2, reduceMotion: false))
        hint.markShown()
        #expect(!ServerOrderHint(defaults: defaults).shouldPlay(serverCount: 2, reduceMotion: false))
    }

    @MainActor
    @Test("Moving a server saves the order and leaves the engine alone")
    func engineUntouched() async throws {
        let harness = try StoreModelTests.Harness()
        await harness.model.launch()
        let servers = ServersModel(model: harness.model)
        _ = await servers.add(ServerDraft(name: "Home", host: "home.example"))
        _ = await servers.add(ServerDraft(name: "Lake", host: "lake.example"))
        let list = servers.list
        let engineServers = harness.model.engineServers
        let home = list.servers[1].id
        let calls = harness.engine.calls

        #expect(servers.canReorder)
        #expect(servers.canMove(home, by: -1))
        #expect(servers.move(home, by: -1) == "Home, position 1 of 3.")
        #expect(!servers.canMove(home, by: -1))
        #expect(servers.move(home, by: -1) == nil)
        #expect(servers.move(home, to: 1) == "Home, position 2 of 3.")
        #expect(servers.move(list.servers[2].id, to: 0) == "Lake, position 1 of 3.")
        #expect(servers.displayedServers.map(\.label).first == "Lake")

        #expect(harness.engine.calls == calls, "the engine hears nothing about the display")
        #expect(servers.list == list)
        #expect(harness.model.engineServers == engineServers)
        #expect(harness.model.settings.servers.primary == list.primary)

        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.settings.serverOrder.servers(of: reloaded.settings.servers) == servers.displayedServers)
        #expect(reloaded.settings.servers == list)

        // A later change to the list reaches the engine in the list's own order.
        await servers.disconnect(home)
        #expect(harness.model.engineServers.map(\.id) == [list.servers[0].id, list.servers[2].id])
    }
}
