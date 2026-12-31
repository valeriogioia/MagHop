// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// A text too long for one packet: it goes over a link.
let textOverALink = String(repeating: "Field notes from the ridge. ", count: 60)

/// An engine with the app's timings on a manual clock, connected to a fake node that plays the
/// recipient and a relay. The clock moves in steps of 1 s, so times have that precision.
struct WaitHarness {
    let engine: LXMFMessengerEngine
    let node: FakeNode
    let port: UInt16
    let events: EventLog
    let clock: ManualClock
    let relay: LinkAgent
    static let north = RelayFactory.destination(RelayKeys.north)

    /// Starts them with the recipient and, unless told otherwise, the relay heard.
    ///
    /// - Parameters:
    ///   - hops: Hops to the recipient.
    ///   - relayMode: How the relay answers.
    ///   - hearsRelay: Whether the relay announced itself.
    ///   - change: Changes the configuration.
    static func start(
        hops: Int = 2, relayMode: LinkAgent.Mode = .answer, hearsRelay: Bool = true,
        _ change: (inout EngineConfiguration) -> Void = { _ in }
    ) async throws -> WaitHarness {
        let app = EngineConfiguration()
        var configuration = testConfiguration()
        configuration.relayDelay = app.relayDelay
        configuration.proofTimeout = app.proofTimeout
        configuration.pathTimeout = app.pathTimeout
        configuration.pathRequestRetryTimes = app.pathRequestRetryTimes
        configuration.pathRequestBackoff = app.pathRequestBackoff
        configuration.pathRequestGate = app.pathRequestGate
        configuration.deliveryWindow = app.deliveryWindow
        change(&configuration)
        let clock = ManualClock(start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let node = try FakeNode()
        let port = try await node.start()
        var logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { line in print("LOG \(line)") }
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now,
            logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Wait", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        let relay = LinkAgent(node: node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, mode: relayMode)
        var announce = PeerFactory.relayed(try PeerFactory.announce(emitted: clock.now()))
        announce[1] = UInt8(hops - 1)
        node.send(announce)
        #expect(await eventually { !events.peers.isEmpty })
        if hearsRelay {
            node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
            #expect(await eventually { !events.relaysHeard.isEmpty })
        }
        return WaitHarness(engine: engine, node: node, port: port, events: events, clock: clock, relay: relay)
    }

    /// Sends a message now.
    @discardableResult
    func send(_ text: String = "Are you there?", directOnly: Bool = false) async -> UUID {
        let id = UUID()
        await engine.send(
            id: id, to: PeerFactory.destination, content: text, attachments: LXMFAttachmentFields(), directOnly: directOnly,
            sentAt: clock.now(), retryUntil: nil
        )
        return id
    }

    /// Moves the clock until `condition` and returns the seconds it took, or nil after `limit`.
    func seconds(upTo limit: TimeInterval = 120, until condition: @Sendable () -> Bool) async -> TimeInterval? {
        let start = clock.now()
        guard await clock.advance(upTo: limit, until: condition) else { return nil }
        return clock.now().timeIntervalSince(start)
    }

    /// Sends a message, leaves it unanswered, and returns the seconds until a relay stored it.
    func secondsToStorage(_ text: String = "Are you there?") async -> TimeInterval? {
        let id = await send(text)
        return await seconds { events.outbound(id).contains(where: isStored) }
    }

    /// The direct copies the node saw.
    var copies: [Packet] { messagesToPeer(node) }

    /// The deposits the relay received.
    var deposits: Int { relay.data.count + relay.resources.count }

    /// The link requests to the recipient.
    var linksToPeer: Int {
        node.parsed(.linkRequest).filter { $0.packet.destinationHash == PeerFactory.destination }.count
    }

    /// Answers one copy with the recipient's proof.
    func prove(_ packet: Packet) throws {
        node.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: TestKeys.peer)))
    }

    /// The first copy of a message, once the node has it. Other messages do not count: an earlier one
    /// that waits for its answer is repeated as soon as the recipient shows that it is there.
    func firstCopy(of id: UUID) async throws -> Packet {
        #expect(await eventually { events.outbound(id).contains(where: isSent) })
        let hash = try #require(await engine.core.outbound[id]?.packetHashes.first)
        #expect(await eventually { copies.contains { $0.packetHash == hash } })
        return try #require(copies.first { $0.packetHash == hash })
    }

    /// Whether a message was prepared for a relay, sent to one or stored there. The number of deposits
    /// does not tell: one of an earlier message may still be on its way.
    func wentToRelay(_ id: UUID) -> Bool {
        !events.outbound(id).allSatisfy { $0 == .queued || isSent($0) || isDelivered($0) }
    }

    /// Sends a message whose first copy is proved `delay` seconds after it left.
    func sendAnswered(after delay: TimeInterval) async throws -> UUID {
        let id = await send()
        let copy = try await firstCopy(of: id)
        for _ in 0 ..< Int(delay) { await clock.step() }
        if delay != delay.rounded(.down) { await clock.step(by: delay - delay.rounded(.down)) }
        try prove(copy)
        #expect(await eventually { events.outbound(id).contains(where: isDelivered) })
        return id
    }

    /// Stops the engine and the node.
    func finish() async {
        relay.stop()
        await engine.stop()
        node.stop()
    }
}

/// When a message goes to a relay, and what goes on beside it.
@Suite("A relay after about 3 seconds, or 10 for what needs a link", .serialized)
struct RelaySoonerTests {
    @Test("A sleeping recipient: one copy, the relay after 3 s, the other copies at 30 and 60 s, then nothing")
    func sleepingRecipient() async throws {
        let harness = try await WaitHarness.start()
        let id = await harness.send()
        let taken = try #require(await harness.seconds { harness.events.outbound(id).contains(where: isStored) })
        #expect(taken >= 3 && taken <= 6, "\(taken)")
        #expect(harness.copies.count == 1)
        // The first copy left at 0 s, the wait ended at `taken`.
        let second = try #require(await harness.seconds { harness.copies.count == 2 })
        #expect((29 ... 32).contains(taken + second), "\(taken + second)")
        let third = try #require(await harness.seconds { harness.copies.count == 3 })
        #expect((29 ... 32).contains(third), "\(third)")
        await harness.clock.pass(100)
        #expect(harness.copies.count == 3)
        #expect(harness.deposits == 1)
        // The recipient got the last copy after all, and an earlier one: delivered once, for good.
        try harness.prove(harness.copies[2])
        try harness.prove(harness.copies[0])
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.clock.pass(5)
        #expect(harness.events.outbound(id).filter(isDelivered).count == 1)
        #expect(harness.events.outbound(id).last.map(isDelivered) == true)
        await harness.finish()
    }

    @Test("A recipient that answers in time costs the relay nothing", arguments: [0.2, 1, 2])
    func answersInTime(delay: TimeInterval) async throws {
        let harness = try await WaitHarness.start()
        let id = try await harness.sendAnswered(after: delay)
        await harness.clock.pass(40)
        #expect(harness.copies.count == 1)
        // The inbox checks have their own link to the relay.
        #expect(harness.deposits == 0)
        #expect(!harness.wentToRelay(id))
        #expect(await harness.engine.core.preparationTasks.isEmpty)
        await harness.finish()
    }

    @Test("The deposit is prepared 1.5 s before the wait ends, not earlier, and a proof stops that work")
    func preparation() async throws {
        // A stamp nobody finds in time.
        let harness = try await WaitHarness.start { $0.minimumRelayStampCost = 60 }
        // The link of the inbox check that follows the connect.
        #expect(await harness.seconds { harness.relay.linkRequests == 1 } != nil)
        let links = harness.relay.linkRequests
        let id = await harness.send()
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        await harness.pass(1)
        #expect(await harness.engine.core.preparationTasks.isEmpty)
        await harness.pass(1)
        #expect(await harness.engine.core.preparationTasks[id] != nil)
        // Nothing of it shows while the recipient may still answer.
        #expect(harness.events.outbound(id).last.map(isSent) == true)
        #expect(harness.relay.linkRequests == links, "preparing sends nothing")
        try harness.prove(try #require(harness.copies.first))
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(await harness.engine.core.preparationTasks.isEmpty)
        await harness.finish()
    }

    @Test("A stamp that takes longer than the wait only delays the deposit, and an answer meanwhile stops it")
    func slowStamp() async throws {
        // A stamp nobody finds in time, as on a slow phone.
        let harness = try await WaitHarness.start { $0.minimumRelayStampCost = 60 }
        let id = await harness.send()
        #expect(await harness.seconds { harness.events.outbound(id).contains(.preparing) } != nil)
        await harness.clock.pass(10)
        #expect(harness.deposits == 0)
        #expect(!harness.events.outbound(id).contains { if case .failed = $0 { true } else { false } })
        #expect(await harness.engine.core.preparationTasks[id] != nil)
        try harness.prove(try #require(harness.copies.first))
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(await harness.engine.core.preparationTasks.isEmpty)
        await harness.clock.pass(5)
        #expect(harness.deposits == 0)
        await harness.finish()
    }

    @Test("The deposit is not prepared before the measured answer is a second late")
    func preparationAfterTheUsualAnswer() async throws {
        let harness = try await WaitHarness.start()
        let core = harness.engine.core
        let peer = PeerFactory.destination
        #expect(await core.relayPreparationLead(for: peer, delay: 3) == 1.5)
        for _ in 0 ..< 2 { _ = try await harness.sendAnswered(after: 2) }
        #expect(await core.relayDelay(for: peer) == 4)
        #expect(await core.relayPreparationLead(for: peer, delay: 4) == 1)
        // The work can begin with the end of the wait only: a stamp found later leaves later.
        #expect(await core.relayPreparationLead(for: peer, delay: 2) == 0)
        await harness.finish()
    }

    @Test("Off during the wait stops the preparation, and the message makes its full direct attempts")
    func offDuringTheWait() async throws {
        let harness = try await WaitHarness.start { $0.minimumRelayStampCost = 60 }
        let id = await harness.send()
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        await harness.pass(2)
        #expect(await harness.engine.core.preparationTasks[id] != nil)
        await harness.engine.setRelayChoice(.off, previous: nil)
        #expect(await harness.engine.core.preparationTasks.isEmpty)
        #expect(await harness.seconds { harness.copies.count == 3 } != nil)
        #expect(harness.events.outbound(id).allSatisfy { $0 == .queued || isSent($0) })
        await harness.finish()
    }

    @Test("A proof while the relay does not answer ends the message, its deposit and its copies")
    func proofBesideTheRelay() async throws {
        let harness = try await WaitHarness.start(relayMode: .silent)
        let id = await harness.send()
        #expect(await harness.seconds { harness.events.outbound(id).contains(.sendingToRelay(node: WaitHarness.north)) } != nil)
        try harness.prove(try #require(harness.copies.first))
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        await harness.clock.pass(70)
        #expect(harness.events.outbound(id).last.map(isDelivered) == true)
        #expect(harness.copies.count == 1)
        await harness.finish()
    }

    @Test("Stop sending, which a delivery receipt causes too, ends the copies of a stored message")
    func stopAfterStorage() async throws {
        let harness = try await WaitHarness.start()
        let id = await harness.send()
        #expect(await harness.seconds { harness.events.outbound(id).contains(where: isStored) } != nil)
        await harness.engine.stopSending(id: id)
        await harness.clock.pass(70)
        #expect(harness.copies.count == 1)
        await harness.finish()
    }

    @Test("A new route found after the second copy brings the third one forward, once, also when stored")
    func newRouteAfterStorage() async throws {
        let harness = try await WaitHarness.start()
        let id = await harness.send()
        #expect(await harness.seconds { harness.events.outbound(id).contains(where: isStored) } != nil)
        #expect(await harness.seconds { harness.copies.count == 2 } != nil)
        let node = harness.node
        #expect(await eventually { node.parsed(.data).contains {
            PathRequest(data: $0.packet.data)?.destinationHash == PeerFactory.destination
        } })
        // Two new announces, as from two servers of the node: one retransmission.
        for _ in 0 ..< 2 {
            node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now())))
            await harness.clock.step()
        }
        let third = try #require(await harness.seconds { harness.copies.count == 3 })
        #expect(third <= 6, "\(third)")
        await harness.clock.pass(70)
        #expect(harness.copies.count == 3)
        #expect(harness.deposits == 1)
        await harness.finish()
    }

    @Test("Up to 4 hops the relay comes after 3 s, or 10 s for a long text, on a longer route after 15 s at most", arguments: [(4, 3.0), (15, 15.0)], [false, true])
    func longestWait(route: (hops: Int, wait: TimeInterval), isLong: Bool) async throws {
        let harness = try await WaitHarness.start(hops: route.hops)
        let id = await harness.send(isLong ? textOverALink : "Are you there?")
        let taken = try #require(await harness.seconds { harness.events.outbound(id).contains(where: isStored) })
        let wait = isLong ? max(route.wait, 10) : route.wait
        #expect(taken >= wait && taken <= wait + 4, "\(taken)")
        #expect(harness.deposits == 1)
        // What no relay may take keeps the pace of its copies.
        #expect(await harness.engine.core.relayDelay(for: PeerFactory.destination, isCapped: false) == (route.hops == 4 ? 3 : 69))
        if !isLong {
            // The other copies still go beside the relay.
            #expect(await harness.seconds { harness.copies.count == 3 } != nil)
        }
        await harness.finish()
    }

    @Test("The size of a 20 MB message is counted once, not at every check whether a relay takes it")
    func sizeCountedOnce() async throws {
        let harness = try await WaitHarness.start()
        let core = harness.engine.core
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "Video",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail.mp4", data: Data(repeating: 7, count: 20_000_000))]),
            directOnly: false, sentAt: harness.clock.now(), retryUntil: nil
        )
        #expect(await eventually { harness.linksToPeer == 1 })
        await harness.pass(9)
        let message = try #require(await core.outbound[id])
        let known = try #require(message.packedSize)
        // Exact, also with the stamp a recipient may ask for.
        #expect(try known == message.message.packedLength())
        var stamped = message
        stamped.stamp = Data(count: LXMFMessage.stampLength)
        let expected = LXMFPropagatedMessage.stampedLength(packedLength: try message.message.packedLength(withStamp: true))
        #expect(await core.depositSizeEstimate(stamped) == expected)
        await harness.finish()
    }

    @Test("A longer route waits longer, until its answers are measured")
    func routeLength() async throws {
        let harness = try await WaitHarness.start(hops: 6)
        let core = harness.engine.core
        let peer = PeerFactory.destination
        #expect(await core.relayDelay(for: peer) == 15)
        let taken = try #require(await harness.secondsToStorage())
        #expect(taken >= 15 && taken <= 18, "\(taken)")
        // Fast answers prove that the hops are no slow ones.
        _ = try await harness.sendAnswered(after: 1)
        #expect(await core.relayDelay(for: peer) == 15)
        _ = try await harness.sendAnswered(after: 1)
        #expect(await core.relayDelay(for: peer) == 3)
        await harness.finish()
    }

    @Test("A long route measured as slow keeps twice its fastest answer, over 15 s")
    func slowLongRoute() async throws {
        let harness = try await WaitHarness.start(hops: 15)
        for _ in 0 ..< 2 { _ = try await harness.sendAnswered(after: 12) }
        #expect(await harness.engine.core.relayDelay(for: PeerFactory.destination) == 24)
        let taken = try #require(await harness.secondsToStorage())
        #expect(taken >= 24 && taken <= 27, "\(taken)")
        await harness.finish()
    }

    @Test("A route measured as slow gets twice its fastest answer; one late proof alone changes nothing")
    func slowRoute() async throws {
        let harness = try await WaitHarness.start()
        let core = harness.engine.core
        let peer = PeerFactory.destination
        // A phone that woke up after 9 s.
        _ = try await harness.sendAnswered(after: 9)
        #expect(await core.relayDelay(for: peer) == 3)
        _ = try await harness.sendAnswered(after: 8)
        #expect(await core.relayDelay(for: peer) == 16)
        // An answer after 14 s is in time now.
        let id = try await harness.sendAnswered(after: 14)
        #expect(!harness.wentToRelay(id))
        // One fast answer ends that. Of the slow ones before, 5 s count, and 1 s more.
        _ = try await harness.sendAnswered(after: 1)
        #expect(await core.relayDelay(for: peer) == 6)
        await harness.finish()
    }

    @Test("When the answers vary, the wait ends 1 s after the slowest recent one at the earliest")
    func varyingAnswers() async throws {
        let harness = try await WaitHarness.start()
        let core = harness.engine.core
        let peer = PeerFactory.destination
        _ = try await harness.sendAnswered(after: 1)
        _ = try await harness.sendAnswered(after: 3)
        #expect(await core.relayDelay(for: peer) == 4)
        // Work for a relay only once the answer is later than that.
        #expect(await core.relayPreparationLead(for: peer, delay: 4) == 0)
        let id = await harness.send()
        await harness.pass(3)
        #expect(await core.preparationTasks[id] == nil)
        #expect(await core.outbound[id]?.deposits.isEmpty == true)
        try harness.prove(try await harness.firstCopy(of: id))
        #expect(await eventually { harness.events.outbound(id).last.map(isDelivered) == true })
        #expect(!harness.wentToRelay(id))
        // The slowest of the last four answers counts, not one before them.
        for _ in 0 ..< 4 { _ = try await harness.sendAnswered(after: 1) }
        #expect(await core.relayDelay(for: peer) == 3)
        await harness.finish()
    }

    @Test("What does not fit one packet goes to a relay after 10 s", arguments: ["photo", "file", "voice", "long text"])
    func longerWaitOverALink(kind: String) async throws {
        let harness = try await WaitHarness.start()
        let bytes = Data(repeating: 7, count: 5_000)
        let attachments = switch kind {
        case "photo": LXMFAttachmentFields(image: .init(format: "jpg", data: bytes))
        case "file": LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: bytes)])
        case "voice": LXMFAttachmentFields(audio: .init(mode: LXMFAudioMode.opusOgg, data: bytes))
        default: LXMFAttachmentFields()
        }
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: kind == "long text" ? textOverALink : "", attachments: attachments, directOnly: false,
            sentAt: harness.clock.now(), retryUntil: nil
        )
        let taken = try #require(await harness.seconds { harness.events.outbound(id).contains(where: isStored) })
        #expect((10 ... 14).contains(taken), "\(taken)")
        await harness.finish()
    }

    @Test("Ten messages to a sleeping contact: one deposit each over one link, at most three copies each")
    func noStorm() async throws {
        let harness = try await WaitHarness.start()
        // The link of the inbox check that follows the connect.
        #expect(await harness.seconds { harness.relay.linkRequests == 1 } != nil)
        var ids: [UUID] = []
        for number in 0 ..< 10 { ids.append(await harness.send("Message \(number)")) }
        let sent = ids
        #expect(await harness.seconds { sent.allSatisfy { harness.events.outbound($0).contains(where: isStored) } } != nil)
        #expect(harness.copies.count == 10)
        #expect(harness.relay.linkRequests <= 2)
        await harness.clock.pass(120)
        #expect(harness.copies.count == 30)
        #expect(harness.deposits == 10)
        await harness.finish()
    }

    @Test("Without a relay that may take the message, all three copies come first", arguments: ["off", "direct only", "none", "never heard"])
    func directWay(relays: String) async throws {
        let harness = try await WaitHarness.start(hearsRelay: relays != "none")
        if relays == "off" { await harness.engine.setRelayChoice(.off, previous: nil) }
        if relays == "never heard" { await harness.engine.setRelayChoice(.specific(Data(repeating: 0x3D, count: 16)), previous: nil) }
        let id = await harness.send(directOnly: relays == "direct only")
        let start = harness.clock.now()
        #expect(await harness.seconds { harness.copies.count == 3 } != nil)
        let elapsed = harness.clock.now().timeIntervalSince(start)
        #expect((59 ... 64).contains(elapsed), "\(elapsed)")
        #expect(harness.events.outbound(id).allSatisfy { $0 == .queued || isSent($0) }, "\(harness.events.outbound(id))")
        await harness.clock.pass(45)
        #expect(!harness.events.outbound(id).contains { isStored($0) || $0 == .sendingToRelay(node: WaitHarness.north) })
        #expect(harness.deposits == 0)
        await harness.finish()
    }

    @Test("The time the device was suspended is not time without an answer")
    func suspension() async throws {
        let harness = try await WaitHarness.start()
        let id = await harness.send()
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        await harness.clock.step()
        // Awake it waits 3 s in all. With the time asleep that stays well below the 30 s after which
        // a second copy leaves, which would put off the relay.
        await harness.clock.step(by: 15)
        #expect(harness.events.outbound(id).last.map(isSent) == true)
        let rest = try #require(await harness.seconds { harness.events.outbound(id).contains(where: isStored) })
        #expect(rest >= 1 && rest <= 5, "\(rest)")
        await harness.finish()
    }

    @Test("A message resumed after a stop is sent directly again before it goes to a relay")
    func resumed() async throws {
        let harness = try await WaitHarness.start()
        let id = UUID()
        let sentAt = harness.clock.now()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Back soon", sentAt: sentAt, retryUntil: nil)
        #expect(await eventually { harness.events.outbound(id).contains(where: isSent) })
        await harness.clock.step()
        await harness.engine.stop()
        for _ in 0 ..< 15 { harness.clock.advance(by: 1) }
        await harness.engine.start(
            endpoint: NodeEndpoint(host: "127.0.0.1", port: harness.port), displayName: "Wait", knownPeers: []
        )
        #expect(await eventually { harness.node.connections == 2 })
        await harness.engine.resume(
            id: id, to: PeerFactory.destination, content: "Back soon", sentAt: sentAt, retryUntil: nil, lastAttemptAt: sentAt
        )
        // The path to the relay on the new connection.
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await harness.seconds { harness.copies.count == 2 } != nil)
        #expect(!harness.events.outbound(id).contains(.sendingToRelay(node: WaitHarness.north)))
        #expect(await harness.seconds(upTo: 20) { harness.events.outbound(id).contains(where: isStored) } != nil)
        await harness.finish()
    }

    // MARK: Messages over a link

    @Test("A long message goes to the relay when the link is not answered, and is not sent again after that")
    func longMessage() async throws {
        let harness = try await WaitHarness.start()
        let taken = try #require(await harness.secondsToStorage(textOverALink))
        #expect(taken >= 10 && taken <= 14, "\(taken)")
        await harness.clock.pass(60)
        #expect(harness.linksToPeer == 1)
        #expect(harness.deposits == 1)
        await harness.finish()
    }

    @Test("A recipient whose large packets were lost is no silent one: its next link has the full wait")
    func largePacketsLost() async throws {
        let harness = try await WaitHarness.start()
        harness.node.send(try PeerFactory.serverPresentation())
        let core = harness.engine.core
        for _ in 0 ..< 500 where await core.tunnelServerInfo.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let peer = LinkAgent(
            node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue,
            maximumMTU: LinkRequest.maximumMTU, largestPacket: LinkRequest.defaultMTU
        )
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [.init(name: "Trail map.bin", data: Data(repeating: 7, count: 60_000))]),
            directOnly: false, sentAt: harness.clock.now(), retryUntil: nil
        )
        #expect(await eventually { harness.node.packets.contains { $0.raw.count > LinkRequest.defaultMTU } })
        // From now on the recipient does not answer.
        peer.stop()
        #expect(await harness.seconds { harness.linksToPeer == 2 } != nil)
        let wait = try #require(await harness.seconds {
            harness.events.outbound(id).contains(.sendingToRelay(node: WaitHarness.north))
        })
        #expect(wait >= 9 && wait <= 14, "\(wait)")
        await harness.finish()
    }

    @Test("A link that opens before the deposit left takes the long message, and nothing goes to the relay")
    func linkBeforeDeposit() async throws {
        let harness = try await WaitHarness.start(relayMode: .silent)
        let id = await harness.send(textOverALink)
        #expect(await harness.seconds { harness.events.outbound(id).contains(.sendingToRelay(node: WaitHarness.north)) } != nil)
        #expect(harness.linksToPeer == 1)
        // The recipient wakes up and answers the second link, tried beside the relay.
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        #expect(await harness.seconds { harness.events.outbound(id).contains(where: isDelivered) } != nil)
        #expect(harness.linksToPeer == 2)
        #expect(peer.resources.count == 1)
        #expect(harness.deposits == 0)
        await harness.clock.pass(30)
        #expect(harness.events.outbound(id).last.map(isDelivered) == true)
        peer.stop()
        await harness.finish()
    }

    @Test("A link that opens but cannot deliver takes the message back from the relay only twice")
    func linkWithoutDelivery() async throws {
        let harness = try await WaitHarness.start(relayMode: .silent)
        let id = await harness.send(textOverALink)
        #expect(await harness.seconds { harness.events.outbound(id).contains(.sendingToRelay(node: WaitHarness.north)) } != nil)
        await harness.engine.core.exhaustLinkTakeBacks(id)
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        // The first request is given up after 18 s, 6 s and 6 s for each of its 2 hops.
        #expect(await harness.seconds(upTo: 30) { harness.linksToPeer == 2 } != nil)
        await harness.clock.pass(3)
        #expect(harness.linksToPeer == 2)
        #expect(peer.resources.isEmpty)
        #expect(!harness.events.outbound(id).contains(where: isDelivered))
        #expect(await harness.engine.core.outbound[id]?.stage == .relay)
        peer.stop()
        await harness.finish()
    }
}

extension EngineCore {
    /// Puts a message in the state it has after links that opened took it back in vain.
    fileprivate func exhaustLinkTakeBacks(_ id: UUID) {
        outbound[id]?.linkTakeBacks = max(1, configuration.directLinkAttempts)
    }
}

/// The recipient of a message that came both directly and through a relay.
@Suite("Both copies of a message arrive", .serialized)
struct BothCopiesTests {
    /// The peer's message to the engine as LXMF bytes.
    private func packed(_ fields: LXMFAttachmentFields) throws -> LXMFMessage.Packed {
        try LXMFMessage(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery), sourceHash: PeerFactory.destination,
            timestamp: 1_796_900_000, content: "Twice", fields: fields.pairs
        ).pack(signer: TestKeys.peer)
    }

    /// Fields with a photo and a file.
    private let attachments = LXMFAttachmentFields(
        image: .init(format: "jpg", data: AttachmentSamples.jpeg(width: 60, height: 40)),
        files: [.init(name: "Trail notes.txt", data: Data("Bring a lamp".utf8))]
    )

    @Test("The engine reports it once, in either order, also with attachments", arguments: [false, true], [false, true])
    func engine(relayFirst: Bool, withAttachments: Bool) async throws {
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        let message = try packed(withAttachments ? attachments : LXMFAttachmentFields())
        let direct: DeliveryRoute = withAttachments ? .direct : .opportunistic
        let link = Data(repeating: 7, count: 16)
        for (index, route) in (relayFirst ? [.propagated, direct] : [direct, .propagated]).enumerated() {
            let reported = await engine.core.deliver(message.bytes, linkID: link, linkIdentity: nil, route: route, at: Date())
            #expect(reported == (index == 0))
        }
        #expect(await eventually { events.received.count == 1 })
        #expect(events.received.first?.messageHash == message.hash)
        #expect(events.received.first?.route == (relayFirst ? .propagated : direct))
    }

    @MainActor
    @Test("The app keeps, counts and notifies it once, also when the second copy comes after a relaunch", arguments: [false, true], [false, true])
    func app(relayFirst: Bool, withAttachments: Bool) async throws {
        let directory = try TemporaryDirectory()
        let peer = Fixture.destination(1)
        let routes: [DeliveryRoute] = relayFirst ? [.propagated, .direct] : [.direct, .propagated]
        /// One copy as the engine reports it.
        func copy(_ route: DeliveryRoute) -> InboundMessage {
            InboundMessage(
                messageHash: Fixture.hash(1), source: peer, sentAt: Date(), receivedAt: Date(), title: "", content: "Twice",
                signature: .valid, route: route, attachments: withAttachments ? attachments : LXMFAttachmentFields()
            )
        }
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
        do {
            let store = try MessengerStore(directory: directory.url)
            let model = MessengerModel(engine: engine, store: store)
            let notifier = RecordingNotifier()
            model.enableNotifications(notifier)
            model.handle(.received(copy(routes[0])))
            model.handle(.received(copy(routes[1])))
            await expectEventually { notifier.delivered.count == 1 }
            #expect(store.messages(with: peer).count == 1)
            #expect(notifier.badges.last == 1)
            try store.flush()
        }
        // A new engine has no memory of the first copy: the store has.
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: engine, store: store)
        let notifier = RecordingNotifier()
        model.enableNotifications(notifier)
        #expect(notifier.badges == [1])
        model.handle(.received(copy(routes[1])))
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.messages(with: peer).count == 1)
        #expect(store.messages(with: peer).first?.attachments?.count == (withAttachments ? 2 : nil))
        #expect(notifier.delivered.isEmpty)
        #expect(notifier.badges == [1])
    }
}
