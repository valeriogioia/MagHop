// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

extension EngineCore {
    /// Ends the preparation of the message's deposit as if the node did not take the message.
    /// Returns the node, or nil when no deposit is being prepared.
    func refuseDepositForTest(_ id: UUID) -> Data? {
        guard case .depositPreparing(let node)? = outbound[id]?.phase else { return nil }
        preparationTasks[id]?.cancel()
        depositPrepared(id, node: node, result: .failure(LXMFPropagationDeposit.PreparationError.tooLargeForNode(300_000)))
        return node
    }

    /// Prepares the message's deposit for `node` at the node's own low cost. Returns false when none
    /// is being prepared.
    func finishDepositForTest(_ id: UUID, node: Data) async throws -> Bool {
        guard let message = outbound[id], case .depositPreparing(let preparing) = message.phase, preparing == node,
              let recipient = peers.entry(for: message.destination)?.recipient, let relay = relays[node] else { return false }
        let deposit = try await LXMFPropagationDeposit.prepare(
            message: message.message, signer: identity, recipient: recipient, node: relay.announce.node
        )
        // Now, so that the end of the cancelled search is not taken for a refusal.
        preparationTasks[id]?.cancel()
        depositPrepared(id, node: node, result: .success(deposit))
        return true
    }

    /// Lets only `node` back off, as after a check that got no answer.
    func backOffOnlyForTest(_ node: Data) {
        for other in relays.keys { relayFailures.recordSuccess(of: other) }
        relayFailures.recordFailure(of: node, at: now())
    }

    /// Forgets that relays did not answer, and selects among them anew.
    func forgetRelayFailuresForTest() {
        for node in relays.keys {
            relayFailures.recordSuccess(of: node)
            relays[node]?.routeFailure = nil
            relays[node]?.routeRetry = nil
        }
        updateRelaySelection(afresh: true)
    }

    /// The node the message's deposit is being prepared for.
    func preparingNodeForTest(_ id: UUID) -> Data? {
        guard case .depositPreparing(let node)? = outbound[id]?.phase else { return nil }
        return node
    }

    /// The node the message's deposit goes to now.
    func depositingNodeForTest(_ id: UUID) -> Data? {
        guard case .depositing(let node)? = outbound[id]?.phase else { return nil }
        return node
    }

    /// Whether the relay did not answer its last link and no new path to it came since.
    func awaitsRelayRouteForTest(_ node: Data) -> Bool {
        relays[node]?.routeFailure != nil
    }

    /// Whether the message's current attempt leaves `node` out.
    func leavesOutForTest(_ id: UUID, node: Data) -> Bool {
        outbound[id]?.unreachableNodes.contains(node) ?? false
    }
}

/// A text too long for one packet: it goes over a link.
private let longText = String(repeating: "Field notes from the ridge. ", count: 60)

/// The preparation of a deposit fails when the node does not take the message (its size, or a
/// disabled node). Nothing was sent then, so the node must not be reported as not answering.
@Suite("Relays that do not take a message", .serialized)
struct DepositPreparationTests {
    private let north = RelayFactory.destination(RelayKeys.north)
    private let south = RelayFactory.destination(RelayKeys.south)

    /// Starts an engine on a manual clock and a node with the peer, which answers nothing, and
    /// North. Deposits take long to stamp, so the test ends their preparation.
    private func start() async throws -> (engine: LXMFMessengerEngine, node: FakeNode, events: EventLog, clock: ManualClock) {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = 10
        configuration.relayDiscoveryWait = 0.5
        configuration.minimumRelayStampCost = 40
        configuration.retryInterval = 600
        configuration.maximumRetryInterval = 600
        // A whole second: rounding a fraction could leave a message without a window a tiny one.
        let clock = ManualClock(start: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Deposit", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: clock.now())))
        node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { !events.peers.isEmpty && !events.relaysHeard.isEmpty })
        return (engine, node, events, clock)
    }

    /// Lets both direct links fail, then ends the first preparation as refused. Returns the relay
    /// it was for, or nil when none started.
    private func refuseFirst(_ id: UUID, on engine: LXMFMessengerEngine, clock: ManualClock) async -> Data? {
        for _ in 0 ..< 120 {
            if let relay = await engine.core.refuseDepositForTest(id) { return relay }
            await clock.pass(1)
        }
        return nil
    }

    @Test("With no other relay the message reports that none is available, not that none answered", arguments: [false, true])
    func noOtherRelay(hasWindow: Bool) async throws {
        let (engine, node, events, clock) = try await start()
        let id = UUID()
        let time = clock.now()
        await engine.send(
            id: id, to: PeerFactory.destination, content: longText, sentAt: time,
            retryUntil: hasWindow ? time.addingTimeInterval(7200) : nil
        )
        #expect(await refuseFirst(id, on: engine, clock: clock) == north)
        let expected: OutboundStatus = hasWindow ? .retrying(.noRelay) : .relayFailed(.noRelay)
        #expect(await eventually { events.outbound(id).last == expected }, "\(events.outbound(id))")
        #expect(!events.outbound(id).contains(.sendingToRelay(node: north)))
        if hasWindow {
            // Only the report changed: the relay stays out, and its next announce starts nothing.
            #expect(await engine.core.leavesOutForTest(id, node: north))
            let heard = events.relaysHeard.count
            node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
            #expect(await eventually { events.relaysHeard.count > heard })
            await clock.pass(2)
            #expect(events.outbound(id).last == expected)
            #expect(await engine.core.leavesOutForTest(id, node: north))
        }
        await engine.stop()
        node.stop()
    }

    /// One relay backs off after a failed check, the other does not take the message.
    @Test("A relay that backs off is still tried when the only other one does not take the message")
    func backingOffRelayComesLast() async throws {
        let (engine, node, events, clock) = try await start()
        node.send(try RelayFactory.announce(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 4))
        #expect(await eventually { events.relaysHeard.count == 2 })
        let id = UUID()
        await engine.send(id: id, to: PeerFactory.destination, content: longText, sentAt: clock.now())
        var first: Data?
        for _ in 0 ..< 120 where first == nil {
            first = await engine.core.preparingNodeForTest(id)
            if first == nil { await clock.pass(1) }
        }
        let refused = try #require(first)
        let other = refused == north ? south : north
        await engine.core.backOffOnlyForTest(other)
        #expect(await engine.core.refuseDepositForTest(id) == refused)
        #expect(await engine.core.preparingNodeForTest(id) == other, "\(events.outbound(id))")
        await engine.stop()
        node.stop()
    }

    /// The nearer relay does not answer its link; its path comes again while the deposit for the
    /// other one is stamped. Its own back-off is over then, and it is the selected one again.
    @Test("A deposit under way for the next relay goes there, although the first one has a path again")
    func pathAnswerWhilePreparing() async throws {
        let (engine, node, events, clock) = try await start()
        node.send(try RelayFactory.announce(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 4))
        #expect(await eventually { events.relaysHeard.count == 2 })
        let id = UUID()
        await engine.send(id: id, to: PeerFactory.destination, content: longText, sentAt: clock.now())
        var first: Data?
        for _ in 0 ..< 120 where first == nil {
            // The checks of both fail meanwhile; the nearer one is to come first.
            await engine.core.forgetRelayFailuresForTest()
            await clock.pass(1)
            first = await engine.core.preparingNodeForTest(id)
        }
        try #require(first == north)
        #expect(try await engine.core.finishDepositForTest(id, node: north))
        #expect(await eventually { events.outbound(id).last == .sendingToRelay(node: north) })
        for _ in 0 ..< 40 {
            if await engine.core.preparingNodeForTest(id) == south { break }
            await clock.pass(1)
        }
        try #require(await engine.core.preparingNodeForTest(id) == south)
        try #require(await engine.core.awaitsRelayRouteForTest(north))
        var answer = try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge")
        answer[34] = AnnounceBuilder.pathResponseContext
        node.send(answer)
        for _ in 0 ..< 100 {
            if await !engine.core.awaitsRelayRouteForTest(north) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await !engine.core.awaitsRelayRouteForTest(north))
        #expect(try await engine.core.finishDepositForTest(id, node: south))
        #expect(await engine.core.depositingNodeForTest(id) == south, "\(events.outbound(id))")
        await engine.stop()
        node.stop()
    }

    @Test("When another relay was tried and did not answer, the message says so")
    func otherRelaySilent() async throws {
        let (engine, node, events, clock) = try await start()
        node.send(try RelayFactory.announce(RelayKeys.south, stamp: RelayKeys.southStamp, name: "South Valley", hops: 4))
        #expect(await eventually { events.relaysHeard.count == 2 })
        let id = UUID()
        await engine.send(id: id, to: PeerFactory.destination, content: longText, sentAt: clock.now())
        // Their own checks fail meanwhile, so either relay may come first.
        let refused = try #require(await refuseFirst(id, on: engine, clock: clock))
        let other = refused == north ? south : north
        // The other one takes the message, but no link to it opens.
        #expect(try await engine.core.finishDepositForTest(id, node: other))
        #expect(await eventually { events.outbound(id).last == .sendingToRelay(node: other) })
        #expect(await clock.advance(upTo: 40) { events.outbound(id).last == .relayFailed(.unreachable) }, "\(events.outbound(id))")
        await engine.stop()
        node.stop()
    }
}
