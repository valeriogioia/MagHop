// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// An engine on a manual clock, connected to a fake node. A suspension is one jump of the clock:
/// the engine's next tick then comes that much later than planned, as it does after the app or
/// the Mac was suspended. Links have the timeout of the app: 6 s, and 6 s per hop.
private struct SuspensionHarness: Sendable {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    let clock: ManualClock
    /// The relay's destination.
    let north = RelayFactory.destination(RelayKeys.north)

    /// Starts the node and the engine.
    ///
    /// - Parameters:
    ///   - preferred: Whether the relay is the MagHop inbox, which has a back-off of its own.
    ///   - knownPeers: Announces saved by an earlier run.
    ///   - configure: Changes to the configuration.
    static func start(
        preferred: Bool = false, knownPeers: [Data] = [], configure: (inout EngineConfiguration) -> Void = { _ in }
    ) async throws -> SuspensionHarness {
        var configuration = testConfiguration()
        configuration.relayDiscoveryWait = 0.5
        configuration.linkEstablishmentTimeout = nil
        configuration.retryInterval = 600
        configuration.maximumRetryInterval = 600
        if preferred {
            configuration.magHopInbox = RelayFactory.destination(RelayKeys.north)
        }
        configure(&configuration)
        let clock = ManualClock(start: Date())
        let node = try FakeNode()
        let port = try await node.start()
        let echo = ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        ) { line in
            if echo { print("LOG \(line)") }
        }
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Suspension", knownPeers: knownPeers)
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        return SuspensionHarness(node: node, engine: engine, events: events, clock: clock)
    }

    /// Delivers the relay's announce.
    func announceNorth() throws {
        node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
    }

    /// Delivers the peer's announce.
    func announcePeer() async throws {
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: clock.now())))
        #expect(await eventually { !events.peers.isEmpty })
    }

    /// The link requests sent to a destination.
    func linkRequests(to destination: Data) -> Int {
        node.parsed(.linkRequest).filter { $0.packet.destinationHash == destination }.count
    }

    /// The path requests sent for a destination.
    func pathRequests(for destination: Data) -> Int {
        node.parsed(.data).filter {
            $0.packet.destinationHash == PathRequest.controlDestinationHash
                && PathRequest(data: $0.packet.data)?.destinationHash == destination
        }.count
    }

    /// How many checks started.
    var checks: Int {
        events.inboxSync.filter { $0 == .checking }.count
    }

    /// Whether a check ended because no relay answered.
    var relayUnreachable: Bool {
        events.inboxSync.contains { if case .relayUnreachable = $0 { true } else { false } }
    }

    /// The failures the engine counts for the relay now.
    func failures() async -> Int {
        await engine.currentPacing().relayBackoffs.first { $0.node == north }?.failures ?? 0
    }

    /// Plays the relay, for the packets sent from now on.
    func answerAsNorth() -> LinkAgent {
        LinkAgent(node: node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
    }

    /// Lets time pass in jumps of 10 s, each of which the engine takes for a suspension, until
    /// `condition` or for `seconds`. Returns the seconds that passed.
    func passLate(atMost seconds: Int, until condition: () -> Bool) async -> Int {
        var passed = 0
        while passed < seconds, !condition() {
            await clock.step(by: 10)
            passed += 10
            // The replacement of a link leaves in a task of its own.
            try? await Task.sleep(for: .milliseconds(200))
        }
        return passed
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

private extension EngineCore {
    /// Whether the inbox check asked a relay for its list and waits for the answer.
    var waitsForList: Bool {
        if case .listing = inboxSync?.phase { inboxSync?.listRequestedAt != nil } else { false }
    }
}

/// Whether the engine identified on a link to the agent, which it does to ask for the messages.
private func isIdentified(_ agent: LinkAgent) -> Bool {
    agent.seen.events.contains { if case .identified = $0 { true } else { false } }
}

/// A text too long for one packet: it goes over a link.
private let longText = String(repeating: "Field notes from the ridge. ", count: 60)

@Suite("A suspension while a link opens", .serialized)
struct SuspendedLinkTests {
    /// The relay is healthy, but its proof is lost with the suspension: the check goes on over
    /// one new link, and the relay does not back off.
    @Test("The check goes on over a new link, and the relay is not set aside", arguments: [false, true])
    func relayIsNotSetAside(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred)
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        let agent = harness.answerAsNorth()
        harness.clock.advance(by: 60)
        // What the app does when it becomes active.
        await harness.engine.checkForMessagesIfDue()
        #expect(await eventually { isIdentified(agent) })
        #expect(harness.linkRequests(to: harness.north) == 2)
        #expect(harness.checks == 1, "the same check goes on")
        #expect(!harness.relayUnreachable, "\(harness.events.inboxSync)")
        #expect(await harness.failures() == 0)
        agent.stop()
        await harness.finish()
    }

    @Test("A list that ran out over a suspension does not cost the relay its large packets")
    func listKeepsLargePackets() async throws {
        let harness = try await SuspensionHarness.start()
        // It opens the link with large packets and leaves the list unanswered.
        let agent = LinkAgent(
            node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue,
            maximumMTU: LinkRequest.maximumMTU
        )
        try harness.announceNorth()
        let core = harness.engine.core
        #expect(await eventually { isIdentified(agent) })
        for _ in 0 ..< 500 where await !core.waitsForList { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await core.waitsForList)
        await harness.clock.step(by: 120)
        await harness.clock.pass(2)
        try #require(await core.suspension.resumedAt != nil)
        #expect(await core.defaultMTUDestinations.isEmpty)
        #expect(await core.largePackets.losses.isEmpty)
        #expect(await core.linkMTU(to: harness.north, through: core.onlineInterfaces[0]) == LinkRequest.maximumMTU)
        agent.stop()
        await harness.finish()
    }

    @Test("A connection that ends up to 10 s after a gap, noticed or not, ended with it; one opened later did not")
    func connectionEndsAfterGap() async throws {
        let harness = try await SuspensionHarness.start()
        let core = harness.engine.core
        let opened = harness.clock.now()
        await harness.clock.pass(1)
        #expect(await !core.endedWithSuspension(connectedAt: opened, at: harness.clock.now()))
        await harness.clock.step(by: 60)
        await harness.clock.pass(3)
        try #require(await core.suspension.resumedAt != nil)
        let time = harness.clock.now()
        #expect(await core.endedWithSuspension(connectedAt: opened, at: time))
        #expect(await !core.endedWithSuspension(connectedAt: time, at: time))
        await harness.clock.pass(9)
        #expect(await !core.endedWithSuspension(connectedAt: opened, at: harness.clock.now()))
        await harness.finish()
    }

    @Test("A gap shorter than the timeout leaves the link as it is")
    func shortGap() async throws {
        let harness = try await SuspensionHarness.start()
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        harness.clock.advance(by: 2)
        await harness.engine.checkForMessagesIfDue()
        await harness.clock.pass(2)
        #expect(harness.linkRequests(to: harness.north) == 1)
        #expect(harness.checks == 1)
        #expect(!harness.relayUnreachable)
        await harness.finish()
    }

    /// The link had too little time awake to be judged, although it expires on an ordinary tick.
    @Test("A link that expires shortly after a gap is not a failure either", arguments: [false, true])
    func expiresAfterTheGap(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred)
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        let agent = harness.answerAsNorth()
        harness.clock.advance(by: 15)
        #expect(await harness.clock.advance(upTo: 10) { isIdentified(agent) })
        #expect(harness.linkRequests(to: harness.north) == 2)
        #expect(harness.checks == 1)
        #expect(await harness.failures() == 0)
        agent.stop()
        await harness.finish()
    }

    @Test("A relay that does not answer an awake device counts as unreachable and backs off", arguments: [false, true])
    func awakeTimeout(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred)
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        #expect(await harness.clock.advance(upTo: 40) { harness.relayUnreachable })
        #expect(await harness.failures() == 1)
        await harness.engine.checkForMessagesIfDue()
        await harness.clock.pass(5)
        #expect(harness.linkRequests(to: harness.north) == 1)
        #expect(harness.checks == 1)
        await harness.finish()
    }

    @Test("After a gap the new link gets no second chance: its own timeout counts", arguments: [false, true])
    func awakeTimeoutAfterTheGap(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred) { $0.linkEstablishmentTimeout = 8 }
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        harness.clock.advance(by: 60)
        #expect(await eventually { harness.linkRequests(to: harness.north) == 2 })
        #expect(!harness.relayUnreachable)
        #expect(await harness.clock.advance(upTo: 40) { harness.relayUnreachable })
        #expect(await harness.failures() == 1)
        await harness.clock.pass(5)
        #expect(harness.linkRequests(to: harness.north) == 2)
        await harness.finish()
    }

    @Test("A gap without an open link changes nothing: a later timeout counts")
    func gapWithoutLink() async throws {
        let harness = try await SuspensionHarness.start { $0.linkEstablishmentTimeout = 8 }
        harness.clock.advance(by: 60)
        await harness.clock.pass(1)
        #expect(harness.linkRequests(to: harness.north) == 0)
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        #expect(await harness.clock.advance(upTo: 40) { harness.relayUnreachable })
        #expect(harness.linkRequests(to: harness.north) == 1)
        #expect(await harness.failures() == 1)
        await harness.finish()
    }

    @Test("Two gaps in a row cost one new link each, and the check still ends well", arguments: [false, true])
    func twoGaps(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred)
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        harness.clock.advance(by: 60)
        #expect(await eventually { harness.linkRequests(to: harness.north) == 2 })
        await harness.clock.pass(2)
        #expect(harness.linkRequests(to: harness.north) == 2)
        let agent = harness.answerAsNorth()
        harness.clock.advance(by: 60)
        #expect(await eventually { isIdentified(agent) })
        #expect(harness.linkRequests(to: harness.north) == 3)
        #expect(harness.checks == 1)
        #expect(!harness.relayUnreachable)
        #expect(await harness.failures() == 0)
        agent.stop()
        await harness.finish()
    }

    @Test("A silent relay backs off in the end, however often the device is suspended", arguments: [false, true])
    func endlessGaps(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred)
        try harness.announceNorth()
        for gap in 1 ... 4 {
            #expect(await eventually { harness.linkRequests(to: harness.north) == gap })
            #expect(!harness.relayUnreachable)
            harness.clock.advance(by: 60)
        }
        #expect(await eventually { harness.relayUnreachable })
        #expect(harness.linkRequests(to: harness.north) == 4)
        #expect(await harness.failures() == 1)
        await harness.finish()
    }

    /// Ticks may keep coming late, as with App Nap: each one looks like a suspension.
    @Test("With every tick 10 s late, a silent relay still fails after four links, and backs off", arguments: [false, true])
    func lateTicks(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred)
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        let waited = await harness.passLate(atMost: 300) { harness.relayUnreachable }
        #expect(waited <= 120, "four links, each with its timeout and one late tick")
        #expect(harness.linkRequests(to: harness.north) == 4)
        #expect(await harness.failures() == 1)
        _ = await harness.passLate(atMost: 30) { false }
        #expect(harness.linkRequests(to: harness.north) == 4, "the relay is left alone during its back-off")
        await harness.finish()
    }

    @Test("A gap while disconnected blames no relay, and one check runs after the connection is back", arguments: [false, true])
    func gapWhileDisconnected(preferred: Bool) async throws {
        let harness = try await SuspensionHarness.start(preferred: preferred) { $0.reconnectInitialDelay = 1 }
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        harness.node.dropClient()
        #expect(await eventually { harness.events.connection.last != .connected })
        harness.clock.advance(by: 60)
        let agent = harness.answerAsNorth()
        #expect(await eventually { harness.events.connectedCount == 2 && harness.node.connections == 2 })
        try harness.announceNorth()
        #expect(await eventually { isIdentified(agent) })
        #expect(harness.linkRequests(to: harness.north) == 2)
        #expect(!harness.relayUnreachable)
        #expect(await harness.failures() == 0)
        agent.stop()
        await harness.finish()
    }

    /// Before its link request, the engine waits for a current path to the relay: the same rule.
    @Test("A suspension while the path to the relay is looked for does not set it aside", arguments: [false, true])
    func pathWait(preferred: Bool) async throws {
        let saved = try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let harness = try await SuspensionHarness.start(preferred: preferred, knownPeers: [saved]) { $0.pathRequestGate = 45 }
        #expect(await eventually { harness.pathRequests(for: harness.north) == 1 })
        let agent = harness.answerAsNorth()
        harness.clock.advance(by: 60)
        #expect(await eventually { harness.pathRequests(for: harness.north) == 2 })
        #expect(!harness.relayUnreachable, "\(harness.events.inboxSync)")
        var response = saved
        response[34] = 0x0B
        harness.node.send(response)
        #expect(await eventually { isIdentified(agent) })
        #expect(await harness.failures() == 0)
        #expect(harness.checks == 1)
        agent.stop()
        await harness.finish()
    }

    @Test("A path nobody answers on an awake device counts as one failure, also after a gap", arguments: [false, true])
    func pathWaitAwake(preferred: Bool) async throws {
        let saved = try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        let harness = try await SuspensionHarness.start(preferred: preferred, knownPeers: [saved]) { $0.pathRequestGate = 45 }
        #expect(await eventually { harness.pathRequests(for: harness.north) == 1 })
        harness.clock.advance(by: 60)
        #expect(await eventually { harness.pathRequests(for: harness.north) == 2 })
        #expect(await harness.clock.advance(upTo: 30) { harness.relayUnreachable })
        #expect(await harness.failures() == 1)
        #expect(harness.linkRequests(to: harness.north) == 0)
        await harness.finish()
    }
}

@Suite("A suspension while a message or a download is on its way", .serialized)
struct SuspendedDeliveryTests {
    /// Two links to a person may fail before the message leaves for a relay: a suspension must
    /// not use one up.
    @Test("A link to a person interrupted by a gap is no failed attempt")
    func directLink() async throws {
        let harness = try await SuspensionHarness.start { $0.linkEstablishmentTimeout = 8 }
        try await harness.announcePeer()
        let id = UUID()
        let time = harness.clock.now()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: longText, sentAt: time, retryUntil: time.addingTimeInterval(3600)
        )
        #expect(await eventually { harness.linkRequests(to: PeerFactory.destination) == 1 })
        harness.clock.advance(by: 60)
        #expect(await eventually { harness.linkRequests(to: PeerFactory.destination) == 2 })
        // Both attempts are still to come: the link after the gap, and one more.
        #expect(await harness.clock.advance(upTo: 40) { harness.linkRequests(to: PeerFactory.destination) == 3 })
        #expect(!harness.events.outbound(id).contains(.retrying(.noRelay)))
        #expect(await harness.clock.advance(upTo: 40) { harness.events.outbound(id).last == .retrying(.noRelay) })
        #expect(harness.linkRequests(to: PeerFactory.destination) == 3)
        await harness.finish()
    }

    @Test("With every tick 10 s late, a person who never answers still uses up both attempts")
    func lateTicks() async throws {
        let harness = try await SuspensionHarness.start()
        try await harness.announcePeer()
        let id = UUID()
        let time = harness.clock.now()
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: longText, sentAt: time, retryUntil: time.addingTimeInterval(3600)
        )
        #expect(await eventually { harness.linkRequests(to: PeerFactory.destination) == 1 })
        let waited = await harness.passLate(atMost: 600) { harness.events.outbound(id).last == .retrying(.noRelay) }
        #expect(waited <= 240, "two attempts of four links, each with its timeout and one late tick")
        #expect(harness.linkRequests(to: PeerFactory.destination) == 8)
        _ = await harness.passLate(atMost: 30) { false }
        #expect(harness.linkRequests(to: PeerFactory.destination) == 8, "the message waits for its next attempt")
        await harness.finish()
    }

    @Test("A deposit whose link was interrupted by a gap is stored over a new link")
    func depositLink() async throws {
        let harness = try await SuspensionHarness.start()
        try await harness.announcePeer()
        let id = UUID()
        // The proofs of the direct copies never come: the message goes to the relay, on the link
        // the check opens too.
        try harness.announceNorth()
        #expect(await eventually { harness.linkRequests(to: harness.north) == 1 })
        await harness.engine.send(id: id, to: PeerFactory.destination, content: "Kept for you", sentAt: harness.clock.now())
        #expect(await harness.clock.advance(upTo: 10) {
            harness.events.outbound(id).contains(.sendingToRelay(node: harness.north))
        })
        let agent = harness.answerAsNorth()
        harness.clock.advance(by: 60)
        #expect(await eventually { harness.events.outbound(id).contains(where: isStored) }, "\(harness.events.outbound(id))")
        #expect(harness.linkRequests(to: harness.north) == 2, "the check and the deposit share the new link")
        #expect(await harness.failures() == 0)
        agent.stop()
        await harness.finish()
    }

    /// The request runs out with the gap: the check is interrupted, which is no relay failure,
    /// and resumes at once.
    @Test("A check with a request on its way resumes at once after a gap, without a back-off")
    func requestInFlight() async throws {
        let harness = try await SuspensionHarness.start()
        let agent = harness.answerAsNorth()
        try harness.announceNorth()
        #expect(await eventually { isIdentified(agent) })
        harness.clock.advance(by: 60)
        await harness.engine.checkForMessagesIfDue()
        #expect(await eventually { harness.checks == 2 })
        #expect(harness.events.inboxSync.filter { $0 == .failed(.interrupted) }.count == 1)
        await harness.clock.pass(2)
        #expect(harness.checks == 2)
        #expect(!harness.relayUnreachable)
        #expect(await harness.failures() == 0)
        agent.stop()
        await harness.finish()
    }
}
