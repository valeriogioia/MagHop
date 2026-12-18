// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Builds LXMF messages from the test peer to the engine.
private enum BlockedPeerMessages {
    /// A packed message from the peer with `content` and `fields`.
    static func packed(_ content: String, fields: [MsgPackPair] = [], timestamp: Double = 1_796_900_000) throws -> LXMFMessage.Packed {
        let message = LXMFMessage(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery), sourceHash: PeerFactory.destination,
            timestamp: timestamp, content: content, fields: fields
        )
        return try message.pack(signer: TestKeys.peer)
    }
}

@Suite("Blocking in the engine", .serialized)
struct BlockingEngineTests {
    /// An engine that is not connected, and its events.
    private func engine() -> (LXMFMessengerEngine, EventLog) {
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        return (engine, EventLog(engine.events()))
    }

    /// Hands a packed message to the engine on `route`, as a link, a single packet or a
    /// propagation node download would, and returns whether it was reported.
    private func deliver(_ packed: LXMFMessage.Packed, to engine: LXMFMessengerEngine, route: DeliveryRoute) async -> Bool {
        await engine.core.deliver(packed.bytes, linkID: EngineCore.opportunisticLinkID, linkIdentity: nil, route: route, at: Date())
    }

    @Test("Messages, receipts, profile and status messages from a blocked source are dropped on every route")
    func dropsEveryKind() async throws {
        let (engine, events) = engine()
        await engine.setBlockedDestinations([PeerFactory.destination])
        let kinds: [LXMFMessage.Packed] = [
            try BlockedPeerMessages.packed("Hello"),
            try BlockedPeerMessages.packed("", fields: LXMFDeliveryReceipt.receiptFields(messageHashes: [Data(repeating: 7, count: 32)])),
            try BlockedPeerMessages.packed("", fields: LXMFProfilePhoto.requestFields(heldRevision: 0)),
            try BlockedPeerMessages.packed("", fields: LXMFPersonalStatus.statusFields(revision: 5, text: "Busy")),
        ]
        for route in [DeliveryRoute.opportunistic, .direct, .propagated] {
            for packed in kinds {
                #expect(await deliver(packed, to: engine, route: route) == false)
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(events.all.isEmpty)
    }

    @Test("Unblocking resumes future messages only; nothing is sent either way")
    func unblockResumes() async throws {
        let (engine, events) = engine()
        await engine.setBlockedDestinations([PeerFactory.destination])
        let dropped = try BlockedPeerMessages.packed("While blocked")
        #expect(await deliver(dropped, to: engine, route: .propagated) == false)

        await engine.setBlockedDestinations([])
        let later = try BlockedPeerMessages.packed("After unblock", timestamp: 1_796_900_100)
        #expect(await deliver(later, to: engine, route: .propagated))
        #expect(await eventually { events.received.count == 1 })
        #expect(events.received.map(\.messageHash) == [later.hash])
    }

    @Test("An opportunistic packet from a blocked source gets no delivery proof and no event")
    func opportunisticWithoutProof() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let (engine, events) = engine()
        await engine.setBlockedDestinations([PeerFactory.destination])
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Engine test", knownPeers: [])
        #expect(await eventually { events.connection.contains(.connected) })

        node.send(try PeerFactory.message("Blocked hello").packet)
        try await Task.sleep(for: .milliseconds(400))
        #expect(node.parsed(.proof).isEmpty)
        #expect(events.received.isEmpty)

        // After unblocking, a new message is proved and reported.
        await engine.setBlockedDestinations([])
        node.send(try PeerFactory.message("Hello again").packet)
        #expect(await eventually { events.received.count == 1 })
        #expect(await eventually { node.parsed(.proof).count == 1 })
        await engine.stop()
        node.stop()
    }
}
