// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

private extension EngineCore {
    /// Takes the network away, as airplane mode does, or brings it back. The system reports nothing
    /// about the open connections: they still take what is written to them.
    ///
    /// - Parameter staying: An address that the connections use and that stays, as a VPN's does.
    /// - Parameter isLocalNetwork: Whether that address is one of a Wi-Fi or Ethernet.
    func setNetwork(_ isThere: Bool, staying: String? = nil, isLocalNetwork: Bool = false) {
        if let staying {
            for id in connections.keys { connections[id]?.localAddress = staying }
            deviceAddresses = { ["127.0.0.1", staying] }
            localNetworkAddresses = { isLocalNetwork ? [staying] : [] }
        } else {
            let addresses: Set<String> = isThere ? ["127.0.0.1", "192.168.1.20"] : ["::1"]
            deviceAddresses = { addresses }
        }
        networkPathChanged(signature: isThere ? "satisfied|wifi:en0" : "unsatisfied")
    }

    /// Whether the app is told that a message waits for a connection.
    func waitsForConnection(_ id: UUID) -> Bool {
        outbound[id].map { attemptState(of: $0) == .waitingForConnection } ?? false
    }

    /// Queues an announce on connections that carry nothing. Returns whether it is booked there.
    func announceWhileHeld() -> Bool {
        _ = announceNow()
        return !announceBookings.isEmpty
    }

    /// The tasks that write the packets of the connections.
    var writers: [Task<Void, Never>] {
        connections.values.map(\.sender)
    }

    /// Whether a message waits in the queue.
    func isQueued(_ id: UUID) -> Bool {
        outbound[id]?.phase == .queued
    }
}

/// What the owner sends.
private enum Kind: String, CaseIterable, Sendable {
    /// One packet on its own.
    case text
    /// One packet on a link that is open already.
    case onOpenLink
    /// A resource, as photos, videos, voice notes and files are.
    case file
}

/// Bytes that do not compress.
private func noise(_ count: Int) -> Data {
    var generator = SeededGenerator(seed: 7)
    return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
}

/// An engine connected to a node with a contact behind it.
private struct NoNetworkHarness {
    let node: FakeNode
    let peer: LinkAgent
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Connects the engine, with a network, and lets it hear the contact. It reconnects by itself
    /// only after a minute, so that nothing but the return of the network connects it again.
    static func start() async throws -> NoNetworkHarness {
        var configuration = testConfiguration()
        configuration.lostAddressGrace = 1.5
        configuration.reconnectInitialDelay = 60
        configuration.reconnectMaximumDelay = 60
        configuration.reconnectMinimumGap = 0
        configuration.proofTimeout = 60
        configuration.linkEstablishmentTimeout = 30
        let node = try FakeNode()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await node.start()))
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Airplane", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 && node.connections == 1 })
        await engine.core.setNetwork(true)
        let peer = LinkAgent(node: node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty && node.parsed(.announce).count == 1 })
        return NoNetworkHarness(node: node, peer: peer, engine: engine, events: events)
    }

    /// Waits until the node has read everything the engine had to send. Without that, a packet that was
    /// already on its way when a test takes the network away would arrive later, and look as if it had
    /// been sent without a network.
    func settle(sourceLocation: SourceLocation = #_sourceLocation) async {
        // The path request for the inbox leaves only once its stamp is found.
        #expect(await engine.core.becomesIdle(), sourceLocation: sourceLocation)
        let last = await engine.core.sendLast()
        #expect(await eventually { node.packets.contains { $0.raw == last } }, "the last packet arrives", sourceLocation: sourceLocation)
    }

    /// Sends a message of `kind`.
    func send(_ kind: Kind) async -> UUID {
        let id = UUID()
        let until = Date().addingTimeInterval(3600)
        switch kind {
        case .text:
            await engine.send(id: id, to: PeerFactory.destination, content: "Short", sentAt: Date(), retryUntil: until)
        case .onOpenLink:
            let text = String(repeating: "Too long for one packet. ", count: 14)
            await engine.send(id: id, to: PeerFactory.destination, content: text, sentAt: Date(), retryUntil: until)
        case .file:
            let file = LXMFAttachmentFields(files: [.init(name: "Map.bin", data: noise(30000))])
            await engine.send(
                id: id, to: PeerFactory.destination, content: "", attachments: file, directOnly: true, sentAt: Date(), retryUntil: until
            )
        }
        return id
    }

    /// Whether a message was reported as sent, and how often.
    func sentCount(_ id: UUID) -> Int {
        events.outbound(id).filter { if case .sent = $0 { true } else { false } }.count
    }

    /// Stops everything.
    func finish() async {
        await engine.stop()
        peer.stop()
        node.stop()
    }
}

@Suite("Without a network nothing counts as sent", .serialized)
struct NoNetworkTests {
    /// Starts a harness, with a link to the contact open when `kind` uses one.
    private func start(_ kind: Kind) async throws -> NoNetworkHarness {
        let harness = try await NoNetworkHarness.start()
        if kind == .onOpenLink {
            let first = await harness.send(.onOpenLink)
            #expect(await eventually { harness.events.outbound(first).contains(where: isDelivered) })
            #expect(harness.sentCount(first) == 1)
        }
        await harness.settle()
        return harness
    }

    /// Expects that a message arrives, and that it is sent once.
    private func expectOneArrival(_ id: UUID, _ kind: Kind, in harness: NoNetworkHarness, before: Int) async throws {
        #expect(await eventually(timeout: 30) { harness.sentCount(id) == 1 })
        if kind == .text {
            #expect(await eventually { messagesToPeer(harness.node).count == before + 1 })
        } else {
            #expect(await eventually(timeout: 30) { harness.events.outbound(id).contains(where: isDelivered) })
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.sentCount(id) == 1)
        if kind == .text { #expect(messagesToPeer(harness.node).count == before + 1) }
        if kind == .file { #expect(harness.peer.resources.count == 1) }
    }

    @Test("A message written in airplane mode is queued, nothing leaves, and it goes once when the network is back",
          arguments: Kind.allCases, [false, true])
    private func airplaneMode(kind: Kind, keepsAddress: Bool) async throws {
        let harness = try await start(kind)
        let core = harness.engine.core
        await core.setNetwork(false, staying: keepsAddress ? "10.8.0.2" : nil)
        let before = harness.node.packets.count
        let texts = messagesToPeer(harness.node).count
        let early = await harness.send(kind)
        #expect(await core.waitsForConnection(early))
        #expect(await eventually(timeout: 10) { harness.events.connection.last != .connected })
        await harness.engine.announce()
        let late = await harness.send(.text)
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.node.packets.count == before, "nothing was written")
        for id in [early, late] {
            #expect(harness.sentCount(id) == 0, "\(harness.events.outbound(id))")
            #expect(await core.isQueued(id))
        }
        #expect(harness.node.connections == 1)
        await core.setNetwork(true)
        #expect(await eventually { harness.node.connections == 2 })
        let expected = kind == .text ? 2 : 1
        #expect(await eventually(timeout: 30) { harness.sentCount(late) == 1 && messagesToPeer(harness.node).count == texts + expected })
        try await expectOneArrival(early, kind, in: harness, before: texts + expected - 1)
        await harness.finish()
    }

    @Test("When the network is back within the grace the connection stays, and the message goes once", arguments: Kind.allCases)
    private func flicker(kind: Kind) async throws {
        let harness = try await start(kind)
        await harness.engine.core.setNetwork(false)
        let before = harness.node.packets.count
        let texts = messagesToPeer(harness.node).count
        let id = await harness.send(kind)
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.sentCount(id) == 0)
        #expect(harness.node.packets.count == before)
        await harness.engine.core.setNetwork(true)
        try await expectOneArrival(id, kind, in: harness, before: texts)
        #expect(harness.node.connections == 1)
        await harness.finish()
    }

    @Test("A server on this device stays connected without a network")
    func loopback() async throws {
        let harness = try await start(.text)
        let core = harness.engine.core
        await core.networkPathChanged(signature: "unsatisfied")
        let id = await harness.send(.text)
        #expect(await eventually { harness.sentCount(id) == 1 })
        try await Task.sleep(for: .seconds(2))
        #expect(harness.node.connections == 1)
        #expect(harness.events.connection.last == .connected)
        await harness.finish()
    }

    @Test("A connection through a Wi-Fi that keeps its address stays without the internet, and carries messages")
    func localWiFi() async throws {
        let harness = try await start(.text)
        let core = harness.engine.core
        await core.setNetwork(false, staying: "192.168.4.2", isLocalNetwork: true)
        let id = await harness.send(.text)
        #expect(await eventually { harness.sentCount(id) == 1 && messagesToPeer(harness.node).count == 1 })
        try await Task.sleep(for: .seconds(2.5))
        #expect(harness.node.connections == 1)
        #expect(harness.events.connection.last == .connected)
        await harness.finish()
    }

    @Test("Only Wi-Fi, Ethernet, their bridges and the hotspot are local networks")
    func localNetworkNames() {
        #expect(["en0", "en7", "bridge100", "ap1"].allSatisfy(NetworkPathSignature.isLocalNetwork))
        #expect(!["utun3", "ipsec0", "pdp_ip0", "lo0", "awdl0", "llw0"].contains(where: NetworkPathSignature.isLocalNetwork))
    }

    @Test("An announce held when the connection is closed counts as not sent, and its writer ends")
    func heldAnnounce() async throws {
        let harness = try await start(.text)
        let core = harness.engine.core
        for _ in 0 ..< 200 where await !core.announceBookings.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        // The node is there after the first announce: without a sign of that, the loss of the connection
        // would give that one back too.
        try await Task.sleep(for: .seconds(EngineCore.announceProofDelay))
        harness.node.sendKeepalive()
        try await Task.sleep(for: .milliseconds(200))
        let before = await harness.engine.currentPacing()
        let writers = await core.writers
        #expect(writers.count == 1)
        await core.setNetwork(false)
        #expect(await core.announceWhileHeld())
        #expect(await eventually(timeout: 10) { harness.events.connection.last != .connected })
        for writer in writers { await writer.value }
        let after = await harness.engine.currentPacing()
        #expect(await core.announceBookings.isEmpty)
        #expect(after.announces == before.announces)
        #expect(after.announceRates == before.announceRates)
        #expect(harness.node.parsed(.announce).count == 1)
        await core.setNetwork(true)
        #expect(await eventually { harness.node.parsed(.announce).count == 2 })
        await harness.finish()
    }

    @Test("A file halfway goes on over the same link when the network is back in time, and starts again when it is not",
          arguments: [true, false])
    func fileHalfway(isBackInTime: Bool) async throws {
        let harness = try await start(.file)
        harness.peer.pauseAtNextPart()
        let id = await harness.send(.file)
        #expect(await eventually { harness.peer.isPaused })
        await harness.engine.core.setNetwork(false)
        try await Task.sleep(for: .milliseconds(200))
        let before = harness.node.packets.count
        harness.peer.resume()
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.node.packets.count == before)
        #expect(harness.sentCount(id) == 0)
        if !isBackInTime {
            #expect(await eventually(timeout: 10) { harness.events.connection.last != .connected })
            #expect(harness.sentCount(id) == 0)
        }
        await harness.engine.core.setNetwork(true)
        #expect(await eventually(timeout: 30) { harness.events.outbound(id).contains(where: isDelivered) })
        #expect(harness.sentCount(id) == 1)
        #expect(harness.peer.resources.count == 1)
        #expect(harness.node.connections == (isBackInTime ? 1 : 2))
        #expect(harness.peer.linkRequests == (isBackInTime ? 1 : 2))
        await harness.finish()
    }

    @Test("A message that was sent before the network went, without a proof, goes again on the next connection")
    func sentJustBefore() async throws {
        let harness = try await start(.text)
        let id = await harness.send(.text)
        #expect(await eventually { harness.sentCount(id) == 1 && messagesToPeer(harness.node).count == 1 })
        await harness.engine.core.setNetwork(false)
        #expect(await eventually(timeout: 10) { harness.events.connection.last != .connected })
        await harness.engine.core.setNetwork(true)
        #expect(await eventually { messagesToPeer(harness.node).count == 2 })
        #expect(harness.sentCount(id) == 1)
        await harness.finish()
    }

    @Test("Opened without a network: the message is queued until there is one")
    func openedWithoutNetwork() async throws {
        let first = try FakeNode()
        let port = try await first.start()
        first.stop()
        var configuration = testConfiguration()
        configuration.reconnectMinimumGap = 0
        configuration.proofTimeout = 60
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        let events = EventLog(engine.events())
        await engine.start(
            servers: [ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))],
            displayName: "Airplane", knownPeers: [try PeerFactory.announce()]
        )
        let id = UUID()
        await engine.resume(
            id: id, to: PeerFactory.destination, content: "Short", sentAt: Date(), retryUntil: Date().addingTimeInterval(3600), lastAttemptAt: nil
        )
        try await Task.sleep(for: .seconds(1))
        #expect(await engine.core.isQueued(id))
        #expect(!events.outbound(id).contains { if case .sent = $0 { true } else { false } })
        let node = try FakeNode(port: port)
        _ = try await node.start()
        #expect(await eventually(timeout: 20) { messagesToPeer(node).count == 1 })
        await engine.stop()
        node.stop()
    }

    @Test("Packets of a queue on hold leave in order once it is released, and at once when it is finished")
    func queueOnHold() async {
        let queue = SendQueue()
        queue.hold(true)
        for byte in 1 ... 3 { queue.add(OutgoingPacket(raw: Data([UInt8(byte)]), purpose: .announce)) }
        let reader = Task { await queue.nextBatch()?.map(\.raw) }
        try? await Task.sleep(for: .milliseconds(100))
        queue.add(OutgoingPacket(raw: Data([4]), purpose: .announce))
        queue.hold(false)
        #expect(await reader.value == [Data([1]), Data([2]), Data([3]), Data([4])])
        queue.hold(true)
        queue.add(OutgoingPacket(raw: Data([5]), purpose: .announce))
        queue.finish()
        #expect(await queue.nextBatch()?.map(\.raw) == [Data([5])])
        #expect(await queue.nextBatch() == nil)
    }
}
