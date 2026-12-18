// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import os
import RNSKit
import Testing

/// Collects the engine's log lines.
private final class LogLines: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// Adds one line.
    func append(_ line: String) {
        lines.withLock { $0.append(line) }
    }

    /// The lines that contain `text`.
    func matching(_ text: String) -> [String] {
        lines.withLock { $0.filter { $0.contains(text) } }
    }
}

/// The tunnel syntheses a fake node received, with their connection numbers.
private func syntheses(_ node: FakeNode) -> [(connection: Int, synthesis: TunnelSynthesis)] {
    node.parsed(.data).compactMap { item in
        guard item.packet.destinationHash == TunnelSynthesis.controlDestinationHash,
              let synthesis = try? TunnelSynthesis(parsing: item.packet.data) else { return nil }
        return (item.connection, synthesis)
    }
}

/// What a reference server answers: its own synthesis, signed by its transport identity.
private func referenceAnswer(identity: Identity = Identity()) throws -> Data {
    let ext = try TunnelSynthesis.extensionPayload(
        implementation: "RNS", version: "1.6.2", transport: true, destinationCost: 23.5, pathRequestCost: 15.8
    )
    return try TunnelSynthesis(
        identity: identity, interfaceHash: TunnelSynthesis.interfaceHash(host: "server", port: 4242), extensionPayload: ext
    ).packet()
}

struct TunnelPresentationTests {
    @Test("One signed synthesis per TCP connection, first on the wire, with one transport identity")
    func oncePerConnection() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let logs = LogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(),
            logHandler: { logs.append($0) }
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Tunnel", knownPeers: [])
        #expect(await eventually { syntheses(node).count == 1 && node.parsed(.announce).count == 1 })

        let first = try #require(syntheses(node).first)
        #expect(first.connection == 1)
        #expect(node.packets.first.flatMap { try? Packet(raw: $0.raw) }?.destinationHash == TunnelSynthesis.controlDestinationHash,
                "the synthesis is the first packet of the connection")
        #expect(first.synthesis.signatureIsValid)
        let info = try first.synthesis.verifiedInfo()
        #expect(info.implementation == RNSKitInfo.implementationName)
        #expect(info.version == RNSKitInfo.version)
        #expect(info.transport == false)
        #expect(info.destinationCost == Stamp.defaultDestinationCost && info.pathRequestCost == 0)
        #expect(first.synthesis.transportIdentityHash != TestKeys.engine.hash, "not the user's identity")
        #expect(first.synthesis.interfaceHash == TunnelSynthesis.interfaceHash(host: "127.0.0.1", port: port))

        // The server answers once; the answer is verified and the connection stays up.
        node.send(try referenceAnswer())
        #expect(await eventually { !logs.matching("TUNNEL SYNTHESIS <  server RNS 1.6.2, transport on").isEmpty })
        // A second answer on the same connection is ignored.
        node.send(try referenceAnswer())
        #expect(await eventually { !logs.matching("repeated on the same connection").isEmpty })
        #expect(node.connections == 1)

        // A reconnect presents again, with the same transport identity and tunnel id.
        node.dropClient()
        #expect(await eventually { syntheses(node).count == 2 })
        let second = try #require(syntheses(node).last)
        #expect(second.connection == 2)
        #expect(second.synthesis.publicKey == first.synthesis.publicKey)
        #expect(second.synthesis.tunnelID == first.synthesis.tunnelID)
        #expect(second.synthesis.randomHash != first.synthesis.randomHash)

        // Path requests carry the transport identity's hash.
        await engine.send(id: UUID(), to: Data(repeating: 0x42, count: 16), content: "hi")
        #expect(await eventually {
            node.parsed(.data).contains { $0.packet.destinationHash == PathRequest.controlDestinationHash }
        })
        let request = try #require(node.parsed(.data).first { $0.packet.destinationHash == PathRequest.controlDestinationHash })
        #expect(PathRequest(data: request.packet.data)?.transportID == first.synthesis.transportIdentityHash)
        #expect(syntheses(node).count == 2)
        _ = events
        await engine.stop()
        node.stop()
    }

    @Test("A server that never answers or answers garbage keeps the connection, with no reconnect")
    func silentOrInvalidServerKeepsConnection() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let logs = LogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(),
            logHandler: { logs.append($0) }
        )
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Tunnel", knownPeers: [])
        #expect(await eventually { syntheses(node).count == 1 })
        try await Task.sleep(for: .seconds(1.5))
        // A badly signed answer.
        var answer = try referenceAnswer()
        answer[answer.count - 1] ^= 0x01
        node.send(answer)
        #expect(await eventually { !logs.matching("invalid answer").isEmpty })
        try await Task.sleep(for: .seconds(1))
        #expect(node.connections == 1)
        #expect(syntheses(node).count == 1)
        await engine.stop()
        node.stop()
    }

    @Test("Two servers: one synthesis on each, both from the same transport identity")
    func twoServers() async throws {
        let first = try FakeNode()
        let second = try FakeNode()
        let servers = [
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await first.start())),
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await second.start())),
        ]
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        await engine.start(servers: servers, displayName: "Two", knownPeers: [])
        #expect(await eventually { syntheses(first).count == 1 && syntheses(second).count == 1 })
        try await Task.sleep(for: .seconds(1))
        let one = try #require(syntheses(first).first?.synthesis)
        let two = try #require(syntheses(second).first?.synthesis)
        #expect(one.publicKey == two.publicKey)
        #expect(one.interfaceHash != two.interfaceHash, "one tunnel per server")
        #expect(syntheses(first).count == 1 && syntheses(second).count == 1)
        await engine.stop()
        first.stop()
        second.stop()
    }
}
