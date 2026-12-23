// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

private extension WaitHarness {
    /// Starts with a recipient that answered one text after `answer` seconds.
    static func measured(
        _ answer: TimeInterval = 0.1, relays: Bool = false, _ change: (inout EngineConfiguration) -> Void = { _ in }
    ) async throws -> WaitHarness {
        let harness = try await WaitHarness.start(hearsRelay: relays, change)
        if !relays { await harness.engine.setRelayChoice(.off, previous: nil) }
        _ = try await harness.sendAnswered(after: answer)
        return harness
    }

    /// Starts with a recipient that answered after `answer` seconds, if at all, on a route of 2 hops,
    /// and is then heard on one of `hops`, with the app's repeats on such routes.
    static func moved(answer: TimeInterval?, to hops: Int, relays: Bool = false) async throws -> WaitHarness {
        let harness = try await WaitHarness.start(hearsRelay: relays) {
            $0.carefulRepeatInterval = EngineConfiguration().carefulRepeatInterval
        }
        if !relays { await harness.engine.setRelayChoice(.off, previous: nil) }
        if let answer {
            // The answer to the first copy, as on a route that takes this long.
            let id = await harness.sendFirstCopy()
            await harness.clock.step(by: answer)
            try harness.prove(harness.copies[0])
            #expect(await eventually { harness.isDone(id) })
        }
        await harness.pass(1)
        var announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        announce[1] = UInt8(hops - 1)
        let heard = harness.events.peers.count
        harness.node.send(announce)
        #expect(await eventually { harness.events.peers.count > heard })
        return harness
    }

    /// Whether the latest status of a message is `.delivered`.
    func isDone(_ id: UUID) -> Bool {
        events.outbound(id).last.map(isDelivered) == true
    }
}

private extension EngineCore {
    /// Registers a text without an answer, sent `age` seconds ago.
    func waitingText(to destination: Data, age: TimeInterval) -> UUID {
        let id = UUID()
        let since = now().addingTimeInterval(-age)
        directAttempts.repeats[id] = RepeatedText(
            message: LXMFMessage(destinationHash: destination, sourceHash: ownDestination, timestamp: 0, content: "Hi"),
            destination: destination, stamp: nil, stampCost: nil, since: since, sentAt: since, newRouteAt: since
        )
        return id
    }
}

/// The repeats of a text to a contact that is away.
@Suite("Repeated texts", .serialized)
struct RepeatedTextsTests {
    @Test("A text without an answer goes again every 2 s, and is delivered once")
    func repeatsUntilAnswered() async throws {
        let harness = try await WaitHarness.measured()
        let id = await harness.sendFirstCopy()
        await harness.pass(20)
        #expect((10 ... 13).contains(harness.copies.count), "\(harness.copies.count - 1)")
        try harness.prove(try #require(harness.copies.last))
        #expect(await eventually { harness.isDone(id) })
        let sent = harness.copies.count
        await harness.pass(40)
        #expect(harness.copies.count == sent)
        #expect(harness.events.outbound(id).filter(isDelivered).count == 1)
        await harness.finish()
    }

    @Test("A contact that never answers, as one that blocks us: at most 120 copies in 5 minutes, then only the ordinary ones")
    func neverAnswers() async throws {
        let harness = try await WaitHarness.measured()
        _ = await harness.sendFirstCopy()
        await harness.pass(58)
        let first = harness.copies.count - 1
        #expect((27 ... 33).contains(first), "\(first)")
        await harness.pass(244)
        let all = harness.copies.count - 1
        #expect((85 ... 120).contains(all), "\(all)")
        await harness.pass(120)
        #expect(harness.copies.count - 1 <= all + 6, "\(harness.copies.count - 1 - all)")
        await harness.finish()
    }

    @Test("With a relay it is stored as soon as before, the repeats end after 60 s, and a direct proof makes it Delivered")
    func besideTheRelay() async throws {
        let harness = try await WaitHarness.measured(relays: true)
        let id = await harness.sendFirstCopy()
        let taken = try #require(await harness.seconds { harness.events.outbound(id).contains(where: isStored) })
        #expect((10 ... 13).contains(taken), "\(taken)")
        let atRelay = await harness.settledCopies()
        await harness.pass(30)
        #expect(harness.copies.count >= atRelay + 12, "\(harness.copies.count - atRelay)")
        await harness.pass(25)
        let all = await harness.settledCopies()
        await harness.pass(60)
        #expect(harness.copies.count <= all + 1, "only the last ordinary copy is left")
        #expect(harness.deposits == 1)
        try harness.prove(harness.copies[all - 1])
        #expect(await eventually { harness.isDone(id) })
        await harness.finish()
    }

    @Test("No repeats without a measured answer or on a slow route, and fewer on one in between")
    func slowRoutes() async throws {
        let unknown = try await WaitHarness.start(hearsRelay: false)
        _ = await unknown.sendFirstCopy()
        await unknown.pass(27)
        #expect(unknown.copies.count == 1)
        await unknown.finish()
        let slow = try await WaitHarness.measured(3)
        _ = await slow.sendFirstCopy()
        await slow.pass(27)
        #expect(slow.copies.count == 2)
        await slow.finish()
        let between = try await WaitHarness.measured(0.8)
        _ = await between.sendFirstCopy()
        await between.pass(27)
        #expect(between.copies.count == 2 + 3, "every 8 s")
        await between.finish()
    }

    // MARK: Routes without an answer yet

    @Test("After a change of the route, a contact that answered fast before gets a copy every 3 s", arguments: [1, 3])
    func movedContact(hops: Int) async throws {
        let harness = try await WaitHarness.moved(answer: 0.1, to: hops)
        let before = harness.copies.count
        let id = await harness.sendFirstCopy()
        await harness.pass(20)
        let copies = await harness.settledCopies() - before
        #expect((6 ... 8).contains(copies), "\(copies)")
        try harness.prove(try #require(harness.copies.last))
        #expect(await eventually { harness.isDone(id) })
        #expect(harness.events.outbound(id).filter(isDelivered).count == 1)
        await harness.finish()
    }

    @Test("Once a relay has the text, a new route gets few more copies")
    func movedContactWithRelay() async throws {
        let harness = try await WaitHarness.moved(answer: 0.1, to: 3, relays: true)
        let id = await harness.sendFirstCopy()
        #expect(await harness.seconds { harness.events.outbound(id).contains(where: isStored) } != nil)
        let stored = await harness.settledCopies()
        await harness.pass(100)
        let more = await harness.settledCopies() - stored
        // One or two repeats and the ordinary copies at 30 and 60 s.
        #expect(more <= 5, "\(more)")
        await harness.finish()
    }

    @Test("A contact that never answered, or only much nearer, gets a careful series", arguments: [(nil, 2), (0.1, 6)])
    func carefulSeries(answer: TimeInterval?, hops: Int) async throws {
        let harness = try await WaitHarness.moved(answer: answer, to: hops)
        let before = harness.copies.count
        _ = await harness.sendFirstCopy()
        await harness.pass(27)
        let first = await harness.settledCopies() - before
        #expect((4 ... 5).contains(first), "after 2, 4, 8 and 16 s: \(first)")
        await harness.pass(275)
        let all = await harness.settledCopies() - before
        #expect(all <= 11, "with the three ordinary ones: \(all)")
        await harness.finish()
    }

    @Test("A contact that only ever answered slowly gets no repeats on a new route")
    func slowContactMoves() async throws {
        let harness = try await WaitHarness.moved(answer: 3, to: 3)
        let before = harness.copies.count
        _ = await harness.sendFirstCopy()
        await harness.pass(27)
        #expect(await harness.settledCopies() == before + 1)
        await harness.finish()
    }

    @Test("A slow answer on the new route ends the frequent repeats, also when later copies had left")
    func newRouteIsSlow() async throws {
        let harness = try await WaitHarness.moved(answer: 0.1, to: 3)
        let before = harness.copies.count
        let first = await harness.sendFirstCopy()
        await harness.pass(7)
        #expect(await harness.settledCopies() >= before + 3)
        try harness.prove(harness.copies[before])
        #expect(await eventually { harness.isDone(first) })
        let answered = await harness.settledCopies()
        _ = await harness.sendFirstCopy()
        await harness.pass(27)
        #expect(await harness.settledCopies() == answered + 1)
        await harness.finish()
    }

    @Test("A fast answer counts for a new route for 7 days", arguments: [1, 10])
    func hintExpires(days: Int) async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 300
        configuration.carefulRepeatInterval = 2
        let harness = try await RouteHarness.start(configuration) { engine, _, time in
            await engine.restorePacing(EnginePacing(
                identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
                answerTimes: [.init(
                    destination: PeerFactory.destination, server: "elsewhere:1", hops: 2, seconds: 0.2,
                    day: Int(time.timeIntervalSince1970 / 86_400) - days
                )]
            ))
        }
        let node = harness.node
        var announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        announce[1] = 2
        node.send(announce)
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: "Hi", sentAt: harness.clock.now(), retryUntil: nil)
        #expect(await eventually { messagesToPeer(node).count == 1 })
        await harness.clock.pass(25)
        let copies = messagesToPeer(node).count
        #expect(days < 7 ? (7 ... 10).contains(copies) : (4 ... 5).contains(copies), "\(copies)")
        await harness.stop()
    }

    @Test("What needs a link is not repeated")
    func longMessage() async throws {
        let harness = try await WaitHarness.measured()
        let copies = harness.copies.count
        await harness.send(textOverALink)
        #expect(await eventually { harness.linksToPeer == 1 })
        await harness.pass(8)
        #expect(harness.linksToPeer == 1)
        #expect(harness.copies.count == copies)
        await harness.finish()
    }

    @Test("Of several texts only the oldest is repeated, and its answer sends the others at once")
    func severalTexts() async throws {
        let harness = try await WaitHarness.measured()
        let first = await harness.sendFirstCopy()
        await harness.pass(1)
        let second = await harness.sendFirstCopy()
        let third = await harness.sendFirstCopy()
        let before = harness.copies.count
        await harness.pass(12)
        let repeats = await harness.settledCopies() - before
        #expect((5 ... 7).contains(repeats), "\(repeats)")
        try harness.prove(try #require(harness.copies.last))
        #expect(await eventually { harness.isDone(first) && harness.copies.count == before + repeats + 2 })
        for copy in harness.copies.suffix(2) { try harness.prove(copy) }
        #expect(await eventually { harness.isDone(second) && harness.isDone(third) })
        #expect(harness.copies.count == before + repeats + 2)
        await harness.finish()
    }

    @Test("A message from the contact sends what waits for it, once, when its copy had 5 s")
    func messageFromTheContact() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        _ = await harness.sendFirstCopy()
        await harness.pass(2)
        harness.node.send(try PeerFactory.message("Back").packet)
        #expect(await eventually { harness.events.received.count == 1 })
        await harness.pass(4)
        #expect(harness.copies.count == 1)
        harness.node.send(try PeerFactory.message("Hello?").packet)
        #expect(await eventually { harness.copies.count == 2 })
        harness.node.send(try PeerFactory.message("Again").packet)
        #expect(await eventually { harness.events.received.count == 3 })
        await harness.pass(2)
        #expect(harness.copies.count == 2)
        await harness.finish()
    }

    @Test("Many contacts away at once: five are repeated, those written to last, one text each")
    func manyContacts() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        let core = harness.engine.core
        var oldest: [UUID] = []
        for number in 0 ..< 30 {
            let destination = Data(repeating: UInt8(number + 1), count: 16)
            oldest.append(await core.waitingText(to: destination, age: 40 - TimeInterval(number) / 10))
            _ = await core.waitingText(to: destination, age: 30 - TimeInterval(number) / 10)
        }
        let chosen = await core.textsToRepeat(at: harness.clock.now()).map(\.id)
        #expect(Set(chosen) == Set(oldest.suffix(5)))
        #expect(chosen.count == 5)
        await harness.finish()
    }

    // MARK: Absences of the sender

    @Test("Without a server nothing goes out, and the return costs no burst")
    func senderLosesItsServer() async throws {
        let harness = try await WaitHarness.measured()
        let id = await harness.sendFirstCopy()
        await harness.pass(6)
        let before = await harness.settledCopies()
        let connections = harness.node.connections
        await harness.engine.updateServers([])
        await harness.pass(30)
        #expect(harness.copies.count == before)
        await harness.engine.updateServers([ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: harness.port))])
        #expect(await eventually { harness.node.connections == connections + 1 })
        await harness.pass(4)
        #expect(harness.copies.count <= before + 4, "\(harness.copies.count - before)")
        #expect(!harness.isDone(id))
        await harness.finish()
    }

    @Test("A suspension of 100 s counts as time: no burst after it")
    func senderSuspended() async throws {
        let harness = try await WaitHarness.measured()
        _ = await harness.sendFirstCopy()
        await harness.pass(6)
        let before = await harness.settledCopies()
        await harness.clock.step(by: 100)
        // One repeat and the ordinary copy that is due; the next repeat comes 3 s later.
        await harness.pass(2)
        let after = await harness.settledCopies()
        #expect(after <= before + 2, "\(after - before)")
        await harness.finish()
    }

    @Test("A relaunch does not start the time again", arguments: [20.0, 400.0])
    func relaunch(away: TimeInterval) async throws {
        let harness = try await WaitHarness.measured()
        let sentAt = harness.clock.now()
        await harness.restart(after: away)
        let before = harness.copies.count
        await harness.engine.resume(
            id: UUID(), to: PeerFactory.destination, content: "Hi", sentAt: sentAt, retryUntil: nil, lastAttemptAt: sentAt
        )
        #expect(await harness.seconds(upTo: 90) { harness.copies.count > before } != nil)
        // Sent 20 s before, it has at least 160 s left at 3 s; sent 400 s before, none.
        await harness.pass(28)
        let copies = harness.copies.count - before
        #expect(away < 300 ? (4 ... 16).contains(copies) : copies <= 2, "\(copies)")
        await harness.finish()
    }

    @Test("The measured answers survive a relaunch, for the same server and distance only", arguments: [2, 3])
    func savedAnswers(hops: Int) async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 30
        let harness = try await RouteHarness.start(configuration) { engine, servers, _ in
            let saved = EnginePacing(
                identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
                answerTimes: [.init(destination: PeerFactory.destination, server: EnginePacing.key(for: servers[0].endpoint), hops: hops, seconds: 0.1)]
            )
            let decoded = try? JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(saved))
            await engine.restorePacing(decoded ?? EnginePacing(identity: Data()))
        }
        let node = harness.node
        var announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        announce[1] = 1
        node.send(announce)
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: "Hi", sentAt: harness.clock.now(), retryUntil: nil)
        #expect(await eventually { messagesToPeer(node).count == 1 })
        await harness.clock.pass(11)
        #expect(hops == 2 ? messagesToPeer(node).count >= 5 : messagesToPeer(node).count == 1, "\(messagesToPeer(node).count)")
        await harness.stop()
    }

    // MARK: The user's choices

    @Test("Stop sending, and blocking the contact, end the repeats", arguments: [true, false])
    func ended(byStop: Bool) async throws {
        let harness = try await WaitHarness.measured()
        let id = await harness.sendFirstCopy()
        await harness.pass(5)
        if byStop {
            await harness.engine.stopSending(id: id)
        } else {
            await harness.engine.core.setBlockedSources([PeerFactory.destination])
        }
        await harness.pass(1)
        let copies = await harness.settledCopies()
        await harness.pass(15)
        #expect(harness.copies.count == copies)
        await harness.finish()
    }

    /// What ends the repeats of a text that a relay holds.
    enum RelayedEnd: CaseIterable {
        case deletedChat, blocked, blockedAndUnblocked, proof
    }

    @Test("A text a relay holds is not repeated after its chat is deleted, a block, or its proof", arguments: RelayedEnd.allCases)
    func endedBesideTheRelay(by end: RelayedEnd) async throws {
        let harness = try await WaitHarness.measured(relays: true)
        let id = await harness.sendFirstCopy()
        _ = try #require(await harness.seconds { harness.events.outbound(id).contains(where: isStored) })
        let stored = await harness.settledCopies()
        await harness.pass(5)
        #expect(harness.copies.count > stored)
        switch end {
        case .deletedChat:
            await harness.engine.stopSending(id: id)
        case .blocked:
            await harness.engine.core.setBlockedSources([PeerFactory.destination])
        case .blockedAndUnblocked:
            await harness.engine.core.setBlockedSources([PeerFactory.destination])
            await harness.engine.core.setBlockedSources([])
        case .proof:
            try harness.prove(try #require(harness.copies.last))
            #expect(await eventually { harness.isDone(id) })
        }
        let copies = await harness.settledCopies()
        await harness.pass(35)
        #expect(harness.copies.count == copies)
        #expect(harness.isDone(id) == (end == .proof))
        await harness.finish()
    }
}
