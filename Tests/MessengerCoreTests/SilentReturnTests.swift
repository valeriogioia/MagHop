// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

private extension EngineCore {
    /// Makes every open connection look as if it had received nothing for `seconds`.
    func hearNothing(for seconds: TimeInterval) {
        wallClock = { Date().addingTimeInterval(seconds) }
    }
}

/// Plays a relay without messages on one server, for as long as the task runs.
private func emptyRelay(on node: FakeNode) -> Task<Void, Never> {
    Task {
        var relay = LinkResponder(identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue,
                                  linkCost: 0, proveDataPackets: true, rejectResources: false)
        var cursor = 0
        while !Task.isCancelled {
            let packets = node.packets
            for received in packets.dropFirst(cursor) {
                guard let packet = try? Packet(raw: LinkAgent.lastHop(received.raw)), relay.isAddressed(packet) else { continue }
                guard packet.packetType == .data, packet.context == LinkPacket.Context.request else {
                    relay.receive(packet).packets.forEach(node.send)
                    continue
                }
                let id = Data(LinkPacket.packetHash(of: packet).prefix(RNSHash.truncatedLength))
                guard let session = relay.sessions[packet.destinationHash],
                      let payload = try? MsgPack.encode(.array([.binary(id), .array([])])) else { continue }
                node.send(LinkPacket.build(destination: session.linkID, packetType: .data,
                                           context: LinkPacket.Context.response, payload: session.encrypt(payload)))
            }
            cursor = packets.count
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// An engine with the app's pace of automatic checks on one or two servers, and a chosen relay that
/// answers through each of them.
private struct SilentHarness {
    let route: RouteHarness
    let relays: [Task<Void, Never>]
    static let north = RelayFactory.destination(RelayKeys.north)

    /// Starts it and waits until the first check, through the first server, is done.
    static func start(servers: Int) async throws -> SilentHarness {
        let app = EngineConfiguration()
        var configuration = testConfiguration()
        configuration.automaticSyncInterval = app.automaticSyncInterval
        configuration.returnSyncInterval = app.returnSyncInterval
        configuration.returnAbsence = app.returnAbsence
        configuration.linkPathWait = 30
        let route = try await RouteHarness.start(configuration, servers: servers)
        await route.engine.setRelayChoice(.specific(north), previous: nil)
        let harness = SilentHarness(route: route, relays: route.nodes.map { emptyRelay(on: $0) })
        try harness.hearRelay(on: 0)
        #expect(await route.clock.advance(upTo: 10) { harness.links(0) == 1 && harness.finishedChecks == 1 })
        return harness
    }

    /// Announces the relay on one server.
    func hearRelay(on server: Int) throws {
        route.nodes[server].send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
    }

    /// The link requests to the relay that a server got: one for each check.
    func links(_ server: Int) -> Int {
        route.nodes[server].parsed(.linkRequest).filter { $0.packet.destinationHash == Self.north }.count
    }

    /// The path requests for the relay that a server got.
    func pathRequests(_ server: Int) -> Int {
        route.nodes[server].parsed(.data).filter { PathRequest(data: $0.packet.data)?.destinationHash == Self.north }.count
    }

    /// How many checks ended.
    var finishedChecks: Int {
        route.events.inboxSync.filter { if case .finished = $0 { true } else { false } }.count
    }

    /// Closes the connection to one server and opens it again a second later.
    func reconnect(_ server: Int) async {
        let before = route.nodes[server].connections
        await route.engine.updateServers(route.servers.enumerated().filter { $0.offset != server }.map(\.element))
        await route.clock.step()
        await route.engine.updateServers(route.servers)
        #expect(await eventually { route.nodes[server].connections == before + 1 })
    }

    /// Stops everything.
    func stop() async {
        relays.forEach { $0.cancel() }
        await route.stop()
    }
}

/// Returns after a time in which a connection still looked open but carried nothing.
@Suite("Returns after a silence", .serialized)
struct SilentReturnTests {
    @Test("After 20 s of silence a reconnect checks the relay at once, after a short break it waits as before", arguments: [true, false])
    func oneServer(isSilent: Bool) async throws {
        let harness = try await SilentHarness.start(servers: 1)
        await harness.route.clock.pass(20)
        if isSilent { await harness.route.engine.core.hearNothing(for: 20) }
        await harness.reconnect(0)
        try harness.hearRelay(on: 0)
        await harness.route.clock.pass(5)
        if isSilent {
            #expect(await eventually { harness.finishedChecks == 2 })
        }
        #expect(harness.links(0) == (isSilent ? 2 : 1))
        await harness.route.clock.pass(40)
        #expect(await eventually { harness.finishedChecks == 2 })
        #expect(harness.links(0) == 2)
        await harness.stop()
    }

    @Test("With another silent server still open, the check goes through the one that is back")
    func twoServers() async throws {
        let harness = try await SilentHarness.start(servers: 2)
        await harness.route.clock.pass(20)
        await harness.route.engine.core.hearNothing(for: 20)
        let asked = harness.pathRequests(1)
        await harness.reconnect(1)
        await harness.route.clock.pass(3)
        #expect(await eventually { harness.pathRequests(1) > asked })
        try harness.hearRelay(on: 1)
        await harness.route.clock.pass(2)
        #expect(await eventually { harness.links(1) == 1 && harness.finishedChecks == 2 })
        #expect(harness.links(0) == 1)
        await harness.stop()
    }

    @Test("With two servers, a second such return within a minute gets its check when the minute since the last one is over")
    func secondReturn() async throws {
        let harness = try await SilentHarness.start(servers: 2)
        await harness.route.clock.pass(20)
        await harness.route.engine.core.hearNothing(for: 20)
        await harness.reconnect(1)
        await harness.route.clock.pass(3)
        try harness.hearRelay(on: 1)
        await harness.route.clock.pass(2)
        #expect(await eventually { harness.links(1) == 1 && harness.finishedChecks == 2 })
        await harness.route.clock.pass(15)
        await harness.route.engine.core.hearNothing(for: 40)
        let asked = harness.pathRequests(0)
        await harness.reconnect(0)
        await harness.route.clock.pass(3)
        #expect(await eventually { harness.pathRequests(0) > asked })
        try harness.hearRelay(on: 0)
        await harness.route.clock.pass(5)
        #expect(harness.finishedChecks == 2)
        await harness.route.clock.pass(45)
        #expect(await eventually { harness.links(0) == 2 && harness.finishedChecks == 3 })
        await harness.stop()
    }

    @Test("With another server that was heard, a reconnect starts no check")
    func otherServerHeard() async throws {
        let harness = try await SilentHarness.start(servers: 2)
        await harness.route.clock.pass(20)
        await harness.reconnect(1)
        await harness.route.clock.pass(5)
        #expect(harness.links(0) + harness.links(1) == 1)
        await harness.stop()
    }

    @Test("A server that closes the connection itself was there: no earlier check")
    func closedByServer() async throws {
        let harness = try await SilentHarness.start(servers: 1)
        await harness.route.clock.pass(20)
        await harness.route.engine.core.hearNothing(for: 20)
        harness.route.node.dropClient()
        #expect(await harness.route.clock.advance(upTo: 10) { harness.route.node.connections == 2 })
        try harness.hearRelay(on: 0)
        await harness.route.clock.pass(5)
        #expect(harness.links(0) == 1)
        await harness.stop()
    }

    @Test("A second such return within a minute starts no check of its own")
    func oncePerMinute() async throws {
        let harness = try await SilentHarness.start(servers: 1)
        for silence in [20.0, 40.0] {
            await harness.route.clock.pass(20)
            await harness.route.engine.core.hearNothing(for: silence)
            await harness.reconnect(0)
            try harness.hearRelay(on: 0)
            await harness.route.clock.pass(5)
            #expect(await eventually { harness.finishedChecks == 2 })
            #expect(harness.links(0) == 2)
        }
        await harness.stop()
    }
}
