// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
@testable import RNSKit
import Testing
import os

/// An engine connected to a fake node that plays the relays, for the relay choice (RM-060).
private struct RelayChoiceHarness {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts a fake node and an engine with short link and relay timings.
    ///
    /// - Parameters:
    ///   - clock: The engine's clock, which makes its delays exact; the system clock when nil.
    ///   - configure: Changes to the test configuration.
    ///   - prepare: What the app does with the engine before it starts.
    static func start(
        clock: ManualClock? = nil, configure: (inout EngineConfiguration) -> Void = { _ in },
        prepare: (LXMFMessengerEngine) async -> Void = { _ in }
    ) async throws -> RelayChoiceHarness {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = 0.8
        configuration.depositProofTimeout = 1
        configuration.relayDiscoveryWait = 0.5
        configuration.preparingReportDelay = 0.2
        configure(&configuration)
        let node = try FakeNode()
        let port = try await node.start()
        let logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { line in print("LOG \(line)") }
        } else {
            logHandler = nil
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
            now: { clock?.now() ?? Date() }, logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await prepare(engine)
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Relay test", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        return RelayChoiceHarness(node: node, engine: engine, events: events)
    }

    /// Delivers the peer's announce to the engine.
    func announcePeer() async throws {
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !events.peers.isEmpty })
    }

    /// Delivers a relay's announce to the engine.
    func announceRelay(_ identity: Identity, stamp: Data, name: String, hops: UInt8 = 1) async throws {
        let before = events.relaysHeard.count
        node.send(try RelayFactory.announce(identity, stamp: stamp, name: name, hops: hops))
        #expect(await eventually { events.relaysHeard.count > before })
    }

    /// The engine's link requests to a destination.
    func linkRequests(to destination: Data) -> Int {
        node.parsed(.linkRequest).filter { $0.packet.destinationHash == destination }.count
    }

    /// The engine's path requests for a destination.
    func pathRequests(for destination: Data) -> Int {
        node.parsed(.data).filter { entry in
            entry.packet.destinationHash == PathRequest.controlDestinationHash
                && PathRequest(data: entry.packet.data)?.destinationHash == destination
        }.count
    }

    /// The lookups of a chosen relay reported so far, by their deadline.
    var lookups: [Date] {
        events.inboxSync.compactMap { if case .lookingForRelay(let until) = $0 { return until } else { return nil } }
    }

    /// Waits a little, then checks that the path requests for `destination` are still `count`.
    func expectPathRequests(for destination: Data, toStay count: Int) async throws {
        try await Task.sleep(for: .milliseconds(400))
        #expect(pathRequests(for: destination) == count)
    }

    /// The relay activity reported so far.
    var activity: [RelayActivity] {
        events.all.compactMap { if case .relayActivity(let activity) = $0 { return activity } else { return nil } }
    }

    /// The number of inbox checks reported as unreachable so far.
    var unreachableReports: Int {
        events.inboxSync.filter { if case .relayUnreachable = $0 { true } else { false } }.count
    }

    /// The inbox checks reported as started so far.
    var startedChecks: Int {
        events.inboxSync.filter { $0 == .checking }.count
    }

    /// The inbox checks reported as completed so far.
    var finishedChecks: Int {
        events.inboxSync.filter { if case .finished = $0 { true } else { false } }.count
    }

    /// The failures of a relay that count now.
    func failures(of relay: Data) async -> Int {
        await engine.currentPacing().relayBackoffs.first { $0.node == relay }?.failures ?? 0
    }

    /// Waits until a relay has `count` failures.
    func waitForFailures(_ count: Int, of relay: Data) async -> Bool {
        for _ in 0 ..< 1500 {
            if await failures(of: relay) == count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// The relay in use, as last reported.
    var relayInUse: Data? {
        events.relaySelections.last??.destination
    }

    /// Drops the connection and waits for the next one, on which both relays announce themselves unless
    /// `announcing` is false. The engine can be connected before the node has taken it: what the node
    /// sent then would be lost.
    func reconnect(announcing: Bool = true) async throws {
        let (connected, connections) = (events.connectedCount, node.connections)
        node.dropClient()
        #expect(await eventually { events.connectedCount > connected && node.connections > connections })
        if announcing { try await announceBothRelays() }
    }

    /// Delivers the announces of North, one hop away, and South, farther.
    func announceBothRelays() async throws {
        try await announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
    }

    /// Lets both relays answer inbox checks, without messages.
    func emptyInboxes() -> (north: InboxAgent, south: InboxAgent) {
        (InboxAgent(node: node, identity: RelayKeys.north), InboxAgent(node: node, identity: RelayKeys.south))
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// Plays a relay that holds no messages: it answers every `/get` list request with an empty list,
/// at once or, after `hold()`, on `release()`. With `keepMessage()` it lists one message instead,
/// and never sends it.
private final class InboxAgent: @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var responder: LinkResponder
        var cursor: Int
        var lists = 0
        var isHeld = false
        var held: [Data] = []
        var kept: [Data] = []
        var awaitsDownload = false
    }

    private let node: FakeNode
    private let state: OSAllocatedUnfairLock<State>
    private var task: Task<Void, Never>?

    /// Starts answering for the `lxmf.propagation` destination of `identity`.
    init(node: FakeNode, identity: Identity) {
        self.node = node
        let responder = LinkResponder(
            identity: identity, fullName: KnownAspect.lxmfPropagation.rawValue, linkCost: 0, proveDataPackets: true, rejectResources: false
        )
        state = OSAllocatedUnfairLock(initialState: State(responder: responder, cursor: node.packets.count))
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

    /// Answers nothing from now on.
    func stop() {
        task?.cancel()
    }

    /// The list requests received so far.
    var lists: Int {
        state.withLock { $0.lists }
    }

    /// Lists one message from now on, and leaves the request for it unanswered.
    func keepMessage() {
        state.withLock { $0.kept = [Data(repeating: 7, count: 32)] }
    }

    /// Keeps the answers back until `release()`.
    func hold() {
        state.withLock { $0.isHeld = true }
    }

    /// Sends the answers kept back, and answers at once again.
    func release() {
        let answers = state.withLock { state in
            defer { state.held = [] }
            state.isHeld = false
            return state.held
        }
        answers.forEach(node.send)
    }

    /// Handles the packets that arrived since the last call.
    private func pump() {
        let packets = node.packets
        let outgoing: [Data] = state.withLock { state in
            var outgoing: [Data] = []
            let start = min(state.cursor, packets.count)
            state.cursor = packets.count
            for received in packets[start...] {
                guard let packet = try? Packet(raw: LinkAgent.lastHop(received.raw)), state.responder.isAddressed(packet) else { continue }
                guard packet.packetType == .data, packet.context == LinkPacket.Context.request else {
                    outgoing += state.responder.receive(packet).packets
                    continue
                }
                guard let session = state.responder.sessions[packet.destinationHash] else { continue }
                if state.awaitsDownload {
                    state.awaitsDownload = false
                    continue
                }
                state.lists += 1
                state.awaitsDownload = !state.kept.isEmpty
                let id = Data(LinkPacket.packetHash(of: packet).prefix(RNSHash.truncatedLength))
                let list = MsgPackValue.array(state.kept.map { .binary($0) })
                guard let payload = try? MsgPack.encode(.array([.binary(id), list])) else { continue }
                let answer = LinkPacket.build(
                    destination: session.linkID, packetType: .data, context: LinkPacket.Context.response, payload: session.encrypt(payload)
                )
                if state.isHeld {
                    state.held.append(answer)
                } else {
                    outgoing.append(answer)
                }
            }
            return outgoing
        }
        outgoing.forEach(node.send)
    }
}

@Suite("Relay choice engine", .serialized)
struct RelayChoiceEngineTests {
    private let north = RelayFactory.destination(RelayKeys.north)
    private let south = RelayFactory.destination(RelayKeys.south)

    @Test("A chosen relay that does not answer keeps the deposit waiting for it; another relay is never used")
    func strictDeposit() async throws {
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.deliveryWindow = 120
            configuration.retryInterval = 30
        }
        await harness.engine.setRelayChoice(.specific(north), previous: nil)
        let silentPeer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, mode: .silent)
        let chosen = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, mode: .silent)
        let other = LinkAgent(node: harness.node, identity: RelayKeys.south, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 4)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 1)
        // The chosen relay stays selected although the other one is closer.
        #expect(await eventually { harness.events.relaySelections.last??.destination == north })
        let id = UUID()
        let deadline = Date().addingTimeInterval(120)
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Only through North Ridge", sentAt: Date(), retryUntil: deadline)
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .retrying(.unreachable) })
        // The direct route came first, then only the chosen relay.
        #expect(silentPeer.linkRequests + messagesToPeer(harness.node).count >= 1)
        #expect(chosen.linkRequests >= 1)
        #expect(other.linkRequests == 0)
        #expect(other.data.isEmpty && other.resources.isEmpty)
        #expect(!harness.events.outbound(id).contains(where: isStored))
        #expect(harness.events.outbound(id).contains(.sendingToRelay(node: north)))
        #expect(!harness.events.outbound(id).contains(.sendingToRelay(node: south)))
        await harness.finish()
    }

    @Test("A deposit the chosen relay refuses is reported, and the relay stays selected")
    func refusedDepositOnChosenRelay() async throws {
        let harness = try await RelayChoiceHarness.start()
        await harness.engine.setRelayChoice(.specific(north), previous: nil)
        let rejection = try MsgPack.encode(.array([.int(Int64(LXMFPropagationSync.ErrorCode.invalidStamp.rawValue))]))
        let relay = LinkAgent(
            node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, proveData: false
        ) { linkID, _, responder in
            [responder.send(rejection, on: linkID)].compactMap { $0 } + responder.close(linkID: linkID).packets
        }
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Will you keep this?")
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .relayFailed(.declined) })
        #expect(relay.data.count == 1)
        #expect(harness.activity.contains { $0.node == north && $0.kind == .depositRefused && !$0.isPreviousRelay })
        // A refusal is not a failure of the relay: it stays selected for checks and deposits.
        #expect(harness.events.relaySelections.last??.destination == north)
        await harness.finish()
    }

    @Test("Inbox checks with a chosen relay never fail over, and Try again runs a single check of that relay")
    func strictInboxChecks() async throws {
        let harness = try await RelayChoiceHarness.start()
        await harness.engine.setRelayChoice(.specific(north), previous: nil)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 3)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 1)
        // Nobody answers for either relay: the engine's own check tries only the chosen one.
        #expect(await eventually(timeout: 15) { harness.unreachableReports >= 1 })
        #expect(harness.linkRequests(to: north) >= 1)
        #expect(harness.linkRequests(to: south) == 0)
        #expect(harness.activity.contains { $0.node == north && $0.kind == .checkFailed })

        // Try again checks the chosen relay once, although it is backing off.
        let before = harness.linkRequests(to: north)
        let checks = harness.events.inboxSync.filter { $0 == .checking }.count
        let reports = harness.unreachableReports
        await harness.engine.checkForMessages()
        #expect(await eventually(timeout: 15) { harness.unreachableReports >= reports + 1 })
        #expect(harness.events.inboxSync.filter { $0 == .checking }.count == checks + 1)
        #expect(harness.linkRequests(to: north) == before + 1)
        #expect(harness.linkRequests(to: south) == 0)
        await harness.finish()
    }

    @Test("A chosen relay not heard yet is asked for, checks report no relay, and other relays stay unused")
    func unheardChosenRelay() async throws {
        let harness = try await RelayChoiceHarness.start()
        await harness.engine.setRelayChoice(.specific(south), previous: nil)
        #expect(await eventually { harness.pathRequests(for: south) >= 1 })
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        #expect(await eventually { harness.events.inboxSync.contains(.failed(.noRelay)) })
        await harness.engine.checkForMessages()
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.linkRequests(to: north) == 0)
        #expect(harness.events.relaySelections.last == .some(nil))
        // Once the chosen relay is heard, it is selected.
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        #expect(await eventually { harness.events.relaySelections.last??.destination == south })
        await harness.finish()
    }

    @Test("Returning to Automatic ranks the heard relays again and may select any of them")
    func returnToAutomatic() async throws {
        let harness = try await RelayChoiceHarness.start()
        await harness.engine.setRelayChoice(.specific(south), previous: nil)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 4)
        #expect(await eventually { harness.events.relaySelections.last??.destination == south })
        await harness.engine.setRelayChoice(.standard, previous: nil)
        #expect(await eventually { harness.events.relaySelections.last??.destination == north })
        await harness.finish()
    }

    @Test("The previous relay is checked for old messages during its window, after the chosen relay")
    func previousRelayChecked() async throws {
        let harness = try await RelayChoiceHarness.start()
        let until = Date().addingTimeInterval(PreviousRelayCollection.duration)
        await harness.engine.setRelayChoice(.specific(south), previous: PreviousRelayCollection(destination: north, until: until))
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        // The chosen relay is checked, then the previous one: neither answers.
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) >= 1 })
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: north) >= 1 })
        #expect(await eventually(timeout: 15) {
            harness.activity.contains { $0.node == north && $0.kind == .checkFailed && $0.isPreviousRelay }
        })
        // The previous relay never becomes the selection, and its checks report no inbox state
        // of their own: only the chosen relay's check is shown.
        #expect(!harness.events.relaySelections.contains { $0?.destination == north })
        // Its failure does not start another check of it at once.
        let requests = harness.linkRequests(to: north)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(harness.linkRequests(to: north) == requests)
        await harness.finish()
    }

    @Test("An ended window, or a previous relay equal to the chosen one, is never checked as previous")
    func previousRelayIgnored() async throws {
        let harness = try await RelayChoiceHarness.start()
        await harness.engine.setRelayChoice(
            .specific(south), previous: PreviousRelayCollection(destination: north, until: Date().addingTimeInterval(-1))
        )
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        #expect(await eventually(timeout: 15) { harness.unreachableReports >= 1 })
        try await Task.sleep(for: .milliseconds(1500))
        #expect(harness.linkRequests(to: north) == 0)
        #expect(!harness.activity.contains { $0.isPreviousRelay })

        // The same relay as previous and chosen: one check, no previous one.
        let southBefore = harness.linkRequests(to: south)
        await harness.engine.setRelayChoice(
            .specific(south), previous: PreviousRelayCollection(destination: south, until: Date().addingTimeInterval(3600))
        )
        await harness.engine.checkForMessages()
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == southBefore + 1 })
        try await Task.sleep(for: .milliseconds(1500))
        #expect(harness.linkRequests(to: south) == southBefore + 1)
        #expect(!harness.activity.contains { $0.isPreviousRelay })
        await harness.finish()
    }

    @Test("Try again on a chosen relay never heard asks for its path, reports the lookup, and checks it once the path arrives")
    func tryAgainFindsUnheardRelay() async throws {
        let clock = ManualClock()
        let harness = try await RelayChoiceHarness.start(clock: clock)
        await harness.engine.setRelayChoice(.specific(south), previous: nil)
        #expect(await eventually { harness.pathRequests(for: south) == 1 })
        // Past the gate of the first request, so Try again sends one of its own.
        clock.advance(by: 2)
        await harness.engine.checkForMessages()
        #expect(await eventually { harness.lookups.count == 1 })
        #expect(harness.lookups.first == clock.now().addingTimeInterval(testConfiguration().pathTimeout))
        #expect(await eventually { harness.pathRequests(for: south) == 2 })
        // A second tap while it looks is the same lookup: reported again, no extra request.
        await harness.engine.checkForMessages()
        #expect(await eventually { harness.lookups.count == 2 })
        #expect(Set(harness.lookups).count == 1)
        try await harness.expectPathRequests(for: south, toStay: 2)
        #expect(!harness.events.inboxSync.contains(.failed(.relayNotFound)))

        // The path response carries the relay's announce: the check runs at once, as asked by the user.
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        #expect(await eventually { harness.events.inboxSync.last == .checking })
        #expect(await eventually { harness.linkRequests(to: south) >= 1 })
        #expect(!harness.events.inboxSync.contains(.failed(.relayNotFound)))
        await harness.finish()
    }

    @Test("Try again on a chosen relay that never answers ends with relay not found at the path timeout")
    func tryAgainWithoutAnswer() async throws {
        let clock = ManualClock()
        let harness = try await RelayChoiceHarness.start(clock: clock)
        await harness.engine.setRelayChoice(.specific(south), previous: nil)
        #expect(await eventually { harness.pathRequests(for: south) == 1 })
        clock.advance(by: 2)
        await harness.engine.checkForMessages()
        #expect(await eventually { harness.lookups.count == 1 })
        let deadline = try #require(harness.lookups.first)
        // Not before the deadline.
        clock.advance(by: deadline.timeIntervalSince(clock.now()) - 0.1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!harness.events.inboxSync.contains(.failed(.relayNotFound)))
        clock.advance(by: 0.2)
        #expect(await eventually { harness.events.inboxSync.last == .failed(.relayNotFound) })
        // Reported once; the next Try again starts a new lookup with a new deadline.
        #expect(harness.events.inboxSync.filter { $0 == .failed(.relayNotFound) }.count == 1)
        clock.advance(by: 5)
        await harness.engine.checkForMessages()
        #expect(await eventually { harness.lookups.count == 2 })
        #expect(harness.lookups.last == clock.now().addingTimeInterval(testConfiguration().pathTimeout))
        #expect(harness.linkRequests(to: south) == 0)
        await harness.finish()
    }

    @Test("A chosen relay never heard is asked for again after 50 s, 2 and 5 minutes, then every 5 minutes, and at once on reconnect")
    func unheardRelayBackoff() async throws {
        let clock = ManualClock()
        let harness = try await RelayChoiceHarness.start(clock: clock) { configuration in
            configuration.pathRequestGate = 45
        }
        await harness.engine.setRelayChoice(.specific(south), previous: nil)
        #expect(await eventually { harness.pathRequests(for: south) == 1 })
        var expected = 1
        for delay in [50.0, 120, 300, 300, 300] {
            clock.advance(by: delay - 1)
            try await harness.expectPathRequests(for: south, toStay: expected)
            clock.advance(by: 1)
            expected += 1
            let target = expected
            #expect(await eventually { harness.pathRequests(for: south) == target }, "after \(delay) s")
        }
        // The automatic checks in between (periodic, after the discovery wait) send none of their own.
        #expect(harness.events.inboxSync.contains(.failed(.noRelay)))

        // A reconnect asks at once, and the delays start again from the first.
        harness.node.dropClient()
        #expect(await eventually { harness.events.connectedCount >= 2 })
        expected += 1
        let afterReconnect = expected
        #expect(await eventually { harness.pathRequests(for: south) == afterReconnect })
        clock.advance(by: 49)
        try await harness.expectPathRequests(for: south, toStay: expected)
        clock.advance(by: 1)
        expected += 1
        let afterFirstDelay = expected
        #expect(await eventually { harness.pathRequests(for: south) == afterFirstDelay })

        // Once the relay is heard, the requests stop.
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        clock.advance(by: 600)
        try await harness.expectPathRequests(for: south, toStay: expected)
        await harness.finish()
    }

    // MARK: - Off

    @Test("Off uses no relay: no deposit, no check, no previous relay, and the message keeps trying directly")
    func offUsesNoRelay() async throws {
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.deliveryWindow = 120
            configuration.retryInterval = 0.3
            configuration.maximumRetryInterval = 0.3
        }
        let until = Date().addingTimeInterval(PreviousRelayCollection.duration)
        await harness.engine.setRelayChoice(.off, previous: PreviousRelayCollection(destination: south, until: until))
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        let reports = harness.events.inboxSync.count
        await harness.engine.checkForMessages()
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "Directly or not at all", sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 15) {
            harness.events.outbound(id).filter { $0 == .retrying(.recipientUnreachable) }.count >= 2
        })
        // It went out again after the first round of attempts.
        #expect(messagesToPeer(harness.node).count > testConfiguration().maximumTransmissions)
        let statuses = harness.events.outbound(id)
        #expect(!statuses.contains(where: isRelayStatus))
        #expect(harness.linkRequests(to: north) == 0)
        #expect(harness.linkRequests(to: south) == 0)
        #expect(harness.events.inboxSync.count == reports)
        #expect(harness.events.relaySelections.last == .some(nil))
        #expect(harness.activity.isEmpty)
        await harness.finish()
    }

    @Test("Turning Off takes back a deposit on its way to a relay, without a relay failure")
    func offTakesBackDeposit() async throws {
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.deliveryWindow = 120
            configuration.linkEstablishmentTimeout = 20
        }
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "On its way", sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).contains(.sendingToRelay(node: north)) })
        let direct = messagesToPeer(harness.node).count
        let checks = harness.events.inboxSync.count
        await harness.engine.setRelayChoice(.off, previous: nil)
        #expect(await eventually { harness.events.outbound(id).last == .retrying(.recipientUnreachable) })
        // The direct attempts start again at once, not after the retry delay.
        #expect(await eventually { messagesToPeer(harness.node).count > direct })
        let requests = harness.linkRequests(to: north)
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.linkRequests(to: north) == requests)
        let after = harness.events.outbound(id).drop { $0 != .sendingToRelay(node: north) }.dropFirst()
        #expect(!after.contains(where: isRelayStatus))
        // The check in progress ends without a report, and nothing counts as a failure of the relay.
        #expect(harness.events.inboxSync.count == checks)
        #expect(!harness.activity.contains { $0.kind == .checkFailed })
        #expect(harness.events.relaySelections.last == .some(nil))
        await harness.finish()
    }

    @Test("A message waiting for a relay goes directly at once when relays are turned Off")
    func offEndsRelayWait() async throws {
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.deliveryWindow = 120
            configuration.retryInterval = 60
            configuration.staleRouteWait = 0
        }
        try await harness.announcePeer()
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "No relay yet", sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .retrying(.noRelay) })
        let direct = messagesToPeer(harness.node).count
        await harness.engine.setRelayChoice(.off, previous: nil)
        #expect(await eventually { harness.events.outbound(id).last == .retrying(.recipientUnreachable) })
        #expect(await eventually { messagesToPeer(harness.node).count > direct })
        await harness.finish()
    }

    @Test("A deposit that left before Off waits for the relay's answer, and goes directly without one")
    func offKeepsHandedOverDeposit() async throws {
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.deliveryWindow = 120
            configuration.depositProofTimeout = 1.5
        }
        let relay = LinkAgent(
            node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue, proveData: false
        )
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let id = UUID()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: "Already there", sentAt: Date(), retryUntil: Date().addingTimeInterval(120)
        )
        #expect(await eventually(timeout: 15) { relay.data.count == 1 })
        await harness.engine.setRelayChoice(.off, previous: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.events.outbound(id).last == .sendingToRelay(node: north))
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .retrying(.recipientUnreachable) })
        #expect(!harness.events.outbound(id).contains(.storageUnconfirmed(node: north)))
        #expect(relay.data.count == 1)
        await harness.finish()
    }

    @Test("Turning Off ends the check of the previous relay at once")
    func offEndsPreviousCheck() async throws {
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.linkEstablishmentTimeout = 1.5
        }
        let until = Date().addingTimeInterval(PreviousRelayCollection.duration)
        await harness.engine.setRelayChoice(.specific(south), previous: PreviousRelayCollection(destination: north, until: until))
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley")
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: north) >= 1 })
        await harness.engine.setRelayChoice(.off, previous: nil)
        let (southRequests, northRequests) = (harness.linkRequests(to: south), harness.linkRequests(to: north))
        try await Task.sleep(for: .seconds(2.5))
        #expect(harness.linkRequests(to: south) == southRequests)
        #expect(harness.linkRequests(to: north) == northRequests)
        #expect(!harness.activity.contains { $0.isPreviousRelay })
        await harness.finish()
    }

    @Test("Try again on an ended message goes directly in Off")
    func offRetriesDirectly() async throws {
        let harness = try await RelayChoiceHarness.start()
        try await harness.announcePeer()
        let id = UUID()
        let sentAt = Date()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Once more", sentAt: sentAt, retryUntil: sentAt)
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).last == .relayFailed(.noRelay) })
        await harness.engine.setRelayChoice(.off, previous: nil)
        let direct = messagesToPeer(harness.node).count
        let earlier = harness.events.outbound(id).count
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Once more", sentAt: sentAt, retryUntil: sentAt)
        #expect(await eventually(timeout: 15) {
            if case .failed? = harness.events.outbound(id).last { true } else { false }
        })
        #expect(messagesToPeer(harness.node).count > direct)
        #expect(!harness.events.outbound(id).dropFirst(earlier).contains(where: isRelayStatus))
        await harness.finish()
    }

    @Test("Leaving Off checks a relay at once")
    func leavingOff() async throws {
        let harness = try await RelayChoiceHarness.start()
        await harness.engine.setRelayChoice(.off, previous: nil)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        try await Task.sleep(for: .milliseconds(800))
        #expect(harness.linkRequests(to: north) == 0)
        await harness.engine.setRelayChoice(.standard, previous: nil)
        #expect(await eventually { harness.events.relaySelections.last??.destination == north })
        #expect(await eventually { harness.linkRequests(to: north) == 1 })
        await harness.finish()
    }

    // MARK: - Prefer MagHop inboxes

    @Test("Automatic uses the MagHop inbox although another relay is closer, and the switch chooses again at once")
    func prefersMagHopInbox() async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { $0.magHopInbox = inbox }
        // Never heard: its path is asked for once.
        #expect(await eventually { harness.pathRequests(for: south) == 1 })
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually { harness.events.relaySelections.last??.destination == north })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "Any name", hops: 5)
        #expect(await eventually { harness.events.relaySelections.last??.destination == south })
        await harness.engine.setRelayChoice(.automatic(prefersMagHopInboxes: false), previous: nil)
        #expect(await eventually { harness.events.relaySelections.last??.destination == north })
        await harness.engine.setRelayChoice(.automatic(prefersMagHopInboxes: true), previous: nil)
        #expect(await eventually { harness.events.relaySelections.last??.destination == south })
        #expect(harness.pathRequests(for: south) == 1)
        await harness.finish()
    }

    @Test("A relay named like the MagHop inbox is not preferred: only the exact address counts")
    func namesDoNotCount() async throws {
        let harness = try await RelayChoiceHarness.start()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: MagHopInbox.name, hops: 5)
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.events.relaySelections.last??.destination == north)
        await harness.finish()
    }

    @Test("Without an answer from the MagHop inbox another relay is used, until the inbox is eligible again")
    func fallsBackAndReturns() async throws {
        let inbox = south
        // The links keep their own time, so this one runs on the system clock.
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.magHopInbox = inbox
            configuration.relaySelection.preferredFailureBackoff = 3
        }
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually { harness.events.relaySelections.last??.destination == south })
        // Nobody answers the check for either relay: the inbox fails first.
        await harness.engine.checkForMessages()
        #expect(await eventually(timeout: 15) { harness.events.relaySelections.last??.destination == north })
        #expect(harness.linkRequests(to: south) >= 1)
        // The end of its back-off is enough: no announce, no change of the choice.
        #expect(await eventually(timeout: 15) { harness.events.relaySelections.last??.destination == south })
        await harness.finish()
    }

    // MARK: - No answer to the list request

    /// The engine clock follows the system clock, by which links are stamped.
    private func listHarness(_ clock: ManualClock, prefersSouth: Bool = true) async throws -> RelayChoiceHarness {
        let inbox = south
        return try await RelayChoiceHarness.start(clock: clock) { configuration in
            if prefersSouth { configuration.magHopInbox = inbox }
            configuration.linkEstablishmentTimeout = 86_400
            configuration.inboxListTimeout = 12
        }
    }

    @Test("A relay that never sends the list counts one failure, the next one is checked, and the inbox is tried again after its back-off")
    func noListGoesToNextRelay() async throws {
        let clock = ManualClock(start: Date())
        let harness = try await listHarness(clock)
        let (north, south) = harness.emptyInboxes()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 && north.lists == 1 })
        south.hold()
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { south.lists == 1 })
        // The same check goes on with North: nothing in between says that it failed.
        #expect(await clock.advance(upTo: 40) { harness.finishedChecks == 2 && north.lists == 2 })
        #expect(harness.startedChecks == 2)
        #expect(harness.events.inboxSync.count == 4)
        #expect(await harness.waitForFailures(1, of: self.south))
        #expect(south.lists == 1)
        // The late answer belongs to no check any more.
        south.release()
        await clock.pass(2)
        #expect(harness.finishedChecks == 2)
        // The link of the failed check is gone, so the inbox is tried again on a new one.
        #expect(await clock.advance(upTo: 120) { harness.finishedChecks == 3 })
        #expect(south.lists == 2)
        #expect(harness.linkRequests(to: self.south) == 2)
        #expect(await harness.failures(of: self.south) == 0)
        await harness.finish()
    }

    @Test("A relay that sends the list late, but in time, is no failure")
    func lateList() async throws {
        let clock = ManualClock(start: Date())
        let harness = try await listHarness(clock)
        let (_, south) = harness.emptyInboxes()
        south.hold()
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { south.lists == 1 })
        await clock.pass(9)
        #expect(harness.finishedChecks == 0)
        south.release()
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        #expect(harness.startedChecks == 1)
        #expect(await harness.failures(of: self.south) == 0)
        await harness.finish()
    }

    @Test("Without another relay, a missing list ends the check as unreachable: no check starts again at once")
    func noListFromOnlyRelay() async throws {
        let clock = ManualClock(start: Date())
        let harness = try await listHarness(clock, prefersSouth: false)
        let (north, _) = harness.emptyInboxes()
        north.hold()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { north.lists == 1 })
        #expect(await clock.advance(upTo: 60) { harness.unreachableReports == 1 })
        await clock.pass(20)
        #expect(harness.startedChecks == 1)
        #expect(north.lists == 1)
        #expect(await harness.failures(of: self.north) == 1)
        #expect(await harness.engine.currentPacing().inboxResumeWanted == false)
        await harness.finish()
    }

    @Test("Once a list arrived, a download without an answer resumes at once")
    func noDownloadResumes() async throws {
        let clock = ManualClock(start: Date())
        let harness = try await listHarness(clock)
        let (_, south) = harness.emptyInboxes()
        south.keepMessage()
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { harness.events.inboxSync.contains(.downloading(completed: 0, total: 1)) })
        #expect(await clock.advance(upTo: 90) { south.lists == 2 })
        #expect(harness.events.inboxSync.contains(.failed(.interrupted)))
        #expect(harness.unreachableReports == 0)
        #expect(await harness.failures(of: self.south) == 0)
        await harness.finish()
    }

    @Test("The MagHop inbox heard after the first check of another relay is checked once, at once")
    func checksInboxHeardLater() async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { $0.magHopInbox = inbox }
        let (north, south) = harness.emptyInboxes()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        #expect(north.lists == 1)
        // Well within the 60 s between automatic checks.
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 2 })
        #expect(south.lists == 1)
        // Announced again, or selected again after the switch was off: no further check.
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 4)
        await harness.engine.setRelayChoice(.automatic(prefersMagHopInboxes: false), previous: nil)
        #expect(await eventually { harness.events.relaySelections.last??.destination == self.north })
        await harness.engine.setRelayChoice(.standard, previous: nil)
        #expect(await eventually { harness.events.relaySelections.last??.destination == inbox })
        try await Task.sleep(for: .milliseconds(800))
        #expect(north.lists == 1)
        #expect(south.lists == 1)
        #expect(harness.startedChecks == 2)
        await harness.finish()
    }

    @Test("The MagHop inbox heard during a check of another relay is checked once after it, whose result stays")
    func checksInboxHeardDuringCheck() async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { $0.magHopInbox = inbox }
        let (north, south) = harness.emptyInboxes()
        north.hold()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { north.lists == 1 })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually { harness.events.relaySelections.last??.destination == inbox })
        try await Task.sleep(for: .milliseconds(300))
        #expect(south.lists == 0)
        north.release()
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 2 })
        try await Task.sleep(for: .milliseconds(800))
        #expect(north.lists == 1)
        #expect(south.lists == 1)
        // Checking, finished, checking, finished: no failure, and nothing between the checks.
        #expect(harness.startedChecks == 2)
        #expect(harness.events.inboxSync.count == 4)
        await harness.finish()
    }

    @Test("Another relay that fails while the MagHop inbox is found hands the check over without a failure")
    func handsFailedCheckOver() async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.magHopInbox = inbox
            configuration.linkEstablishmentTimeout = 2
        }
        let preferred = InboxAgent(node: harness.node, identity: RelayKeys.south)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: north) == 1 })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(preferred.lists == 1)
        #expect(harness.startedChecks == 1)
        #expect(harness.unreachableReports == 0)
        await harness.finish()
    }

    @Test("Off, Manual and the switch off never check the MagHop inbox when it is heard", arguments: [
        RelayPreference.off, .specific(RelayFactory.destination(RelayKeys.north)), .automatic(prefersMagHopInboxes: false),
    ])
    func noInboxCheckWithoutPreference(preference: RelayPreference) async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { $0.magHopInbox = inbox }
        await harness.engine.setRelayChoice(preference, previous: nil)
        let (north, south) = harness.emptyInboxes()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        if preference != .off {
            #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        }
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        try await Task.sleep(for: .seconds(1))
        #expect(north.lists == (preference == .off ? 0 : 1))
        #expect(harness.linkRequests(to: inbox) == 0)
        #expect(south.lists == 0)
        await harness.finish()
    }

    @Test("A MagHop inbox that does not answer its check backs off, and is checked once more when that ends")
    func failedInboxCheckBacksOff() async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.magHopInbox = inbox
            configuration.relaySelection.preferredFailureBackoff = 4
        }
        let other = InboxAgent(node: harness.node, identity: RelayKeys.north)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        // It fails, and the same check ends on the other relay: no failure is shown.
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 2 })
        #expect(harness.unreachableReports == 0)
        let requests = harness.linkRequests(to: inbox)
        #expect(requests >= 1)
        // An announce on the same route does not end the back-off.
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        try await Task.sleep(for: .seconds(1.5))
        #expect(harness.linkRequests(to: inbox) == requests)
        #expect(harness.startedChecks == 2)
        // The back-off ends: one more check, which finds the inbox.
        let preferred = InboxAgent(node: harness.node, identity: RelayKeys.south)
        #expect(await eventually(timeout: 15) { preferred.lists == 1 })
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 3 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(harness.startedChecks == 3)
        #expect(other.lists == 2)
        await harness.finish()
    }

    @Test("A new message is stored on the MagHop inbox while it is preferred")
    func depositsOnMagHopInbox() async throws {
        let inbox = south
        let harness = try await RelayChoiceHarness.start { $0.magHopInbox = inbox }
        let preferred = LinkAgent(node: harness.node, identity: RelayKeys.south, fullName: KnownAspect.lxmfPropagation.rawValue)
        let other = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try await harness.announcePeer()
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Keep this for later")
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).contains(where: isStored) })
        #expect(harness.events.outbound(id).contains(.sendingToRelay(node: south)))
        #expect(preferred.data.count + preferred.resources.count >= 1)
        #expect(other.data.isEmpty && other.resources.isEmpty)
        await harness.finish()
    }
}

/// How the preferred MagHop inbox (South here) comes back after failures, on a clock that only the
/// tests move. It is silent unless an `InboxAgent` plays it; North answers its checks.
@Suite("Preferred relay retry", .serialized)
struct PreferredRelayRetryTests {
    private let north = RelayFactory.destination(RelayKeys.north)
    private let south = RelayFactory.destination(RelayKeys.south)
    /// Longer than the timeout of a handshake, shorter than every back-off.
    private let handshake: TimeInterval = 1

    /// Starts an engine that prefers South, whose first check failed: North is in use.
    private func startWithFailure(clock: ManualClock) async throws -> (RelayChoiceHarness, InboxAgent) {
        let inbox = south
        let harness = try await RelayChoiceHarness.start(clock: clock) { $0.magHopInbox = inbox }
        let other = InboxAgent(node: harness.node, identity: RelayKeys.north)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 1 })
        clock.advance(by: handshake)
        #expect(await harness.waitForFailures(1, of: south))
        #expect(await eventually(timeout: 15) { harness.relayInUse == north && harness.finishedChecks == 2 })
        return (harness, other)
    }

    /// Waits a little, then checks that the inbox got no further link request.
    private func expectRequests(_ count: Int, on harness: RelayChoiceHarness) async throws {
        try await Task.sleep(for: .milliseconds(400))
        #expect(harness.linkRequests(to: south) == count)
    }

    @Test("Repeated failures back off for 1, 2, then 4 minutes, at most a quarter longer, without another event")
    func repeatedFailures() async throws {
        let clock = ManualClock()
        let (harness, other) = try await startWithFailure(clock: clock)
        for (index, delay) in [60.0, 120, 240, 240].enumerated() {
            clock.advance(by: delay - 2)
            try await expectRequests(index + 1, on: harness)
            #expect(harness.relayInUse == north)
            clock.advance(by: delay / 4 + 2)
            #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == index + 2 })
            clock.advance(by: handshake)
            #expect(await harness.waitForFailures(index + 2, of: south))
            // The same check ends on the other relay, and no failure is shown.
            #expect(await eventually(timeout: 15) { harness.relayInUse == north && harness.finishedChecks == index + 3 })
        }
        #expect(harness.unreachableReports == 0)
        #expect(other.lists >= 5)
        await harness.finish()
    }

    @Test("An inbox that failed after a completed check is checked and used again when its back-off ends")
    func returnsAfterEarlierCheck() async throws {
        let inbox = south
        let clock = ManualClock()
        let harness = try await RelayChoiceHarness.start(clock: clock) { configuration in
            configuration.magHopInbox = inbox
            configuration.linkIdleTimeout = 30
        }
        let other = InboxAgent(node: harness.node, identity: RelayKeys.north)
        let preferred = InboxAgent(node: harness.node, identity: RelayKeys.south)
        try await harness.announceBothRelays()
        // Its own check completed, not only North's: the answer is no longer on its way.
        #expect(await eventually(timeout: 15) {
            harness.activity.contains { $0.node == south && $0.kind == .checkSucceeded }
        })
        #expect(await eventually(timeout: 15) { harness.relayInUse == south })
        // The relay restarts, its idle link closed: a check on the same connection fails.
        preferred.stop()
        clock.advance(by: 31)
        try await Task.sleep(for: .milliseconds(300))
        let requests = harness.linkRequests(to: south)
        await harness.engine.checkForMessages()
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == requests + 1 })
        clock.advance(by: handshake)
        #expect(await eventually(timeout: 15) { harness.relayInUse == north })
        #expect(await eventually(timeout: 15) { other.lists >= 1 })
        // It is back; nothing tells the engine.
        let back = InboxAgent(node: harness.node, identity: RelayKeys.south)
        clock.advance(by: 76)
        #expect(await eventually(timeout: 15) { back.lists == 1 && harness.relayInUse == south })
        #expect(await harness.waitForFailures(0, of: south))
        await harness.finish()
    }

    @Test("A check the user asks for tries the inbox first during its back-off, and the other relay after it")
    func userCheckTriesInboxFirst() async throws {
        let clock = ManualClock()
        let (harness, other) = try await startWithFailure(clock: clock)
        // Still silent: the check goes on with the other relay.
        let lists = other.lists
        await harness.engine.checkForMessages()
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 2 })
        #expect(other.lists == lists)
        clock.advance(by: handshake)
        #expect(await eventually(timeout: 15) { other.lists == lists + 1 })
        #expect(await harness.waitForFailures(2, of: south))
        // Back: the check ends there, and the inbox is in use again.
        let preferred = InboxAgent(node: harness.node, identity: RelayKeys.south)
        await harness.engine.checkForMessages()
        #expect(await eventually(timeout: 15) { preferred.lists == 1 && harness.relayInUse == south })
        #expect(await harness.waitForFailures(0, of: south))
        try await Task.sleep(for: .milliseconds(400))
        #expect(preferred.lists == 1)
        #expect(other.lists == lists + 1)
        await harness.finish()
    }

    @Test("A new connection cuts the back-off short, but a flapping one starts one try every 45 s at most")
    func flappingConnection() async throws {
        let clock = ManualClock()
        let (harness, other) = try await startWithFailure(clock: clock)
        for _ in 0 ..< 3 {
            try await harness.reconnect()
        }
        try await expectRequests(1, on: harness)
        // 45 s after the failure, before the end of the back-off. The inbox takes the link, and
        // the connection drops before its answer, again and again: no failure, and no further try.
        let preferred = InboxAgent(node: harness.node, identity: RelayKeys.south)
        preferred.hold()
        clock.advance(by: 46)
        #expect(await eventually(timeout: 15) { preferred.lists == 1 })
        for _ in 0 ..< 3 {
            try await harness.reconnect()
        }
        try await expectRequests(2, on: harness)
        #expect(await harness.failures(of: south) == 1)
        preferred.release()
        clock.advance(by: 46)
        #expect(await eventually(timeout: 15) { preferred.lists == 2 && harness.relayInUse == south })
        #expect(await harness.waitForFailures(0, of: south))
        #expect(other.lists >= 1)
        await harness.finish()
    }

    /// As for every relay, a link that was still opening when the connection dropped is asked for
    /// again on the next one: the same check goes on, once per connection.
    @Test("A try whose link was still opening goes on with the next connection, without a failure or another check")
    func flappingWhileLinkOpens() async throws {
        let clock = ManualClock()
        let (harness, _) = try await startWithFailure(clock: clock)
        clock.advance(by: 76)
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 2 })
        let checks = harness.startedChecks
        for count in 3 ... 5 {
            try await harness.reconnect()
            #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == count })
        }
        try await expectRequests(5, on: harness)
        #expect(harness.startedChecks == checks)
        #expect(await harness.failures(of: south) == 1)
        await harness.finish()
    }

    @Test("A change of the network cuts the back-off short while the connection lives; losing the network does not", arguments: [
        ("satisfied|cellular", true), ("unsatisfied|", false),
    ])
    func networkChange(signature: String, retries: Bool) async throws {
        let clock = ManualClock()
        let (harness, other) = try await startWithFailure(clock: clock)
        await harness.engine.networkPathChanged(signature: "satisfied|wifi")
        await harness.engine.networkPathChanged(signature: signature)
        try await expectRequests(1, on: harness)
        clock.advance(by: 46)
        if retries {
            #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 2 })
        } else {
            try await expectRequests(1, on: harness)
        }
        #expect(other.lists >= 1)
        await harness.finish()
    }

    @Test("A long back-off saved by an older version ends by the new rule", arguments: [(600.0, 0.0), (10, 36)])
    func restoredBackoff(age: TimeInterval, wait: TimeInterval) async throws {
        let inbox = south
        let clock = ManualClock()
        let failedAt = clock.now().addingTimeInterval(-age)
        let harness = try await RelayChoiceHarness.start(clock: clock, configure: { $0.magHopInbox = inbox }, prepare: { engine in
            // Six failures: an hour under the ordinary rule.
            await engine.restorePacing(EnginePacing(
                identity: engine.ownDestination,
                relayBackoffs: [EnginePacing.RelayBackoff(node: inbox, failures: 6, lastFailure: failedAt)]
            ))
        })
        let (other, preferred) = harness.emptyInboxes()
        try await harness.announceBothRelays()
        if wait > 0 {
            #expect(await eventually(timeout: 15) { other.lists == 1 })
            try await expectRequests(0, on: harness)
            clock.advance(by: wait)
        }
        #expect(await eventually(timeout: 15) { preferred.lists == 1 && harness.relayInUse == south })
        #expect(await harness.waitForFailures(0, of: south))
        await harness.finish()
    }

    /// The same relay, South, under every choice that does not prefer it. The last case keeps the
    /// preference on, for an inbox never heard: South is then one of the other relays.
    @Test("Off, Manual, the switch off, and other relays keep the ordinary back-off", arguments: [
        (RelayPreference.off, true), (.specific(RelayFactory.destination(RelayKeys.south)), true),
        (.automatic(prefersMagHopInboxes: false), true), (.standard, false),
    ])
    func ordinaryBackoff(preference: RelayPreference, isMagHopInbox: Bool) async throws {
        let inbox = isMagHopInbox ? south : MagHopInbox.destination
        let clock = ManualClock()
        let harness = try await RelayChoiceHarness.start(clock: clock, configure: { $0.magHopInbox = inbox }, prepare: { engine in
            await engine.setRelayChoice(preference, previous: nil)
        })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South", hops: 2)
        let first = preference == .off ? 0 : 1
        if first > 0 {
            #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 1 })
            clock.advance(by: handshake)
            #expect(await harness.waitForFailures(1, of: south))
        }
        clock.advance(by: 80)
        try await expectRequests(first, on: harness)
        try await harness.reconnect(announcing: false)
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South", hops: 2)
        clock.advance(by: 100)
        try await expectRequests(first, on: harness)
        clock.advance(by: 121)
        if first > 0 {
            #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 2 })
        } else {
            try await expectRequests(0, on: harness)
        }
        await harness.finish()
    }

    @Test("A deposit falls back at once when the inbox fails, and none waits for it until a check of it completed")
    func depositsDoNotWait() async throws {
        let inbox = south
        // The stamps and links keep their own time, so this one runs on the system clock: the
        // inbox is tried, in vain, about every second.
        let harness = try await RelayChoiceHarness.start { configuration in
            configuration.magHopInbox = inbox
            configuration.relaySelection.preferredFailureBackoff = 0.5
            configuration.relaySelection.preferredMaximumFailureBackoff = 0.5
        }
        let other = InboxAgent(node: harness.node, identity: RelayKeys.north)
        try await harness.announcePeer()
        try await harness.announceBothRelays()
        let first = UUID()
        await harness.engine.send(id: first, to: PeerFactory.destination, content: "While it fails")
        #expect(await eventually(timeout: 20) { harness.events.outbound(first).contains(where: isStored) })
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) >= 2 })
        for _ in 0 ..< 3 {
            let id = UUID()
            await harness.engine.send(id: id, to: PeerFactory.destination, content: "After it failed")
            #expect(await eventually(timeout: 20) { harness.events.outbound(id).contains(where: isStored) })
            #expect(!harness.events.outbound(id).contains(.sendingToRelay(node: south)))
        }
        #expect(harness.activity.filter { $0.kind == .depositAccepted && $0.node == north }.count == 4)
        #expect(other.lists >= 1)
        await harness.finish()
    }

    /// The deposit and the check do not wait for the answer; when it comes, the inbox is checked.
    @Test("With another relay both go on at once, and the inbox is checked when its path is answered")
    func pathAnsweredAfterFallback() async throws {
        let inbox = south
        let clock = ManualClock(start: Date())
        let harness = try await RelayChoiceHarness.start(clock: clock) { configuration in
            configuration.magHopInbox = inbox
            configuration.linkEstablishmentTimeout = 18
        }
        let north = InboxAgent(node: harness.node, identity: RelayKeys.north)
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        #expect(await eventually(timeout: 15) { harness.finishedChecks == 1 })
        try await harness.announceRelay(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        #expect(await eventually(timeout: 15) { harness.linkRequests(to: south) == 1 })
        let requests = harness.pathRequests(for: south)
        #expect(await clock.advance(upTo: 30) { harness.finishedChecks == 2 && north.lists == 2 })
        #expect(await eventually(timeout: 15) { harness.pathRequests(for: south) == requests + 1 })
        #expect(await harness.waitForFailures(1, of: south))
        #expect(harness.linkRequests(to: south) == 1)
        try await harness.announcePeer()
        let id = UUID()
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Not held up")
        #expect(await clock.advance(upTo: 30) { harness.events.outbound(id).contains(where: isStored) })
        #expect(harness.activity.filter { $0.kind == .depositAccepted }.map(\.node) == [self.north])
        let answered = InboxAgent(node: harness.node, identity: RelayKeys.south)
        var response = try RelayFactory.announce(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 5)
        response[34] = AnnounceBuilder.pathResponseContext
        harness.node.send(response)
        // At once, not after the back-off of 60 s.
        #expect(await eventually(timeout: 15) { answered.lists == 1 && harness.finishedChecks == 3 })
        #expect(await harness.failures(of: south) == 0)
        #expect(harness.activity.filter { $0.kind == .depositAccepted }.count == 1)
        await harness.finish()
    }

    /// The server that leads to the inbox connects later than the others, for example because a
    /// public hub waits up to 30 s after a launch.
    @Test("An inbox without a path while a server is not connected yet does not back off, and is checked when it connects", arguments: [
        true, false,
    ])
    func waitsForFurtherServer(answersPathRequest: Bool) async throws {
        let inbox = south
        let clock = ManualClock()
        var configuration = testConfiguration()
        configuration.magHopInbox = inbox
        configuration.linkEstablishmentTimeout = 0.8
        configuration.relayDiscoveryWait = 0.5
        configuration.pathRequestGate = 45
        let (local, hub) = (try FakeNode(), try FakeNode())
        let localServer = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await local.start()))
        let hubServer = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await hub.start()))
        // Nothing listens there: the hub's place in the list until it can connect.
        let absent = ServerEndpoint(id: hubServer.id, endpoint: NodeEndpoint(host: "127.0.0.1", port: 1))
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
        let events = EventLog(engine.events())
        let harness = RelayChoiceHarness(node: local, engine: engine, events: events)
        let other = InboxAgent(node: local, identity: RelayKeys.north)
        let preferred = InboxAgent(node: hub, identity: RelayKeys.south)
        let saved = try RelayFactory.announce(RelayKeys.south, stamp: RelayKeys.southStamp, name: "MagHop", hops: 2)
        // Both relays are known from earlier, as after a relaunch.
        let savedOther = try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        await engine.start(servers: [localServer, absent], displayName: "Relay test", knownPeers: [saved, savedOther])
        #expect(await eventually { harness.pathRequests(for: south) == 1 && harness.startedChecks == 1 })
        try await harness.announceRelay(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge", hops: 1)
        // No answer: the check goes on with the other relay, and the inbox gets no failure.
        // Second by second: one jump of 6 s would be a suspension.
        await clock.pass(6)
        #expect(await eventually(timeout: 15) { other.lists == 1 && harness.relayInUse == north })
        #expect(await harness.failures(of: south) == 0)
        clock.advance(by: 23)
        try await Task.sleep(for: .milliseconds(300))
        #expect(harness.startedChecks == 1)

        await engine.updateServers([localServer, hubServer])
        let hubSide = RelayChoiceHarness(node: hub, engine: engine, events: events)
        #expect(await eventually(timeout: 15) { hubSide.pathRequests(for: south) == 1 })
        if answersPathRequest {
            // At once, well within the minimum interval.
            hub.send(saved)
            #expect(await eventually(timeout: 15) { preferred.lists == 1 && harness.relayInUse == south })
        } else {
            try await Task.sleep(for: .milliseconds(300))
            #expect(harness.startedChecks == 1)
            // 45 s after the first try it is tried again; now that every server is connected, a
            // missing path is a failure like any other.
            clock.advance(by: 17)
            #expect(await eventually(timeout: 15) { harness.startedChecks == 2 })
            await clock.pass(6)
            #expect(await harness.waitForFailures(1, of: south))
            #expect(harness.relayInUse == north)
        }
        await engine.stop()
        local.stop()
        hub.stop()
    }
}

/// Whether a status names a relay or a relay's failure, which Off must never show.
private func isRelayStatus(_ status: OutboundStatus) -> Bool {
    switch status {
    case .preparing, .sendingToRelay, .storedForDelivery, .storageUnconfirmed, .relayFailed: return true
    case .retrying(let failure): return failure != .recipientUnreachable
    default: return false
    }
}
