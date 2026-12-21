// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// The path requests for `destination` the node has received, with their connection.
private func pathRequests(_ node: FakeNode, for destination: Data) -> [Int] {
    node.parsed(.data).filter { entry in
        entry.packet.destinationHash == PathRequest.controlDestinationHash
            && PathRequest(data: entry.packet.data)?.destinationHash == destination
    }.map(\.connection)
}

/// An engine on a manual clock, connected to a fake node, that has never heard the peer.
private struct SenderKeyHarness {
    let clock: ManualClock
    let start: Date
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts the engine, with the path request gate of the default configuration, and waits
    /// for its connection.
    static func start() async throws -> SenderKeyHarness {
        let clock = ManualClock()
        let node = try FakeNode()
        let port = try await node.start()
        var configuration = testConfiguration()
        configuration.pathRequestGate = EngineConfiguration().pathRequestGate
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
        let events = EventLog(engine.events())
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        await engine.start(servers: [server], displayName: "Keys", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        return SenderKeyHarness(clock: clock, start: clock.now(), node: node, engine: engine, events: events)
    }

    /// Moves the clock to `seconds` after the start and gives the engine a few ticks.
    func at(_ seconds: TimeInterval) async throws {
        let target = start.addingTimeInterval(seconds)
        clock.advance(by: target.timeIntervalSince(clock.now()))
        try await Task.sleep(for: .milliseconds(300))
    }

    /// The path requests for the peer so far, by connection.
    var peerRequests: [Int] {
        pathRequests(node, for: PeerFactory.destination)
    }

    /// Stops the engine and the node.
    func stop() async {
        await engine.stop()
        node.stop()
    }
}

@Suite("Path requests for the senders of unverified messages", .serialized)
struct SenderKeyLookupTests {
    @Test("A burst from an unknown sender asks once for its announce; the announce verifies every message and names it")
    func burstThenAnnounce() async throws {
        let harness = try await SenderKeyHarness.start()
        let messages = try (1 ... 3).map { try PeerFactory.message("Hello \($0)") }
        for message in messages {
            harness.node.send(message.packet)
        }
        #expect(await eventually { harness.events.received.count == 3 })
        #expect(harness.events.received.allSatisfy { $0.signature == .unknownSender })
        #expect(await eventually { harness.peerRequests == [1] })
        try await harness.at(30)
        #expect(harness.peerRequests == [1], "one request for the whole burst")

        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(name: "Alice")))
        let hashes = messages.map(\.hash)
        #expect(await eventually {
            let verified = harness.events.all.compactMap { event -> Data? in
                if case .signatureUpdated(let hash, .valid) = event { return hash }
                return nil
            }
            return Set(verified) == Set(hashes)
        })
        // The name comes before the verdicts, so the app shows it with the verified messages.
        let events = harness.events.all
        let peerIndex = try #require(events.firstIndex {
            if case .peer(let peer) = $0 { return peer.destination == PeerFactory.destination && peer.displayName == "Alice" }
            return false
        })
        let firstVerdict = try #require(events.firstIndex {
            if case .signatureUpdated = $0 { return true }
            return false
        })
        #expect(peerIndex < firstVerdict)

        // Answered: no more requests.
        try await harness.at(130)
        try await harness.at(700)
        #expect(harness.peerRequests == [1])
        await harness.stop()
    }

    @Test("Without an announce the engine asks again at 120, 600, 1800 and 3000 s, and then stops")
    func boundedRetries() async throws {
        let harness = try await SenderKeyHarness.start()
        harness.node.send(try PeerFactory.message("Anyone there?").packet)
        #expect(await eventually { harness.peerRequests.count == 1 })
        for (time, expected) in [(119.0, 1), (120, 2), (599, 2), (600, 3), (1799, 3), (1800, 4), (2999, 4), (3000, 5), (3599, 5)] {
            try await harness.at(time)
            if harness.peerRequests.count != expected {
                _ = await eventually(timeout: 5) { harness.peerRequests.count == expected }
            }
            #expect(harness.peerRequests.count == expected, "at \(time) s")
        }
        // The message no longer waits: the lookup ends.
        try await harness.at(3700)
        try await harness.at(6000)
        #expect(harness.peerRequests.count == 5)
        await harness.stop()
    }

    @Test("A new connection asks again for a sender that has not answered")
    func asksAgainAfterReconnect() async throws {
        let harness = try await SenderKeyHarness.start()
        harness.node.send(try PeerFactory.message("Before the cut").packet)
        #expect(await eventually { harness.peerRequests == [1] })
        try await harness.at(60)
        harness.node.dropClient()
        // The reconnect waits on the clock: move it until the engine is back.
        var elapsed = 60.0
        for _ in 0 ..< 200 where harness.events.connectedCount < 2 {
            elapsed += 0.5
            harness.clock.advance(by: 0.5)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(harness.events.connectedCount >= 2)
        #expect(await eventually { harness.peerRequests == [1, 2] })
        // Then the schedule resumes, without a burst on the new connection.
        try await harness.at(elapsed + 50)
        #expect(harness.peerRequests == [1, 2])

        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually {
            harness.events.all.contains { if case .signatureUpdated(_, .valid) = $0 { return true } else { return false } }
        })
        try await harness.at(elapsed + 2000)
        #expect(harness.peerRequests == [1, 2])
        await harness.stop()
    }

    @Test("A sender already known gets no path request")
    func knownSenderNoRequest() async throws {
        let harness = try await SenderKeyHarness.start()
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        harness.node.send(try PeerFactory.message("Known").packet)
        #expect(await eventually { harness.events.received.count == 1 })
        #expect(harness.events.received.first?.signature == .valid)
        try await harness.at(200)
        #expect(harness.peerRequests.isEmpty)
        await harness.stop()
    }
}
