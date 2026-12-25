// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("Automatic propagation node selection")
struct PropagationNodeSelectorTests {
    typealias Candidate = PropagationNodeSelector.Candidate

    static let now = Date(timeIntervalSince1970: 1_796_900_000)

    /// Node information as an LXMF 1.3.2 node announces it.
    static func info(enabled: Bool = true, cost: Double = 22.5, transferLimit: Int64 = 256) throws -> LXMFPropagationNodeInfo {
        try LXMFPropagationNodeInfo(appData: try MsgPack.encode(.array([
            .bool(false), .int(1_796_900_000), .bool(enabled), .int(transferLimit), .int(10240),
            .array([.int(Int64(cost.rounded(.up))), .int(3), .int(24)]),
            .map([MsgPackPair(key: .int(0xFE), value: .string("lxmd")), MsgPackPair(key: .int(0), value: .string("1.3.2"))]),
            .array([.double(cost), .double(3), .double(23.2)]),
        ])))
    }

    /// A candidate whose destination hash is sixteen copies of `id`.
    static func node(
        _ id: UInt8, hops: Int, age: TimeInterval = 600, enabled: Bool = true, cost: Double = 22.5, transferLimit: Int64 = 256
    ) throws -> Candidate {
        Candidate(
            destinationHash: Data(repeating: id, count: 16), hops: hops, heardAt: now.addingTimeInterval(-age),
            node: try info(enabled: enabled, cost: cost, transferLimit: transferLimit)
        )
    }

    /// The first byte of each candidate's hash.
    static func ids(_ candidates: [Candidate]) -> [UInt8] {
        candidates.map { $0.destinationHash.first ?? 0 }
    }

    let selector = PropagationNodeSelector()

    @Test("Fewest hops wins")
    func fewestHops() throws {
        let nodes = [try Self.node(1, hops: 4), try Self.node(2, hops: 2), try Self.node(3, hops: 3)]
        #expect(selector.select(nodes, now: Self.now)?.destinationHash == Data(repeating: 2, count: 16))
        #expect(Self.ids(selector.ranked(nodes, now: Self.now)) == [2, 3, 1])
    }

    @Test("Ties break on stamp cost, then on the destination hash, whatever the input order")
    func stableTieBreaking() throws {
        let nodes = [
            try Self.node(9, hops: 2, cost: 22.5), try Self.node(4, hops: 2, cost: 16),
            try Self.node(7, hops: 2, cost: 22.5), try Self.node(5, hops: 2, age: 100, cost: 22.5),
        ]
        let expected: [UInt8] = [4, 5, 7, 9]
        #expect(Self.ids(selector.ranked(nodes, now: Self.now)) == expected)
        #expect(Self.ids(selector.ranked(nodes.reversed(), now: Self.now)) == expected)
        var generator = SeededGenerator(seed: 7)
        for _ in 0 ..< 20 {
            #expect(Self.ids(selector.ranked(nodes.shuffled(using: &generator), now: Self.now)) == expected)
        }
        // Hearing a node again does not reorder nodes of the same tier.
        let reheard = nodes + [try Self.node(9, hops: 2, age: 1, cost: 22.5)]
        #expect(Self.ids(selector.ranked(reheard, now: Self.now)) == expected)
    }

    @Test("Disabled nodes, unaffordable costs and wrong hashes are never selected")
    func disabledAndExpensive() throws {
        let nodes = [
            try Self.node(1, hops: 1, enabled: false),
            try Self.node(2, hops: 1, cost: 30),
            try Self.node(3, hops: 5),
            Candidate(destinationHash: Data([1, 2, 3]), hops: 0, heardAt: Self.now, node: try Self.info()),
            try Self.node(4, hops: -1),
        ]
        #expect(Self.ids(selector.ranked(nodes, now: Self.now)) == [3])
        var lenient = PropagationNodeSelector.Configuration()
        lenient.maximumStampCost = 32
        #expect(Self.ids(PropagationNodeSelector(configuration: lenient).ranked(nodes, now: Self.now)) == [2, 3])
        #expect(selector.select([try Self.node(1, hops: 1, enabled: false)], now: Self.now) == nil)
    }

    @Test("Fresh nodes come before stale ones; nodes past the maximum age are dropped")
    func staleness() throws {
        let window = PropagationNodeSelector.Configuration().freshnessWindow
        let maximum = PropagationNodeSelector.Configuration().maximumAge
        let nodes = [
            try Self.node(1, hops: 1, age: window + 60),
            try Self.node(2, hops: 3, age: window - 60),
            try Self.node(3, hops: 1, age: maximum + 60),
        ]
        #expect(Self.ids(selector.ranked(nodes, now: Self.now)) == [2, 1])
        // When only stale nodes are left, the closest stale node is used.
        #expect(selector.select([nodes[0], nodes[2]], now: Self.now)?.destinationHash == nodes[0].destinationHash)
        // An announce from the future counts as heard now.
        let future = try Self.node(5, hops: 1, age: -3600)
        #expect(selector.isFresh(future, now: Self.now))
    }

    @Test("Nodes that do not accept the message size are skipped for that message")
    func sizeLimits() throws {
        let small = try Self.node(1, hops: 1, transferLimit: 10)
        let large = try Self.node(2, hops: 3, transferLimit: 1000)
        let nodes = [small, large]
        #expect(selector.select(nodes, now: Self.now, messageSize: 9_000)?.destinationHash == small.destinationHash)
        #expect(selector.select(nodes, now: Self.now, messageSize: 9_985)?.destinationHash == large.destinationHash)
        #expect(selector.select(nodes, now: Self.now, messageSize: 2_000_000) == nil)
        // A sync has no size.
        #expect(selector.select(nodes, now: Self.now)?.destinationHash == small.destinationHash)
    }

    @Test("Hysteresis keeps the node in use until a node is clearly better")
    func hysteresis() throws {
        let current = try Self.node(9, hops: 3)
        let oneCloser = try Self.node(1, hops: 2)
        let twoCloser = try Self.node(2, hops: 1)
        // Without a node in use, the best one.
        #expect(selector.select([current, oneCloser], now: Self.now)?.destinationHash == oneCloser.destinationHash)
        // One hop better is not enough to switch.
        #expect(selector.select([current, oneCloser], current: current.destinationHash, now: Self.now) == current)
        // Two hops better is.
        #expect(selector.select([current, oneCloser, twoCloser], current: current.destinationHash, now: Self.now) == twoCloser)
        // A cheaper node at the same distance does not take over either.
        let cheaper = try Self.node(3, hops: 3, cost: 14)
        #expect(selector.select([current, cheaper], current: current.destinationHash, now: Self.now) == current)
        // Alternating announces do not flip the choice.
        var inUse = current.destinationHash
        for step in 0 ..< 10 {
            let heard = step % 2 == 0 ? [current, oneCloser] : [oneCloser, current]
            inUse = try #require(selector.select(heard, current: inUse, now: Self.now)).destinationHash
            #expect(inUse == current.destinationHash)
        }
    }

    @Test("The node in use is replaced at once when it goes stale, off, or out of reach")
    func incumbentLoss() throws {
        let window = PropagationNodeSelector.Configuration().freshnessWindow
        let fresh = try Self.node(1, hops: 4)
        let staleCurrent = try Self.node(9, hops: 1, age: window + 1)
        #expect(selector.select([staleCurrent, fresh], current: staleCurrent.destinationHash, now: Self.now) == fresh)
        let disabledCurrent = try Self.node(9, hops: 1, enabled: false)
        #expect(selector.select([disabledCurrent, fresh], current: disabledCurrent.destinationHash, now: Self.now) == fresh)
        // A node in use that was never heard (forgotten) is replaced.
        #expect(selector.select([fresh], current: Data(repeating: 9, count: 16), now: Self.now) == fresh)
        // Two stale nodes: the hop margin still applies.
        let staleOther = try Self.node(2, hops: 0, age: window + 1)
        #expect(selector.select([staleCurrent, staleOther], current: staleCurrent.destinationHash, now: Self.now) == staleCurrent)
    }

    @Test("A failed node backs off, the next one takes over, and the failed one comes back later")
    func fallback() throws {
        let first = try Self.node(1, hops: 1)
        let second = try Self.node(2, hops: 2)
        let third = try Self.node(3, hops: 3)
        let nodes = [third, first, second]
        var failures = PropagationNodeSelector.FailureLog()
        var inUse = try #require(selector.select(nodes, now: Self.now, failures: failures)).destinationHash
        #expect(inUse == first.destinationHash)

        failures.recordFailure(of: inUse, at: Self.now)
        #expect(Self.ids(selector.ranked(nodes, now: Self.now, failures: failures)) == [2, 3])
        inUse = try #require(selector.select(nodes, current: inUse, now: Self.now, failures: failures)).destinationHash
        #expect(inUse == second.destinationHash)

        failures.recordFailure(of: inUse, at: Self.now)
        inUse = try #require(selector.select(nodes, current: inUse, now: Self.now, failures: failures)).destinationHash
        #expect(inUse == third.destinationHash)

        failures.recordFailure(of: inUse, at: Self.now)
        #expect(selector.select(nodes, current: inUse, now: Self.now, failures: failures) == nil)
        let retry = try #require(selector.nextRetry(nodes, now: Self.now, failures: failures))
        #expect(retry == Self.now.addingTimeInterval(PropagationNodeSelector.Configuration().failureBackoff))

        // After the back-off the best node is eligible again, but the one in use
        // stays unless the other is two hops closer: here it is.
        let later = retry.addingTimeInterval(1)
        #expect(selector.select(nodes, current: inUse, now: later, failures: failures) == first)
        // A success clears the failures.
        failures.recordSuccess(of: first.destinationHash)
        #expect(failures.backoffEnd(of: first.destinationHash, configuration: selector.configuration) == nil)
    }

    @Test("Consecutive failures double the back-off up to its maximum")
    func backoffGrowth() throws {
        let configuration = PropagationNodeSelector.Configuration()
        let hash = Data(repeating: 1, count: 16)
        var failures = PropagationNodeSelector.FailureLog()
        var delays: [TimeInterval] = []
        for _ in 0 ..< 8 {
            failures.recordFailure(of: hash, at: Self.now)
            let end = try #require(failures.backoffEnd(of: hash, configuration: configuration))
            delays.append(end.timeIntervalSince(Self.now))
        }
        #expect(delays == [300, 600, 1200, 2400, 3600, 3600, 3600, 3600])
        #expect(selector.nextRetry([try Self.node(2, hops: 1)], now: Self.now, failures: failures) == nil)
    }

    @Test("The preferred node backs off for minutes, spread over the apps, and the others as before")
    func preferredBackoff() throws {
        let preferred = Data(repeating: 9, count: 16)
        let other = Data(repeating: 1, count: 16)
        var configuration = PropagationNodeSelector.Configuration()
        var failures = PropagationNodeSelector.FailureLog()
        var delays: [[TimeInterval]] = [[], [], []]
        for _ in 0 ..< 5 {
            failures.recordFailure(of: preferred, at: Self.now)
            failures.recordFailure(of: other, at: Self.now)
            for (index, (node, share)) in [(preferred, 0.0), (preferred, 1.0), (other, 1.0)].enumerated() {
                configuration.preferredBackoffShare = share
                let end = try #require(failures.backoffEnd(of: node, configuration: configuration, preferred: preferred))
                delays[index].append(end.timeIntervalSince(Self.now))
            }
        }
        #expect(delays[0] == [60, 120, 240, 240, 240])
        #expect(delays[1] == [75, 150, 300, 300, 300])
        #expect(delays[2] == [300, 600, 1200, 2400, 3600])
        // The same node, not preferred, follows the ordinary rule.
        #expect(failures.backoffEnd(of: preferred, configuration: configuration) == Self.now.addingTimeInterval(3600))
    }

    @Test("A retry time replaces the back-off of the preferred node only, until its next failure or success")
    func retryTime() throws {
        let preferred = Data(repeating: 9, count: 16)
        let nodes = [try Self.node(1, hops: 1), try Self.node(9, hops: 6)]
        var failures = PropagationNodeSelector.FailureLog()
        failures.recordFailure(of: preferred, at: Self.now)
        failures.setRetryTime(of: preferred, to: Self.now.addingTimeInterval(10))
        let later = Self.now.addingTimeInterval(10)
        #expect(Self.ids(selector.ranked(nodes, now: Self.now, failures: failures, preferred: preferred)) == [1])
        #expect(selector.nextRetry(nodes, now: Self.now, failures: failures, preferred: preferred) == later)
        #expect(Self.ids(selector.ranked(nodes, now: later, failures: failures, preferred: preferred)) == [9, 1])
        #expect(Self.ids(selector.ranked(nodes, now: later, failures: failures)) == [1])
        #expect(failures.isUnproven(preferred))
        failures.recordFailure(of: preferred, at: later)
        #expect(failures.entries[preferred]?.count == 2)
        #expect(selector.nextRetry(nodes, now: later, failures: failures, preferred: preferred) == later.addingTimeInterval(120))
        // Also without a failure, and gone with a success.
        failures.recordSuccess(of: preferred)
        #expect(!failures.isUnproven(preferred))
        failures.setRetryTime(of: preferred, to: later)
        #expect(Self.ids(selector.ranked(nodes, now: Self.now, failures: failures, preferred: preferred)) == [1])
        failures.recordSuccess(of: preferred)
        #expect(Self.ids(selector.ranked(nodes, now: Self.now, failures: failures, preferred: preferred)) == [9, 1])
    }

    @Test("Candidates come from announces with their path hops")
    func fromAnnounce() throws {
        let fixture = try PropagationFixture.load()
        let announce = try LXMFPropagationAnnounce(packet: try Packet(raw: try bytes(fixture.announce.raw)))
        let candidate = Candidate(announce: announce, heardAt: Self.now)
        #expect(candidate.hops == fixture.announce.hops + 1)
        #expect(selector.select([candidate], now: Self.now) == candidate)
    }

    @Test("The preferred node comes first whenever it is eligible, and only then")
    func preferredNode() throws {
        let preferred = Data(repeating: 9, count: 16)
        let far = try Self.node(9, hops: 6)
        let near = try Self.node(1, hops: 1)
        #expect(Self.ids(selector.ranked([near, far], now: Self.now, preferred: preferred)) == [9, 1])
        // It takes over at once from the node in use, without hysteresis.
        #expect(selector.select([near, far], current: near.destinationHash, now: Self.now, preferred: preferred) == far)
        // Backing off, disabled, too expensive, or unknown: the ordinary ranking.
        var failures = PropagationNodeSelector.FailureLog()
        failures.recordFailure(of: preferred, at: Self.now)
        #expect(selector.select([near, far], now: Self.now, failures: failures, preferred: preferred) == near)
        #expect(selector.select([near, try Self.node(9, hops: 1, enabled: false)], now: Self.now, preferred: preferred) == near)
        #expect(selector.select([near, try Self.node(9, hops: 1, cost: 40)], now: Self.now, preferred: preferred) == near)
        #expect(selector.select([near], now: Self.now, preferred: preferred) == near)
        failures.recordSuccess(of: preferred)
        #expect(selector.select([near, far], current: near.destinationHash, now: Self.now, failures: failures, preferred: preferred) == far)
    }
}
