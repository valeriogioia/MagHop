// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing
import os

/// Plays a relay that takes deposits and hands them out as LXMF 1.3.2 does: `/get` lists the
/// transient IDs, sends the wanted messages without their stamps, and deletes the `haves`.
private final class StoreAgent: @unchecked Sendable {
    /// One deposited message.
    struct Deposit: Sendable {
        let stamped: Data
        /// The test's clock when it arrived.
        let at: Date

        var sealed: Data { Data(stamped.dropLast(LXMFPropagationStamp.length)) }
        var transientID: Data { RNSHash.full(sealed) }
    }

    private struct State: @unchecked Sendable {
        var responder: LinkResponder
        var cursor: Int
        var isAway: Bool
        var isHolding = false
        var held: [Data] = []
        var deposits: [Deposit] = []
        var stored: [Data: Data] = [:]
        var requests: [LXMFPropagationSync.Request] = []
    }

    private let node: FakeNode
    private let clock: ManualClock
    private let state: OSAllocatedUnfairLock<State>
    private var task: Task<Void, Never>?

    /// Starts the relay of `identity`, silent while `isAway`.
    init(node: FakeNode, identity: Identity, clock: ManualClock, isAway: Bool = false) {
        self.node = node
        self.clock = clock
        let responder = LinkResponder(
            identity: identity, fullName: KnownAspect.lxmfPropagation.rawValue, linkCost: 0, proveDataPackets: true, rejectResources: false
        )
        state = OSAllocatedUnfairLock(initialState: State(responder: responder, cursor: node.packets.count, isAway: isAway))
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.pump()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    deinit {
        task?.cancel()
    }

    /// The messages left here, copies included, in order.
    var deposits: [Deposit] {
        state.withLock { $0.deposits }
    }

    /// The `/get` requests answered so far.
    var requests: [LXMFPropagationSync.Request] {
        state.withLock { $0.requests }
    }

    /// The transient IDs asked for so far.
    var wanted: [Data] {
        requests.flatMap { request -> [Data] in if case .download(let wants, _, _) = request { wants } else { [] } }
    }

    /// The relay answers again, or stops answering.
    func setAway(_ isAway: Bool) {
        state.withLock { $0.isAway = isAway }
    }

    /// Keeps the answers to `/get` back until `release()`.
    func hold() {
        state.withLock { $0.isHolding = true }
    }

    /// Sends the answers kept back.
    func release() {
        let answers = state.withLock { state in
            defer { state.held = [] }
            state.isHolding = false
            return state.held
        }
        answers.forEach(node.send)
    }

    /// Holds a sealed message for its recipient.
    func store(_ sealed: Data) {
        state.withLock { $0.stored[RNSHash.full(sealed)] = sealed }
    }

    /// The deposits in a container.
    private static func messages(in container: Data) -> [Data] {
        guard let items = (try? MsgPack.decode(container))?.arrayValue, items.count == 2 else { return [] }
        return (items[1].arrayValue ?? []).compactMap(\.binaryValue)
    }

    /// Answers one `/get` request.
    private static func answer(_ request: LXMFPropagationSync.Request, from stored: inout [Data: Data]) -> [Data] {
        switch request {
        case .list:
            return Array(stored.keys)
        case .purge(let haves):
            haves.forEach { stored[$0] = nil }
            return []
        case .download(let wants, let haves, _):
            haves.forEach { stored[$0] = nil }
            return wants.compactMap { stored[$0] }
        }
    }

    /// Handles the packets that arrived since the last call.
    private func pump() {
        let packets = node.packets
        let time = clock.now()
        let outgoing: [Data] = state.withLock { state in
            var outgoing: [Data] = []
            let start = min(state.cursor, packets.count)
            state.cursor = packets.count
            for received in packets[start...] {
                guard let packet = try? Packet(raw: LinkAgent.lastHop(received.raw)), state.responder.isAddressed(packet),
                      !state.isAway else { continue }
                if packet.packetType == .data, packet.context == LinkPacket.Context.request {
                    guard let session = state.responder.sessions[packet.destinationHash],
                          let plaintext = session.decrypt(packet.data),
                          let items = (try? MsgPack.decode(plaintext))?.arrayValue, items.count == 3,
                          let request = try? LXMFPropagationSync.Request(value: items[2]) else { continue }
                    state.requests.append(request)
                    let result = Self.answer(request, from: &state.stored)
                    let id = Data(LinkPacket.packetHash(of: packet).prefix(RNSHash.truncatedLength))
                    guard let payload = try? MsgPack.encode(.array([.binary(id), .array(result.map { .binary($0) })])) else { continue }
                    let answer = LinkPacket.build(
                        destination: session.linkID, packetType: .data, context: LinkPacket.Context.response,
                        payload: session.encrypt(payload)
                    )
                    if state.isHolding {
                        state.held.append(answer)
                    } else {
                        outgoing.append(answer)
                    }
                    continue
                }
                let output = state.responder.receive(packet)
                outgoing += output.packets
                var containers: [Data] = output.events.compactMap { event in
                    if case .data(_, let plaintext, _, _) = event { plaintext } else { nil }
                }
                containers += output.transfers.compactMap { transfer in
                    if case .resourceReceived(let resource) = transfer.event { resource.data } else { nil }
                }
                state.deposits += containers.flatMap(Self.messages).map { Deposit(stamped: $0, at: time) }
            }
            return outgoing
        }
        outgoing.forEach(node.send)
    }
}

/// An engine that prefers the relay South as the MagHop inbox, on a clock only the test moves.
private struct CopyHarness {
    static let north = RelayFactory.destination(RelayKeys.north)
    static let south = RelayFactory.destination(RelayKeys.south)

    let clock = ManualClock(start: Date())
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts the engine; `prepare` runs before its start, as the app hands back what it saved.
    static func start(
        configure: (inout EngineConfiguration) -> Void = { _ in }, prepare: (LXMFMessengerEngine) async -> Void = { _ in }
    ) async throws -> CopyHarness {
        try await CopyHarness(configure: configure, prepare: prepare)
    }

    private init(configure: (inout EngineConfiguration) -> Void, prepare: (LXMFMessengerEngine) async -> Void) async throws {
        var configuration = testConfiguration()
        configuration.magHopInbox = Self.south
        configuration.linkEstablishmentTimeout = 5
        configuration.relayDiscoveryWait = 0.5
        configuration.deliveryWindow = 3600
        // Copies leave before a link of the fake node, whose keepalives go by the system clock, goes stale.
        configuration.relayCopyDelay = 1 ... 3
        configuration.relayCopySpacing = 3 ... 4
        // South comes back soon, so the tests do not have to pass minutes of their clock.
        configuration.relaySelection.preferredFailureBackoff = 25
        configuration.relaySelection.preferredMaximumFailureBackoff = 25
        configure(&configuration)
        let node = try FakeNode()
        let port = try await node.start()
        let clock = clock
        var logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { print("LOG \($0)") }
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() },
            logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await prepare(engine)
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Copies", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        self.node = node
        self.engine = engine
        self.events = events
    }

    /// Delivers the announce of a relay that asks for `stampCost` and takes messages up to `limit` KB.
    func announce(_ identity: Identity, stamp: Data, stampCost: Double = RelayKeys.stampCost, limit: Int64 = 256) async throws {
        let announce = try RelayFactory.announce(identity, stamp: stamp, name: "Relay", stampCost: stampCost, transferLimit: limit)
        let before = events.relaysHeard.count
        node.send(announce)
        #expect(await eventually { events.relaysHeard.count > before })
    }

    /// Announces the recipient, then North, then South, and waits until South, which is away, failed
    /// its first check.
    func announceAll(southCost: Double = RelayKeys.stampCost, limit: Int64 = 256) async throws {
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
        try await announce(RelayKeys.north, stamp: RelayKeys.northStamp, limit: limit)
        #expect(await eventually(timeout: 15) { finishedChecks >= 1 })
        try await announce(RelayKeys.south, stamp: RelayKeys.southStamp, stampCost: southCost, limit: limit)
        #expect(await clock.advance(upTo: 60) { finishedChecks >= 2 })
    }

    /// Sends a message and waits until a relay stored it.
    func sendUntilStored(_ content: String = "Left on two relays") async -> UUID {
        let id = UUID()
        await engine.send(id: id, to: PeerFactory.destination, content: content)
        #expect(await clock.advance(upTo: 90) { events.outbound(id).contains(where: isStored) })
        return id
    }

    /// The inbox checks completed so far.
    var finishedChecks: Int {
        events.inboxSync.filter { if case .finished = $0 { true } else { false } }.count
    }

    /// The copies reported for saving, in order.
    var saved: [RelayCopy] {
        events.all.flatMap { event -> [RelayCopy] in if case .relayCopies(let change) = event { change.saved } else { [] } }
    }

    /// The copies reported as no longer waiting, in order.
    var removed: [UUID] {
        events.all.flatMap { event -> [UUID] in if case .relayCopies(let change) = event { change.removed } else { [] } }
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// A message from the test peer to the engine, sealed as a relay holds it. Every call seals anew.
private func sealedForEngine(_ content: String, timestamp: Double) throws -> (sealed: Data, hash: Data) {
    let own = TestKeys.engine.destinationHash(for: .lxmfDelivery)
    let packed = try LXMFMessage(
        destinationHash: own, sourceHash: PeerFactory.destination, timestamp: timestamp, content: content
    ).pack(signer: TestKeys.peer)
    let message = try LXMFPropagatedMessage.seal(
        packed, destinationHash: own, recipientPublicKey: TestKeys.engine.publicKey, ratchet: nil
    )
    return (message.lxmfData, packed.hash)
}

@Suite("Copies for the MagHop inbox", .serialized)
struct RelayCopyEngineTests {
    @Test("A message that went to another relay is also left on the MagHop inbox, once, after the check that finds it back")
    func leftOnReturn() async throws {
        let harness = try await CopyHarness.start()
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock, isAway: true)
        try await harness.announceAll()
        let id = await harness.sendUntilStored()
        #expect(await eventually { harness.saved.map(\.id) == [id] })
        #expect(north.deposits.count == 1)
        await harness.clock.pass(20)
        #expect(south.deposits.isEmpty && harness.removed.isEmpty)

        // The inbox is back; the copy lets the check for messages finish first.
        south.hold()
        south.setAway(false)
        #expect(await harness.clock.advance(upTo: 400) { south.requests.count == 1 })
        await harness.clock.pass(4)
        #expect(south.deposits.isEmpty)
        south.release()
        #expect(await harness.clock.advance(upTo: 40) { harness.removed == [id] })
        // The same bytes with the same stamp: one transient ID, no new stamp.
        #expect(south.deposits.map(\.stamped) == north.deposits.map(\.stamped))
        await harness.clock.pass(30)
        #expect(south.deposits.count == 1 && north.deposits.count == 1)
        // The state shown did not change.
        let states = harness.events.outbound(id)
        #expect(states.filter(isStored).count == 1 && states.last.map(isStored) == true)
        await harness.finish()
    }

    @Test("Copies leave one by one, with pauses")
    func spread() async throws {
        let harness = try await CopyHarness.start()
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock, isAway: true)
        try await harness.announceAll()
        var ids: [UUID] = []
        for index in 0 ..< 3 {
            ids.append(await harness.sendUntilStored("Number \(index)"))
        }
        south.setAway(false)
        #expect(await harness.clock.advance(upTo: 500) { harness.removed.count == 3 })
        #expect(harness.removed == ids)
        let times = south.deposits.map(\.at)
        #expect(times.count == 3 && north.deposits.count == 3)
        #expect(zip(times.dropFirst(), times).allSatisfy { $0.timeIntervalSince($1) >= 2.5 })
        await harness.finish()
    }

    @Test("A message that is stopped, deleted or confirmed before the inbox is back leaves no copy")
    func noLongerNeeded() async throws {
        let harness = try await CopyHarness.start()
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock, isAway: true)
        try await harness.announceAll()
        let id = await harness.sendUntilStored()
        #expect(await eventually { harness.saved.count == 1 })
        // What the app calls for a delivery receipt and for a deletion.
        await harness.engine.stopSending(id: id)
        #expect(await eventually { harness.removed == [id] })
        south.setAway(false)
        #expect(await harness.clock.advance(upTo: 400) { !south.requests.isEmpty })
        await harness.clock.pass(30)
        #expect(south.deposits.isEmpty && north.deposits.count == 1)
        await harness.finish()
    }

    @Test("A block of the recipient drops the copy")
    func blocked() async throws {
        let harness = try await CopyHarness.start()
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock, isAway: true)
        try await harness.announceAll()
        let id = await harness.sendUntilStored()
        #expect(await eventually { harness.saved.count == 1 })
        await harness.engine.setBlockedDestinations([PeerFactory.destination])
        #expect(await eventually { harness.removed == [id] })
        #expect(north.deposits.count == 1 && south.deposits.isEmpty)
        await harness.finish()
    }

    @Test("A relay chosen under Manual keeps the only copy")
    func manual() async throws {
        let harness = try await CopyHarness.start(prepare: { engine in
            await engine.setRelayChoice(.specific(CopyHarness.north), previous: nil)
        })
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock)
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        try await harness.announce(RelayKeys.north, stamp: RelayKeys.northStamp)
        try await harness.announce(RelayKeys.south, stamp: RelayKeys.southStamp)
        _ = await harness.sendUntilStored()
        await harness.clock.pass(30)
        #expect(north.deposits.count == 1 && south.deposits.isEmpty && harness.saved.isEmpty)
        await harness.finish()
    }

    @Test("The copy survives a relaunch, and the message is known to the new engine only by it")
    func relaunch() async throws {
        let first = try await CopyHarness.start()
        let north = StoreAgent(node: first.node, identity: RelayKeys.north, clock: first.clock)
        let away = StoreAgent(node: first.node, identity: RelayKeys.south, clock: first.clock, isAway: true)
        try await first.announceAll()
        let id = await first.sendUntilStored()
        #expect(await eventually { first.saved.count == 1 })
        let copy = try #require(first.saved.first)
        await first.finish()
        #expect(away.deposits.isEmpty && first.removed.isEmpty)

        let expired = RelayCopy(
            id: UUID(), recipient: copy.recipient, storedAt: copy.storedAt.addingTimeInterval(-RelayCopy.lifetime - 60), stamped: copy.stamped
        )
        let saved = [copy, expired]
        let second = try await CopyHarness.start(prepare: { await $0.restoreRelayCopies(saved) })
        #expect(await eventually { second.removed == [expired.id] })
        let south = StoreAgent(node: second.node, identity: RelayKeys.south, clock: second.clock)
        try await second.announce(RelayKeys.south, stamp: RelayKeys.southStamp)
        #expect(await second.clock.advance(upTo: 60) { second.removed == [expired.id, id] })
        #expect(south.deposits.map(\.stamped) == north.deposits.map(\.stamped))
        await second.finish()
    }

    @Test("An inbox that asks for more work gets one new stamp for the same message")
    func strongerStamp() async throws {
        let harness = try await CopyHarness.start()
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock)
        try await harness.announce(RelayKeys.north, stamp: RelayKeys.northStamp)
        // A copy whose stamp is worth nothing, as if the first relay had asked for none.
        let (sealed, _) = try sealedForEngine("Weak stamp", timestamp: 1_800_000_000)
        let weak = RelayCopy(
            id: UUID(), recipient: Data(sealed.prefix(16)), storedAt: harness.clock.now(), stamped: sealed + Data(repeating: 0, count: 32)
        )
        await harness.engine.restoreRelayCopies([weak])
        try await harness.announce(RelayKeys.south, stamp: RelayKeys.southStamp, stampCost: 12)
        #expect(await harness.clock.advance(upTo: 60) { harness.removed == [weak.id] })
        let deposit = try #require(south.deposits.first)
        #expect(deposit.sealed == sealed && deposit.stamped != weak.stamped)
        #expect(LXMFPropagationStamp.value(transientID: deposit.transientID, stamp: Data(deposit.stamped.suffix(32))) >= 12)
        // Saved with the new stamp, so that a relaunch does not repeat the work.
        #expect(harness.saved.map(\.stamped) == [deposit.stamped])
        #expect(north.deposits.isEmpty)
        await harness.finish()
    }

    @Test("A message above the size limit is not sent a second time")
    func tooLarge() async throws {
        let harness = try await CopyHarness.start()
        let north = StoreAgent(node: harness.node, identity: RelayKeys.north, clock: harness.clock)
        try await harness.announceAll(limit: 10_000)
        // Random bytes, so that the resource stays large.
        let file = Data((0 ..< RelayCopy.maximumSize).map { _ in UInt8.random(in: .min ... .max) })
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "",
            attachments: LXMFAttachmentFields(files: [LXMFAttachmentFields.File(name: "large.bin", data: file)]),
            directOnly: false, sentAt: harness.clock.now(), retryUntil: nil
        )
        #expect(await harness.clock.advance(upTo: 300) { harness.events.outbound(id).contains(where: isStored) })
        #expect(north.deposits.count == 1)
        await harness.clock.pass(3)
        #expect(harness.saved.isEmpty)
        await harness.finish()
    }

    @Test("An inbox that never confirms gets a limited number of attempts")
    func attemptsEnd() async throws {
        let harness = try await CopyHarness.start(configure: { configuration in
            configuration.maximumRelayCopyAttempts = 2
            configuration.relayCopyRetryDelay = 5
        })
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock)
        try await harness.announce(RelayKeys.south, stamp: RelayKeys.southStamp)
        #expect(await eventually(timeout: 15) { harness.finishedChecks >= 1 })
        south.setAway(true)
        let (sealed, _) = try sealedForEngine("Unconfirmed", timestamp: 1_800_000_000)
        let stamp = try await LXMFPropagationStamp.generate(transientID: RNSHash.full(sealed), cost: RelayKeys.stampCost).stamp
        let copy = RelayCopy(id: UUID(), recipient: Data(sealed.prefix(16)), storedAt: harness.clock.now(), stamped: sealed + stamp)
        await harness.engine.restoreRelayCopies([copy])
        #expect(await harness.clock.advance(upTo: 90) { harness.saved.map(\.failures) == [1] })
        #expect(harness.removed.isEmpty)
        // The next check opens a new link; that relay takes the check and again not the copy.
        south.setAway(false)
        await harness.engine.checkForMessages()
        let checks = harness.finishedChecks
        #expect(await harness.clock.advance(upTo: 60) { harness.finishedChecks > checks })
        south.setAway(true)
        #expect(await harness.clock.advance(upTo: 120) { harness.removed == [copy.id] })
        #expect(south.deposits.isEmpty)
        await harness.finish()
    }

    @Test("A suspension during the upload is no attempt: the copy is left when the device is back")
    func suspendedUpload() async throws {
        let harness = try await CopyHarness.start(configure: { configuration in
            configuration.maximumRelayCopyAttempts = 1
            configuration.relayCopyRetryDelay = 5
        })
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock)
        try await harness.announce(RelayKeys.south, stamp: RelayKeys.southStamp)
        #expect(await eventually(timeout: 15) { harness.finishedChecks >= 1 })
        south.setAway(true)
        let (sealed, _) = try sealedForEngine("Interrupted", timestamp: 1_800_000_000)
        let stamp = try await LXMFPropagationStamp.generate(transientID: RNSHash.full(sealed), cost: RelayKeys.stampCost).stamp
        let copy = RelayCopy(id: UUID(), recipient: Data(sealed.prefix(16)), storedAt: harness.clock.now(), stamped: sealed + stamp)
        await harness.engine.restoreRelayCopies([copy])
        let core = harness.engine.core
        for _ in 0 ..< 30 where await core.relayCopies.active == nil {
            await harness.clock.pass(1)
        }
        try #require(await core.relayCopies.active?.linkID != nil)
        // Asleep for longer than the inbox has to confirm the copy.
        await harness.clock.step(by: 60)
        await harness.clock.pass(3)
        #expect(await core.relayCopies.active == nil)
        #expect(await core.relayCopies.waiting[copy.id]?.failures == 0)
        #expect(harness.removed.isEmpty)
        south.setAway(false)
        await harness.engine.checkForMessages()
        #expect(await harness.clock.advance(upTo: 120) { harness.removed == [copy.id] })
        #expect(south.deposits.map(\.stamped) == [copy.stamped])
        await harness.finish()
    }

    @Test("A recipient that collected the first copy does not download the second, also after a relaunch")
    func recipientDownloadsOnce() async throws {
        let (sealed, hash) = try sealedForEngine("Only once, please", timestamp: 1_800_000_000)
        let id = RNSHash.full(sealed)
        let first = try await CopyHarness.start()
        let north = StoreAgent(node: first.node, identity: RelayKeys.north, clock: first.clock)
        let south = StoreAgent(node: first.node, identity: RelayKeys.south, clock: first.clock, isAway: true)
        north.store(sealed)
        try await first.announceAll()
        #expect(await first.clock.advance(upTo: 30) { first.events.received.map(\.messageHash) == [hash] })
        // The copy arrives on the inbox, which is back.
        south.store(sealed)
        south.setAway(false)
        #expect(await first.clock.advance(upTo: 400) { south.requests.count >= 2 })
        #expect(south.wanted.isEmpty)
        #expect(first.events.received.count == 1)
        let pacing = await first.engine.currentPacing()
        await first.finish()

        let second = try await CopyHarness.start(prepare: { await $0.restorePacing(pacing) })
        let inbox = StoreAgent(node: second.node, identity: RelayKeys.south, clock: second.clock)
        inbox.store(sealed)
        try await second.announce(RelayKeys.south, stamp: RelayKeys.southStamp)
        #expect(await second.clock.advance(upTo: 60) { inbox.requests.contains(.purge(haves: [id])) })
        #expect(inbox.wanted.isEmpty && second.events.received.isEmpty)
        await second.finish()
    }

    @Test("A recipient that downloads the message sealed twice reports it once")
    func recipientReportsOnce() async throws {
        let timestamp = 1_800_000_000.0
        let (one, hash) = try sealedForEngine("Sealed twice", timestamp: timestamp)
        let (two, sameHash) = try sealedForEngine("Sealed twice", timestamp: timestamp)
        #expect(hash == sameHash && one != two)
        let harness = try await CopyHarness.start()
        let south = StoreAgent(node: harness.node, identity: RelayKeys.south, clock: harness.clock)
        south.store(one)
        south.store(two)
        try await harness.announce(RelayKeys.south, stamp: RelayKeys.southStamp)
        #expect(await harness.clock.advance(upTo: 60) { harness.finishedChecks >= 1 })
        #expect(Set(south.wanted) == [RNSHash.full(one), RNSHash.full(two)])
        #expect(harness.events.received.map(\.messageHash) == [hash])
        await harness.finish()
    }
}

@MainActor
@Suite("Saved copies for the MagHop inbox")
struct RelayCopyStoreTests {
    private static let peer = PeerFactory.destination
    private static let relay = Data(repeating: 0x59, count: 16)

    /// A copy with a valid shape.
    private static func copy(_ id: UUID, size: Int = 200, storedAt: Date = Date()) -> RelayCopy {
        RelayCopy(id: id, recipient: peer, storedAt: storedAt, stamped: peer + Data(repeating: 1, count: size - peer.count))
    }

    /// Adds a message that a relay stored.
    private static func addStored(to store: MessengerStore) -> UUID {
        let id = UUID()
        store.addOutbound(id: id, to: peer, text: "Hello", at: Date())
        store.updateOutbound(id: id, status: .storedForDelivery(at: Date(), node: relay))
        return id
    }

    /// A model over the store in `directory`, with a recording mock engine.
    private static func makeModel(_ directory: TemporaryDirectory) async throws -> (MessengerStore, MockMessengerEngine, MessengerModel) {
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: TestKeys.engine.destinationHash(for: .lxmfDelivery))
        let model = MessengerModel(engine: engine, store: store, now: { Date() })
        await model.launch()
        return (store, engine, model)
    }

    @Test("A copy is one file, read again while its message waits on a relay, and gone after the delivery")
    func persistence() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let (kept, delivered) = (Self.addStored(to: store), Self.addStored(to: store))
        let copies = [Self.copy(kept), Self.copy(delivered)]
        store.applyRelayCopiesChange(RelayCopiesChange(saved: copies + [Self.copy(UUID())]))
        try store.flush()
        #expect(FileManager.default.fileExists(atPath: store.relayCopyFile(kept).path))
        #expect(Set(try MessengerStore(directory: directory.url).relayCopies().map(\.id)) == [kept, delivered])

        store.updateOutbound(id: delivered, status: .delivered(at: Date()))
        #expect(store.relayCopies().map(\.id) == [kept])
        store.applyRelayCopiesChange(RelayCopiesChange(removed: [kept]))
        try store.flush()
        #expect(try MessengerStore(directory: directory.url).relayCopies().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.relayCopyFile(kept).path))
    }

    @Test("Expired, oversized and damaged copies are not read, and the oldest go beyond the limits")
    func limits() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let id = Self.addStored(to: store)
        store.applyRelayCopiesChange(RelayCopiesChange(saved: [Self.copy(id, storedAt: Date().addingTimeInterval(-RelayCopy.lifetime - 1))]))
        store.applyRelayCopiesChange(RelayCopiesChange(saved: [Self.copy(id, size: RelayCopy.maximumSize + 1)]))
        #expect(store.relayCopies().isEmpty)
        try store.flush()
        try FileManager.default.createDirectory(at: store.relayCopiesDirectory, withIntermediateDirectories: true)
        try Data("not a copy".utf8).write(to: store.relayCopyFile(id))
        #expect(try MessengerStore(directory: directory.url).relayCopies().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.relayCopyFile(id).path))

        let old = Self.copy(UUID(), storedAt: Date().addingTimeInterval(-60))
        let new = Self.copy(UUID())
        #expect(RelayCopy.dropped(from: [new, old], capacity: 1) == [old.id])
        #expect(RelayCopy.dropped(from: [new, old], byteCapacity: 300) == [old.id])
        #expect(RelayCopy.dropped(from: [new, old]).isEmpty)
    }

    @Test("The app saves a copy at once, hands it back once per launch, and drops it with its message")
    func model() async throws {
        let directory = try TemporaryDirectory()
        let (store, _, first) = try await Self.makeModel(directory)
        let id = Self.addStored(to: store)
        first.handle(.relayCopies(RelayCopiesChange(saved: [Self.copy(id)])))

        let (reopened, engine, second) = try await Self.makeModel(directory)
        #expect(engine.calls.filter { $0 == .restoreRelayCopies([id]) }.count == 1)
        #expect(reopened.outboundMessage(id: id)?.delivery?.isInProgress == false)
        _ = await second.deleteChat(with: Self.peer)
        #expect(engine.calls.contains(.stopSending(id)))
        #expect(reopened.relayCopies().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: reopened.relayCopyFile(id).path))
    }

    @Test("The second copy of a message that was read before a relaunch is not shown and not unread")
    func recipientShowsOnce() throws {
        let directory = try TemporaryDirectory()
        let inbound = InboundMessage(
            messageHash: Data(repeating: 9, count: 32), source: Self.peer, sentAt: Date().addingTimeInterval(-60), receivedAt: Date(),
            title: "", content: "Once", signature: .valid, route: .propagated
        )
        let store = try MessengerStore(directory: directory.url)
        #expect(store.addInbound(inbound) != nil)
        store.markRead(Self.peer)
        try store.flush()
        let reopened = try MessengerStore(directory: directory.url)
        var second = inbound
        second.receivedAt = Date().addingTimeInterval(3600)
        #expect(reopened.addInbound(second) == nil)
        #expect(reopened.messages(with: Self.peer).count == 1)
        #expect(reopened.peers.first { $0.destination == Self.peer }?.unreadCount ?? 0 == 0)
    }
}
