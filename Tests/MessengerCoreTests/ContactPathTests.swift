// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Contacts nobody announces.
private let contacts = (1 ... 8).map { Data(repeating: UInt8(0x70 + $0), count: 16) }

/// An engine on a fake node, for the paths it asks for on its own.
private struct PathHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts and connects both. `answer` is how long an answer through the server took so far. The
    /// engine reads `clock`, or the time of the system without one.
    static func start(
        answer: TimeInterval? = 0.05, clock: ManualClock? = nil, configure: (inout EngineConfiguration) -> Void = { _ in }
    ) async throws -> PathHarness {
        var configuration = testConfiguration()
        configuration.linkPathWait = 0.3
        configuration.linkEstablishmentTimeout = 0.8
        configuration.pathRequestGate = 45
        configuration.pathTimeout = 60
        configuration.pathRequestRetryTimes = [50, 110]
        configuration.deliveryWindow = 3600
        configure(&configuration)
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock?.now() ?? Date() }
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Paths", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 && node.connections == 1 })
        if let answer { await engine.core.measure(answer) }
        return PathHarness(node: node, engine: engine, events: events)
    }

    /// The contacts asked about, in order, on a connection or on all of them.
    func asked(on connection: Int? = nil) -> [Data] {
        node.parsed(.data).filter { connection == nil || $0.connection == connection }
            .filter { $0.packet.destinationHash == PathRequest.controlDestinationHash }
            .compactMap { PathRequest(data: $0.packet.data)?.destinationHash }
            .filter { contacts.contains($0) || $0 == PeerFactory.destination }
    }

    /// The contacts asked about once the engine has nobody left to ask about and the node has read
    /// everything that left. With `awaitsAnswers` the engine also waits for no answer any more;
    /// without it, only what may leave before the answers counts.
    ///
    /// The engine tells when that is, however long its stamps take on a loaded machine. The five
    /// minutes only end a test that hangs.
    func settled(on connection: Int? = nil, awaitsAnswers: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) async -> [Data] {
        let giveUp = Date().addingTimeInterval(300)
        while await !engine.core.hasNobodyToAskAbout(awaitsAnswers: awaitsAnswers) {
            guard Date() < giveUp else {
                Issue.record("the engine did not come to rest", sourceLocation: sourceLocation)
                return asked(on: connection)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        // The packets of a connection arrive in order: with this one, all before it are there.
        let last = await engine.core.sendLast()
        #expect(await eventually { node.packets.contains { $0.raw == last } }, "the last packet arrives", sourceLocation: sourceLocation)
        return asked(on: connection)
    }

    /// Answers for the peer as a node does: with the announce it kept, made `age` seconds ago.
    func answerForPeer(age: TimeInterval) throws {
        var raw = PeerFactory.relayed(try PeerFactory.announce(emitted: Date().addingTimeInterval(-age)))
        raw[34] = AnnounceBuilder.pathResponseContext
        node.send(raw)
    }

    /// Stops both.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

private extension EngineCore {
    /// Takes `seconds` as the round trip of a link through every connected server.
    func measure(_ seconds: TimeInterval) {
        for (id, connection) in connections {
            noteServerAnswer(seconds, on: LinkRoute(interface: id, connection: connection.number, nextHop: nil, hops: 1))
        }
    }

    /// Takes `seconds` as the time of an answer of `contact` through every connected server.
    func measure(_ seconds: TimeInterval, of contact: Data) {
        for id in connections.keys {
            guard let server = announceKey(of: id) else { continue }
            addAnswer(seconds, of: contact, on: DirectAttemptState.Route(server: server, hops: 2), at: now())
        }
    }

    /// Whether a check for messages runs, and how many contacts were asked about so far.
    func checkState() -> (isChecking: Bool, asked: Int) {
        (inboxSync != nil, contactPaths.asked.values.reduce(0) { $0 + $1.contacts.count })
    }

    /// Whether nobody is asked about now, and nobody would be with the next tick. With
    /// `awaitsAnswers`, no answer may be on its way either.
    ///
    /// This only looks: a request that is due is left to the engine, which starts it by itself.
    func hasNobodyToAskAbout(awaitsAnswers: Bool) -> Bool {
        guard isConnected, contactPaths.preparing == nil, isIdle, relayCopies.stampTask == nil,
              openingLinks.isEmpty, preparationTasks.isEmpty else { return false }
        askForContactPaths(at: now())
        guard contactPaths.preparing == nil else {
            cancelContactPathRequest()
            return false
        }
        return !awaitsAnswers || contactPaths.underWay.isEmpty
    }

    /// Whether no stamp is being computed.
    var isIdle: Bool {
        announceStampValue != nil && stampTask == nil && contactPaths.otherStamps == 0
    }

    /// Waits until no stamp is being computed. Returns false when that takes five minutes, which only
    /// end a test that hangs.
    func becomesIdle() async -> Bool {
        let giveUp = Date().addingTimeInterval(300)
        while !isIdle, Date() < giveUp {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return isIdle
    }

    /// Prepares a request for the contact on screen, and asks for something else before it left.
    /// Returns whether one was being prepared before and after.
    func interrupt(_ contact: Data, by action: @Sendable (isolated EngineCore) -> Void) -> (before: Bool, after: Bool) {
        prepareContactPaths(recent: [], open: contact)
        let before = contactPaths.preparing != nil
        action(self)
        return (before, contactPaths.preparing != nil)
    }

    /// Lets one of our requests leave now, and returns the waits of the next path requests of messages.
    func slotsAfterContactPath(count: Int) -> [TimeInterval] {
        guard let (id, connection) = connections.first else { return [] }
        let time = connection.connectedAt.addingTimeInterval(60)
        contactPaths.asked[id] = ContactPathState.Asked(connection: connection.number, latest: time)
        return (0 ..< count).map { _ in takePathRequestSlot(on: id, connection: connection, at: time) }
    }
}

@Suite("Paths to recent contacts", .serialized)
struct ContactPathEngineTests {
    @Test("After a connect at most five contacts are asked about, in order, one after the other, once")
    func fiveOncePerConnection() async throws {
        // The clock stands still: the wait for an answer ends when the test moves it.
        let clock = ManualClock(start: Date())
        let harness = try await PathHarness.start(clock: clock)
        await harness.engine.prepareContactPaths(recent: contacts, open: nil)
        for count in 1 ... 5 {
            #expect(await harness.settled(awaitsAnswers: false) == Array(contacts.prefix(count)), "the next one waits for the answer to the one before")
            clock.advance(by: 0.4)
        }
        #expect(await harness.settled() == Array(contacts.prefix(5)))
        // Neither the same contacts nor other ones are asked about on this connection any more.
        await harness.engine.prepareContactPaths(recent: contacts.reversed(), open: contacts[0])
        #expect(await harness.settled().count == 5)
        // A new connection starts again.
        harness.node.dropClient()
        #expect(await clock.advance(upTo: 30) { harness.events.connectedCount == 2 })
        await harness.engine.prepareContactPaths(recent: contacts, open: nil)
        await harness.engine.core.measure(0.05)
        for count in 1 ... 5 {
            #expect(await harness.settled(on: 2, awaitsAnswers: false) == Array(contacts.prefix(count)))
            clock.advance(by: 0.4)
        }
        #expect(await harness.settled(on: 2) == Array(contacts.prefix(5)))
        await harness.finish()
    }

    @Test("Nothing is asked in the background, and a return asks for what is missing")
    func nothingInBackground() async throws {
        let harness = try await PathHarness.start()
        for access in [PublicHubAccess.closed, .heldUntil(Date().addingTimeInterval(60))] {
            await harness.engine.setPublicHubAccess(access)
            await harness.engine.prepareContactPaths(recent: contacts, open: contacts[7])
            #expect(await harness.settled().isEmpty)
        }
        await harness.engine.setPublicHubAccess(.afterDelay)
        // Apart, so that a failure shows what was asked, and whether the connection was replaced: the
        // new one would have no measurement.
        let asked = await harness.settled()
        #expect(asked == [contacts[7]] + contacts.prefix(5))
        #expect(harness.events.connectedCount == 1)
        await harness.finish()
    }

    @Test("A stamp being computed ends with the foreground, with the connection, and for another path request")
    func preparationEnds() async throws {
        let harness = try await PathHarness.start()
        let core = harness.engine.core
        #expect(await core.becomesIdle())
        let background = await core.interrupt(contacts[0]) { $0.setPublicHubAccess(.closed) }
        #expect(background.before && !background.after)
        await core.setPublicHubAccess(.afterDelay)
        let other = await core.interrupt(contacts[1]) { $0.requestPath(for: contacts[7]) }
        #expect(other.before && !other.after)
        #expect(await core.becomesIdle())
        let lost = await core.interrupt(contacts[2]) { core in
            for id in core.connections.keys { core.closeServer(id, forget: false) }
        }
        #expect(lost.before && !lost.after)
        await harness.finish()
    }

    @Test("Blocked contacts are never asked about, nor our own address")
    func blockedContacts() async throws {
        let harness = try await PathHarness.start()
        await harness.engine.setBlockedDestinations([contacts[0], contacts[1]])
        await harness.engine.prepareContactPaths(recent: [contacts[0], harness.engine.ownDestination, contacts[2]], open: contacts[1])
        #expect(await harness.settled() == [contacts[2]])
        // Blocked after the app handed the list over.
        await harness.engine.setPublicHubAccess(.closed)
        await harness.engine.prepareContactPaths(recent: [contacts[3], contacts[4]], open: contacts[3])
        await harness.engine.setBlockedDestinations([contacts[3]])
        await harness.engine.setPublicHubAccess(.afterDelay)
        #expect(await harness.settled() == [contacts[2], contacts[4]])
        await harness.finish()
    }

    @Test("On a slow route only the conversation on screen is asked about")
    func slowRoute() async throws {
        let harness = try await PathHarness.start(answer: 4)
        await harness.engine.prepareContactPaths(recent: contacts, open: nil)
        #expect(await harness.settled().isEmpty)
        await harness.engine.prepareContactPaths(recent: contacts, open: contacts[6])
        #expect(await harness.settled() == [contacts[6]])
        await harness.finish()
    }

    @Test("A contact that answers slowly is left out on a fast server, and one fast contact measures the server")
    func slowContact() async throws {
        let harness = try await PathHarness.start(answer: nil)
        await harness.engine.core.measure(6, of: contacts[0])
        await harness.engine.core.measure(0.2, of: contacts[7])
        await harness.engine.prepareContactPaths(recent: Array(contacts.prefix(3)), open: nil)
        #expect(await harness.settled() == [contacts[1], contacts[2]])
        await harness.finish()
    }

    @Test("Without a measurement only the conversation on screen is asked about, and the others follow a fast answer")
    func unmeasuredRoute() async throws {
        let harness = try await PathHarness.start(answer: nil)
        await harness.engine.prepareContactPaths(recent: contacts, open: nil)
        #expect(await harness.settled().isEmpty)
        await harness.engine.prepareContactPaths(recent: contacts, open: contacts[6])
        #expect(await harness.settled() == [contacts[6]])
        await harness.engine.core.measure(0.05)
        #expect(await harness.settled() == [contacts[6]] + contacts.prefix(5))
        await harness.finish()
    }

    @Test("The check for messages goes first; the conversation on screen does not wait for its end")
    func checkGoesFirst() async throws {
        // The relay never answers, so the check runs until the test ends it, on a slow Mac too.
        let harness = try await PathHarness.start { $0.linkEstablishmentTimeout = 600 }
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        let core = harness.engine.core
        #expect(await eventually { !harness.node.parsed(.linkRequest).isEmpty })
        await harness.engine.prepareContactPaths(recent: contacts, open: nil)
        #expect(await harness.settled().isEmpty)
        #expect(await core.checkState() == (true, 0))
        await harness.engine.prepareContactPaths(recent: contacts, open: contacts[6])
        #expect(await harness.settled() == [contacts[6]])
        #expect(await core.checkState() == (true, 1))
        // Once no check runs, the others follow.
        await harness.engine.setRelayChoice(.off, previous: nil)
        #expect(await harness.settled() == [contacts[6]] + contacts.prefix(5))
        #expect(await core.checkState() == (false, 6))
        await harness.finish()
    }

    @Test("A contact with a fresh path is not asked about")
    func freshPath() async throws {
        let harness = try await PathHarness.start()
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        await harness.engine.prepareContactPaths(recent: [PeerFactory.destination, contacts[1]], open: PeerFactory.destination)
        #expect(await harness.settled() == [contacts[1]])
        await harness.finish()
    }

    @Test("A message waits for the answer to a request on its way, and one answer is enough")
    func messageJoins() async throws {
        // The answer comes when the test sends it, however long the steps before it take.
        let harness = try await PathHarness.start { $0.linkPathWait = 600 }
        await harness.engine.prepareContactPaths(recent: [], open: PeerFactory.destination)
        #expect(await eventually { harness.asked() == [PeerFactory.destination] })
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Hi", sentAt: Date(), retryUntil: nil)
        #expect(await eventually { harness.events.outbound(id).contains(.waitingForPath) })
        let lookup = await harness.engine.lookUpPath(for: PeerFactory.destination)
        guard case .pending = lookup else {
            Issue.record("the user's search waits for the same answer: \(lookup)")
            return
        }
        #expect(await harness.settled(awaitsAnswers: false) == [PeerFactory.destination])
        try harness.answerForPeer(age: 5)
        #expect(await eventually { messagesToPeer(harness.node).count == 1 })
        #expect(harness.asked() == [PeerFactory.destination])
        await harness.finish()
    }

    @Test("Without an answer in time a message asks again at once")
    func messageAsksAgain() async throws {
        // The clock moves past the wait for the answer, and not on to the next try of the message.
        let clock = ManualClock(start: Date())
        let harness = try await PathHarness.start(clock: clock)
        await harness.engine.prepareContactPaths(recent: [], open: contacts[0])
        #expect(await harness.settled(awaitsAnswers: false) == [contacts[0]])
        clock.advance(by: 0.4)
        await harness.engine.send(id: UUID(), to: contacts[0], content: "Hi", sentAt: Date(), retryUntil: nil)
        #expect(await eventually { harness.asked() == [contacts[0], contacts[0]] })
        await harness.finish()
    }

    @Test("The path request of a message does not wait for the slot of ours; the one after it keeps the pace")
    func messageDoesNotWait() async throws {
        let harness = try await PathHarness.start { $0.pathRequestSpacing = 0.5 }
        let waits = await harness.engine.core.slotsAfterContactPath(count: 3)
        #expect(waits == [0, 1, 1.5])
        await harness.finish()
    }

    @Test("An answer shows a path, and that the contact was there when it made the announce, not now")
    func answerIsNoSignOfLife() async throws {
        let harness = try await PathHarness.start()
        await harness.engine.prepareContactPaths(recent: [PeerFactory.destination], open: nil)
        #expect(await eventually { harness.asked() == [PeerFactory.destination] })
        let age: TimeInterval = 3 * 3600
        let made = Date().addingTimeInterval(-age)
        try harness.answerForPeer(age: age)
        #expect(await eventually { harness.events.all.contains { if case .pathFound(PeerFactory.destination, _) = $0 { true } else { false } } })
        guard case .known = await harness.engine.deliveryPathReport(to: PeerFactory.destination).path else {
            Issue.record("the path is not known")
            return
        }
        #expect(try abs(#require(harness.events.peers.last).heardAt.timeIntervalSince(made)) < 30)
        let heard = harness.events.all.compactMap { if case .heard(PeerFactory.destination, _, let at) = $0 { at } else { nil } }
        #expect(try abs(#require(heard.last).timeIntervalSince(made)) < 30)
        await harness.finish()
    }

    @Test("A contact with a wrong clock keeps the time it was heard, and its new name counts", arguments: [-3600.0, 3600.0])
    func wrongClock(offset: TimeInterval) async throws {
        let harness = try await PathHarness.start()
        let made = Date().addingTimeInterval(offset - 60)
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce(name: "Old name", emitted: made)))
        #expect(await eventually { harness.events.peers.count == 1 })
        let heardAt = try #require(harness.events.peers.first).heardAt
        harness.node.dropClient()
        #expect(await eventually { harness.events.connectedCount == 2 })
        await harness.engine.core.measure(0.05)
        await harness.engine.prepareContactPaths(recent: [PeerFactory.destination], open: nil)
        #expect(await eventually { harness.asked(on: 2) == [PeerFactory.destination] })
        var raw = PeerFactory.relayed(try PeerFactory.announce(name: "New name", emitted: made.addingTimeInterval(30)))
        raw[34] = AnnounceBuilder.pathResponseContext
        harness.node.send(raw)
        #expect(await eventually { harness.events.peers.count == 2 })
        let answer = try #require(harness.events.peers.last)
        #expect(answer.displayName == "New name")
        #expect(answer.heardAt == heardAt)
        let heard = harness.events.all.compactMap { if case .heard(PeerFactory.destination, _, let at) = $0 { at } else { nil } }
        #expect(heard.last == heardAt)
        // The app keeps the new name, and the same time.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("contact-paths-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        for announcement in harness.events.peers { store.recordAnnouncement(announcement) }
        #expect(store.peer(PeerFactory.destination)?.displayName == "New name")
        await harness.finish()
    }

    @Test("An answer after a new connection makes the known path fresh again, also with the same announce")
    func answerAfterReconnect() async throws {
        let harness = try await PathHarness.start()
        var raw = PeerFactory.relayed(try PeerFactory.announce(emitted: Date().addingTimeInterval(-60)))
        harness.node.send(raw)
        #expect(await eventually { !harness.events.peers.isEmpty })
        harness.node.dropClient()
        #expect(await eventually { harness.events.connectedCount == 2 })
        #expect(await harness.engine.deliveryPathReport(to: PeerFactory.destination).path == .noPath)
        await harness.engine.core.measure(0.05)
        await harness.engine.prepareContactPaths(recent: [PeerFactory.destination], open: nil)
        #expect(await eventually { harness.asked(on: 2) == [PeerFactory.destination] })
        raw[34] = AnnounceBuilder.pathResponseContext
        harness.node.send(raw)
        #expect(await eventually { harness.events.all.contains { if case .pathFound = $0 { true } else { false } } })
        guard case .known = await harness.engine.deliveryPathReport(to: PeerFactory.destination).path else {
            Issue.record("the path is not known")
            return
        }
        await harness.finish()
    }
}

@Suite("Which contacts the engine may ask about")
@MainActor
struct ContactPathModelTests {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    /// What the user wrote to a contact, by age in hours.
    private func entry(_ contact: Data, hours: [Double]) -> ContactPathRanking.Entry {
        ContactPathRanking.Entry(destination: contact, writtenAt: hours.map { now.addingTimeInterval(-$0 * 3600) })
    }

    @Test("The most recent and the most frequent contacts of seven days take turns, five at most")
    func ranking() {
        let entries = [
            entry(contacts[0], hours: [1]),
            entry(contacts[1], hours: [100, 101, 102, 103, 104]),
            entry(contacts[2], hours: [2]),
            entry(contacts[3], hours: [90, 91, 92, 93]),
            entry(contacts[4], hours: [3]),
            entry(contacts[5], hours: [4]),
            entry(contacts[6], hours: [169, 170, 171, 172, 173, 174]),
            entry(contacts[7], hours: []),
        ]
        #expect(ContactPathRanking.contacts(entries, now: now) == [contacts[0], contacts[1], contacts[2], contacts[3], contacts[4]])
        #expect(ContactPathRanking.contacts(entries.reversed(), now: now, limit: 2) == [contacts[0], contacts[1]])
        #expect(ContactPathRanking.contacts([], now: now).isEmpty)
    }

    /// A model on a mock engine with an empty store.
    private func makeModel() throws -> (model: MessengerModel, engine: MockMessengerEngine, store: MessengerStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("contact-paths-\(UUID().uuidString)")
        let store = try MessengerStore(directory: directory)
        let engine = MockMessengerEngine(identity: Identity())
        let time = now
        return (MessengerModel(engine: engine, store: store, now: { time }), engine, store)
    }

    /// Waits until the model handed `recent` and `open` over last, for 10 seconds at most.
    private func hands(_ engine: MockMessengerEngine, recent: [Data], open: Data?) async -> Bool {
        let expected = MockMessengerEngine.ContactPathNeeds(recent: recent, open: open)
        for _ in 0 ..< 1000 where engine.contactPathNeeds.last != expected {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return engine.contactPathNeeds.last == expected
    }

    @Test("Only conversations the user wrote in count: no blocked person, no stranger's request")
    func onlyOwnConversations() async throws {
        let (model, engine, store) = try makeModel()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        for index in [0, 1] {
            _ = store.addOutbound(id: UUID(), to: contacts[index], text: "Hi", at: now.addingTimeInterval(-60 * Double(index + 1)), reply: nil)
        }
        for index in [1, 2] {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: UInt8(index), count: 32), source: contacts[index],
                sentAt: now.addingTimeInterval(-60), receivedAt: now, title: "", content: "Hello", signature: .valid,
                route: .direct, requestsDeliveryReceipt: false, supportsProfilePhotos: false, supportsPersonalStatus: false
            )))
        }
        model.reloadPeers()
        model.isInForeground = true
        model.openConversation(with: contacts[2])
        #expect(await hands(engine, recent: [contacts[0], contacts[1]], open: nil))
        model.closeConversation(with: contacts[2])
        model.openConversation(with: contacts[1])
        #expect(await hands(engine, recent: [contacts[0], contacts[1]], open: contacts[1]))
        #expect(await model.block(contacts[1]).isInEffect)
        model.handle(.connection(.connected))
        #expect(await hands(engine, recent: [contacts[0]], open: nil))
        // Out of the foreground nothing is handed over; back in it, the list is there again.
        model.hideConversationOnScreen()
        #expect(await hands(engine, recent: [], open: nil))
        model.showConversationOnScreenAgain()
        #expect(await hands(engine, recent: [contacts[0]], open: nil))
    }

    @Test("A path found on its own refreshes the details, and makes nobody active")
    func foundPathIsNoActivity() throws {
        let (model, _, store) = try makeModel()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = UUID()
        let earlier = now.addingTimeInterval(-5 * 3600)
        model.handle(.heard(destination: contacts[0], server: server, at: earlier))
        #expect(model.lastPathEvidence(contacts[0]) == earlier)
        model.handle(.heard(destination: contacts[0], server: server, at: now.addingTimeInterval(-9 * 3600)))
        model.handle(.pathFound(destination: contacts[0], at: now))
        #expect(model.lastPathEvidence(contacts[0]) == now)
        #expect(model.lastHeard(contacts[0], onAnyOf: [server]) == earlier)
        #expect(model.activity(of: contacts[0], now: now) == .notHeard)
    }
}
