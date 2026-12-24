// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Timings for a server that closes every connection: short delays so the tests run in
/// seconds, in about the proportions of the app (1, 2, 5 s ... up to 60 s, then up to 300 s).
private func refusingConfiguration() -> EngineConfiguration {
    var configuration = testConfiguration()
    configuration.reconnectInitialDelay = 0.05
    configuration.reconnectMaximumDelay = 0.2
    configuration.refusedReconnectMaximumDelay = 0.8
    configuration.refusedConnectionThreshold = 3
    configuration.reconnectJitter = 0
    return configuration
}

/// The reconnect waits reported for one server, as (time of the report, retry time, reason).
private func waits(_ events: EventLog, server: UUID) -> [(retryAt: Date, reason: String)] {
    events.all.compactMap { event in
        if case .serverStatus(let id, .waitingToReconnect(let retryAt, let reason)) = event, id == server {
            return (retryAt, reason)
        }
        return nil
    }
}

/// The gaps between consecutive accepted connections, in seconds.
private func gaps(_ times: [Date]) -> [TimeInterval] {
    zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
}

@Suite("Reconnect policy", .serialized)
struct ReconnectPolicyTests {
    @Test("The delay of a server that keeps refusing grows past the normal maximum, by the virtual delays")
    func backoffCeiling() {
        var backoff = ReconnectBackoff(initial: 1, maximum: 60, jitter: 0)
        // Changed with the reconnect fix: the steps are 1, 2, 5, 10, 30, 60 s (they doubled
        // from 1 s before), and a refusing server is capped at 300 s (was 600 s).
        let normal = (0 ..< 8).map { _ in backoff.nextDelay(random: 0.5) }
        #expect(normal == [1, 2, 5, 10, 30, 60, 60, 60])
        let refused = (0 ..< 5).map { _ in backoff.nextDelay(random: 0.5, ceiling: 300) }
        #expect(refused == [300, 300, 300, 300, 300])
        // Over one hour of virtual time, a refusing server gets far fewer attempts.
        var plain = ReconnectBackoff(initial: 1, maximum: 60, jitter: 0)
        var gentle = ReconnectBackoff(initial: 1, maximum: 60, jitter: 0)
        func attempts(in hour: TimeInterval, _ next: () -> TimeInterval) -> Int {
            var elapsed: TimeInterval = 0
            var count = 0
            while elapsed < hour {
                count += 1
                elapsed += next()
            }
            return count
        }
        let plainCount = attempts(in: 3600) { plain.nextDelay(random: 0.5) }
        var seen = 0
        let gentleCount = attempts(in: 3600) {
            seen += 1
            return gentle.nextDelay(random: 0.5, ceiling: seen > 3 ? 300 : nil)
        }
        #expect(plainCount >= 60)
        // About 19 with the cap of 300 s (it was at most 15 with 600 s).
        #expect(gentleCount <= 20)
        // A ceiling shorter than the normal maximum never shortens the delay.
        var short = ReconnectBackoff(initial: 1, maximum: 60, jitter: 0)
        for _ in 0 ..< 10 { _ = short.nextDelay(random: 0.5) }
        #expect(short.nextDelay(random: 0.5, ceiling: 10) == 60)
    }

    @Test("A server that closes every connection at once is reported as refusing and retried less and less often")
    func refusingServer() async throws {
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        // The engine's clock stands still: every connection lasts 0 s on it, and each reported
        // retry time is exactly the delay ahead of it, however slowly the machine runs.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: refusingConfiguration(), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Refused", knownPeers: [])
        #expect(await eventually { waits(events, server: server.id).count >= 6 })
        let reported = Array(waits(events, server: server.id).prefix(6))
        await engine.stop()
        node.stop()

        // Delays 0.05, 0.1, then refused: 0.25, 0.5, 0.8, 0.8 (the steps 5 and 10 of the
        // schedule; they were 0.2 and 0.4 when the delay doubled). Without the policy the
        // delays would stay at the normal maximum of 0.2 s.
        let delays = reported.map { $0.retryAt.timeIntervalSince(clock.now()) }
        #expect(zip(delays, [0.05, 0.1, 0.25, 0.5, 0.8, 0.8]).allSatisfy { abs($0 - $1) < 1e-6 }, "delays \(delays)")
        #expect(reported.prefix(2).allSatisfy { !ConnectionStatus.isRefusedReason($0.reason) })
        #expect(reported.dropFirst(2).allSatisfy { ConnectionStatus.isRefusedReason($0.reason) })
        let measured = gaps(node.connectionTimes)
        // The real gaps are at least the delays: they grow and never fall back to the first
        // delay after a 0.04 s connection.
        #expect(measured.count >= 4)
        if measured.count >= 4 {
            #expect(measured[3] > 0.3, "gaps: \(measured)")
            #expect(measured.dropFirst(2).allSatisfy { $0 > 0.15 }, "gaps: \(measured)")
        }
        let last = ConnectionStatus.waitingToReconnect(retryAt: Date(), reason: reported.last?.reason ?? "")
        #expect(last.isRefusedByServer == true)
        #expect(ConnectionPhase.shortReason(reported.last?.reason ?? "") == "The server keeps closing the connection.")
    }

    @Test("Starting again makes one attempt and keeps the long wait of a refusing server")
    func restartKeepsWait() async throws {
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        // The engine's clock stands still, so each retry time is compared with the time the
        // engine set it at, not with a later moment on a loaded machine.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: refusingConfiguration(), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Refused", knownPeers: [])
        #expect(await eventually { waits(events, server: server.id).contains { ConnectionStatus.isRefusedReason($0.reason) } })
        // Five restarts in a row, as foreground and background cycles do.
        for _ in 0 ..< 5 {
            let before = waits(events, server: server.id).count
            await engine.start(servers: [server], displayName: "Refused", knownPeers: [])
            #expect(await eventually { waits(events, server: server.id).count > before })
            let wait = waits(events, server: server.id).last!
            // The next attempt is not one initial delay away.
            let delay = wait.retryAt.timeIntervalSince(clock.now())
            #expect(delay > 0.3, "retry in \(delay) s")
            #expect(ConnectionStatus.isRefusedReason(wait.reason))
        }
        await engine.stop()
        node.stop()
    }

    @Test("With two servers, only the refusing one waits longer, and the good one is not disturbed")
    func perServer() async throws {
        let refusing = try FakeNode(closeAfter: 0.04)
        let good = try FakeNode()
        let servers = [
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await good.start())),
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await refusing.start())),
        ]
        var configuration = refusingConfiguration()
        // Long after the refusing node closed, also on a loaded machine: an announce on its
        // connection would go to the good server too.
        configuration.announceDelay = 1
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration
        )
        let events = EventLog(engine.events())
        await engine.start(servers: servers, displayName: "Two", knownPeers: [])
        try await Task.sleep(for: .seconds(3.2))
        let refusedConnections = refusing.connections
        // A loaded machine may not have got this far in 3.2 s: wait for it.
        #expect(await eventually { waits(events, server: servers[1].id).contains { ConnectionStatus.isRefusedReason($0.reason) } })
        #expect(await eventually { good.parsed(.announce).count >= 1 })
        let goodConnections = good.connections
        let goodAnnounces = good.parsed(.announce).count
        await engine.stop()
        refusing.stop()
        good.stop()
        #expect(goodConnections == 1)
        #expect(goodAnnounces == 1)
        #expect(refusedConnections <= 8, "connections: \(refusedConnections)")
        #expect(waits(events, server: servers[0].id).isEmpty)
    }

    @Test("Reconnects within the gap do not announce again until the gap has passed")
    func announceGap() async throws {
        var configuration = refusingConfiguration()
        configuration.reconnectAnnounceGap = 1.5
        let node = try FakeNode()
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        // The engine's clock moves only when the test moves it, so the gap does not pass on a loaded
        // machine while the test still looks at the announce before it.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        /// How many announces the node has after `seconds` more on the engine's clock and a few of its ticks.
        let announces: @Sendable (TimeInterval) async throws -> Int = { seconds in
            clock.advance(by: seconds)
            try await Task.sleep(for: .seconds(0.3))
            return node.parsed(.announce).count
        }
        /// Waits until the node has `count` announces and the engine knows that they were written. A
        /// connection that ends before that counts its announce as not sent, and sends it again.
        let isSettled: @Sendable (Int) async throws -> Bool = { count in
            guard await eventually({ node.parsed(.announce).count == count }) else { return false }
            for _ in 0 ..< 1000 where await !engine.core.announceBookings.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            return await engine.core.announceBookings.isEmpty
        }
        await engine.start(servers: [server], displayName: "Gap", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        clock.advance(by: 0.2)
        #expect(try await isSettled(1))
        // Three drops in a row, each followed by a quick reconnect.
        for drop in 1 ... 3 {
            node.dropClient()
            #expect(await eventually { events.connectedCount == drop + 1 })
            #expect(try await announces(0.2) == 1, "no announce after drop \(drop)")
        }
        #expect(try await announces(0.8) == 1, "no announce within the gap")
        clock.advance(by: 0.2)
        #expect(try await isSettled(2), "one announce after the gap")
        // Starting again within the gap does not announce at once either.
        await engine.start(servers: [server], displayName: "Gap", knownPeers: [])
        #expect(await eventually { events.connectedCount == 5 })
        #expect(try await announces(0.5) == 2, "no announce after a start within the gap")
        // An announce the user asks for only follows the node's rate limit.
        await engine.announce()
        #expect(await eventually { node.parsed(.announce).count == 3 })
        await engine.stop()
        node.stop()
    }

    @Test("A connection that lasts resets the count, so a later drop starts from the first delay")
    func stableResets() async throws {
        var configuration = refusingConfiguration()
        configuration.stableConnectionDuration = 0.5
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        // The engine's clock moves only when the test moves it: the connection lasts exactly
        // as long as the test says, and the next delay is read against the time it was set at.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Stable", knownPeers: [])
        #expect(await eventually { waits(events, server: server.id).contains { ConnectionStatus.isRefusedReason($0.reason) } })
        // The server takes us back: the next connection lasts longer than the stable duration.
        node.closeAfter = nil
        let accepted = node.connections
        #expect(await eventually { node.connections == accepted + 1 && events.connection.last == .connected })
        clock.advance(by: 0.7)
        let before = waits(events, server: server.id).count
        node.dropClient()
        #expect(await eventually { waits(events, server: server.id).count > before })
        let wait = try #require(waits(events, server: server.id).last)
        #expect(!ConnectionStatus.isRefusedReason(wait.reason))
        #expect(abs(wait.retryAt.timeIntervalSince(clock.now()) - 0.05) < 1e-6, "back to the first delay")
        await engine.stop()
        node.stop()
    }
}

@MainActor
@Suite("Reconnect policy in the model")
struct RefusedServerModelTests {
    typealias Harness = StoreModelTests.Harness

    /// The fixed time of the harness model.
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Returning to the foreground leaves a retry that is still ahead to the engine")
    func foregroundLeavesPendingRetry() async throws {
        let harness = try Harness()
        await harness.model.launch()
        #expect(harness.starts.count == 1)
        let id = try #require(harness.model.engineServers.first?.id)
        let refused = ConnectionStatus.waitingToReconnect(
            retryAt: now.addingTimeInterval(300), reason: ConnectionStatus.refusedReason + " (3 times in a row)"
        )
        harness.model.handle(.serverStatus(id: id, refused))
        harness.model.handle(.connection(refused))
        #expect(harness.model.isRefusedByServer(id))
        #expect(harness.model.isRefusedByEveryServer)
        #expect(ConnectionPhase.shortReason(ConnectionStatus.refusedReason) == "The server keeps closing the connection.")
        // Twenty activations, as Control Center and notifications cause: no restart at all.
        for _ in 0 ..< 20 {
            await harness.model.sceneDidBecomeActive()
        }
        #expect(harness.starts.count == 1)

        // A short ordinary wait is left to the engine too.
        let lost = ConnectionStatus.waitingToReconnect(retryAt: now.addingTimeInterval(8), reason: "The node closed the connection")
        harness.model.handle(.serverStatus(id: id, lost))
        harness.model.handle(.connection(lost))
        #expect(!harness.model.isRefusedByServer(id))
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 1)

        // A retry that is overdue (the app was suspended) restarts the engine.
        harness.model.handle(.connection(.waitingToReconnect(retryAt: now.addingTimeInterval(-1), reason: "Reset")))
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 2)

        // "Retry now" always connects at once.
        harness.model.handle(.connection(refused))
        await harness.model.retryConnection()
        #expect(harness.starts.count == 3)
    }
}
