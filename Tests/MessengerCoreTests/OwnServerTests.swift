// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing
@testable import MessengerCore

/// The configuration of the app, also in a simulator build, without the network monitor.
private func appConfiguration() -> EngineConfiguration {
    var configuration = EngineConfiguration()
    configuration.refusesPublicHubs = false
    configuration.monitorsNetworkPath = false
    return configuration
}

/// An engine core that is never started, so it opens no socket: the tests ask it when it would.
private func makeCore(
    _ clock: ManualClock, configuration: EngineConfiguration = appConfiguration(), hubGuard: (any HubGuardPersisting)? = nil
) -> EngineCore {
    EngineCore(
        identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
        maximumContentLength: MessageLimits.maximumContentLength, opportunisticLimit: 200,
        now: clock.now, log: nil, hubGuard: hubGuard,
        events: AsyncStream<MessengerEvent>.makeStream().continuation
    )
}

/// Seconds until the core would open the next socket to `endpoint`, by its pause, its gate and
/// its spacing.
private func wait(_ core: EngineCore, _ endpoint: NodeEndpoint, _ clock: ManualClock) async -> TimeInterval {
    var until = clock.now().addingTimeInterval(await core.publicHubSpacingWait(for: endpoint))
    if let pause = await core.connectionPause(for: endpoint) { until = max(until, pause.until) }
    if case .delay(let end, _) = await core.publicHubGate(for: endpoint) { until = max(until, end) }
    return until.timeIntervalSince(clock.now())
}

/// Ends a session of `lasted` seconds on `endpoint` now.
private func endSession(_ core: EngineCore, _ endpoint: NodeEndpoint, lasted: TimeInterval) async {
    await core.noteSessionEnded(on: endpoint, address: "203.0.113.7", lasted: lasted)
}

/// The servers under maghop.app connect without a deliberate wait (`EngineCore+OwnServers`). No
/// test here connects to them: the engines that open sockets use the loopback address, with
/// `ownServerDomain` set to match it.
@Suite("Own servers: no wait in normal use, a growing one in a loop")
struct OwnServerTests {
    private let own = NodeEndpoint(host: "1.maghop.app", port: 4242)
    private let other = NodeEndpoint(host: "hub.example.net", port: 4242)

    @Test("Names below maghop.app match by whole labels, on any port; nothing else does", arguments: [
        ("1.maghop.app", true), ("2.maghop.app", true), ("eu.relay.maghop.app", true),
        ("1.MagHop.App", true), ("1.maghop.app.", true),
        ("maghop.app", false), (".maghop.app", false), ("evilmaghop.app", false), ("1.evilmaghop.app", false),
        ("1.maghop.app.example.com", false), ("1.maghop.application", false), ("1.maghop.app..", false),
        ("203.0.113.7", false), ("2001:db8::7", false), ("", false),
    ])
    func matching(host: String, expected: Bool) {
        #expect(EngineConfiguration().isOwnServer(host: host) == expected)
    }

    @Test("The default server is one of ours")
    func defaultServer() {
        #expect(EngineConfiguration().isOwnServer(host: DefaultServer.endpoint.host))
    }

    @Test("Five short sessions in a row cost no wait at a launch or a return; another hub waits after one")
    func noWaitInNormalUse() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        #expect(await wait(core, own, clock) == 0)
        await endSession(core, other, lasted: 3)
        await core.setPublicHubAccess(.closed)
        await core.setPublicHubAccess(.afterDelay)
        #expect(await wait(core, other, clock) == 20, "unchanged: the budget delay with no known visits")
        await endSession(core, other, lasted: 3)
        #expect(await wait(core, other, clock) == 60, "unchanged: paused at the second short session")
        for _ in 0 ..< 5 {
            clock.advance(by: 3)
            await endSession(core, own, lasted: 3)
            #expect(await wait(core, own, clock) == 0)
            await core.setPublicHubAccess(.closed)
            clock.advance(by: 2)
            await core.setPublicHubAccess(.afterDelay)
            #expect(await wait(core, own, clock) == 0)
        }
    }

    @Test("Only a session shorter than 20 s counts")
    func whatCounts() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        for _ in 0 ..< 20 {
            await endSession(core, own, lasted: 20)
        }
        #expect(await core.shortSessions["own/1.maghop.app"] == nil)
        #expect(await wait(core, own, clock) == 0)
        await endSession(core, own, lasted: 19.9)
        #expect(await core.shortSessions["own/1.maghop.app"]?.count == 1)
    }

    @Test("From the sixth short session the wait is 1 minute, then 2, and time forgets")
    func growingWait() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        for _ in 0 ..< 5 {
            await endSession(core, own, lasted: 1)
        }
        var waits: [TimeInterval] = []
        for _ in 0 ..< 6 {
            await endSession(core, own, lasted: 1)
            waits.append(await wait(core, own, clock))
        }
        #expect(waits == [60, 120, 120, 120, 120, 120])
        clock.advance(by: 119)
        #expect(await wait(core, own, clock) == 1)
        clock.advance(by: 1)
        #expect(await wait(core, own, clock) == 0)
        // Eleven recorded: after 110 minutes without a short session nothing is left of them.
        #expect(await core.ownServerCount(core.shortSessions["own/1.maghop.app"], at: clock.now()) == 11)
        clock.advance(by: 108 * 60)
        #expect(await core.ownServerCount(core.shortSessions["own/1.maghop.app"], at: clock.now()) == 0)
    }

    @Test("A phone in a loop makes at most 11 short sessions in 10 minutes and 19 in an hour")
    func worstCase() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        var times: [TimeInterval] = []
        var time: TimeInterval = 0
        while time < 3 * 3600 {
            let pause = await wait(core, own, clock)
            clock.advance(by: pause)
            time += pause
            times.append(time)
            // Cut at once, and back in the foreground at once.
            await endSession(core, own, lasted: 0)
            await core.setPublicHubAccess(.closed)
            await core.setPublicHubAccess(.afterDelay)
        }
        /// The most sessions in any stretch of `length` seconds.
        func most(in length: TimeInterval) -> Int {
            times.map { start in times.filter { $0 >= start && $0 < start + length }.count }.max() ?? 0
        }
        #expect(most(in: 600) == 11)
        #expect(most(in: 3600) == 19)
        #expect(times.filter { $0 >= 3600 && $0 < 7200 }.count == 6)
        // The server forgets the address after 10 minutes without a short session, so a phone alone
        // on its address never gets near the 30.
        #expect(zip(times.dropFirst(15), times.dropFirst(14)).allSatisfy { $0 - $1 >= 600 })
    }

    @Test("Connections lost on our side follow the reconnect backoff alone: 15 in 10 minutes, 65 in an hour")
    func lostOnOurSide() async {
        let clock = ManualClock()
        var configuration = appConfiguration()
        configuration.reconnectJitter = 0
        let core = makeCore(clock, configuration: configuration)
        var backoff = await core.makeBackoff()
        var times: [TimeInterval] = []
        var time: TimeInterval = 0
        while time < 3600 {
            times.append(time)
            // Lost at once; the engine counts nothing (`isServerClose`), so only the backoff waits.
            let delay = max(backoff.nextDelay(ceiling: nil), await wait(core, own, clock))
            clock.advance(by: delay)
            time += delay
        }
        #expect(times.filter { $0 < 600 }.count == 15)
        #expect(times.count == 65)
        #expect(!EngineCore.isServerClose("Network is down"))
        #expect(!EngineCore.isServerClose("Software caused connection abort"))
    }

    @Test("Two of our servers do not share an allowance; the ports and spellings of one do")
    func countsPerHost() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        for _ in 0 ..< 6 {
            await endSession(core, own, lasted: 1)
        }
        #expect(await wait(core, own, clock) == 60)
        #expect(await wait(core, NodeEndpoint(host: "1.MAGHOP.app.", port: 443), clock) == 60)
        #expect(await wait(core, NodeEndpoint(host: "2.maghop.app", port: 4242), clock) == 0)
    }

    @Test("A server set by its IP address keeps the rule of public hubs")
    func byAddress() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        await endSession(core, own, lasted: 1)
        await endSession(core, own, lasted: 1)
        #expect(await wait(core, NodeEndpoint(host: "203.0.113.7", port: 4242), clock) == 60)
        #expect(await wait(core, own, clock) == 0)
    }

    @Test("The records of an earlier version hold back other hubs, not ours")
    func earlierRecords() async throws {
        let directory = try TemporaryDirectory()
        let store = HubGuardStore(file: directory.url.appendingPathComponent("hub-guard.json"), minimumWriteInterval: 0)
        let clock = ManualClock()
        let record = EnginePacing.ShortSessions(count: 9, last: clock.now().addingTimeInterval(-5))
        store.save(HubGuardState(
            shortSessions: ["1.maghop.app": record, "203.0.113.7": record, "hub.example.net": record],
            hostAddresses: ["1.maghop.app": "203.0.113.7"]
        ))
        store.flush()
        let core = makeCore(clock, hubGuard: store)
        await core.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery), shortSessions: ["1.maghop.app": record]
        ))
        await core.loadHubGuardIfNeeded()
        #expect(await wait(core, own, clock) == 0)
        #expect(await wait(core, other, clock) == 295)
    }

    @Test("Sessions cut by the end of the app count across launches: the seventh launch waits")
    func launches() async throws {
        let directory = try TemporaryDirectory()
        let store = HubGuardStore(file: directory.url.appendingPathComponent("hub-guard.json"), minimumWriteInterval: 0)
        let clock = ManualClock()
        var waits: [TimeInterval] = []
        for launch in 0 ..< 7 {
            let core = makeCore(clock, hubGuard: store)
            await core.loadHubGuardIfNeeded()
            waits.append(await wait(core, own, clock))
            // The app is killed 5 s after it connected, and opened again 5 s later.
            var state = await core.hubGuardSnapshot()
            state.sessions = [.init(
                host: "1.maghop.app", address: "203.0.113.7", openedAt: clock.now(), lastAlive: clock.now(), launch: "launch \(launch)"
            )]
            store.save(state)
            store.flush()
            clock.advance(by: 10)
        }
        #expect(waits == [0, 0, 0, 0, 0, 0, 55], "60 s from the end, taken as 5 s after the last sign of life")
    }

    @Test("Two instant closes without a byte still count as a block by the hub")
    func blockDetection() async {
        let clock = ManualClock()
        let core = makeCore(clock)
        for _ in 0 ..< 2 {
            await core.noteBlockSignature(on: own, address: "203.0.113.7", lasted: 0.1, bytesReceived: 0)
        }
        #expect(await core.connectionPause(for: own) == .init(until: clock.now().addingTimeInterval(300), blockedByHub: true))
    }

    @Test("A short session that causes no wait is not shown as a pause")
    func activity() {
        #expect(ActivityClassifier.classify("SHORT SESSION 3 on 1.maghop.app (4.0 s, no wait)")?.hint == nil)
        #expect(ActivityClassifier.classify("SHORT SESSION 6 on 1.maghop.app (4.0 s)")?.hint == .retriesPaused)
    }

    // MARK: - With sockets

    /// The configuration of the app, with 127.0.0.1 as the name of one of our servers or, with
    /// `own` false, of another public hub.
    private func loopback(own: Bool) -> EngineConfiguration {
        var configuration = appConfiguration()
        configuration.hubScopePolicy = .allPublic
        configuration.ownServerDomain = own ? "0.0.1" : "maghop.app"
        return configuration
    }

    @Test("A launch and a return to the foreground open the socket with the clock standing still", arguments: [true, false])
    func opensSocket(own: Bool) async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: loopback(own: own), now: clock.now
        )
        let record = EnginePacing.ShortSessions(count: 1, last: clock.now())
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery), shortSessions: ["127.0.0.1": record, "own/127.0.0.1": record]
        ))
        await engine.setPublicHubAccess(.closed)
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Own", knownPeers: [])
        try await Task.sleep(for: .milliseconds(200))
        #expect(node.connections == 0, "no socket in the background")
        await engine.setPublicHubAccess(.afterDelay)
        if own {
            #expect(await eventually { node.connections == 1 })
        } else {
            clock.advance(by: 19)
            try await Task.sleep(for: .seconds(1.5))
            #expect(node.connections == 0)
            clock.advance(by: 1.1)
            #expect(await eventually { node.connections == 1 })
        }
        await engine.stop()
        node.stop()
    }

    @Test("A connection that ended while the app was away is replaced at once; a later one waits for the backoff",
          arguments: [true, false])
    func endedWhileAway(own: Bool) async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let clock = ManualClock(start: Date())
        var configuration = loopback(own: own)
        // Far above the time that a busy machine needs, which the checks below allow.
        configuration.reconnectInitialDelay = 60
        configuration.reconnectJitter = 0
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Own", knownPeers: [])
        #expect(await eventually { events.connection.last == .connected })
        clock.advance(by: 60)
        await engine.setPublicHubAccess(.closed)
        clock.advance(by: 15)
        await engine.setPublicHubAccess(.afterDelay)
        clock.advance(by: 1)
        node.dropClient()
        if own {
            #expect(await eventually(timeout: 30) { node.connections == 2 }, "no backoff of 60 s")
            #expect(await eventually { events.connection.last == .connected })
            node.dropClient()
        }
        // Another public hub, and the next connection of ours: the backoff holds.
        let before = node.connections
        try await Task.sleep(for: .seconds(2))
        #expect(node.connections == before)
        await engine.stop()
        node.stop()
    }

    @Test("A Mac that slept with the app in front reconnects at once too")
    func endedDuringSleep() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let clock = ManualClock(start: Date())
        var configuration = loopback(own: true)
        configuration.reconnectInitialDelay = 60
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Own", knownPeers: [])
        #expect(await eventually { events.connection.last == .connected })
        clock.advance(by: 600)
        node.dropClient()
        #expect(await eventually(timeout: 30) { node.connections == 2 }, "no backoff of 60 s")
        await engine.stop()
        node.stop()
    }

    @Test("Returns to the foreground and network changes do not cut the wait short; Retry now does")
    func waitHolds() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: loopback(own: true), now: clock.now
        )
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            shortSessions: ["own/127.0.0.1": .init(count: 6, last: clock.now())]
        ))
        await engine.networkPathChanged(signature: "wifi")
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Own", knownPeers: [])
        for signature in ["cellular", "wifi"] {
            await engine.setPublicHubAccess(.closed)
            await engine.setPublicHubAccess(.afterDelay)
            await engine.networkPathChanged(signature: signature)
        }
        try await Task.sleep(for: .milliseconds(500))
        #expect(node.connections == 0)
        await engine.retryPausedServersNow()
        #expect(await eventually { node.connections == 1 })
        await engine.stop()
        node.stop()
    }
}
