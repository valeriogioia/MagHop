// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Hops of the contact on both servers, as the engine counts them.
private let hops = 2

private extension EngineCore {
    /// Sets what is known about the route to the peer through a server.
    func know(_ server: ServerEndpoint, sent: Double? = nil, received: Double? = nil, answer: TimeInterval? = nil) {
        let route = TransferRates.Route(server: EnginePacing.key(for: server.endpoint), hops: hops)
        let time = now()
        let day = TransferRates.day(of: time)
        if let sent { fileRoutes.rates.add(sent, .sent, to: PeerFactory.destination, on: route, day: day) }
        if let received { fileRoutes.rates.add(received, .received, to: PeerFactory.destination, on: route, day: day) }
        if let answer { addAnswer(answer, of: PeerFactory.destination, on: route, at: time) }
    }

    /// The record of the route to the peer through a server.
    func record(_ server: ServerEndpoint) -> TransferRates.Record? {
        let route = TransferRates.Route(server: EnginePacing.key(for: server.endpoint), hops: hops)
        return fileRoutes.rates.record(to: PeerFactory.destination, on: route, day: TransferRates.day(of: now()))
    }

    /// Links that failed to deliver a message.
    func failedLinks(_ id: UUID) -> Int? { outbound[id]?.directLinkAttempts }
}

/// An engine with two servers that both heard the peer. The path goes through the first.
private struct TwoServers {
    let nodes: [FakeNode]
    let servers: [ServerEndpoint]
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// What a small radio node carries.
    static let smallMTU = 1064

    /// Connects the engine and lets both servers hear the peer.
    static func start(_ change: (inout EngineConfiguration) -> Void = { _ in }) async throws -> TwoServers {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = 30
        configuration.fileRouteMinimumSize = 20_000
        configuration.fileRouteMinimumSaving = 0.05
        change(&configuration)
        var nodes: [FakeNode] = []
        var servers: [ServerEndpoint] = []
        for _ in 0 ..< 2 {
            let node = try FakeNode()
            servers.append(ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await node.start())))
            nodes.append(node)
        }
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        let events = EventLog(engine.events())
        await engine.start(servers: servers, displayName: "File routes", knownPeers: [])
        let accepted = nodes
        #expect(await eventually { accepted.allSatisfy { $0.connections == 1 } })
        let harness = TwoServers(nodes: nodes, servers: servers, engine: engine, events: events)
        let announce = PeerFactory.relayed(try PeerFactory.announce())
        for (index, node) in nodes.enumerated() {
            node.send(announce)
            #expect(await eventually { events.all.filter { if case .heard = $0 { true } else { false } }.count == index + 1 })
        }
        return harness
    }

    /// The peer behind one of the servers.
    func peer(on index: Int, mode: LinkAgent.Mode = .answer, maximumMTU: Int = LinkRequest.maximumMTU) -> LinkAgent {
        LinkAgent(node: nodes[index], identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, mode: mode, maximumMTU: maximumMTU)
    }

    /// Sends the peer a file of `size` bytes that do not compress.
    @discardableResult
    func sendFile(_ size: Int = 60_000) async -> UUID {
        let id = UUID()
        var generator = SeededGenerator(seed: UInt64(size))
        let data = Data((0 ..< size).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
        await engine.send(
            id: id, to: PeerFactory.destination, content: "", attachments: LXMFAttachmentFields(files: [.init(name: "Map.bin", data: data)]),
            directOnly: true, sentAt: Date(), retryUntil: Date().addingTimeInterval(300)
        )
        return id
    }

    /// Waits until a message is delivered.
    func delivered(_ id: UUID) async -> Bool {
        await eventually { events.outbound(id).contains(where: isDelivered) }
    }

    /// The link requests to the peer that a server got.
    func requests(on index: Int) -> Int {
        nodes[index].parsed(.linkRequest).filter { $0.packet.destinationHash == PeerFactory.destination }.count
    }

    /// Stops everything.
    func stop() async {
        await engine.stop()
        nodes.forEach { $0.stop() }
    }
}

@Suite("The fastest route for large files", .serialized)
struct FileRouteTests {
    private typealias Two = TwoServers

    @Test("Nothing measured: when the ordinary link agrees on small packets, the other server is asked before the file leaves")
    func firstFile() async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0, maximumMTU: Two.smallMTU), two.peer(on: 1)]
        #expect(await two.delivered(two.sendFile()))
        #expect(peers[0].offers.isEmpty && peers[1].resources.count == 1)
        #expect(two.requests(on: 0) == 1 && two.requests(on: 1) == 1)
        let record = try #require(await two.engine.core.record(two.servers[1]))
        #expect(record.sent != nil && record.triedOn != nil)
        #expect(await two.engine.currentPacing().transferRates.first?.sent != nil)
        // A loaded machine measures a slow route here, which the next file would rightly leave; so it
        // counts as fast, whatever this machine took.
        await two.engine.core.forgetRates()
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        // The next file goes there at once.
        #expect(await two.delivered(two.sendFile(61_000)))
        #expect(peers[1].resources.count == 2 && two.requests(on: 0) == 1 && two.requests(on: 1) == 1)
        await two.stop()
    }

    /// Why another server is not asked for a link.
    enum Reason: CaseIterable {
        /// The ordinary link agreed on the largest packets.
        case ordinaryIsLarge
        /// The contact took long to answer there: it may be a radio.
        case slowAnswer
        /// It was asked in the last days.
        case alreadyTried
        /// Large packets were lost there.
        case smallPackets
        /// A long text waits for the same link.
        case textWaits
    }

    @Test("Without a reason to expect more, no other server is asked", arguments: Reason.allCases)
    func notTried(reason: Reason) async throws {
        let two = try await TwoServers.start()
        let core = two.engine.core
        let peers = [two.peer(on: 0, maximumMTU: reason == .ordinaryIsLarge ? LinkRequest.maximumMTU : Two.smallMTU), two.peer(on: 1)]
        switch reason {
        case .ordinaryIsLarge: break
        case .slowAnswer: await core.know(two.servers[1], answer: 3)
        case .alreadyTried: await core.noteTryForTest(on: TransferRates.Route(server: EnginePacing.key(for: two.servers[1].endpoint), hops: hops))
        case .smallPackets: await core.largePacketsEndedConnection(to: EngineCore.interfaceID(two.servers[1]))
        case .textWaits:
            await two.engine.send(
                id: UUID(), to: PeerFactory.destination, content: (0 ..< 400).map { "\($0 * 7919)" }.joined(separator: " "),
                sentAt: Date(), retryUntil: Date().addingTimeInterval(300)
            )
        }
        #expect(await two.delivered(two.sendFile()))
        #expect(peers[0].resources.contains { $0.data.count > 60_000 } && two.requests(on: 1) == 0)
        await two.stop()
    }

    @Test("Measured speeds decide, but only with a clear difference", arguments: [
        (100_000, 1_000_000, 1), (100_000, 140_000, 0), (1_000_000, 100_000, 0), (100_000, 100_000, 0),
    ] as [(Double, Double, Int)])
    func measured(ordinary: Double, other: Double, expected: Int) async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0), two.peer(on: 1)]
        await two.engine.core.know(two.servers[0], sent: ordinary)
        await two.engine.core.know(two.servers[1], sent: other)
        #expect(await two.delivered(two.sendFile()))
        #expect(peers[expected].resources.count == 1 && peers[1 - expected].linkRequests == 0)
        await two.stop()
    }

    @Test("Small files and long texts stay on the ordinary route")
    func smallMessages() async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0), two.peer(on: 1)]
        await two.engine.core.know(two.servers[0], sent: 10_000, answer: 0.1)
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        #expect(await two.delivered(two.sendFile(15_000)))
        #expect(peers[0].resources.count == 1 && two.requests(on: 1) == 0)
        await two.stop()
    }

    @Test("A wrong first choice corrects itself: the next file leaves the slow route, although its link is open")
    func correctsItself() async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0, maximumMTU: Two.smallMTU), two.peer(on: 1)]
        let core = two.engine.core
        #expect(await two.delivered(two.sendFile()))
        #expect(peers[1].resources.count == 1)
        // As if that file had crawled.
        await core.forgetRates()
        await core.know(two.servers[1], sent: 5_000)
        #expect(await two.delivered(two.sendFile(61_000)))
        #expect(peers[0].resources.count == 1 && peers[1].resources.count == 1)
        #expect(await core.record(two.servers[0])?.sent != nil)
        // Both are measured now: the faster one stays.
        #expect(await two.delivered(two.sendFile(62_000)))
        #expect(peers[0].resources.count == 2 && two.requests(on: 0) == 2 && two.requests(on: 1) == 1)
        await two.stop()
    }

    @Test("A chosen route without an answer: the ordinary request follows within a second, and no attempt is lost")
    func silentRoute() async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0, maximumMTU: Two.smallMTU), two.peer(on: 1, mode: .silent)]
        let id = await two.sendFile()
        #expect(await eventually { two.requests(on: 0) == 2 })
        #expect(await two.engine.core.failedLinks(id) == 0)
        #expect(await two.delivered(id))
        let first = try #require(two.nodes[1].timedPackets(.linkRequest).first?.time)
        let second = try #require(two.nodes[0].timedPackets(.linkRequest).last?.time)
        #expect((0.9 ... 5).contains(second.timeIntervalSince(first)), "\(second.timeIntervalSince(first))")
        // The next file does not wait again.
        #expect(await two.delivered(two.sendFile(61_000)))
        #expect(two.requests(on: 1) == 1 && peers[0].resources.count == 2)
        await two.stop()
    }

    @Test("The answer of the chosen route still opens its link after the ordinary request left")
    func lateAnswer() async throws {
        let two = try await TwoServers.start()
        await two.engine.core.know(two.servers[0], sent: 10_000)
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        let id = await two.sendFile()
        #expect(await eventually { two.requests(on: 0) == 1 })
        // The ordinary route stays silent; the peer now answers the first request.
        let received = two.nodes[1].packets.compactMap { try? Packet(raw: LinkAgent.lastHop($0.raw)) }
        let request = try #require(received.first { $0.packetType == .linkRequest && $0.destinationHash == PeerFactory.destination })
        var responder = LinkResponder(identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, linkCost: 0)
        responder.receive(request).packets.forEach(two.nodes[1].send)
        let linkID = try #require(responder.sessions.keys.first)
        #expect(await eventually {
            two.nodes[1].parsed(.data).contains { $0.packet.destinationHash == linkID && $0.packet.context == LinkPacket.Context.resourceAdvertisement }
        })
        #expect(await two.engine.core.failedLinks(id) == 0)
        await two.stop()
    }

    @Test("The chosen server goes away before its link opens: the ordinary route follows at once")
    func serverGoesAway() async throws {
        let two = try await TwoServers.start { $0.fileRouteWait = 60 }
        let peers = [two.peer(on: 0), two.peer(on: 1, mode: .silent)]
        await two.engine.core.know(two.servers[0], sent: 10_000)
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        let id = await two.sendFile()
        #expect(await eventually { two.requests(on: 1) == 1 })
        #expect(two.requests(on: 0) == 0)
        two.nodes[1].stop()
        #expect(await two.delivered(id))
        #expect(peers[0].resources.count == 1)
        #expect(two.events.outbound(id).filter(isDelivered).count == 1)
        await two.stop()
    }

    @Test("The chosen server goes away during the transfer: the file starts again on the ordinary route at once")
    func serverGoesAwayDuringTransfer() async throws {
        let two = try await TwoServers.start { $0.retryInterval = 60 }
        let peers = [two.peer(on: 0), two.peer(on: 1)]
        await two.engine.core.know(two.servers[0], sent: 10_000)
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        peers[1].pauseAtNextPart()
        let id = await two.sendFile()
        #expect(await eventually { peers[1].isPaused })
        two.nodes[1].stop()
        let stopped = Date()
        #expect(await two.delivered(id))
        #expect(Date().timeIntervalSince(stopped) < 30)
        #expect(peers[0].resources.count == 1 && two.requests(on: 0) == 1)
        #expect(!two.events.outbound(id).contains { if case .retrying = $0 { true } else { false } })
        await two.stop()
    }

    @Test("The contact closes the chosen link during the transfer: the file starts again on the ordinary route, and no attempt is lost")
    func linkClosesDuringTransfer() async throws {
        let two = try await TwoServers.start { $0.retryInterval = 60 }
        let peers = [two.peer(on: 0), two.peer(on: 1)]
        await two.engine.core.know(two.servers[0], sent: 10_000)
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        peers[1].pauseAtNextPart()
        let id = await two.sendFile()
        #expect(await eventually { peers[1].isPaused })
        peers[1].closeAll()
        #expect(await eventually { two.requests(on: 0) == 1 })
        #expect(await two.engine.core.failedLinks(id) == 0)
        #expect(await two.delivered(id))
        #expect(!two.events.outbound(id).contains { if case .retrying = $0 { true } else { false } })
        // The next file does not go back to the route that failed.
        peers[1].resume()
        #expect(await two.delivered(two.sendFile(61_000)))
        #expect(two.requests(on: 1) == 1 && peers[0].resources.count == 2 && peers[1].resources.isEmpty)
        await two.stop()
    }

    @Test("A chosen route that turns out to carry only small packets gives way to a faster ordinary one, before any data left")
    func disappointingRoute() async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0), two.peer(on: 1, maximumMTU: LinkRequest.defaultMTU)]
        await two.engine.core.know(two.servers[0], sent: 220_000, answer: 0.1)
        #expect(await two.delivered(two.sendFile()))
        #expect(two.requests(on: 1) == 1 && peers[1].offers.isEmpty)
        #expect(peers[0].resources.count == 1)
        await two.stop()
    }

    @Test("A running transfer stays where it is, and the next file waits for its link")
    func runningTransfer() async throws {
        let two = try await TwoServers.start()
        let peers = [two.peer(on: 0), two.peer(on: 1)]
        peers[0].pauseAtNextPart()
        let first = await two.sendFile()
        #expect(await eventually { peers[0].isPaused })
        await two.engine.core.know(two.servers[0], sent: 1_000)
        await two.engine.core.know(two.servers[1], sent: 1_000_000)
        let second = await two.sendFile(61_000)
        try await Task.sleep(for: .milliseconds(300))
        #expect(two.requests(on: 1) == 0)
        peers[0].resume()
        #expect(await two.delivered(first))
        #expect(await two.delivered(second))
        #expect(two.requests(on: 1) == 0 && peers[0].resources.count == 2)
        await two.stop()
    }

    @Test("A file from the contact is measured too, on the server it came through")
    func receivedFile() async throws {
        let two = try await TwoServers.start()
        await two.engine.core.know(two.servers[1], answer: 0.1)
        let agent = try await InitiatorAgent(node: two.nodes[1])
        #expect(await eventually { agent.isActive })
        try await Task.sleep(for: .milliseconds(200))
        var generator = SeededGenerator(seed: 5)
        let data = Data((0 ..< 60_000).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
        let message = LXMFMessage(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery), sourceHash: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Map.bin", data: data)])
        )
        try agent.sendResource(try message.pack(signer: TestKeys.peer).bytes)
        #expect(await eventually { !two.events.received.isEmpty })
        let record = try #require(await two.engine.core.record(two.servers[1]))
        #expect(record.received != nil && record.sent == nil)
        #expect(await two.engine.core.record(two.servers[0]) == nil)
        await two.stop()
    }

    @Test("A deleted chat takes the speeds and the answer times of its contact with it")
    func forgotten() async throws {
        let two = try await TwoServers.start()
        await two.engine.core.know(two.servers[0], sent: 100_000, received: 90_000, answer: 0.1)
        let before = await two.engine.currentPacing()
        #expect(before.transferRates.count == 1 && before.answerTimes.count == 1)
        await two.engine.forgetRoutes(to: [PeerFactory.destination])
        let after = await two.engine.currentPacing()
        #expect(after.transferRates.isEmpty && after.answerTimes.isEmpty)
        // What is saved follows. The rest of the state may go on changing, for example with an announce.
        var isSaved = false
        for _ in 0 ..< 1000 where !isSaved {
            let current = await two.engine.currentPacing()
            isSaved = two.events.all.compactMap { if case .pacing(let pacing) = $0 { pacing } else { nil } }.last == current
            if !isSaved { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(isSaved)
        await two.stop()
    }
}

private extension EngineCore {
    /// Marks a route to the peer as tried today.
    func noteTryForTest(on route: TransferRates.Route) {
        fileRoutes.rates.noteTry(to: PeerFactory.destination, on: route, day: TransferRates.day(of: now()))
    }

    /// Forgets the speeds of the files to the peer, but not its answers.
    func forgetRates() {
        fileRoutes.rates.forget(PeerFactory.destination)
    }
}
