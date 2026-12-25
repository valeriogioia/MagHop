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
    /// and is then heard on one of `hops`, with the app's extra copies on such routes.
    static func moved(answer: TimeInterval?, to hops: Int, relays: Bool = false) async throws -> WaitHarness {
        let harness = try await WaitHarness.start(hearsRelay: relays) {
            $0.extraCopyTimes = EngineConfiguration().extraCopyTimes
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
            destination: destination, stamp: nil, stampCost: nil, since: since, sentAt: since
        )
        return id
    }
}

/// An engine on two servers that both heard the recipient. The recipient answered fast through the
/// first one; its present path goes through the second one, which may lead over a radio.
struct TwoRoutes {
    let route: RouteHarness

    /// Starts it with an answer through the second server after `slowAnswer` seconds, or with none.
    /// With `isFastOnFirst` false there is no answer through the first one either.
    static func start(slowAnswer: TimeInterval?, isFastOnFirst: Bool = true, servers: Int = 2) async throws -> TwoRoutes {
        var configuration = testConfiguration()
        configuration.proofTimeout = 30
        let app = EngineConfiguration()
        configuration.extraCopyTimes = app.extraCopyTimes
        configuration.deliveryWindow = app.deliveryWindow
        configuration.pathTimeout = app.pathTimeout
        configuration.pathRequestRetryTimes = app.pathRequestRetryTimes
        configuration.pathRequestBackoff = app.pathRequestBackoff
        configuration.pathRequestGate = app.pathRequestGate
        let harness = TwoRoutes(route: try await RouteHarness.start(configuration, servers: servers))
        await harness.route.engine.setRelayChoice(.off, previous: nil)
        if let slowAnswer {
            try await harness.hear(on: 1)
            try await harness.measure(1, slowAnswer)
        }
        try await harness.hear(on: 0)
        if isFastOnFirst { try await harness.measure(0, 0.1) }
        try await harness.hear(on: 1)
        for node in harness.route.nodes { node.forgetPackets() }
        return harness
    }

    /// Announces the recipient on one server, later than before: its path goes there.
    func hear(on server: Int) async throws {
        await route.clock.pass(2)
        route.nodes[server].send(PeerFactory.relayed(try PeerFactory.announce(emitted: route.clock.now())))
        for _ in 0 ..< 400 where await presentServer() != server { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await presentServer() == server)
    }

    /// Sends a text that the recipient proves after `seconds` through `server`.
    func measure(_ server: Int, _ seconds: TimeInterval) async throws {
        let before = texts(server), done = route.events.all.filter(Self.isDone).count, sent = sentTexts
        await send("Measure")
        // Sent, too: only then the engine knows when the copy left.
        #expect(await eventually { texts(server) == before + 1 && sentTexts == sent + 1 })
        await route.clock.step(by: seconds)
        let copy = messagesToPeer(route.nodes[server])[before]
        route.nodes[server].send(try #require(PacketProof.packet(provingPacketHash: copy.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { route.events.all.filter(Self.isDone).count == done + 1 })
    }

    /// Moves the clock by `seconds` in steps of 1 s, and lets the engine finish what each step
    /// started (see `ManualClock.settle`).
    func pass(_ seconds: Int) async {
        for _ in 0 ..< seconds {
            await route.clock.step()
            await route.clock.settle(route.engine, nodes: route.nodes)
        }
    }

    /// How many messages the engine reported as sent.
    private var sentTexts: Int {
        route.events.all.filter { if case .outbound(_, let status) = $0 { isSent(status) } else { false } }.count
    }

    /// Whether an event reports a delivery.
    private static func isDone(_ event: MessengerEvent) -> Bool {
        if case .outbound(_, let status) = event { isDelivered(status) } else { false }
    }

    /// Sends a message to the recipient.
    func send(_ text: String) async {
        await route.engine.send(id: UUID(), to: PeerFactory.destination, content: text, sentAt: route.clock.now(), retryUntil: nil)
    }

    /// The server the path to the recipient goes through.
    func presentServer() async -> Int? {
        let interface = await route.engine.core.router.path(to: PeerFactory.destination, at: route.clock.now())?.interface
        return route.servers.firstIndex { EngineCore.interfaceID($0) == interface }
    }

    /// The copies of texts a server got.
    func texts(_ server: Int) -> Int { messagesToPeer(route.nodes[server]).count }

    /// The link requests to the recipient a server got.
    func links(_ server: Int) -> Int {
        route.nodes[server].parsed(.linkRequest).filter { $0.packet.destinationHash == PeerFactory.destination }.count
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

    @Test("A contact that never answers, as one that blocks us: about 80 copies in 5 minutes, then only the ordinary ones")
    func neverAnswers() async throws {
        let harness = try await WaitHarness.measured()
        _ = await harness.sendFirstCopy()
        await harness.pass(58)
        let first = harness.copies.count - 1
        #expect((27 ... 33).contains(first), "\(first)")
        await harness.pass(244)
        let all = harness.copies.count - 1
        #expect((65 ... 85).contains(all), "\(all)")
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

    // MARK: Routes without a fast answer

    @Test("On a route without an answer: two extra copies, after 5 and 12 s, also after a fast answer on another",
          arguments: [(nil, 2), (0.1, 3), (0.1, 1)])
    func extraCopies(answer: TimeInterval?, hops: Int) async throws {
        let harness = try await WaitHarness.moved(answer: answer, to: hops)
        let before = harness.copies.count
        let id = await harness.sendFirstCopy()
        await harness.pass(3)
        #expect(await harness.settledCopies() == before + 1)
        await harness.pass(4)
        #expect(await harness.settledCopies() == before + 2)
        await harness.pass(20)
        #expect(await harness.settledCopies() == before + 3)
        await harness.pass(280)
        let all = await harness.settledCopies() - before
        #expect(all <= 8, "with the ordinary ones: \(all)")
        try harness.prove(try #require(harness.copies.last))
        #expect(await eventually { harness.isDone(id) })
        #expect(harness.events.outbound(id).filter(isDelivered).count == 1)
        await harness.finish()
    }

    @Test("A fast answer on the new route starts the quick repeats there, a slow one ends the extra copies", arguments: [0.1, 3])
    func firstAnswer(after seconds: TimeInterval) async throws {
        let harness = try await WaitHarness.moved(answer: 0.1, to: 3)
        let sent = harness.copies.count
        let id = await harness.sendFirstCopy()
        await harness.clock.step(by: seconds)
        try harness.prove(harness.copies[sent])
        #expect(await eventually { harness.isDone(id) })
        await harness.pass(1)
        let before = await harness.settledCopies()
        _ = await harness.sendFirstCopy()
        await harness.pass(20)
        let copies = await harness.settledCopies() - before
        #expect(seconds < 1 ? (9 ... 12).contains(copies) : copies == 1, "\(copies)")
        await harness.finish()
    }

    @Test("A phone that wakes up and proves several copies at once does not make the route a slow one")
    func provedTogether() async throws {
        let harness = try await WaitHarness.moved(answer: nil, to: 2)
        let id = await harness.sendFirstCopy()
        await harness.pass(6)
        #expect(await harness.settledCopies() == 2)
        for copy in harness.copies { try harness.prove(copy) }
        #expect(await eventually { harness.isDone(id) })
        await harness.pass(1)
        let route = try #require(await harness.engine.core.answerRoute(to: PeerFactory.destination, at: harness.clock.now()))
        #expect(await harness.engine.core.directAttempts.answers[PeerFactory.destination]?.fastest(on: route, of: 1) == nil)
        await harness.finish()
    }

    @Test("A radio next to a fast server gets no repeats of a text, whether its answers were slow or never came", arguments: [true, false])
    func radioNextToFastServer(isMeasured: Bool) async throws {
        let harness = try await TwoRoutes.start(slowAnswer: isMeasured ? 3 : nil)
        #expect(await harness.presentServer() == 1)
        await harness.send("Hi")
        #expect(await eventually { harness.texts(1) == 1 })
        await harness.pass(3)
        #expect(harness.texts(1) == 1)
        #expect(harness.texts(0) >= 1)
        await harness.pass(22)
        #expect((9 ... 13).contains(harness.texts(0)), "\(harness.texts(0))")
        #expect(harness.texts(1) == 1, "\(harness.texts(1))")
        await harness.route.stop()
    }

    @Test("An extra copy never goes through a third server, only the ordinary ones follow the contact there")
    func thirdServer() async throws {
        let harness = try await TwoRoutes.start(slowAnswer: nil, isFastOnFirst: false, servers: 3)
        await harness.send("Hi")
        #expect(await eventually { harness.texts(1) == 1 })
        try await harness.hear(on: 0)
        await harness.pass(4)
        // The new announce brings an ordinary copy, and 5 s are over.
        #expect(await eventually { harness.texts(0) == 2 })
        try await harness.hear(on: 2)
        // The last ordinary copy goes there, but not the extra one after 12 s.
        await harness.pass(24)
        #expect(await eventually { harness.texts(2) >= 1 })
        #expect(harness.texts(2) == 1, "\(harness.texts(2))")
        await harness.route.stop()
    }

    @Test("Nobody answers for 5 minutes on two fast servers: at most 120 packets for a text, 120 for a long one",
          arguments: [["Hi"], [textOverALink], ["Hi", textOverALink]])
    func worstCase(texts: [String]) async throws {
        let harness = try await TwoRoutes.start(slowAnswer: 0.1)
        for text in texts { await harness.send(text) }
        await harness.pass(60)
        // Both servers have the text in the first minute, one of them afterwards.
        if texts[0] == "Hi" { #expect((25 ... 33).contains(harness.texts(0)) && (25 ... 33).contains(harness.texts(1))) }
        await harness.pass(242)
        let copies = harness.texts(0) + harness.texts(1), links = harness.links(0) + harness.links(1)
        print("PACKETS for \(texts.count == 2 ? "both" : texts == ["Hi"] ? "a text" : "a long text"): \(copies) copies, \(links) link requests")
        #expect(copies <= 120, "\(copies)")
        #expect(links <= 120, "\(links)")
        // The link requests rest while a text to the same contact is repeated.
        #expect(copies + links <= 140, "\(copies + links)")
        await harness.route.stop()
    }

    @Test("A damaged state file changes nothing and crashes nothing")
    func damagedState() async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 30
        let harness = try await RouteHarness.start(configuration) { engine, servers, time in
            let key = EnginePacing.key(for: servers[0].endpoint)
            let node = Data(repeating: 1, count: 16)
            for (number, date) in [(Int.max, 1e300), (Int.min, -1e300)] {
                let date = Date(timeIntervalSince1970: date)
                var pacing = EnginePacing(identity: TestKeys.engine.destinationHash(for: .lxmfDelivery))
                pacing.announces = [key: date]
                pacing.pathResponses = [key: date]
                pacing.announceEmission = date
                pacing.pathEmission = date
                pacing.relayBackoffs = [.init(node: node, failures: number, lastFailure: date)]
                pacing.lastAutomaticInboxCheck = date
                pacing.shortSessions = ["127.0.0.1": .init(count: number, last: date)]
                pacing.hostAddresses = ["127.0.0.1": "127.0.0.1"]
                var rate = AnnounceRateRecord(lastAccepted: date, blockedUntil: Date(timeIntervalSince1970: -1e300))
                rate.violations = number
                var rates = AnnounceRateTable()
                rates.restore(rate, for: TestKeys.engine.destinationHash(for: .lxmfDelivery), on: EngineCore.interfaceID(servers[0]))
                pacing.announceRates = rates
                pacing.downloadedTransientIDs = [Data()]
                pacing.answerTimes = [number, 256, -1].map { .init(destination: PeerFactory.destination, server: key, hops: $0, seconds: 0.1) }
                    + [.infinity, -.infinity, .nan, 1e300, -1].map { .init(destination: PeerFactory.destination, server: key, hops: 2, seconds: $0) }
                await engine.restorePacing(pacing)
            }
        }
        #expect(await harness.engine.core.directAttempts.answers.isEmpty)
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: "Hi", sentAt: harness.clock.now(), retryUntil: nil)
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        await harness.clock.pass(20)
        #expect(messagesToPeer(harness.node).count == 1)
        await harness.stop()
    }

    @Test("What needs a link sends no copies: only its link requests are repeated")
    func longMessage() async throws {
        let harness = try await WaitHarness.measured()
        let copies = harness.copies.count
        await harness.send(textOverALink)
        #expect(await eventually { harness.linksToPeer == 1 })
        await harness.pass(8)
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

    @Test("After the texts went to a contact that is back, its next message sends them again on a fast route, not on a slow one",
          arguments: [0.2, 3])
    func nextMessageOfTheContact(answer: TimeInterval) async throws {
        // Without the usual repeats, which would come between on the fast route.
        let harness = try await WaitHarness.start(hearsRelay: false) { $0.repeatInterval = 0 }
        await harness.engine.setRelayChoice(.off, previous: nil)
        _ = try await harness.sendAnswered(after: answer)
        for _ in 0 ..< 6 { _ = await harness.sendFirstCopy() }
        /// Lets the contact write, and returns how many copies leave for it.
        func copies(after text: String) async throws -> Int {
            let before = await harness.settledCopies()
            let received = harness.events.received.count
            harness.node.send(try PeerFactory.message(text).packet)
            #expect(await eventually { harness.events.received.count == received + 1 })
            return await harness.settledCopies() - before
        }
        await harness.pass(14)
        #expect(try await copies(after: "Back") == 6)
        if answer < 1 {
            await harness.pass(6)
            #expect(try await copies(after: "Hello?") == 6)
        } else {
            // The proofs come one after the other, every 3 s.
            let burst = harness.copies.suffix(6)
            for copy in burst.prefix(2) {
                await harness.pass(3)
                try harness.prove(copy)
                try await Task.sleep(for: .milliseconds(200))
            }
            await harness.pass(1)
            #expect(try await copies(after: "Hello?") == 0)
            // The third one had the time of three texts, and one more.
            await harness.pass(6)
            #expect(try await copies(after: "Still there?") == 1)
        }
        await harness.finish()
    }

    @Test("When the contact changed its route after a burst on a slow one, its next message sends the texts again")
    func burstOnAnOldRoute() async throws {
        // The announce itself sends nothing here.
        let harness = try await WaitHarness.start(hearsRelay: false) {
            $0.repeatInterval = 0
            $0.maximumAnnounceRetries = 0
        }
        await harness.engine.setRelayChoice(.off, previous: nil)
        _ = try await harness.sendAnswered(after: 3)
        for _ in 0 ..< 6 { _ = await harness.sendFirstCopy() }
        await harness.pass(14)
        let before = await harness.settledCopies()
        harness.node.send(try PeerFactory.message("Back").packet)
        #expect(await eventually { harness.copies.count == before + 6 })
        await harness.pass(6)
        var announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        announce[1] = 3
        harness.node.send(announce)
        #expect(await eventually { harness.events.peers.last?.hops == 4 })
        #expect(await harness.settledCopies() == before + 6)
        harness.node.send(try PeerFactory.message("On another network").packet)
        #expect(await eventually { harness.copies.count == before + 12 })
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
        // A contact that waits for a link takes one of the five places.
        await harness.send(textOverALink)
        #expect(await eventually { harness.linksToPeer == 1 })
        let contacts = await core.repeatedContacts(at: harness.clock.now())
        #expect(contacts.count == 5)
        #expect(contacts.contains(PeerFactory.destination))
        #expect(await core.textsToRepeat(at: harness.clock.now()).count == 4)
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
