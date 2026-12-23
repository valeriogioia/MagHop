// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// The app's reconnect timings divided by `scale`, without jitter: the delays keep the app's
/// proportions (1, 2, 5, 10, 30, 60 s, and up to 300 s for a refusing server).
private func scheduleConfiguration(scale: Double, refusedThreshold: Int = 3) -> EngineConfiguration {
    var configuration = testConfiguration()
    let app = EngineConfiguration()
    configuration.reconnectInitialDelay = app.reconnectInitialDelay / scale
    configuration.reconnectMaximumDelay = app.reconnectMaximumDelay / scale
    configuration.refusedReconnectMaximumDelay = app.refusedReconnectMaximumDelay / scale
    configuration.reconnectSchedule = app.reconnectSchedule
    configuration.refusedConnectionThreshold = refusedThreshold
    configuration.reconnectJitter = 0
    configuration.reconnectMinimumGap = 0
    return configuration
}

/// The reconnect waits reported for one server, as (retry time, reason).
private func waits(_ events: EventLog, server: UUID) -> [(retryAt: Date, reason: String)] {
    events.all.compactMap { event in
        if case .serverStatus(let id, .waitingToReconnect(let retryAt, let reason)) = event, id == server {
            return (retryAt, reason)
        }
        return nil
    }
}

/// Whether two lists of delays match within a microsecond.
private func same(_ measured: [TimeInterval], _ expected: [TimeInterval]) -> Bool {
    measured.count == expected.count && zip(measured, expected).allSatisfy { abs($0 - $1) < 1e-6 }
}

@Suite("Reconnect schedule", .serialized)
struct ReconnectScheduleTests {
    @Test("The default schedule: 1, 2, 5, 10, 30 s, then 60 s; a refusing server goes on to 120 and 300 s")
    func defaultSchedule() {
        let configuration = EngineConfiguration()
        var drops = ReconnectBackoff(
            initial: configuration.reconnectInitialDelay, maximum: configuration.reconnectMaximumDelay,
            jitter: 0, schedule: configuration.reconnectSchedule
        )
        #expect((0 ..< 9).map { _ in drops.nextDelay(random: 0.5) } == [1, 2, 5, 10, 30, 60, 60, 60, 60])
        var refusals = ReconnectBackoff(
            initial: configuration.reconnectInitialDelay, maximum: configuration.reconnectMaximumDelay,
            jitter: 0, schedule: configuration.reconnectSchedule
        )
        let ceiling = configuration.refusedReconnectMaximumDelay
        #expect((0 ..< 9).map { _ in refusals.nextDelay(random: 0.5, ceiling: ceiling) } == [1, 2, 5, 10, 30, 60, 120, 300, 300])
        // Jitter stays within plus or minus 20 %.
        var jittered = ReconnectBackoff(initial: 1, maximum: 60, jitter: configuration.reconnectJitter)
        for _ in 0 ..< 5 { _ = jittered.nextDelay(random: 0.5) }
        #expect(jittered.nextDelay(random: 0) == 48)
        #expect(jittered.nextDelay(random: 1) == 72)
        // An empty or invalid schedule falls back to the default.
        var fallback = ReconnectBackoff(initial: 1, maximum: 60, jitter: 0, schedule: [0, -1, .nan])
        #expect(fallback.nextDelay(random: 0.5) == 1)
        #expect(fallback.nextDelay(random: 0.5) == 2)
    }

    @Test("Unexpected drops are retried after the schedule, and the reported retry times match it")
    func dropSchedule() async throws {
        // Closed by the server without a byte, but never counted as refused here.
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        // The engine's clock stands still: each reported retry time is exactly the delay ahead.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: scheduleConfiguration(scale: 20, refusedThreshold: 100), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Drops", knownPeers: [])
        #expect(await eventually { waits(events, server: server.id).count >= 6 })
        let reported = Array(waits(events, server: server.id).prefix(6))
        await engine.stop()
        node.stop()
        let delays = reported.map { $0.retryAt.timeIntervalSince(clock.now()) }
        // 1, 2, 5, 10, 30, 60 s divided by 20.
        #expect(same(delays, [0.05, 0.1, 0.25, 0.5, 1.5, 3]), "delays \(delays)")
        #expect(reported.allSatisfy { !ConnectionStatus.isRefusedReason($0.reason) })
        // The real gaps between the connections are at least the reported delays.
        let times = node.connectionTimes
        let gaps = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) }
        #expect(zip(gaps, delays).allSatisfy { $0 >= $1 * 0.9 }, "gaps \(gaps)")
    }

    @Test("A server that refuses repeatedly waits longer and longer, capped at the refusal maximum")
    func refusalCap() async throws {
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: scheduleConfiguration(scale: 200), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Refusals", knownPeers: [])
        #expect(await eventually { waits(events, server: server.id).count >= 9 })
        let reported = Array(waits(events, server: server.id).prefix(9))
        await engine.stop()
        node.stop()
        let delays = reported.map { $0.retryAt.timeIntervalSince(clock.now()) }
        // 1, 2, 5, 10, 30, 60, 120, 300, 300 s divided by 200: refused from the third close.
        #expect(same(delays, [0.005, 0.01, 0.025, 0.05, 0.15, 0.3, 0.6, 1.5, 1.5]), "delays \(delays)")
        #expect(reported.prefix(2).allSatisfy { !ConnectionStatus.isRefusedReason($0.reason) })
        #expect(reported.dropFirst(2).allSatisfy { ConnectionStatus.isRefusedReason($0.reason) })
    }

    @Test("A return to the foreground reconnects at once and starts the schedule again")
    func foregroundResets() async throws {
        try await checkReset { engine in
            await engine.setPublicHubAccess(.closed)
            await engine.setPublicHubAccess(.afterDelay)
        }
    }

    @Test("A change of the network path reconnects at once and starts the schedule again")
    func networkChangeResets() async throws {
        try await checkReset { engine in
            await engine.networkPathChanged(signature: "wifi:en0|192.168.1.1|192.168.1.20")
            await engine.networkPathChanged(signature: "cellular:pdp_ip0||10.20.30.40")
        }
    }

    /// Lets a refusing server reach a long wait, runs `event`, and checks that the engine
    /// connects at once and that the next wait is the first delay again, not a refusal.
    private func checkReset(_ event: (LXMFMessengerEngine) async -> Void) async throws {
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let clock = ManualClock(start: Date())
        // 1 s stands for 100 s here: the refusal maximum is 3 s, the first delay 0.01 s.
        var configuration = scheduleConfiguration(scale: 100)
        configuration.monitorsNetworkPath = false
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Reset", knownPeers: [])
        // Waits until the engine sleeps on a long refusal delay (120 s / 100).
        #expect(await eventually {
            waits(events, server: server.id).last.map { $0.retryAt.timeIntervalSince(clock.now()) >= 1.19 } ?? false
        })
        let before = node.connections
        let reported = waits(events, server: server.id).count
        // Lets a long wait start, then sees the server stay quiet for a moment.
        try await Task.sleep(for: .milliseconds(100))
        #expect(node.connections == before)
        await event(engine)
        #expect(await eventually(timeout: 1) { node.connections > before }, "reconnected at once")
        #expect(await eventually { waits(events, server: server.id).count > reported })
        let next = try #require(waits(events, server: server.id).dropFirst(reported).first)
        #expect(abs(next.retryAt.timeIntervalSince(clock.now()) - 0.01) < 1e-6, "back to the first delay")
        #expect(!ConnectionStatus.isRefusedReason(next.reason))
        await engine.stop()
        node.stop()
    }

    @Test("Waking keeps the minimum gap from the previous attempt and reports when it ends")
    func minimumGap() async throws {
        let node = try FakeNode(closeAfter: 0.04)
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let clock = ManualClock(start: Date())
        var configuration = scheduleConfiguration(scale: 1)
        configuration.reconnectMinimumGap = 3
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Gap", knownPeers: [])
        #expect(await eventually { waits(events, server: server.id).count == 1 })
        // The first drop waits 1 s; time stands still, so the attempt began 0 s ago.
        clock.advance(by: 0.5)
        let reported = waits(events, server: server.id).count
        await engine.setPublicHubAccess(.closed)
        await engine.setPublicHubAccess(.afterDelay)
        // Waking now would come sooner than the 1 s wait: the schedule stands.
        try await Task.sleep(for: .milliseconds(200))
        #expect(waits(events, server: server.id).count == reported)
        #expect(node.connections == 1)
        await engine.stop()
        node.stop()

        // A long wait woken right after an attempt waits out the gap, and says so.
        let refusing = try FakeNode(closeAfter: 0.04)
        let refusingPort = try await refusing.start()
        let other = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: refusingPort))
        var slow = scheduleConfiguration(scale: 1)
        slow.reconnectInitialDelay = 30
        slow.reconnectMaximumDelay = 60
        slow.reconnectMinimumGap = 3
        let second = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: slow, now: clock.now
        )
        let secondEvents = EventLog(second.events())
        await second.start(servers: [other], displayName: "Gap", knownPeers: [])
        #expect(await eventually { waits(secondEvents, server: other.id).count == 1 })
        clock.advance(by: 1)
        await second.setPublicHubAccess(.closed)
        await second.setPublicHubAccess(.afterDelay)
        #expect(await eventually { waits(secondEvents, server: other.id).count == 2 })
        let woken = try #require(waits(secondEvents, server: other.id).last)
        #expect(abs(woken.retryAt.timeIntervalSince(clock.now()) - 2) < 1e-6, "3 s after the attempt, 1 s ago")
        try await Task.sleep(for: .milliseconds(200))
        #expect(refusing.connections == 1)
        clock.advance(by: 2)
        await second.stop()
        refusing.stop()
    }

    // Changed with the reconnect at the return: no delay (it was the first one, 1 s).
    @Test("A session that spans a suspension is long: no short session, no refusal, no delay")
    func suspensionIsNoFailure() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        let clock = ManualClock(start: Date())
        var configuration = scheduleConfiguration(scale: 1)
        configuration.minimumSessionDuration = 1
        configuration.shortSessionLimit = 1
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Suspended", knownPeers: [])
        #expect(await eventually { events.connection.last == .connected })
        // The app is suspended for ten minutes; the socket ends when it resumes.
        clock.advance(by: 600)
        node.dropClient()
        #expect(await eventually { !waits(events, server: server.id).isEmpty })
        let wait = try #require(waits(events, server: server.id).first)
        #expect(abs(wait.retryAt.timeIntervalSince(clock.now())) < 1e-6)
        #expect(!ConnectionStatus.isRefusedReason(wait.reason))
        #expect(!ConnectionStatus.isPausedReason(wait.reason))
        let shortSessions = events.all.compactMap { event -> Int? in
            if case .pacing(let pacing) = event { return pacing.shortSessions["127.0.0.1"]?.count }
            return nil
        }
        #expect(shortSessions.allSatisfy { $0 == 0 })
        await engine.stop()
        node.stop()
    }

    @Test("Only a close sent by the server counts against it; ends on our side do not")
    func serverCloseClassification() {
        #expect(EngineCore.isServerClose(EngineCore.serverClosedReason))
        #expect(EngineCore.isServerClose("Connection lost: Connection reset by peer"))
        #expect(!EngineCore.isServerClose("Connection lost: Software caused connection abort"))
        #expect(!EngineCore.isServerClose("Connection lost: Network is down"))
        #expect(!EngineCore.isServerClose("Connection lost: Operation timed out"))
        #expect(!EngineCore.isServerClose("Connection lost: Broken pipe"))
        #expect(!EngineCore.isServerClose("Host unreachable: No route to host"))
        #expect(!EngineCore.isServerClose("No data from the node for 75 seconds"))
    }

    @Test("A paused host waits minutes, not hours: 60 s doubling to 300 s, on public hubs too")
    func pausesAreShort() {
        let configuration = EngineConfiguration()
        #expect(configuration.shortSessionPauseInitial == 60)
        #expect(configuration.shortSessionPauseMaximum == 300)
        #expect(configuration.hubBlockDuration == 300)
        #expect(configuration.refusedReconnectMaximumDelay == 300)
    }
}
