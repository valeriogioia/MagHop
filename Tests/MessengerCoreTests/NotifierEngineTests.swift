// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// An engine on a fake node.
private struct NotifierHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts an engine that uses a relay as soon as the recipient does not answer.
    init(identity: Identity = TestKeys.engine, configure: (inout EngineConfiguration) -> Void = { _ in }) async throws {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = 3
        configuration.relayDiscoveryWait = 0.5
        configuration.relayDelay = 0.2
        configuration.deliveryWindow = 3600
        configure(&configuration)
        node = try FakeNode()
        let port = try await node.start()
        engine = LXMFMessengerEngine(
            identity: identity, announceStamp: identity == TestKeys.engine ? TestKeys.engineStamp : nil, configuration: configuration
        )
        events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Alerts", knownPeers: [])
        let (node, events) = (node, events)
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
    }

    /// Asks the service in the background.
    func ask(_ request: NotifierRequest, within limit: TimeInterval = 20) -> Task<NotifierAnswer, any Error> {
        Task { try await engine.ask(request, of: NotifierKeys.service, within: limit) }
    }

    /// Whether the app asked for the path of the service.
    var hasAskedForPath: Bool {
        node.parsed(.data).contains { received in
            received.packet.destinationHash == PathRequest.controlDestinationHash
                && PathRequest(data: received.packet.data)?.destinationHash == NotifierKeys.service.hash
        }
    }

    /// Announces a peer that never answers, and the relay.
    func announcePeerAndRelay() async throws {
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "Relay"))
        let events = events
        #expect(await eventually { !events.peers.isEmpty && !events.relaysHeard.isEmpty })
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// The transient IDs of the messages in what a relay received.
private func transientIDs(_ relay: LinkAgent) -> [Data] {
    (relay.data + relay.resources.map(\.data)).flatMap { container -> [Data] in
        guard let messages = try? LXMFPropagationDeposit.parseContainer(container).messages else { return [] }
        return messages.map { RNSHash.full(Data($0.dropLast(LXMFPropagationStamp.length))) }
    }
}

private let address = TestKeys.engine.destinationHash(for: .lxmfDelivery)
private let code = Data(repeating: 0x33, count: 32)
private let removal = NotifierRequest.remove(address: address, removalCode: code)
private let link = NotifierRequest.link(
    address: address, token: Data(repeating: 0x22, count: 32), removalCode: code, environment: .sandbox
)

@Suite("Requests to the notification service")
struct NotifierEngineTests {
    @Test("Link: asks for the path, identifies as the owner, sends one request and closes the link")
    func linksTheDevice() async throws {
        let harness = try await NotifierHarness()
        let service = NotifierAgent(node: harness.node)
        let answer = harness.ask(link)
        #expect(await eventually { harness.hasAskedForPath })
        #expect(service.linkRequests == 0, "no link before the announce with its cost")
        harness.node.send(try NotifierKeys.announce())
        #expect(try await answer.value == .done)
        let request = try #require(service.requests.first)
        #expect(service.requests.count == 1 && request.path == "/v1/link" && request.value == link.value)
        #expect(request.identity == TestKeys.engine.publicKey)
        #expect(await eventually { service.closedLinks == 1 })
        await harness.finish()
    }

    @Test("Remove and silent do not show who we are, also right after a link, and never share its Reticulum link")
    func staysAnonymous() async throws {
        let harness = try await NotifierHarness()
        let service = NotifierAgent(node: harness.node)
        let requests = [link, removal, .silent([Data(repeating: 4, count: 32)])]
        let answers = requests.map { harness.ask($0) }
        #expect(await eventually { harness.hasAskedForPath })
        harness.node.send(try NotifierKeys.announce())
        for answer in answers { #expect(try await answer.value == .done) }
        #expect(service.requests.count == 3 && Set(service.requests.map(\.link)).count == 3)
        for request in service.requests { #expect((request.identity != nil) == (request.path == "/v1/link")) }
        await harness.finish()
    }

    @Test("The answers of the service come through, and one in another format is none")
    func answers() async throws {
        let harness = try await NotifierHarness()
        let service = NotifierAgent(node: harness.node) { _ in .array([.int(3), .int(120)]) }
        let first = harness.ask(removal)
        #expect(await eventually { harness.hasAskedForPath })
        harness.node.send(try NotifierKeys.announce())
        #expect(try await first.value == .tooMany(seconds: 120))
        service.answer { _ in .string("sure") }
        await #expect(throws: NotifierError.noAnswer) { try await harness.ask(removal).value }
        await harness.finish()
    }

    @Test("Without a path, and without an answer, a request ends at its limit")
    func limit() async throws {
        let harness = try await NotifierHarness()
        let service = NotifierAgent(node: harness.node) { _ in nil }
        await #expect(throws: NotifierError.notSent) { try await harness.ask(removal, within: 0.5).value }
        harness.node.send(try NotifierKeys.announce())
        await #expect(throws: NotifierError.noAnswer) { try await harness.ask(removal, within: 1.5).value }
        #expect(service.requests.count == 1)
        #expect(await eventually { service.closedLinks == 1 })
        #expect(await harness.engine.core.notifier.exchanges.isEmpty)
        await harness.finish()
    }

    @Test("A cancelled request ends at once, and so does one when the engine stops")
    func ends() async throws {
        let harness = try await NotifierHarness()
        let cancelled = harness.ask(removal, within: 60)
        #expect(await eventually { harness.hasAskedForPath })
        cancelled.cancel()
        await #expect(throws: NotifierError.notSent) { try await cancelled.value }
        let stopped = harness.ask(removal, within: 60)
        for _ in 0 ..< 200 where await harness.engine.core.notifier.exchanges.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        await harness.engine.stop()
        await #expect(throws: NotifierError.notSent) { try await stopped.value }
        harness.node.stop()
    }

    @Test("A request cancelled after it left says so: the service may have heard it")
    func cancelledAfterSending() async throws {
        let harness = try await NotifierHarness()
        let service = NotifierAgent(node: harness.node) { _ in nil }
        let request = harness.ask(link, within: 60)
        #expect(await eventually { harness.hasAskedForPath })
        harness.node.send(try NotifierKeys.announce())
        #expect(await eventually { service.requests.count == 1 })
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        await harness.finish()
    }

    @Test("A request with an element of a wrong length is never sent")
    func invalid() async throws {
        let harness = try await NotifierHarness()
        await #expect(throws: NotifierError.invalidRequest) { try await harness.ask(.remove(address: Data(), removalCode: code)).value }
        #expect(!harness.hasAskedForPath)
        await harness.finish()
    }

    @Test("An engine for requests only announces nothing and asks no relay")
    func requestsOnly() async throws {
        let harness = try await NotifierHarness(identity: Identity()) { $0.sendsRequestsOnly = true }
        let service = NotifierAgent(node: harness.node)
        let answer = harness.ask(removal)
        #expect(await eventually { harness.hasAskedForPath })
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "Relay"))
        harness.node.send(try NotifierKeys.announce())
        #expect(try await answer.value == .done)
        try await Task.sleep(for: .milliseconds(500))
        #expect(service.requests.map(\.identity) == [nil])
        #expect(harness.node.parsed(.announce).isEmpty)
        #expect(harness.node.parsed(.linkRequest).allSatisfy { $0.packet.destinationHash == NotifierKeys.service.hash })
        #expect(await harness.engine.announceStamp() == nil)
        await harness.finish()
    }
}

@Suite("Messages without an alert")
struct SilentMessageTests {
    /// Starts an engine that knows the service, a peer that is away, and a relay.
    private func start(
        answer: @escaping @Sendable (NotifierAgent.Request) -> MsgPackValue? = { _ in .array([.int(0), .int(0)]) }
    ) async throws -> (harness: NotifierHarness, service: NotifierAgent, relay: LinkAgent) {
        let harness = try await NotifierHarness()
        let service = NotifierAgent(node: harness.node, answer: answer)
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeerAndRelay()
        await harness.engine.announceSilentMessages(to: NotifierKeys.service)
        return (harness, service, relay)
    }

    /// Sends a receipt.
    private func sendReceipt(_ harness: NotifierHarness, id: UUID = UUID()) async {
        await harness.engine.core.sendDeliveryReceipt(
            id: id, to: PeerFactory.destination, messageHashes: [Data(repeating: 7, count: 32)], issuedAt: Date(),
            retryUntil: Date().addingTimeInterval(3600)
        )
    }

    @Test("A receipt, a reaction, a photo and a status are named before the relay gets them; a text is not")
    func namesTheRightOnes() async throws {
        let (harness, service, relay) = try await start()
        harness.node.send(try NotifierKeys.announce())
        let (core, peer, until) = (harness.engine.core, PeerFactory.destination, Date().addingTimeInterval(3600))
        await sendReceipt(harness)
        await core.sendReaction(
            id: UUID(), to: peer, target: Data(repeating: 8, count: 32), change: .react(emoji: "👍", replacing: false),
            issuedAt: Date(), retryUntil: until
        )
        await core.sendProfileMessage(id: UUID(), to: peer, payload: .invalidation(revision: 5), issuedAt: Date(), retryUntil: until)
        await core.sendStatusMessage(id: UUID(), to: peer, payload: .removal(revision: 5), issuedAt: Date(), retryUntil: until)
        #expect(await eventually(timeout: 40) { transientIDs(relay).count == 4 })
        #expect(Set(service.silenced) == Set(transientIDs(relay)))

        await harness.engine.send(id: UUID(), to: peer, content: "Something to read")
        #expect(await eventually(timeout: 40) { transientIDs(relay).count == 5 })
        #expect(service.silenced.count == 4)
        #expect(service.requests.allSatisfy { $0.identity == nil })
        await harness.finish()
    }

    @Test("Without the choice of the user the service hears nothing", arguments: [false, true])
    func offMeansNothing(wasOn: Bool) async throws {
        let (harness, service, relay) = try await start()
        if !wasOn { harness.node.send(try NotifierKeys.announce()) }
        await harness.engine.announceSilentMessages(to: nil)
        await sendReceipt(harness)
        #expect(await eventually(timeout: 40) { transientIDs(relay).count == 1 })
        #expect(service.linkRequests == 0 && !harness.hasAskedForPath)
        await harness.finish()
    }

    @Test("A service that does not answer holds a message up for five seconds at most, once")
    func neverHoldsUp() async throws {
        let (harness, service, relay) = try await start { _ in nil }
        harness.node.send(try NotifierKeys.announce())
        await sendReceipt(harness)
        #expect(await eventually(timeout: 40) { !service.silenced.isEmpty })
        #expect(transientIDs(relay).isEmpty)
        let asked = Date()
        #expect(await eventually(timeout: 40) { transientIDs(relay) == service.silenced })
        #expect(Date().timeIntervalSince(asked) < 7)
        #expect(service.requests.count == 1)
        await harness.finish()
    }

    @Test("A message whose wait is over because the switch went off leaves at once")
    func switchedOff() async throws {
        let (harness, service, relay) = try await start { _ in nil }
        harness.node.send(try NotifierKeys.announce())
        await sendReceipt(harness)
        #expect(await eventually(timeout: 40) { !service.silenced.isEmpty })
        await harness.engine.announceSilentMessages(to: nil)
        #expect(await eventually(timeout: 3) { transientIDs(relay).count == 1 })
        await harness.finish()
    }

    @Test("Only what clearly holds nothing to read counts")
    func classification() throws {
        func message(_ fields: [MsgPackPair]?, _ content: String = "") throws -> LXMFMessage {
            LXMFMessage(
                destinationHash: PeerFactory.destination, sourceHash: address, timestamp: 1, content: content, fields: try #require(fields)
            )
        }
        let hashes = [Data(repeating: 7, count: 32)]
        let silent: [[MsgPackPair]?] = [
            try LXMFDeliveryReceipt.receiptFields(messageHashes: hashes),
            ReactionChange.react(emoji: "👍", replacing: false).fields(target: hashes[0]),
            ReactionChange.remove.fields(target: hashes[0]),
            ProfilePayload.invalidation(revision: 1).fields, ProfilePayload.request(heldRevision: 0).fields,
            StatusPayload.removal(revision: 1).fields,
        ]
        for fields in silent { #expect(EngineCore.needsNoAlert(try message(fields))) }

        let later = { (type: String) in [
            MsgPackPair(key: .int(0xFB), value: .string(type)), MsgPackPair(key: .int(0xFC), value: .binary(Data([0x91, 0x63]))),
        ] }
        for fields in [[], LXMFDeliveryReceipt.markerFields(), LXMFProfilePhoto.markerFields(), later(LXMFDeliveryReceipt.customType), later("somebody.else"), later(LXMFProfilePhoto.customType)] {
            #expect(!EngineCore.needsNoAlert(try message(fields, "Read me")))
        }
    }
}
