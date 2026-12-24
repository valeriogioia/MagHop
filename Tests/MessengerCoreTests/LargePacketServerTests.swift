// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("Servers that lose large packets")
struct LargePacketServerTests {
    private let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: 9))

    /// An engine with one server, never started.
    private func engine(_ clock: ManualClock = ManualClock()) async -> EngineCore {
        let core = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration(), now: { clock.now() }
        ).core
        await core.takeServers([server])
        return core
    }

    /// A contact's destination hash made of one byte.
    private func contact(_ byte: UInt8) -> Data { Data(repeating: byte, count: 16) }

    @Test("Losses to two contacts are put down to the server, for an hour")
    func twoContacts() async {
        let clock = ManualClock()
        let core = await engine(clock)
        let id = EngineCore.interfaceID(server)
        #expect(await core.linkMTU(to: contact(1), through: id) == LinkRequest.maximumMTU)
        await core.noteLargePacketsLost(to: contact(1), through: id)
        await core.noteLargePacketsLost(to: contact(1), through: id)
        #expect(await core.linkMTU(to: contact(3), through: id) == LinkRequest.maximumMTU)
        await core.noteLargePacketsLost(to: contact(2), through: id)
        #expect(await core.linkMTU(to: contact(3), through: id) == LinkRequest.defaultMTU)
        clock.advance(by: 3601)
        #expect(await core.linkMTU(to: contact(3), through: id) == LinkRequest.maximumMTU)
        #expect(await core.savedSmallPacketServers().isEmpty)
    }

    @Test("A server that large packets crossed is never the cause")
    func crossed() async {
        let core = await engine()
        let id = EngineCore.interfaceID(server)
        await core.noteLargePacketsLost(to: contact(1), through: id)
        await core.noteLargePacketsCrossed(id)
        await core.noteLargePacketsLost(to: contact(2), through: id)
        await core.noteLargePacketsLost(to: contact(3), through: id)
        await core.largePacketsEndedConnection(to: id)
        #expect(await core.linkMTU(to: contact(4), through: id) == LinkRequest.maximumMTU)
    }

    @Test("What a server lost survives a launch, and a damaged file brings nothing impossible")
    func saved() async throws {
        let clock = ManualClock()
        let first = await engine(clock)
        let id = EngineCore.interfaceID(server)
        await first.largePacketsEndedConnection(to: id)
        let pacing = await first.pacingSnapshot()
        #expect(pacing.smallPacketServers.keys.sorted() == ["127.0.0.1:9"])
        let read = try JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(pacing))
        let second = await engine(clock)
        await second.restorePacing(read)
        #expect(await second.linkMTU(to: contact(1), through: id) == LinkRequest.defaultMTU)

        let third = await engine(clock)
        var damaged = pacing
        damaged.smallPacketServers = ["127.0.0.1:9": .distantFuture, "a:1": .distantPast]
        await third.restorePacing(damaged)
        #expect(await third.linkMTU(to: contact(1), through: id) == LinkRequest.maximumMTU)
        damaged.smallPacketServers = Dictionary(uniqueKeysWithValues: (0 ..< 500).map { ("s:\($0)", clock.now().addingTimeInterval(60)) })
        await third.restorePacing(damaged)
        #expect(await third.savedSmallPacketServers().count == EnginePacing.maximumSmallPacketServers)

        // What test versions saved also held servers that had lost nothing: it is read no more.
        let old = String(decoding: try JSONEncoder().encode(pacing), as: UTF8.self)
            .replacingOccurrences(of: "serversLosingLargePackets", with: "smallPacketServers")
        #expect(old.contains("\"smallPacketServers\""))
        #expect(try JSONDecoder().decode(EnginePacing.self, from: Data(old.utf8)).smallPacketServers.isEmpty)

        let text = try #require(String(data: JSONEncoder().encode(EnginePacing(identity: contact(9), smallPacketServers: ["a:1": Date(timeIntervalSinceReferenceDate: 5)])), encoding: .utf8))
        for value in ["\"x\"", "[1]", "null"] {
            let broken = text.replacingOccurrences(of: "{\"a:1\":5}", with: value)
            #expect(broken != text)
            #expect(try JSONDecoder().decode(EnginePacing.self, from: Data(broken.utf8)).smallPacketServers.isEmpty)
        }
    }
}

private extension EngineCore {
    /// Sets the servers without connecting.
    func takeServers(_ list: [ServerEndpoint]) {
        servers = list
    }
}
