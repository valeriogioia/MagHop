// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// `count` bytes that do not compress.
private func noise(_ count: Int) -> Data {
    var generator = SeededGenerator(seed: 11)
    return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
}

private extension EngineCore {
    /// Whether some of a message left in the transfer that it has in flight.
    func isCarrying(_ id: UUID) -> Bool {
        (outbound[id]?.reportedProgress?.completed ?? 0) > 0
    }

    /// Whether a message waits for its next attempt.
    func waitsForRetry(_ id: UUID) -> Bool {
        if case .retryWait = outbound[id]?.phase { true } else { false }
    }

    /// Whether the deposit of a message was handed to the link to its relay.
    func isDepositing(_ id: UUID) -> Bool {
        outbound[id]?.depositTransfer != nil
    }
}

private extension WaitHarness {
    /// Starts without relays, on a route that counts as slow unless told otherwise.
    static func direct(isSlow: Bool = true, _ change: (inout EngineConfiguration) -> Void = { _ in }) async throws -> WaitHarness {
        let harness = try await WaitHarness.start(hearsRelay: false) {
            // The links of a test answer at once: every measured answer counts as slow.
            if isSlow { $0.repeatMaximumAnswerTime = -1 }
            change(&$0)
        }
        await harness.engine.setRelayChoice(.off, previous: nil)
        return harness
    }

    /// Sends a file to the recipient.
    func sendFile(size: Int = 60_000) async -> UUID {
        let id = UUID()
        await engine.send(
            id: id, to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(size))]),
            directOnly: false, sentAt: clock.now(), retryUntil: clock.now().addingTimeInterval(24 * 3600)
        )
        return id
    }

    /// The recipient from now on: it opens links, and stops reading at the first part of a file.
    func pausingPeer() -> LinkAgent {
        let agent = LinkAgent(node: node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        agent.pauseAtNextPart()
        return agent
    }

    /// Waits, without moving the clock, until the engine is in a state.
    func reaches(_ condition: @Sendable (EngineCore) async -> Bool) async -> Bool {
        for _ in 0 ..< 1000 {
            if await condition(engine.core) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Closes the link of `peer` in the middle of the transfer. Returns the recipient for the next link.
    func breakTransfer(_ id: UUID, on peer: LinkAgent) async -> LinkAgent {
        #expect(await eventually { peer.isPaused })
        #expect(await reaches { await $0.isCarrying(id) })
        let next = pausingPeer()
        peer.closeAll()
        peer.stop()
        return next
    }

    /// Lets both attempts of a file stop after the same part.
    func breakBoth(_ id: UUID, on peer: LinkAgent) async -> LinkAgent {
        let second = await breakTransfer(id, on: peer)
        let third = await breakTransfer(id, on: second)
        #expect(await reaches { await $0.waitsForRetry(id) })
        return third
    }

    /// Lets the engine receive a text of the recipient, and gives what follows time to leave.
    func hearText(_ text: String) async throws {
        let before = events.received.count
        node.send(try PeerFactory.message(text).packet)
        #expect(await eventually { events.received.count == before + 1 })
        await clock.settle(engine, nodes: [node])
        try await Task.sleep(for: .milliseconds(200))
    }
}

/// A file that keeps failing does not start from zero with every text of its recipient.
@Suite("Files that keep failing", .serialized)
struct FileRestartTests {
    @Test("Each failure that gets no farther doubles the wait; getting farther ends it")
    func growingWait() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        var transfers = FailedTransfers()
        /// Adds a failure and returns how long the message waits.
        func wait(after completed: Int) -> TimeInterval? {
            transfers.add(completed: completed, first: 60, maximum: 900, at: start)
            return transfers.waitEnd(at: start)?.timeIntervalSince(start)
        }
        #expect(wait(after: 5000) == nil)
        #expect([5000, 4000, 5000, 100, 5000, 5000].map { wait(after: $0) } == [60, 120, 240, 480, 900, 900])
        #expect(wait(after: 5001) == nil)
        #expect(wait(after: 5001) == 60)
        #expect(transfers.waitEnd(at: start.addingTimeInterval(60)) == nil)
        #expect(transfers.waitEnd(at: start.addingTimeInterval(-1)) == nil)
    }

    @Test("The recipient's texts do not start a failing file again before its wait ends, and the wait grows")
    func textsStartNothing() async throws {
        let harness = try await WaitHarness.direct()
        let peer = harness.pausingPeer()
        let id = await harness.sendFile()
        let next = await harness.breakBoth(id, on: peer)
        #expect(harness.linksToPeer == 2)
        try await harness.hearText("Did you send it?")
        await harness.pass(30)
        try await harness.hearText("Still nothing")
        #expect(harness.linksToPeer == 2)
        // The scheduled attempt comes as before.
        #expect(await harness.seconds(upTo: 40) { harness.linksToPeer == 3 } != nil)
        let last = await harness.breakBoth(id, on: next)
        #expect(harness.linksToPeer == 4)
        await harness.pass(90)
        try await harness.hearText("Anything?")
        #expect(harness.linksToPeer == 4)
        last.stop()
        await harness.finish()
    }

    @Test("On a fast route each text of the recipient starts the file at once, also after failures")
    func fastRoute() async throws {
        let harness = try await WaitHarness.direct(isSlow: false)
        let peer = harness.pausingPeer()
        let id = await harness.sendFile()
        let next = await harness.breakBoth(id, on: peer)
        #expect(harness.linksToPeer == 2)
        try await harness.hearText("I'm here")
        #expect(harness.linksToPeer == 3)
        next.stop()
        await harness.finish()
    }

    @Test("The loss of our own connection during a transfer counts as no failure of the route")
    func ownConnectionLost() async throws {
        let route = try await RouteHarness.start(testConfiguration(), servers: 2)
        await route.engine.setRelayChoice(.off, previous: nil)
        #expect(await eventually { route.nodes.allSatisfy { $0.connections == 1 } })
        route.nodes[0].send(PeerFactory.relayed(try PeerFactory.announce(emitted: route.clock.now())))
        #expect(await eventually { !route.events.peers.isEmpty })
        let peer = LinkAgent(node: route.nodes[0], identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        peer.pauseAtNextPart()
        let id = UUID()
        await route.engine.send(
            id: id, to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: noise(60_000))]),
            directOnly: false, sentAt: route.clock.now(), retryUntil: route.clock.now().addingTimeInterval(24 * 3600)
        )
        #expect(await eventually { peer.isPaused })
        for _ in 0 ..< 500 where await !route.engine.core.isCarrying(id) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await route.engine.core.isCarrying(id))
        route.nodes[0].dropClient()
        for _ in 0 ..< 500 where await route.engine.core.isCarrying(id) { try await Task.sleep(for: .milliseconds(10)) }
        let message = try #require(await route.engine.core.outbound[id])
        #expect(message.directLinkAttempts > 0)
        #expect(message.failedTransfers.isEmpty)
        peer.stop()
        await route.stop()
    }

    @Test("A recipient that was away gets the file at its first text; when it then fails, a text moves a late attempt forward")
    func returningRecipient() async throws {
        let harness = try await WaitHarness.direct()
        let id = await harness.sendFile()
        // Nobody answers: the attempts are minutes apart by now.
        #expect(await harness.seconds(upTo: 900) { harness.linksToPeer == 6 } != nil)
        #expect(await harness.clock.advance(upTo: 120) { harness.events.outbound(id).filter { $0 == .retrying(.recipientUnreachable) }.count == 3 })
        let away = harness.linksToPeer
        let peer = harness.pausingPeer()
        try await harness.hearText("I'm back")
        #expect(harness.linksToPeer == away + 1)
        let next = await harness.breakBoth(id, on: peer)
        #expect(harness.linksToPeer == away + 2)
        try await harness.hearText("It stopped")
        #expect(harness.linksToPeer == away + 2)
        await harness.pass(50)
        #expect(harness.linksToPeer == away + 2)
        #expect(await harness.seconds(upTo: 15) { harness.linksToPeer == away + 3 } != nil)
        next.stop()
        await harness.finish()
    }

    @Test("On another route the file starts at once")
    func anotherRoute() async throws {
        // The announce itself starts nothing here.
        let harness = try await WaitHarness.direct { $0.maximumAnnounceRetries = 0 }
        let peer = harness.pausingPeer()
        let id = await harness.sendFile()
        let next = await harness.breakBoth(id, on: peer)
        await harness.pass(2)
        var announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        announce[1] = 3
        harness.node.send(announce)
        #expect(await harness.reaches { await $0.router.path(to: PeerFactory.destination, at: harness.clock.now())?.hops == 4 })
        #expect(harness.linksToPeer == 2)
        try await harness.hearText("I moved")
        #expect(harness.linksToPeer == 3)
        next.stop()
        await harness.finish()
    }

    @Test("A late proof of a text that was sent again takes its deposit back from the link to the relay")
    func lateProofEndsTheUpload() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false) { $0.deliveryWindow = 0 }
        // Fits one packet to the recipient, but its deposit needs a resource (more than 319 B).
        let text = String(String(repeating: "Water at the hut, 2 km. ", count: 20).prefix(240))
        let (id, sentAt) = (UUID(), harness.clock.now())
        /// Sends the text, the second time as Try again does.
        func sendText() async {
            await harness.engine.send(id: id, to: PeerFactory.destination, content: text, sentAt: sentAt)
        }
        await sendText()
        #expect(await harness.seconds { harness.events.outbound(id).contains(.relayFailed(.noRelay)) } != nil)
        #expect(harness.copies.count == 3)
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", transferLimit: 1000))
        #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        // A file on its way to the relay holds the link.
        harness.relay.pauseAtNextPart()
        let file = await harness.sendFile()
        #expect(await harness.seconds { harness.relay.isPaused } != nil)
        await sendText()
        #expect(await harness.reaches { await $0.isDepositing(id) })
        try harness.prove(try #require(harness.copies.first))
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        harness.relay.resume()
        #expect(await harness.seconds { harness.events.outbound(file).contains(where: isStored) } != nil)
        await harness.pass(5)
        #expect(harness.relay.resources.count == 1)
        #expect(harness.relay.data.isEmpty)
        await harness.finish()
    }
}
