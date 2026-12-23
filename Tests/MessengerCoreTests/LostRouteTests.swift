// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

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
private struct RouteHarness {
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

    @Test("Path responses and announces each look newer than the one before, in every order")
    func emissionOrder() async throws {
        let harness = try await RouteHarness.start(lostRouteConfiguration(), servers: 2)
        let nodes = harness.nodes
        // The clock stands still at the connects, then moves past the announce delay.
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: true).count == 1 } })
        await harness.clock.step(by: 1)
        #expect(await eventually { nodes.allSatisfy { announces($0, pathResponses: false).count == 1 } })
        nodes[0].dropClient()
        #expect(await eventually { announces(nodes[0], pathResponses: true).count == 2 })
        for node in nodes {
            let received = try node.parsed(.announce).map { try Announce(packet: $0.packet) }
            let emitted = received.map { PathTable.emissionTimebase(of: $0.randomHash) }
            #expect(zip(emitted, emitted.dropFirst()).allSatisfy { $0 < $1 }, "strictly newer: \(emitted)")
            #expect(Set(received.map(\.randomHash)).count == received.count)
        }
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
}
