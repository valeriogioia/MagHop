// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing
import os

/// The engine's own destination.
private let ownDestination = TestKeys.engine.destinationHash(for: .lxmfDelivery)

/// The announces a node received, as path responses or as ordinary ones.
private func announces(_ node: FakeNode, pathResponses: Bool) -> [(connection: Int, packet: Packet)] {
    node.parsed(.announce).filter { ($0.packet.context == AnnounceBuilder.pathResponseContext) == pathResponses }
}

/// The path requests for the peer that a node received.
private func pathRequests(_ node: FakeNode) -> Int {
    node.parsed(.data).filter {
        $0.packet.destinationHash == PathRequest.controlDestinationHash
            && PathRequest(data: $0.packet.data)?.destinationHash == PeerFactory.destination
    }.count
}

/// The test configuration with the path response at each connect and the default announce gap.
private func lostRouteConfiguration() -> EngineConfiguration {
    var configuration = testConfiguration()
    configuration.presentsPathOnConnect = true
    configuration.reconnectAnnounceGap = nil
    return configuration
}

/// An engine on a manual clock with one fake node for each of its servers.
struct RouteHarness {
    let clock: ManualClock
    let nodes: [FakeNode]
    let servers: [ServerEndpoint]
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Connects an engine to `count` nodes, after `prepare` handed it the state of an earlier launch.
    static func start(
        _ configuration: EngineConfiguration, servers count: Int = 1,
        prepare: (LXMFMessengerEngine, [ServerEndpoint], Date) async -> Void = { _, _, _ in }
    ) async throws -> RouteHarness {
        let clock = ManualClock()
        var nodes: [FakeNode] = []
        var servers: [ServerEndpoint] = []
        for _ in 0 ..< count {
            let node = try FakeNode()
            servers.append(ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await node.start())))
            nodes.append(node)
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
        let events = EventLog(engine.events())
        await prepare(engine, servers, clock.now())
        await engine.start(servers: servers, displayName: "Route", knownPeers: [])
        let accepted = nodes
        #expect(await eventually { accepted.allSatisfy { $0.connections == 1 } })
        // The engine learns of a connection on its own: a clock that moves before it does would leave
        // the announce of that server waiting for good.
        let giveUp = Date().addingTimeInterval(60)
        while await engine.core.connections.count < count, Date() < giveUp {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await engine.core.connections.count == count)
        return RouteHarness(clock: clock, nodes: nodes, servers: servers, engine: engine, events: events)
    }

    /// The first node.
    var node: FakeNode { nodes[0] }

    /// Stops the engine and the nodes.
    func stop() async {
        await engine.stop()
        nodes.forEach { $0.stop() }
    }
}

/// The pacing state of a launch that announced on every server a minute ago.
private func announcedAMinuteAgo(_ servers: [ServerEndpoint], _ time: Date) -> EnginePacing {
    EnginePacing(
        identity: ownDestination,
        announces: Dictionary(uniqueKeysWithValues: servers.map { (EnginePacing.key(for: $0.endpoint), time.addingTimeInterval(-60)) })
    )
}

@Suite("Lost routes: the path response at each connect, and the path request after a lost packet", .serialized)
struct LostRouteTests {
    @Test("Each server gets one path response per connect, right after the presentation, although no announce is due")
    func onePathResponsePerConnect() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            await engine.restorePacing(announcedAMinuteAgo(servers, time))
        }
        let nodes = harness.nodes
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        for node in nodes {
            let packets = node.parsed().map(\.packet)
            #expect(packets.first?.destinationHash == TunnelSynthesis.controlDestinationHash)
            #expect(packets.dropFirst().first?.context == AnnounceBuilder.pathResponseContext)
            let announce = try Announce(packet: try #require(announces(node, pathResponses: true).first?.packet))
            #expect(announce.isValid && announce.destinationHash == ownDestination)
        }
        // Two connections that end: one more path response each, and nothing for the other server.
        for connection in 2 ... 3 {
            nodes[0].dropClient()
            #expect(await eventually { announces(nodes[0], pathResponses: true).last?.connection == connection })
        }
        await harness.clock.pass(5)
        #expect(announces(nodes[0], pathResponses: true).map(\.connection) == [1, 2, 3])
        #expect(announces(nodes[1], pathResponses: true).count == 1)
        #expect(nodes.allSatisfy { announces($0, pathResponses: false).isEmpty }, "the announce still waits for the gap")
        await harness.stop()
    }

    @Test("The path response goes out with the announce budget used up, and takes nothing from it")
    func pathResponseIgnoresBudget() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration()) { engine, _, time in
            var rates = AnnounceRateTable()
            for minute in (1 ... 6).reversed() {
                rates.recordAnnounce(
                    ownDestination, on: InterfaceRouter.sharedAnnounceInterface, at: time.addingTimeInterval(-60 * Double(minute))
                )
            }
            await engine.restorePacing(EnginePacing(identity: ownDestination, announceRates: rates))
        }
        let node = harness.node
        let shared = InterfaceRouter.sharedAnnounceInterface
        let before = await harness.engine.currentPacing().announceRates?.record(for: ownDestination, on: shared)
        #expect(await eventually { announces(node, pathResponses: true).count == 1 })
        await harness.clock.pass(3)
        #expect(announces(node, pathResponses: false).isEmpty)
        #expect(await harness.engine.currentPacing().announceRates?.record(for: ownDestination, on: shared) == before)
        await harness.stop()
    }

    /// The emission times of the announces a node received, path responses or ordinary ones.
    private func emissions(_ node: FakeNode, pathResponses: Bool) throws -> [UInt64] {
        try announces(node, pathResponses: pathResponses)
            .map { PathTable.emissionTimebase(of: try Announce(packet: $0.packet).randomHash) }
    }

    /// `pacing` written to its file and read back, as the app does.
    private static func throughFile(_ pacing: EnginePacing) -> EnginePacing {
        (try? JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(pacing))) ?? pacing
    }

    @Test("With one server, path responses and announces each look newer than the one before")
    func emissionOrderWithOneServer() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration())
        let node = harness.node
        // The clock stands still at the connects, then moves past the announce delay.
        #expect(await eventually { announces(node, pathResponses: true).count == 1 })
        await harness.clock.step(by: 1)
        #expect(await eventually { announces(node, pathResponses: false).count == 1 })
        node.dropClient()
        #expect(await eventually { announces(node, pathResponses: true).count == 2 })
        await harness.clock.pass(12)
        let received = try node.parsed(.announce).map { try Announce(packet: $0.packet) }
        let emitted = received.map { PathTable.emissionTimebase(of: $0.randomHash) }
        #expect(emitted.count == 3, "a single server gets no repeat")
        #expect(zip(emitted, emitted.dropFirst()).allSatisfy { $0 < $1 }, "strictly newer: \(emitted)")
        #expect(Set(received.map(\.randomHash)).count == received.count)
        await harness.stop()
    }

    @Test("With several servers, a path response looks exactly as old as the latest announce, and goes twice")
    func pathResponseIsNotNewerThanAnnounce() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2)
        let nodes = harness.nodes
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        await harness.clock.step(by: 1)
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count == 1 } })
        let announced = try #require(try emissions(nodes[0], pathResponses: false).first)
        for node in nodes {
            #expect(try emissions(node, pathResponses: true).allSatisfy { $0 < announced }, "the announce is newer")
        }
        await harness.clock.pass(20)
        #expect(await eventually { announces(nodes[1], pathResponses: true).count == 2 }, "one at the connect, one repeat")
        nodes[1].dropClient()
        #expect(await eventually { announces(nodes[1], pathResponses: true).count == 3 })
        await harness.clock.pass(20)
        #expect(await eventually { announces(nodes[1], pathResponses: true).count == 4 })
        await harness.clock.pass(20)
        #expect(announces(nodes[1], pathResponses: true).count == 4)
        #expect(try emissions(nodes[1], pathResponses: true).suffix(3) == [announced, announced, announced])
        #expect(announces(nodes[0], pathResponses: true).count == 2, "the other server is left alone")
        let hashes = try announces(nodes[1], pathResponses: true).map { try Announce(packet: $0.packet).randomHash }
        #expect(Set(hashes).count == hashes.count)
        await harness.stop()
    }

    @Test("The repeat stays with its connection: a new one gets its own, 10 s after its own first")
    func repeatStaysWithConnection() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            await engine.restorePacing(announcedAMinuteAgo(servers, time))
        }
        let node = harness.nodes[1]
        #expect(await eventually { announces(node, pathResponses: true).count == 1 })
        await harness.clock.pass(5)
        node.dropClient()
        #expect(await eventually { announces(node, pathResponses: true).count == 2 })
        let reconnected = harness.clock.now()
        #expect(await harness.clock.advance(upTo: 20) { announces(node, pathResponses: true).count == 3 })
        #expect(harness.clock.now().timeIntervalSince(reconnected) >= 9.5, "the repeat of the first connection is gone")
        #expect(announces(node, pathResponses: true).map(\.connection) == [1, 2, 2])
        await harness.clock.pass(15)
        #expect(announces(node, pathResponses: true).count == 3)
        await harness.stop()
    }

    @Test("After a relaunch the path response still carries the emission time of the announce", arguments: [true, false])
    func emissionSurvivesRelaunch(saved: Bool) async throws {
        let emitted = OSAllocatedUnfairLock(initialState: Date.distantPast)
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            var pacing = announcedAMinuteAgo(servers, time)
            // A file from before the time was saved gives one that is surely not later.
            pacing.announceEmission = saved ? time.addingTimeInterval(-73) : nil
            emitted.withLock { $0 = time.addingTimeInterval(saved ? -73 : -70) }
            await engine.restorePacing(Self.throughFile(pacing))
        }
        let nodes = harness.nodes
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        let expected = UInt64(emitted.withLock { $0 }.timeIntervalSince1970)
        for node in nodes {
            #expect(try emissions(node, pathResponses: true) == [expected])
        }
        await harness.stop()
    }

    @Test("With the clock set back since the saved announce, the path response keeps its time and the next announce is newer")
    func clockSetBack() async throws {
        let known = OSAllocatedUnfairLock(initialState: Date.distantPast)
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            // The announce went out by a clock an hour ahead of the present one.
            let announced = time.addingTimeInterval(3600)
            known.withLock { $0 = announced }
            var pacing = announcedAMinuteAgo(servers, announced.addingTimeInterval(60))
            pacing.announceEmission = announced
            await engine.restorePacing(Self.throughFile(pacing))
        }
        let node = harness.node
        #expect(await eventually { announces(node, pathResponses: true).count == 1 })
        let expected = UInt64(known.withLock { $0 }.timeIntervalSince1970)
        #expect(try emissions(node, pathResponses: true) == [expected], "what other nodes know, not later")
        _ = await harness.engine.core.announceNow()
        #expect(await eventually { announces(node, pathResponses: false).count == 1 })
        #expect(try emissions(node, pathResponses: false).allSatisfy { $0 > expected })
        await harness.stop()
    }

    @Test("Adding a server announces once when the only one before was told our path with a later time")
    func addedServerSettlesNewerPath() async throws {
        let clock = ManualClock()
        var nodes: [FakeNode] = []
        var servers: [ServerEndpoint] = []
        for _ in 0 ..< 2 {
            let node = try FakeNode()
            servers.append(ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await node.start())))
            nodes.append(node)
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: lostRouteConfiguration(),
            now: { clock.now() }
        )
        // Both announced a minute ago, so neither is due.
        await engine.restorePacing(announcedAMinuteAgo(servers, clock.now()))
        let all = nodes
        await engine.start(servers: [servers[0]], displayName: "Route", knownPeers: [])
        #expect(await eventually { announces(all[0], pathResponses: true).count == 1 })
        let ordinary: @Sendable () -> Int = { all.map { announces($0, pathResponses: false).count }.reduce(0, +) }
        // Server 2 was removed before the launch, with an announce no older than server 1's.
        for _ in 0 ..< 3 { await clock.step(by: 1) }
        #expect(await eventually { ordinary() == 1 })

        // A reconnect to the only server: its path is newer than the announce again.
        await clock.pass(30)
        all[0].dropClient()
        #expect(await eventually { announces(all[0], pathResponses: true).count == 2 })
        let pacing = await engine.currentPacing()
        #expect(try #require(pacing.pathEmission) > #require(pacing.announceEmission))
        for _ in 0 ..< 3 { await clock.step(by: 1) }
        #expect(ordinary() == 1, "alone in the list, nothing to settle")

        await engine.updateServers(servers)
        #expect(await eventually { announces(all[1], pathResponses: true).count == 1 })
        for _ in 0 ..< 3 { await clock.step(by: 1) }
        let perServer: @Sendable () -> [Int] = { all.map { announces($0, pathResponses: false).count } }
        #expect(await eventually { perServer() == [2, 1] })
        await clock.pass(20)
        #expect(perServer() == [2, 1], "one announce for the added server, on both")
        let settled = await engine.currentPacing()
        #expect(try #require(settled.pathEmission) < #require(settled.announceEmission))
        await engine.stop()
        all.forEach { $0.stop() }
    }

    @Test("An announce due on one server goes out on all connected ones, as one packet, counted once")
    func announceGoesToAllServers() async throws {
        // Server 1 announced a minute ago; server 2 never did, so only that one is due.
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            var pacing = announcedAMinuteAgo(servers, time)
            pacing.announces[EnginePacing.key(for: servers[1].endpoint)] = nil
            await engine.restorePacing(pacing)
        }
        let nodes = harness.nodes
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count == 1 } })
        let sent = nodes.map { node in
            node.packets.map(\.raw).last { (try? Packet(raw: $0)).map { $0.packetType == .announce && $0.context != AnnounceBuilder.pathResponseContext } ?? false }
        }
        #expect(sent[0] != nil && sent[0] == sent[1], "the same signed packet")
        let pacing = await harness.engine.currentPacing()
        #expect(Set(pacing.announces.values).count == 1)
        let shared = try #require(pacing.announceRates?.record(for: ownDestination, on: InterfaceRouter.sharedAnnounceInterface))
        #expect(shared.violations == 0, "one announce in the shared budget")

        // Both follow one schedule from now on: one announce each at the end of the interval.
        harness.clock.advance(by: 890)
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(nodes.allSatisfy { announces($0, pathResponses: false).count == 1 }, "server 1 does not announce by its old schedule")
        for _ in 0 ..< 12 { await harness.clock.step(by: 1) }
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count >= 2 } })
        for _ in 0 ..< 5 { await harness.clock.step(by: 1) }
        #expect(nodes.allSatisfy { announces($0, pathResponses: false).count == 2 })
        await harness.stop()
    }

    @Test("An announce that could not be written gives back its time and its budget")
    func failedAnnounceIsReturned() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration())
        let node = harness.node
        await harness.clock.step(by: 1)
        #expect(await eventually { announces(node, pathResponses: false).count == 1 })
        #expect(await eventually { harness.events.all.contains { if case .pacing = $0 { true } else { false } } })
        try await Task.sleep(for: .milliseconds(200))
        let before = await harness.engine.currentPacing()
        #expect(before.lastAnnounce != nil)
        await harness.clock.step(by: 4)
        await harness.engine.core.announceOnDeadSocket()
        #expect(await eventually { node.connections == 2 })
        let after = await harness.engine.currentPacing()
        #expect(after.announces == before.announces)
        #expect(after.announceRates == before.announceRates)
        await harness.stop()
    }

    /// Starts an engine that announced once, on its first connection, and returns its pacing.
    private func announcedOnce() async throws -> (harness: RouteHarness, pacing: EnginePacing) {
        let harness = try await RouteHarness.start(lostRouteConfiguration())
        let node = harness.node
        await harness.clock.step(by: 1)
        #expect(await eventually { announces(node, pathResponses: false).count == 1 })
        #expect(await eventually { harness.events.all.contains { if case .pacing = $0 { true } else { false } } })
        // The announce arrived; its write is reported right after.
        try await Task.sleep(for: .milliseconds(200))
        #expect(await harness.engine.core.announceBookings.isEmpty)
        // The node is still there after it: without a sign of that, the end of the connection would
        // give this announce back too.
        try await Task.sleep(for: .seconds(EngineCore.announceProofDelay))
        node.sendKeepalive()
        try await Task.sleep(for: .milliseconds(200))
        let pacing = await harness.engine.currentPacing()
        await harness.clock.step(by: 4)
        return (harness, pacing)
    }

    @Test("An announce still queued when its connection ends gives back its time and budget at once")
    func queuedAnnounceIsReturnedAtDisconnect() async throws {
        let (harness, before) = try await announcedOnce()
        let ended = await harness.engine.core.endConnectionWithQueuedAnnounce()
        #expect(ended.booked, "the announce took its time and budget when it was queued")
        #expect(ended.after.announces == before.announces)
        #expect(ended.after.announceRates == before.announceRates)
        #expect(before.announceEmission != nil && ended.after.announceEmission == before.announceEmission)
        #expect(await harness.engine.core.announceBookings.isEmpty)
        await harness.stop()
    }

    @Test("An announce still queued when its server is removed, or the engine stops, gives back its time too",
          arguments: [true, false])
    func queuedAnnounceIsReturnedAtRemoval(removal: Bool) async throws {
        let (harness, before) = try await announcedOnce()
        let after = await harness.engine.core.closeWithQueuedAnnounce(removal: removal)
        #expect(after.announces == before.announces)
        let shared = InterfaceRouter.sharedAnnounceInterface
        #expect(after.announceRates?.record(for: ownDestination, on: shared)
            == before.announceRates?.record(for: ownDestination, on: shared))
        await harness.stop()
    }

    @Test("A late failure from an old connection leaves the announce of the new one booked")
    func lateFailureOfOldConnection() async throws {
        let (harness, before) = try await announcedOnce()
        let result = await harness.engine.core.failOldConnectionAfterNewAnnounce()
        #expect(result.kept, "the booking of the new connection stays")
        #expect(result.after.announces != before.announces)
        #expect(result.after.announceRates != before.announceRates)
        await harness.stop()
    }

    @Test("Ten openings in ten minutes with an unchanged list of two servers add no announce")
    func openingsAddNoAnnounce() async throws {
        let clock = ManualClock()
        var nodes: [FakeNode] = []
        var servers: [ServerEndpoint] = []
        for _ in 0 ..< 2 {
            let node = try FakeNode()
            servers.append(ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await node.start())))
            nodes.append(node)
        }
        let all = nodes
        // The servers announced at different times, as when one connected later than the other.
        var pacing = announcedAMinuteAgo(servers, clock.now())
        pacing.announces[EnginePacing.key(for: servers[1].endpoint)] = clock.now().addingTimeInterval(-30)
        for opening in 1 ... 10 {
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: lostRouteConfiguration(),
                now: { clock.now() }
            )
            await engine.restorePacing(pacing)
            await engine.start(servers: servers, displayName: "Route", knownPeers: [])
            #expect(await eventually { all.allSatisfy { announces($0, pathResponses: true).count == opening } })
            for _ in 0 ..< 3 { await clock.step(by: 1) }
            pacing = await engine.currentPacing()
            await engine.stop()
            clock.advance(by: 57)
        }
        #expect(all.allSatisfy { announces($0, pathResponses: false).isEmpty })
        #expect(all.allSatisfy { announces($0, pathResponses: true).count == 10 }, "one path response per connect")
        all.forEach { $0.stop() }
    }

    @Test("A change of server announces once on the new one, and repeated changes stay inside the budget")
    func serverChangesAnnounceWithinBudget() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2)
        let nodes = harness.nodes
        let servers = harness.servers
        let ordinary: @Sendable () -> [Int] = { nodes.map { announces($0, pathResponses: false).count } }
        await harness.clock.step(by: 1)
        #expect(await eventually { ordinary() == [1, 1] })

        // Server 2 goes: both carried the same announce, and other nodes may lead to either.
        await harness.engine.updateServers([servers[0]])
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(ordinary() == [2, 1])

        // From one server to the other and back, 12 times: each change announces on the server
        // that is left, until the six announces of the hour are used up.
        for change in 1 ... 12 {
            let connections = nodes[change % 2].connections
            await harness.engine.updateServers([servers[change % 2]])
            #expect(await eventually { nodes[change % 2].connections == connections + 1 })
            let expected = min(7, 3 + change)
            for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
            #expect(await eventually(timeout: 5) { ordinary().reduce(0, +) >= expected })
        }
        try await Task.sleep(for: .milliseconds(200))
        // The first announce went to both servers, and counts once.
        #expect(ordinary().reduce(0, +) - 1 == 6, "\(ordinary())")
        await harness.stop()
    }

    @Test("Turning off the server with the latest announce announces on the one that stays")
    func removalAnnouncesOnRemainingServer() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            var pacing = announcedAMinuteAgo(servers, time)
            pacing.announces[EnginePacing.key(for: servers[1].endpoint)] = time.addingTimeInterval(-30)
            await engine.restorePacing(pacing)
        }
        let nodes = harness.nodes
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(nodes.allSatisfy { announces($0, pathResponses: false).isEmpty })
        await harness.engine.updateServers([harness.servers[0]])
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(await eventually { announces(nodes[0], pathResponses: false).count == 1 })
        for _ in 0 ..< 5 { await harness.clock.step(by: 1) }
        #expect(announces(nodes[0], pathResponses: false).count == 1)
        await harness.stop()
    }

    /// The pacing of a launch whose latest announce went to the first of two servers, a minute
    /// after the one on the second.
    private static func firstServerAnnouncedLater(_ servers: [ServerEndpoint], _ time: Date) -> EnginePacing {
        var pacing = announcedAMinuteAgo(servers, time)
        pacing.announces[EnginePacing.key(for: servers[1].endpoint)] = time.addingTimeInterval(-120)
        return pacing
    }

    @Test("Removing a server that got a path response after the latest announce announces once on the one that stays")
    func removalAfterPathResponseAnnounces() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            await engine.restorePacing(Self.firstServerAnnouncedLater(servers, time))
        }
        let nodes = harness.nodes
        // The second server drops its client, and is told the path again at the reconnect.
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        nodes[1].dropClient()
        #expect(await eventually { announces(nodes[1], pathResponses: true).count == 2 })
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(nodes.allSatisfy { announces($0, pathResponses: false).isEmpty }, "a reconnect alone announces nothing")

        await harness.engine.updateServers([harness.servers[0]])
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(await eventually { announces(nodes[0], pathResponses: false).count == 1 })
        for _ in 0 ..< 5 { await harness.clock.step(by: 1) }
        #expect(announces(nodes[0], pathResponses: false).count == 1, "one announce for the removal")
        await harness.stop()
    }

    @Test("A server that stays out of reach for 30 s costs one announce on the one that stays")
    func lostServerAnnouncesOnce() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2)
        let nodes = harness.nodes
        await harness.clock.step(by: 1)
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count == 1 } })
        let ordinary: @Sendable () -> Int = { announces(nodes[0], pathResponses: false).count }

        // A short drop: it reconnects at once.
        nodes[1].dropClient()
        #expect(await eventually { announces(nodes[1], pathResponses: true).count == 2 })
        await harness.clock.pass(35)
        #expect(ordinary() == 1, "a short drop costs nothing")

        nodes[1].stop()
        for _ in 0 ..< 500 where await harness.engine.core.connections.count > 1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await harness.engine.core.connections.count == 1)
        let lost = harness.clock.now()
        #expect(await harness.clock.advance(upTo: 60) { ordinary() == 2 })
        #expect((29 ... 40).contains(harness.clock.now().timeIntervalSince(lost)))
        await harness.clock.pass(10)
        #expect(ordinary() == 2, "once per loss")
        await harness.stop()
    }

    @Test("A launch without the server that was told our path announces once after 30 s, the next launch does not")
    func launchesWithoutLostServer() async throws {
        let clock = ManualClock()
        let node = try FakeNode()
        let gone = try FakeNode()
        var servers: [ServerEndpoint] = []
        for each in [node, gone] {
            servers.append(ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await each.start())))
        }
        gone.stop()
        var pacing = announcedAMinuteAgo(servers, clock.now())
        for launch in 1 ... 2 {
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: lostRouteConfiguration(),
                now: { clock.now() }
            )
            await engine.restorePacing(pacing)
            await engine.start(servers: servers, displayName: "Route", knownPeers: [])
            #expect(await eventually { announces(node, pathResponses: true).count >= launch })
            await clock.pass(20)
            #expect(announces(node, pathResponses: false).count == min(1, launch - 1), "nothing before 30 s")
            await clock.pass(20)
            #expect(announces(node, pathResponses: false).count == 1)
            pacing = await engine.currentPacing()
            await engine.stop()
            #expect(await eventually { node.connections == launch })
        }
        node.stop()
    }

    @Test("Losing a server again and again stays inside the budget")
    func repeatedLossesStayInBudget() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2)
        let nodes = harness.nodes
        await harness.clock.step(by: 1)
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count == 1 } })
        for _ in 1 ... 10 {
            await harness.engine.core.loseServerAgain(harness.servers[1])
            for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        }
        #expect(await eventually { announces(nodes[0], pathResponses: false).count == 6 }, "six in the hour")
        await harness.clock.pass(3)
        #expect(announces(nodes[0], pathResponses: false).count == 6)
        await harness.stop()
    }

    @Test("An answer to a path request on the removed server counts too")
    func removalAfterAnsweredPathRequestAnnounces() async throws {
        var configuration = lostRouteConfiguration()
        configuration.presentsPathOnConnect = false
        let harness = try await RouteHarness.start(configuration, servers: 2) { engine, servers, time in
            await engine.restorePacing(Self.firstServerAnnouncedLater(servers, time))
        }
        let nodes = harness.nodes
        nodes[1].send(try #require(PathRequest.packet(
            destinationHash: ownDestination, transportID: Data(repeating: 6, count: 16),
            tag: Data(repeating: 7, count: 16), stamp: Data(repeating: 0, count: Stamp.length)
        )))
        #expect(await eventually { announces(nodes[1], pathResponses: true).count == 1 })
        await harness.engine.updateServers([harness.servers[0]])
        for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        #expect(await eventually { announces(nodes[0], pathResponses: false).count == 1 })
        await harness.stop()
    }

    @Test("Without any path response, removing the server with the older announce announces nothing")
    func removalOfOlderServerIsSilent() async throws {
        var configuration = lostRouteConfiguration()
        configuration.presentsPathOnConnect = false
        let harness = try await RouteHarness.start(configuration, servers: 2) { engine, servers, time in
            await engine.restorePacing(Self.firstServerAnnouncedLater(servers, time))
        }
        await harness.engine.updateServers([harness.servers[0]])
        for _ in 0 ..< 5 { await harness.clock.step(by: 1) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(harness.nodes.allSatisfy { announces($0, pathResponses: false).isEmpty })
        await harness.stop()
    }

    @Test("A relaunch right after the removal, before the announce went out, still announces")
    func removalSurvivesRelaunch() async throws {
        let first = try await RouteHarness.start(lostRouteConfiguration(), servers: 2) { engine, servers, time in
            await engine.restorePacing(Self.firstServerAnnouncedLater(servers, time))
        }
        let nodes = first.nodes
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        // Through the file, as the app keeps it.
        let saved = try JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(await first.engine.currentPacing()))
        #expect(saved.pathResponses.count == 2)
        #expect(saved.pathResponses.values.allSatisfy { abs($0.timeIntervalSince(first.clock.now())) < 1 })
        await first.engine.stop()
        #expect(nodes.allSatisfy { announces($0, pathResponses: false).isEmpty })

        let clock = first.clock
        let second = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: lostRouteConfiguration(),
            now: { clock.now() }
        )
        await second.restorePacing(saved)
        await second.start(servers: [first.servers[0]], displayName: "Route", knownPeers: [])
        #expect(await eventually { announces(nodes[0], pathResponses: true).count == 2 })
        for _ in 0 ..< 3 { await clock.step(by: 1) }
        #expect(await eventually { announces(nodes[0], pathResponses: false).count == 1 })
        await second.stop()
        nodes.forEach { $0.stop() }
    }

    @Test("Turning a server off and on again and again stays inside the budget")
    func togglingServerStaysInBudget() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2)
        let nodes = harness.nodes
        await harness.clock.step(by: 1)
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count == 1 } })
        for round in 1 ... 10 {
            await harness.engine.updateServers([harness.servers[0]])
            for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
            let expected = min(6, 1 + round)
            #expect(await eventually(timeout: 5) { announces(nodes[0], pathResponses: false).count >= expected })
            await harness.engine.updateServers(harness.servers)
            #expect(await eventually { announces(nodes[1], pathResponses: true).count == 1 + round })
            for _ in 0 ..< 3 { await harness.clock.step(by: 1) }
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(announces(nodes[0], pathResponses: false).count == 6, "six announces in the hour")
        #expect(announces(nodes[1], pathResponses: false).count == 1)
        await harness.stop()
    }

    @Test("Pacing saved before path responses were recorded still loads")
    func olderPacingLoads() throws {
        let pacing = EnginePacing(identity: ownDestination, announces: ["a:1": .distantPast], pathResponses: ["a:1": .distantPast])
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(pacing)) as? [String: Any])
        object["pathResponses"] = nil
        object["announceEmission"] = nil
        let loaded = try JSONDecoder().decode(EnginePacing.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(loaded.pathResponses.isEmpty && loaded.announceEmission == nil && loaded.announces == pacing.announces)
    }

    /// Sends a message on a fresh route and moves the clock past its first proof timeout.
    private func loseFirstTransmission() async throws -> (harness: RouteHarness, id: UUID, known: Data) {
        var configuration = lostRouteConfiguration()
        configuration.proofTimeout = 30
        configuration.freshRouteGrace = 5
        configuration.pathRequestGate = 45
        let harness = try await RouteHarness.start(configuration)
        let known = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        harness.node.send(known)
        #expect(await eventually { harness.events.peers.count == 1 })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Hi", sentAt: harness.clock.now(), retryUntil: nil)
        let node = harness.node
        #expect(await eventually { messagesToPeer(node).count == 1 })
        #expect(pathRequests(node) == 0, "a fresh route needs no path request")
        #expect(await harness.clock.advance(upTo: 40) { messagesToPeer(node).count == 2 && pathRequests(node) == 1 })
        return (harness, id, known)
    }

    @Test("The second transmission asks for a path, and a new announce brings the third early")
    func newRouteIsUsedEarly() async throws {
        let (harness, id, _) = try await loseFirstTransmission()
        let node = harness.node
        let asked = harness.clock.now()
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: asked)))
        #expect(await eventually { harness.events.peers.count == 2 })
        #expect(await harness.clock.advance(upTo: 15) { messagesToPeer(node).count == 3 })
        #expect(harness.clock.now().timeIntervalSince(asked) < 30, "sooner than the proof timeout")
        #expect(pathRequests(node) == 1)
        _ = id
        await harness.stop()
    }

    @Test("The announce the node had already, answered from its cache, brings no early transmission")
    func cachedAnswerChangesNothing() async throws {
        let (harness, _, known) = try await loseFirstTransmission()
        let node = harness.node
        node.send(known)
        await harness.clock.pass(12)
        #expect(messagesToPeer(node).count == 2)
        #expect(await harness.clock.advance(upTo: 30) { messagesToPeer(node).count == 3 })
        #expect(pathRequests(node) == 1, "one path request for the message")
        await harness.stop()
    }
}

private extension EngineCore {
    /// Closes every socket and asks for an announce before the engine learns of it, as after a
    /// suspension.
    func announceOnDeadSocket() {
        for connection in connections.values {
            connection.interface.stop()
        }
        _ = announceNow()
    }

    /// Leaves the engine as if `server` had been told our path a moment ago and then stayed out
    /// of reach for `lostServerDelay`.
    func loseServerAgain(_ server: ServerEndpoint) {
        let id = Self.interfaceID(server)
        connectionTasks[id]?.cancel()
        if let connection = connections[id] {
            didDisconnect(server: id, number: connection.number, reason: "test")
        }
        ownPathResponseTimes[EnginePacing.key(for: server.endpoint)] = now()
        serverLostAt[id] = .distantPast
        connectedSince = .distantPast
        settledLostServers = []
        announceAfterLostServers(at: now())
    }

    /// Queues an announce and ends its connection before anything can be written. Returns whether
    /// the announce was booked, and the pacing right after the end.
    func endConnectionWithQueuedAnnounce() -> (booked: Bool, after: EnginePacing) {
        guard let (id, connection) = connections.first else { return (false, pacingSnapshot()) }
        _ = announceNow()
        let booked = announceBookings[id]?.connection == connection.number
        didDisconnect(server: id, number: connection.number, reason: "test")
        return (booked, pacingSnapshot())
    }

    /// Queues an announce and removes every server, or closes every connection as `stop` does,
    /// before anything can be written. Returns the pacing right after.
    func closeWithQueuedAnnounce(removal: Bool) -> EnginePacing {
        _ = announceNow()
        if removal { updateServers([]) } else { endTransport() }
        return pacingSnapshot()
    }

    /// Queues an announce, then reports the failure of one from an earlier connection. Returns
    /// whether the booking stayed, and the pacing right after.
    func failOldConnectionAfterNewAnnounce() -> (kept: Bool, after: EnginePacing) {
        guard let (id, connection) = connections.first else { return (false, pacingSnapshot()) }
        _ = announceNow()
        announceWritten(on: id, connection: connection.number - 1, failed: true)
        return (announceBookings[id]?.connection == connection.number, pacingSnapshot())
    }
}
