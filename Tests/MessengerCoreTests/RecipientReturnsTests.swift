// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The path requests for the peer that a node received.
private func pathRequestsForPeer(_ node: FakeNode) -> Int {
    node.parsed(.data).filter { PathRequest(data: $0.packet.data)?.destinationHash == PeerFactory.destination }.count
}

extension ManualClock {
    /// Waits until `engine` ticked at the present time and every link request it started has reached
    /// one of `nodes`, so that a count of link requests does not depend on the machine.
    ///
    /// A request leaves in a task of its own, after the search for its key: a clock that moves on
    /// meanwhile makes the request, and all later ones, late.
    func settle(_ engine: LXMFMessengerEngine, nodes: [FakeNode]) async {
        let time = now()
        let core = engine.core
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            let ticked = await (core.suspension.lastTick ?? .distantPast) >= time
            let opened = await core.openingLinks.isEmpty
            let pending = await Set(core.links.filter { $0.value.initiator.state == .pending }.keys)
            let seen = Set(nodes.flatMap { $0.parsed(.linkRequest) }.map { LinkRequest.linkID(of: $0.packet) })
            if ticked, opened, pending.isSubset(of: seen) { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

extension WaitHarness {
    /// Sends an announce of the recipient, made `age` seconds ago, and waits until the engine took it.
    func announcePeer(age: TimeInterval = 0) async throws {
        let raw = PeerFactory.relayed(try PeerFactory.announce(emitted: clock.now().addingTimeInterval(-age)))
        let heard = events.all.count
        node.send(raw)
        #expect(await eventually { events.all.dropFirst(heard).contains { if case .heard = $0 { true } else { false } } })
    }

    /// Moves the clock by `seconds` in steps of 1 s, and lets the engine finish what each step
    /// started (see `ManualClock.settle`).
    func pass(_ seconds: Int) async {
        for _ in 0 ..< seconds {
            await clock.step()
            await clock.settle(engine, nodes: [node])
        }
    }

    /// Counts the copies once those of the last step of the clock have arrived.
    func settledCopies() async -> Int {
        try? await Task.sleep(for: .milliseconds(300))
        return copies.count
    }

    /// Sends a message and waits until its first copy left.
    func sendFirstCopy() async -> UUID {
        let before = copies.count
        let id = await send()
        #expect(await eventually { events.outbound(id).contains(where: isSent) && copies.count == before + 1 })
        return id
    }

    /// Stops the engine and starts it again on the same node `seconds` later.
    func restart(after seconds: TimeInterval) async {
        let connections = node.connections
        await engine.stop()
        clock.advance(by: seconds)
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Wait", knownPeers: [])
        #expect(await eventually { node.connections == connections + 1 })
    }
}

/// What a waiting message does when its recipient comes back.
@Suite("The recipient returns", .serialized)
struct RecipientReturnsTests {
    @Test("A new announce sends a text again at once when its copy had 5 s for an answer")
    func newAnnounceSendsAgain() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        let id = await harness.sendFirstCopy()
        await harness.pass(6)
        try await harness.announcePeer()
        #expect(await eventually { harness.copies.count == 2 })
        try harness.prove(harness.copies[1])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(pathRequestsForPeer(harness.node) == 0)
        await harness.finish()
    }

    @Test("Sooner than that, the copy keeps its 5 s, or twice the time earlier answers took", arguments: [false, true])
    func copyKeepsItsTime(measured: Bool) async throws {
        let harness = try await WaitHarness.start()
        if measured {
            for _ in 0 ..< 2 { _ = try await harness.sendAnswered(after: 0.2) }
        }
        let first = harness.copies.count
        let id = await harness.sendFirstCopy()
        await harness.pass(1)
        try await harness.announcePeer()
        if !measured {
            await harness.pass(3)
            #expect(harness.copies.count == first + 1)
            await harness.pass(1)
        }
        #expect(await eventually { harness.copies.count == first + 2 })
        // The proof of the first copy was only late: delivered once, and nothing more goes out.
        try harness.prove(harness.copies[first])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.pass(35)
        #expect(harness.copies.count == first + 2)
        await harness.finish()
    }

    @Test("A proof before that time costs no second copy")
    func proofInTime() async throws {
        let harness = try await WaitHarness.start()
        let id = await harness.sendFirstCopy()
        await harness.pass(1)
        try await harness.announcePeer()
        try harness.prove(harness.copies[0])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.pass(10)
        #expect(harness.copies.count == 1)
        await harness.finish()
    }

    @Test("The known announce and older ones, again and again, send nothing")
    func replayedAnnounces() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        await harness.pass(1)
        let known = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        let older = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now().addingTimeInterval(-100)))
        harness.node.send(known)
        #expect(await eventually { harness.events.peers.count == 2 })
        _ = await harness.sendFirstCopy()
        for _ in 0 ..< 20 {
            harness.node.send(known)
            harness.node.send(older)
            await harness.pass(1)
        }
        #expect(harness.copies.count == 1)
        await harness.finish()
    }

    @Test("Announces without end: one copy each at most, five in ten minutes", arguments: [true, false])
    func announcesWithoutEnd(withRelay: Bool) async throws {
        let harness = try await WaitHarness.start(hearsRelay: withRelay)
        _ = await harness.sendFirstCopy()
        for number in 1 ... 40 {
            await harness.pass(6)
            let before = harness.copies.count
            try await harness.announcePeer()
            await harness.pass(1)
            #expect(harness.copies.count <= before + 1, "announce \(number)")
        }
        // 280 s: three ordinary copies and five; without a relay the text starts over once or twice.
        #expect(harness.copies.count <= (withRelay ? 8 : 14), "\(harness.copies.count)")
        #expect(harness.copies.count >= 6, "\(harness.copies.count)")
        await harness.finish()
    }

    @Test("With its three copies used up, a text without a relay goes once more on a new announce")
    func copiesUsedUp() async throws {
        let harness = try await WaitHarness.start()
        await harness.engine.setRelayChoice(.off, previous: nil)
        let id = await harness.sendFirstCopy()
        #expect(await harness.seconds { harness.copies.count == 3 } != nil)
        await harness.pass(10)
        try await harness.announcePeer()
        #expect(await eventually { harness.copies.count == 4 })
        await harness.pass(15)
        #expect(harness.copies.count == 4)
        try harness.prove(harness.copies[3])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.finish()
    }

    @Test("Also while a relay that does not answer should take it")
    func copiesUsedUpAtTheRelay() async throws {
        let harness = try await WaitHarness.start(relayMode: .silent) { $0.relayDelay = 3600 }
        let id = await harness.sendFirstCopy()
        #expect(await harness.seconds { harness.events.outbound(id).contains(.sendingToRelay(node: WaitHarness.north)) } != nil)
        #expect(harness.copies.count == 3)
        try await harness.announcePeer()
        #expect(await eventually { harness.copies.count == 4 })
        try harness.prove(harness.copies[3])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.finish()
    }

    @Test("A text a relay holds already goes to the recipient too, once its copy had 5 s for an answer")
    func storedText() async throws {
        let harness = try await WaitHarness.start()
        let id = await harness.sendFirstCopy()
        #expect(await harness.seconds { harness.events.outbound(id).contains(where: isStored) } != nil)
        try await harness.announcePeer()
        let taken = try #require(await harness.seconds(upTo: 10) { harness.copies.count == 2 })
        #expect(taken <= 3, "\(taken)")
        try harness.prove(harness.copies[1])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(harness.deposits == 1)
        await harness.finish()
    }

    @Test("A link request without an answer is replaced on a new announce")
    func linkRequest() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        let id = await harness.send(textOverALink)
        #expect(await eventually { harness.linksToPeer == 1 })
        await harness.pass(6)
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        try await harness.announcePeer()
        #expect(await eventually { harness.linksToPeer == 2 })
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(peer.resources.count == 1)
        peer.stop()
        await harness.finish()
    }

    // MARK: Servers

    @Test("When another server heard the recipient too, the second copy goes through it after 5 s")
    func otherServer() async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 30
        configuration.relayDelay = EngineConfiguration().relayDelay
        let harness = try await RouteHarness.start(configuration, servers: 2)
        let announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        for node in harness.nodes { node.send(announce) }
        let nodes = harness.nodes
        #expect(await eventually {
            harness.events.all.filter { if case .heard = $0 { true } else { false } }.count == 2
        })
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: "Hi", sentAt: harness.clock.now(), retryUntil: nil)
        #expect(await eventually { nodes.map { messagesToPeer($0).count }.reduce(0, +) == 1 })
        let used = try #require(nodes.firstIndex { !messagesToPeer($0).isEmpty })
        for _ in 0 ..< 3 { await harness.clock.step() }
        #expect(messagesToPeer(nodes[1 - used]).isEmpty)
        #expect(await harness.clock.advance(upTo: 4) { messagesToPeer(nodes[1 - used]).count == 1 })
        #expect(messagesToPeer(nodes[used]).count == 1)
        await harness.clock.pass(20)
        #expect(nodes.map { messagesToPeer($0).count }.reduce(0, +) == 2, "the third keeps its 30 s")
        await harness.stop()
    }

    // MARK: Inbox check

    @Test(
        "An inbox check asked for too soon after the last one runs when the time is over, once: 60 s, or 15 s after an absence",
        arguments: [(away: 4.0, wait: 55, after: 50), (away: 9.0, wait: 6, after: 3), (away: 20.0, wait: 1, after: 0)]
    )
    func postponedInboxCheck(away: TimeInterval, wait: Int, after: Int) async throws {
        let harness = try await WaitHarness.start()
        /// The inbox checks that started.
        let started: @Sendable () -> Int = { harness.events.inboxSync.filter { $0 == .checking }.count }
        #expect(await eventually { started() == 1 })
        // The fake relay has no inbox: the check ends here as one that found nothing.
        await harness.engine.core.finishInboxSync()
        await harness.restart(after: away)
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        await harness.pass(after)
        #expect(started() == 1 || after == 0)
        #expect(await harness.seconds(upTo: TimeInterval(wait - after + 2)) { started() == 2 } != nil)
        await harness.engine.core.finishInboxSync()
        await harness.pass(50)
        #expect(started() == 2)
        await harness.finish()
    }

    @Test("A check asked for while one runs is that one")
    func checkAskedMeanwhile() async throws {
        let harness = try await WaitHarness.start(relayMode: .silent)
        let core = harness.engine.core
        var asked = false
        for _ in 0 ..< 2000 where !asked {
            asked = await core.askForCheckDuringCheck()
            if !asked { await harness.clock.step(by: 0.01) }
        }
        #expect(asked)
        await core.finishInboxSync()
        #expect(await core.syncWanted == false)
        await harness.finish()
    }

    @Test("A clock set back does not hold back the inbox checks")
    func clockSetBack() async throws {
        let harness = try await WaitHarness.start()
        // Later than the connect, after which a check may come sooner.
        await harness.pass(40)
        #expect(await harness.engine.core.holdsBackCheck(startedIn: 3600) == false)
        #expect(await harness.engine.core.holdsBackCheck(startedIn: -30))
        #expect(await harness.engine.core.holdsBackCheck(startedIn: -61) == false)
        await harness.finish()
    }

    @Test("The path request of the inbox check leaves at once after a connect, also when others booked their slots first")
    func urgentPathRequest() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false) {
            $0.pathRequestConnectDelay = 3
            $0.pathRequestSpacing = 0.5
        }
        let waits = await harness.engine.core.bookSlots(urgent: [false, false, true, true, false])
        #expect(waits[0] >= 3 && waits[1] == waits[0] + 0.5)
        #expect(waits[2] == 0 && waits[3] == 0.5)
        #expect(waits[4] == waits[1] + 0.5)
        await harness.finish()
    }

    // MARK: After a relaunch

    /// Restarts the engine 10 s after an attempt for a message that is then handed back, as the
    /// app does after a relaunch.
    private func relaunched(_ text: String) async throws -> (harness: WaitHarness, id: UUID, known: Data) {
        let harness = try await WaitHarness.start(hearsRelay: false)
        await harness.pass(1)
        let known = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        harness.node.send(known)
        #expect(await eventually { harness.events.peers.count == 2 })
        let attempt = harness.clock.now()
        await harness.restart(after: 10)
        let id = UUID()
        await harness.engine.resume(
            id: id, to: PeerFactory.destination, content: text, sentAt: attempt, retryUntil: nil, lastAttemptAt: attempt
        )
        return (harness, id, known)
    }

    @Test("A long message interrupted by the end of the app goes on as soon as the server knows the recipient")
    func interruptedTransfer() async throws {
        let (harness, id, known) = try await relaunched(textOverALink)
        #expect(await eventually { pathRequestsForPeer(harness.node) == 1 })
        #expect(harness.linksToPeer == 0)
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        harness.node.send(known)
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(harness.linksToPeer == 1)
        peer.stop()
        await harness.finish()
    }

    @Test("Without an answer it keeps its delay, and a short text asks for nothing")
    func interruptedWithoutRoute() async throws {
        let (harness, _, _) = try await relaunched(textOverALink)
        let taken = try #require(await harness.seconds(upTo: 60) { harness.linksToPeer == 1 })
        #expect(taken >= 48, "\(taken)")
        await harness.finish()
        let (other, _, _) = try await relaunched("Hi")
        await other.pass(10)
        #expect(pathRequestsForPeer(other.node) == 0)
        #expect(other.copies.isEmpty)
        await other.finish()
    }
}

private extension EngineCore {
    /// Asks for an automatic inbox check when one runs; returns whether one did.
    func askForCheckDuringCheck() -> Bool {
        guard inboxSync != nil else { return false }
        requestInboxSync(userInitiated: false)
        return syncWanted
    }

    /// Books path request slots on the first connection; returns the wait for each.
    func bookSlots(urgent: [Bool]) -> [TimeInterval] {
        guard let (id, connection) = connections.first else { return urgent.map { _ in -1 } }
        return urgent.map { takePathRequestSlot(on: id, connection: connection, at: connection.connectedAt, isUrgent: $0) }
    }

    /// Whether an automatic check that started `offset` seconds from now holds back the next one.
    func holdsBackCheck(startedIn offset: TimeInterval) -> Bool {
        lastAutomaticSync = now().addingTimeInterval(offset)
        return isWithinAutomaticSyncInterval(at: now())
    }
}
