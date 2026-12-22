// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing
import os

/// An engine on a manual clock, connected to a fake node whose link destinations can go silent
/// on the links they have.
private struct LinkFailureHarness: Sendable {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    let clock: ManualClock
    let port: UInt16
    private let lines: OSAllocatedUnfairLock<[String]>

    /// Starts a fake node and an engine. Every timeout of the engine passes on the manual clock.
    ///
    /// - Parameters:
    ///   - retryInterval: Seconds before a message is tried again after a failure.
    ///   - linkTimeout: Seconds a new link may take to open: by default never reached, so a
    ///     loaded machine cannot fail a link that the peer answers.
    static func start(retryInterval: TimeInterval = 20, linkTimeout: TimeInterval = 86_400) async throws -> LinkFailureHarness {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = linkTimeout
        configuration.depositProofTimeout = 5
        configuration.relayDiscoveryWait = 0.5
        configuration.retryInterval = retryInterval
        let clock = ManualClock(start: Date())
        let lines = OSAllocatedUnfairLock<[String]>(initialState: [])
        let echo = ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        ) { line in
            lines.withLock { $0.append(line) }
            if echo { print("LOG \(line)") }
        }
        let harness = LinkFailureHarness(
            node: node, engine: engine, events: EventLog(engine.events()), clock: clock, port: port, lines: lines
        )
        try await harness.connect()
        return harness
    }

    /// Starts the engine (again) and delivers the peer's announce.
    func connect() async throws {
        let connections = node.connections
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Link failure test", knownPeers: [])
        #expect(await eventually { node.connections > connections })
        let heard = events.peers.count
        clock.advance(by: 1)
        node.send(PeerFactory.relayed(try PeerFactory.announce(emitted: clock.now())))
        #expect(await eventually { events.peers.count > heard })
    }

    /// Sends a message that may be tried again for an hour.
    func send(_ id: UUID, _ content: String) async {
        await engine.send(id: id, to: PeerFactory.destination, content: content, sentAt: clock.now(), retryUntil: clock.now().addingTimeInterval(3600))
    }

    /// Moves the clock in steps, leaving the engine time to act on each, until `condition`.
    /// Returns false when it does not hold after `seconds` of the manual clock. Stop it as soon
    /// as the engine made its next move, so that no answer of the peer times out meanwhile.
    func advance(upTo seconds: TimeInterval, until condition: @Sendable () -> Bool) async -> Bool {
        var passed: TimeInterval = 0
        while passed < seconds {
            for _ in 0 ..< 12 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            clock.advance(by: 1)
            passed += 1
        }
        return await eventually(timeout: 5, condition)
    }

    /// The links the log says the message went out over, in order.
    func linksUsed(by id: UUID) -> [String] {
        lines.withLock { $0 }.compactMap { line in
            guard line.contains("\(id) over link "), let range = line.range(of: "over link ") else { return nil }
            return String(line[range.upperBound...].prefix(32))
        }
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// Text of `count` bytes that does not compress.
private func noiseText(_ count: Int, seed: UInt64) -> String {
    var generator = SeededGenerator(seed: seed)
    return String((0 ..< count).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement(using: &generator)! })
}

@Suite("Messages on a link that failed", .serialized)
struct LinkFailureTests {
    /// Opens the link to the peer by delivering one message over it.
    private func openLink(_ harness: LinkFailureHarness) async {
        let id = UUID()
        await harness.send(id, noiseText(2_000, seed: 1))
        #expect(await eventually { harness.events.outbound(id).contains(where: isDelivered) })
    }

    @Test("Resources on a dead link are all delivered over a new one", arguments: [1, 2, 4])
    func resources(count: Int) async throws {
        let harness = try await LinkFailureHarness.start()
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        await openLink(harness)
        #expect(peer.linkRequests == 1)
        peer.abandonLinks()
        let ids = (0 ..< count).map { _ in UUID() }
        for (index, id) in ids.enumerated() {
            await harness.send(id, noiseText(index == 0 ? 9_000 : 3_000, seed: UInt64(10 + index)))
        }
        #expect(await eventually { ids.allSatisfy { harness.linksUsed(by: $0).count == 1 } })
        #expect(await harness.advance(upTo: 60) { peer.linkRequests == 2 })
        #expect(await eventually { ids.allSatisfy { harness.events.outbound($0).contains(where: isDelivered) } })
        #expect(peer.linkRequests == 2)
        for id in ids {
            let links = harness.linksUsed(by: id)
            #expect(links.count == 2)
            #expect(Set(links).count == links.count, "a failed link is never used again")
        }
        #expect(peer.resources.count == count + 1)
        await harness.finish()
    }

    @Test("Messages sent as one packet on a dead link are all delivered over a new one, with the resource beside them")
    func packets() async throws {
        let harness = try await LinkFailureHarness.start()
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        await openLink(harness)
        peer.abandonLinks()
        let ids = (0 ..< 3).map { _ in UUID() }
        // The first two are too long for an opportunistic packet and fit one link packet.
        for (index, id) in ids.enumerated() {
            await harness.send(id, noiseText(index < 2 ? 310 : 5_000, seed: UInt64(20 + index)))
        }
        #expect(await eventually { ids.allSatisfy { harness.linksUsed(by: $0).count == 1 } })
        #expect(await harness.advance(upTo: 60) { peer.linkRequests == 2 })
        #expect(await eventually { ids.allSatisfy { harness.events.outbound($0).contains(where: isDelivered) } })
        #expect(peer.data.count == 2)
        #expect(peer.linkRequests == 2)
        for id in ids {
            #expect(Set(harness.linksUsed(by: id)).count == 2)
        }
        await harness.finish()
    }

    @Test("Deposits on a dead relay link are tried again over a new one")
    func deposits() async throws {
        let harness = try await LinkFailureHarness.start()
        let relay = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        harness.node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { !harness.events.relaysHeard.isEmpty })
        // The peer proves nothing: short messages go to the relay after their transmissions.
        let first = UUID()
        await harness.send(first, "The relay takes this one")
        #expect(await harness.advance(upTo: 60) {
            harness.events.outbound(first).contains { if case .sendingToRelay = $0 { true } else { false } }
        })
        #expect(await eventually { harness.events.outbound(first).contains(where: isStored) })
        let requests = relay.linkRequests
        relay.abandonLinks()
        let ids = [UUID(), UUID()]
        for id in ids {
            await harness.send(id, "Deposited twice: \(id)")
        }
        #expect(await harness.advance(upTo: 200) { relay.linkRequests > requests })
        #expect(await eventually { ids.allSatisfy { harness.events.outbound($0).contains(where: isStored) } })
        #expect(relay.linkRequests > requests)
        #expect(relay.data.count == 3)
        await harness.finish()
    }

    @Test("Messages on a dead link when the engine stops are sent again after the next start")
    func restart() async throws {
        let harness = try await LinkFailureHarness.start()
        let peer = LinkAgent(node: harness.node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
        await openLink(harness)
        peer.abandonLinks()
        let ids = [UUID(), UUID()]
        let contents = [noiseText(9_000, seed: 30), noiseText(3_000, seed: 31)]
        let sentAt = harness.clock.now()
        for (id, content) in zip(ids, contents) {
            await harness.send(id, content)
        }
        #expect(await eventually { ids.allSatisfy { harness.linksUsed(by: $0).count == 1 } })
        await harness.engine.stop()
        #expect(ids.allSatisfy { harness.events.outbound($0).last == .queued })
        try await harness.connect()
        for (id, content) in zip(ids, contents) {
            await harness.engine.resume(
                id: id, to: PeerFactory.destination, content: content, sentAt: sentAt,
                retryUntil: sentAt.addingTimeInterval(3600), lastAttemptAt: sentAt
            )
        }
        #expect(await harness.advance(upTo: 60) { peer.linkRequests == 2 })
        #expect(await eventually { ids.allSatisfy { harness.events.outbound($0).contains(where: isDelivered) } })
        await harness.finish()
    }
}

@Suite("What the engine does next for a message", .serialized)
struct AttemptStateTests {
    /// What the engine said it does next for the message, in order.
    private func schedule(_ harness: LinkFailureHarness, _ id: UUID) -> [OutboundAttemptState?] {
        harness.events.all.compactMap { event -> OutboundAttemptState?? in
            if case .outboundSchedule(let eventID, let state) = event, eventID == id { return .some(state) }
            return nil
        }
    }

    @Test("Trying, then the scheduled time, then waiting for the connection, each reported once")
    func states() async throws {
        let harness = try await LinkFailureHarness.start(linkTimeout: 30)
        let id = UUID()
        // A long message for a peer that opens no link, without a relay.
        await harness.send(id, noiseText(2_000, seed: 40))
        #expect(await eventually { schedule(harness, id) == [.trying] })
        #expect(await harness.advance(upTo: 100) { harness.events.outbound(id).last == .retrying(.noRelay) })
        let scheduledAt = try #require(schedule(harness, id).last.flatMap { $0 }.flatMap { state -> Date? in
            if case .scheduled(let date) = state { return date } else { return nil }
        })
        // The time is the engine's own: the retry interval of the test after the failure.
        let wait = scheduledAt.timeIntervalSince(harness.clock.now())
        #expect(wait > 0 && wait <= 20)
        #expect(schedule(harness, id) == [.trying, .scheduled(at: scheduledAt)])

        harness.node.dropClient()
        #expect(await eventually { schedule(harness, id).contains(.waitingForConnection) })
        #expect(schedule(harness, id).prefix(3) == [.trying, .scheduled(at: scheduledAt), .waitingForConnection])
        await harness.finish()
        #expect(schedule(harness, id).last == .waitingForConnection)
    }

    @Test("No time is reported when the message ends before its next attempt")
    func nothingScheduledAtTheEnd() async throws {
        let harness = try await LinkFailureHarness.start(retryInterval: 600, linkTimeout: 30)
        let id = UUID()
        let start = harness.clock.now()
        // Two links fail within a minute or so; the retry, ten minutes later, would come after the window.
        await harness.engine.send(
            id: id, to: PeerFactory.destination, content: noiseText(2_000, seed: 41), sentAt: start, retryUntil: start.addingTimeInterval(200)
        )
        #expect(await harness.advance(upTo: 150) { harness.events.outbound(id).last == .retrying(.noRelay) })
        #expect(await eventually(timeout: 5) { schedule(harness, id).count == 2 })
        #expect(schedule(harness, id) == [.trying, nil])
        await harness.finish()
    }
}
