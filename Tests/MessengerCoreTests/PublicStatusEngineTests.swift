// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing
import os

/// Our public status in the announces on the servers and by radio, and that of others from both.
@Suite("Public status in the engine", .serialized)
struct PublicStatusEngineTests {
    private static let text = "Hello! I’m using MagHop"

    /// The announces a node got, without the answers to path requests unless asked for.
    private static func announces(_ node: FakeNode, answers: Bool = false) -> [Announce] {
        node.parsed(.announce).filter { ($0.packet.context == AnnounceBuilder.pathResponseContext) == answers }
            .compactMap { try? Announce(packet: $0.packet) }
    }

    /// An announce of the peer with a status, made `age` seconds before `time`.
    private static func peerAnnounce(_ status: PublicStatusExtension, at time: Date, age: TimeInterval = 0) throws -> Data {
        try LXMFDeliveryAnnounce.prepare(
            identity: TestKeys.peer, displayName: "Peer", stamp: TestKeys.peerStamp, linkCost: EngineConfiguration.lxmfDeliveryLinkCost,
            emitted: time.addingTimeInterval(-age), publicStatus: status
        ).packet
    }

    @Test("The status goes out only with announces that are due anyway; without one they are as before")
    func announces() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(),
            activityHandler: { capture in lines.withLock { $0.append(capture.line) } }
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Me", knownPeers: [])
        #expect(await eventually { Self.announces(node).count == 1 })
        let plain = AnnounceBuilder.lxmfDeliveryAppData(displayName: "Me")
        #expect(Self.announces(node).first?.appDataWithoutStamp == plain)

        await engine.setAnnouncedStatus(.text(Self.text))
        try await Task.sleep(for: .milliseconds(400))
        #expect(Self.announces(node).count == 1, "a status announces nothing by itself")
        await engine.announce()
        #expect(await eventually { Self.announces(node).count == 2 })
        #expect(Self.announces(node).last?.publicStatus == .text(Self.text))
        #expect(Self.announces(node).last?.isAcceptedByDefaultNode == true && Self.announces(node).last?.displayName == "Me")

        // The answer to a path request is a new announce, so it has the current one.
        await engine.setAnnouncedStatus(.cleared(until: nil))
        let request = try #require(PathRequest.packet(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery), transportID: TestKeys.nodeTransportID,
            tag: Data(repeating: 0xA1, count: 16), stamp: Data(count: Stamp.length)
        ))
        node.send(request)
        #expect(await eventually { !Self.announces(node, answers: true).isEmpty })
        #expect(Self.announces(node, answers: true).last?.publicStatus == .cleared)
        #expect(!events.all.contains { if case .statusClearAnnounced = $0 { true } else { false } }, "only an announce spreads it")
        await engine.announce()
        #expect(await eventually { Self.announces(node).count == 3 })
        #expect(Self.announces(node).last?.publicStatus == .cleared)
        #expect(await eventually { events.all.contains { if case .statusClearAnnounced = $0 { true } else { false } } })

        // A day later the announces are again those without a status.
        #expect(await engine.core.announcedStatus.element(at: .distantFuture) == .cleared)
        await engine.setAnnouncedStatus(.cleared(until: Date().addingTimeInterval(-1)))
        let stamp = TestKeys.engineStamp
        let element = await engine.core.announcedStatus.element(at: Date())
        let built = try await engine.core.prepareAnnounce(name: "Me", stamp: stamp, emitted: Date(), status: element)
        #expect(built.announce.appDataWithoutStamp == plain)
        // A text that no reader takes does not keep us from announcing.
        let refused = try await engine.core.prepareAnnounce(
            name: "Me", stamp: stamp, emitted: Date(), status: .text(String(repeating: "y", count: 51))
        )
        #expect(refused.announce.appDataWithoutStamp == plain)
        #expect(lines.withLock { lines in lines.contains { $0.hasPrefix("STATUS our") } && !lines.contains { $0.contains("using MagHop") } })
        await engine.stop()
        node.stop()
    }

    @Test("A server that connects right after a change gets the latest announce without a status, and no other server a new one")
    func changedMeanwhile() async throws {
        let first = try FakeNode()
        let second = try FakeNode()
        let servers = [
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await first.start())),
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await second.start())),
        ]
        let clock = ManualClock()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.setAnnouncedStatus(.text(Self.text))
        await engine.start(servers: [servers[0]], displayName: "Me", knownPeers: [])
        #expect(await clock.advance(upTo: 60) { Self.announces(first).count == 1 })
        await engine.setAnnouncedStatus(.cleared(until: nil))
        await engine.updateServers(servers)
        // The clock stands still: the second announce falls into the window of the first.
        #expect(await eventually { second.connections >= 1 })
        #expect(await clock.advance(upTo: 8) { Self.announces(second).count == 1 })
        try await Task.sleep(for: .milliseconds(300))
        let one = try #require(Self.announces(first).first)
        let two = try #require(Self.announces(second).first)
        #expect(Self.announces(first).count == 1)
        #expect(one.publicStatus == .text(Self.text) && two.publicStatus == .absent)
        #expect(one.emittedAt == two.emittedAt)
        // What tells the second server where we are looks no newer, and says nothing either.
        let presented = Self.announces(second, answers: true).filter { $0.emittedAt == one.emittedAt }
        #expect(presented.allSatisfy { $0.publicStatus == .absent })
        _ = events
        await engine.stop()
        first.stop()
        second.stop()
    }

    @Test("By radio we announce without the status")
    func radioHasNone() async throws {
        let harness = try await EngineRadioTests.Harness.start(isNew: true)
        await harness.engine.setAnnouncedStatus(.text(Self.text))
        await harness.pass(10)
        #expect(await eventually { harness.sent(.announce).count == 1 })
        let announce = try Announce(packet: try #require(harness.sent(.announce).first))
        #expect(announce.appDataWithoutStamp == AnnounceBuilder.lxmfDeliveryAppData(displayName: "Radio"))
        await harness.finish()
    }

    @Test("The announces of a contact by radio and through a server do not take the status from each other")
    func radioAndServer() async throws {
        let harness = try await EngineRadioTests.Harness.start(server: true)
        let node = try #require(harness.node)
        let time = harness.clock.now()
        /// The statuses told so far, with whether the announce was the latest one.
        let told: @Sendable () -> [(PublicStatusExtension, Bool)] = {
            harness.events.all.compactMap {
                switch $0 {
                case .peer(let announcement): (announcement.publicStatus, true)
                case .olderPublicStatus(let announcement): (announcement.publicStatus, false)
                default: nil
                }
            }
        }
        // The radio first, then the one of the same second through the server.
        harness.hear(try Self.peerAnnounce(.absent, at: time, age: 30))
        #expect(await eventually { told().count == 1 })
        node.send(PeerFactory.relayed(try Self.peerAnnounce(.text("Busy"), at: time, age: 30)))
        #expect(await eventually { told().count == 2 })
        #expect(told().last?.0 == .text("Busy"))
        // A newer one by radio, then the older clear from the server: only its status counts.
        harness.hear(try Self.peerAnnounce(.absent, at: time, age: 5))
        #expect(await eventually { told().count == 3 })
        let raw = try #require(harness.events.peers.last?.rawPacket)
        let clear = PeerFactory.relayed(try Self.peerAnnounce(.cleared, at: time, age: 20))
        node.send(clear)
        #expect(await eventually { told().count == 4 })
        #expect(told().last?.0 == .cleared && told().last?.1 == false)
        #expect(harness.events.peers.last?.rawPacket == raw)
        // An older one without a status says nothing.
        node.send(PeerFactory.relayed(try Self.peerAnnounce(.absent, at: time, age: 25)))
        await harness.pass(2)
        #expect(told().count == 4)
        await harness.finish()
    }
}
