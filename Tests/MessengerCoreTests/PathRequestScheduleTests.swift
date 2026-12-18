// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing
import os

/// A clock for the engine that stands still until the test moves it.
private final class ScheduleClock: Sendable {
    private let current = OSAllocatedUnfairLock(initialState: Date(timeIntervalSinceReferenceDate: 800_000_000))

    /// The current time; pass it as the engine's `now`.
    func now() -> Date {
        current.withLock { $0 }
    }

    /// Moves the clock to `seconds` after `start`.
    func set(_ seconds: TimeInterval, after start: Date) {
        current.withLock { $0 = start.addingTimeInterval(seconds) }
    }
}

/// The number of path requests for `destination` the node has received.
private func pathRequestCount(_ node: FakeNode, for destination: Data) -> Int {
    node.parsed(.data).filter { entry in
        entry.packet.destinationHash == PathRequest.controlDestinationHash
            && PathRequest(data: entry.packet.data)?.destinationHash == destination
    }.count
}

/// The test configuration with the path request schedule of the default configuration.
private func defaultScheduleConfiguration() -> EngineConfiguration {
    let defaults = EngineConfiguration()
    var configuration = testConfiguration()
    configuration.pathTimeout = defaults.pathTimeout
    configuration.pathRequestRetryTimes = defaults.pathRequestRetryTimes
    configuration.pathRequestBackoff = defaults.pathRequestBackoff
    configuration.pathRequestGate = defaults.pathRequestGate
    configuration.maximumRetryInterval = defaults.maximumRetryInterval
    configuration.deliveryWindow = defaults.deliveryWindow
    return configuration
}

/// An engine on a manual clock, connected to a fresh fake node.
private struct ScheduleHarness {
    let clock: ScheduleClock
    let start: Date
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts the engine at clock time zero and waits for its connection.
    static func start() async throws -> ScheduleHarness {
        let clock = ScheduleClock()
        let start = clock.now()
        let node = try FakeNode()
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: defaultScheduleConfiguration(), now: { clock.now() }
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Schedule", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        return ScheduleHarness(clock: clock, start: start, node: node, engine: engine, events: events)
    }

    /// Sends a message to `destination`, an unknown recipient, at the current clock time.
    func send(to destination: Data) async {
        await engine.send(id: UUID(), to: destination, content: "Hi", sentAt: clock.now(), retryUntil: nil)
    }

    /// Moves the clock to `seconds` after the start, and checks that the node then holds
    /// `expected` path requests for `destination`. When the count must stay the same, it
    /// waits long enough for several engine ticks first.
    func expectRequests(_ expected: Int, for destination: Data, at seconds: TimeInterval,
                        sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let before = pathRequestCount(node, for: destination)
        clock.set(seconds, after: start)
        if expected == before {
            try await Task.sleep(for: .milliseconds(400))
        } else {
            _ = await eventually { pathRequestCount(node, for: destination) >= expected }
            // A duplicate would come right after; give it the time to show up.
            try await Task.sleep(for: .milliseconds(150))
        }
        let count = pathRequestCount(node, for: destination)
        #expect(count == expected, "\(count) path requests at t = \(seconds) s, expected \(expected)", sourceLocation: sourceLocation)
    }

    /// Stops the engine and the node.
    func stop() async {
        await engine.stop()
        node.stop()
    }
}

@Suite("Path request schedule for an unknown recipient", .serialized)
struct PathRequestScheduleTests {
    @Test("Path requests go at 0, 50 and 110 s, then 350 and 830 s, then every 900 s")
    func pathRequestTimes() async throws {
        let harness = try await ScheduleHarness.start()
        let destination = Data(repeating: 0x71, count: 16)
        await harness.send(to: destination)
        #expect(await eventually { pathRequestCount(harness.node, for: destination) == 1 }, "the first request goes at once")

        // Each request goes exactly at its time, not a second before.
        let times: [TimeInterval] = [50, 110, 350, 830, 1730, 2630]
        for (index, time) in times.enumerated() {
            try await harness.expectRequests(index + 1, for: destination, at: time - 1)
            try await harness.expectRequests(index + 2, for: destination, at: time)
        }
        await harness.stop()
    }

    @Test("A second message to the same recipient sends no path request within 45 s of the last one")
    func secondMessageIsGated() async throws {
        let harness = try await ScheduleHarness.start()
        let destination = Data(repeating: 0x72, count: 16)
        await harness.send(to: destination)
        #expect(await eventually { pathRequestCount(harness.node, for: destination) == 1 })

        // The second message comes 20 s after the first request: the gate holds its own request.
        harness.clock.set(20, after: harness.start)
        await harness.send(to: destination)
        try await harness.expectRequests(1, for: destination, at: 20)
        try await harness.expectRequests(1, for: destination, at: 44)
        // The first message asks again at 50 s; the second one would at 70 s, within the gate.
        try await harness.expectRequests(2, for: destination, at: 50)
        try await harness.expectRequests(2, for: destination, at: 70)
        try await harness.expectRequests(2, for: destination, at: 94)
        // 110 s for the first message; 130 s for the second, gated again.
        try await harness.expectRequests(3, for: destination, at: 110)
        try await harness.expectRequests(3, for: destination, at: 130)
        await harness.stop()
    }
}
