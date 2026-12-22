// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

extension EngineCore {
    /// Makes the inbox check in progress ask under the full transfer limit, as after an empty answer.
    func useFullInboxLimitForTest() {
        inboxSync?.fullLimit = true
    }
}

@Suite("Large messages in the engine", .serialized)
struct LargeTransferEngineTests {
    private func id(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }

    /// Opens a link to the engine through `node` and offers a resource of `size` bytes whose
    /// parts never come.
    private func offer(_ size: Int, through node: FakeNode) async throws -> InitiatorAgent {
        let agent = try await InitiatorAgent(node: node)
        #expect(await eventually(timeout: 20) { agent.isActive })
        agent.stop()
        try agent.sendResource(Data((0 ..< size).map { UInt8(truncatingIfNeeded: $0) }))
        return agent
    }

    /// Whether the engine asked for the parts of the resource `agent` offered.
    private func accepted(_ agent: InitiatorAgent, on node: FakeNode) -> Bool {
        node.parsed(.data).contains {
            $0.packet.destinationHash == agent.linkID && $0.packet.context == LinkPacket.Context.resourceRequest
        }
    }

    @Test("Large resources arriving through different servers share one budget", .timeLimit(.minutes(2)))
    func budgetAcrossServers() async throws {
        var configuration = testConfiguration()
        configuration.maximumIncomingResourceSize = 1_500_000
        let first = try FakeNode()
        let second = try FakeNode()
        let servers = [
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await first.start())),
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await second.start())),
        ]
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        await engine.start(servers: servers, displayName: "Large messages", knownPeers: [])
        #expect(await eventually(timeout: 20) { first.connections >= 1 && second.connections >= 1 })

        // Two on the first server fill 2.8 of the 3.0 MB.
        let one = try await offer(1_400_000, through: first)
        #expect(await eventually(timeout: 20) { accepted(one, on: first) })
        let two = try await offer(1_400_000, through: first)
        #expect(await eventually(timeout: 20) { accepted(two, on: first) })
        // A third one on the other server stays unanswered; a small one gets through.
        let three = try await offer(1_400_000, through: second)
        let small = try await offer(900_000, through: second)
        #expect(await eventually(timeout: 20) { accepted(small, on: second) })
        #expect(!accepted(three, on: second))
        #expect(!second.parsed(.data).contains {
            $0.packet.destinationHash == three.linkID && $0.packet.context == LinkPacket.Context.resourceReceiverCancel
        })
        #expect(await engine.core.largeIncomingBytes() == 2_800_000)
        await engine.stop()
        first.stop()
        second.stop()
    }

    @Test("A listed message the relay no longer has is skipped while others remain")
    func expiredMessageSkipped() async throws {
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, configuration: testConfiguration())
        let events = EventLog(engine.events())
        let core = engine.core
        let node = Data(repeating: 0x11, count: 16)
        let requestID = Data(repeating: 0x22, count: 16)
        let linkID = Data(repeating: 0x4C, count: 16)
        await core.startInboxDownloadForTest(
            node: node, requestID: requestID, listed: [id(1), id(2)], wants: [id(1)], total: 2, completed: 0
        )
        await core.useFullInboxLimitForTest()
        await core.inboxResponse(requestID: requestID, response: .array([]), linkID: linkID)
        let run = try #require(await core.inboxSync)
        #expect(run.listed == [id(2)])
        #expect(run.total == 1)

        // With nothing else to ask for, the check ends as before.
        await core.startInboxDownloadForTest(
            node: node, requestID: requestID, listed: [id(2)], wants: [id(2)], total: 1, completed: 0
        )
        await core.useFullInboxLimitForTest()
        await core.inboxResponse(requestID: requestID, response: .array([]), linkID: linkID)
        #expect(await core.inboxSync == nil)
        #expect(await eventually(timeout: 5) { events.inboxSync == [.failed(.interrupted)] })
    }
}
