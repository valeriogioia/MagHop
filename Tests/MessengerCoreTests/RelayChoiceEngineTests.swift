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
    static func start(
        clock: ManualClock? = nil, configure: (inout EngineConfiguration) -> Void = { _ in }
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
/// at once or, after `hold()`, on `release()`.
private final class InboxAgent: @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var responder: LinkResponder
        var cursor: Int
        var lists = 0
        var isHeld = false
        var held: [Data] = []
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

    /// The list requests received so far.
    var lists: Int {
        state.withLock { $0.lists }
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
                state.lists += 1
                let id = Data(LinkPacket.packetHash(of: packet).prefix(RNSHash.truncatedLength))
                guard let payload = try? MsgPack.encode(.array([.binary(id), .array([])])) else { continue }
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
            configuration.relaySelection.failureBackoff = 3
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
            configuration.relaySelection.failureBackoff = 4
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

/// Whether a status names a relay or a relay's failure, which Off must never show.
private func isRelayStatus(_ status: OutboundStatus) -> Bool {
    switch status {
    case .preparing, .sendingToRelay, .storedForDelivery, .storageUnconfirmed, .relayFailed: return true
    case .retrying(let failure): return failure != .recipientUnreachable
    default: return false
    }
}
