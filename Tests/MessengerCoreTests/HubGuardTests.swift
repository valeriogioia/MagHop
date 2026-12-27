// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import os
import RNSKit
import Testing

/// Collects the engine's log lines.
private final class LogLines: Sendable {
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// The closure to give the engine; the clock time in front of each line is removed.
    var handler: @Sendable (String) -> Void {
        { [lines] line in
            let text = line.split(separator: " ", maxSplits: 1).last.map(String.init) ?? line
            lines.withLock { $0.append(text) }
        }
    }

    /// Every line so far.
    var all: [String] {
        lines.withLock { $0 }
    }
}

/// The test configuration with the protection of the hub guard on, and short timings.
private func guardConfiguration(
    minimum: TimeInterval = 1,
    policy: HubScopePolicy = .automatic,
    delay: TimeInterval = 0,
    blockThreshold: Int = 2
) -> EngineConfiguration {
    var configuration = testConfiguration()
    configuration.minimumSessionDuration = minimum
    configuration.hubScopePolicy = policy
    configuration.publicHubMaximumDelay = delay
    configuration.publicHubSessionSpacing = 0
    configuration.hubBlockSignatureThreshold = blockThreshold
    configuration.refusesPublicHubs = false
    configuration.sessionHeartbeatInterval = 0.2
    configuration.monitorsNetworkPath = false
    return configuration
}

/// A configuration for the tests of the public-hub delay: every server public, the given
/// budget wait when one short session of the budget is left (with the default safety margin
/// of 3, one recorded short session leaves one), and no spacing unless given.
private func delayConfiguration(budgetDelay: TimeInterval, spacing: TimeInterval = 0, minimum: TimeInterval = 0) -> EngineConfiguration {
    var configuration = guardConfiguration(minimum: minimum, policy: .allPublic, delay: 30)
    configuration.publicHubBudgetDelay = budgetDelay
    configuration.publicHubSessionSpacing = spacing
    return configuration
}

/// Pacing with `count` short sessions on 127.0.0.1, ended now.
private func pacing(shortSessions count: Int) -> EnginePacing {
    EnginePacing(
        identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
        shortSessions: ["127.0.0.1": .init(count: count, last: Date())]
    )
}

/// Whether the latest connection status is a pause whose reason starts with `prefix`.
private func pausedWith(_ events: EventLog, _ prefix: String) -> Bool {
    if case .waitingToReconnect(_, let reason)? = events.connection.last { return reason.hasPrefix(prefix) }
    return false
}

/// An engine for the override tests: every server public, no launch delay unless given, a
/// minimum session and flap threshold of 1 s, and a restored count of 2 on 127.0.0.1 (paused).
/// With a `clock`, the engine reads its time from it, and the count is restored at its time.
private func pausedEngine(
    lines: LogLines, delay: TimeInterval = 0, signatureWindow: TimeInterval = 1, pause: TimeInterval? = nil,
    clock: ManualClock? = nil
) async -> LXMFMessengerEngine {
    var configuration = guardConfiguration(minimum: 1, policy: .allPublic, delay: delay)
    configuration.backboneFlapThreshold = 1
    configuration.hubBlockSignatureWindow = signatureWindow
    if let pause {
        configuration.shortSessionPauseInitial = pause
        configuration.shortSessionPauseMaximum = max(pause, configuration.shortSessionPauseMaximum)
    }
    let engine = LXMFMessengerEngine(
        identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
        now: { clock?.now() ?? Date() }, logHandler: lines.handler
    )
    await engine.restorePacing(EnginePacing(
        identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
        shortSessions: ["127.0.0.1": .init(count: 2, last: clock?.now() ?? Date())]
    ))
    return engine
}

/// The `.waitingToReconnect` state the engine reported last, if it is the latest state.
private func latestWait(_ events: EventLog) -> (retryAt: Date, reason: String)? {
    if case .waitingToReconnect(let retryAt, let reason)? = events.connection.last { return (retryAt, reason) }
    return nil
}

/// When the latest reported pause or block ends.
private func pauseEnd(_ events: EventLog) -> Date? {
    if case .waitingToReconnect(let retryAt, _)? = events.connection.last { return retryAt }
    return nil
}

/// The latest pacing state the engine reported.
private func latestPacing(_ events: EventLog) -> EnginePacing? {
    events.all.compactMap { event -> EnginePacing? in
        if case .pacing(let pacing) = event { return pacing }
        return nil
    }.last
}

/// A hub guard store in a new temporary directory, with an in-memory keychain mirror.
private func makeStore(_ directory: TemporaryDirectory, keychain: InMemoryKeychain = InMemoryKeychain()) -> HubGuardStore {
    HubGuardStore(file: directory.url.appendingPathComponent("hub-guard.json"), keychain: keychain, minimumWriteInterval: 0)
}

@Suite("Hub guard: process deaths, public hubs, and hub blocks")
struct HubGuardTests {
    // MARK: - Scope

    @Test("Private, LAN, loopback, link-local and CGNAT addresses are local; the rest is public")
    func scopeOfAddresses() {
        for local in ["10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.20", "127.0.0.1", "169.254.10.1",
                      "100.64.0.1", "100.127.255.254", "::1", "fe80::1%en0", "fd00::12", "::ffff:192.168.0.2"] {
            #expect(HubScope.ofAddress(local) == .local, "\(local)")
        }
        for remote in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "100.63.255.255", "193.168.1.1", "2001:db8::1", "::ffff:8.8.8.8"] {
            #expect(HubScope.ofAddress(remote) == .public, "\(remote)")
        }
        #expect(HubScope.ofAddress("rns.example.org") == nil)
        #expect(HubScope.ofResolved([]) == .public)
        #expect(HubScope.ofResolved(["127.0.0.1", "::1"]) == .local)
        #expect(HubScope.ofResolved(["192.168.1.2", "8.8.8.8"]) == .public)
    }

    @Test("A host name counts by the addresses it resolves to")
    func scopeOfResolvedName() async {
        #expect(HubScope.ofResolved(await HubScope.resolve("localhost")) == .local)
        #expect(HubScope.ofResolved(await HubScope.resolve("name.invalid")) == .public)
    }

    @Test("Public hubs pause at 2 short sessions, local hosts at 4")
    func limitsByScope() async throws {
        #expect(EngineConfiguration().shortSessionLimitPublic == 2)
        #expect(EngineConfiguration().shortSessionLimit == 4)
        for (policy, paused) in [(HubScopePolicy.allPublic, true), (.automatic, false)] {
            let node = try FakeNode()
            let port = try await node.start()
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
                configuration: guardConfiguration(policy: policy)
            )
            let events = EventLog(engine.events())
            await engine.restorePacing(EnginePacing(
                identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
                shortSessions: ["127.0.0.1": .init(count: 2, last: Date())]
            ))
            await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
            if paused {
                #expect(await eventually {
                    if case .waitingToReconnect(_, let reason)? = events.connection.last { return reason.hasPrefix("Paused to protect") }
                    return false
                })
                try await Task.sleep(for: .milliseconds(400))
                #expect(node.connections == 0, "a public hub with 2 short sessions is paused")
            } else {
                #expect(await eventually { node.connections == 1 }, "a local host with 2 short sessions still connects")
            }
            await engine.stop()
            node.stop()
        }
    }

    // MARK: - Sessions cut by the end of the process

    @Test("An open socket is recorded at once and refreshed; a record that reaches 20 s goes")
    func openSessionRecord() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let node = try FakeNode()
        let port = try await node.start()
        var configuration = guardConfiguration()
        configuration.backboneFlapThreshold = 1
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, hubGuard: store
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        #expect(await eventually {
            store.flush()
            return store.load()?.sessions.count == 1
        })
        let record = try #require(store.load()?.sessions.first)
        #expect(record.host == "127.0.0.1")
        #expect(record.address == "127.0.0.1")
        #expect(record.launch == HubGuardState.currentLaunch)
        // Past the flap threshold the record can never count: it is dropped.
        #expect(await eventually {
            store.flush()
            return store.load()?.sessions.isEmpty == true
        })
        await engine.stop()
        node.stop()
    }

    @Test("At start, a leftover seen open under 20 s counts as a short session; over 20 s it does not")
    func leftoverRecordsCount() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let opened = Date().addingTimeInterval(-600)
        store.save(HubGuardState(sessions: [
            .init(host: "hub.example", address: "203.0.113.7", openedAt: opened, lastAlive: opened.addingTimeInterval(3), launch: "earlier"),
            .init(host: "long.example", address: "203.0.113.8", openedAt: opened, lastAlive: opened.addingTimeInterval(25), launch: "earlier"),
        ]))
        store.flush()
        let lines = LogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: guardConfiguration(),
            logHandler: lines.handler, hubGuard: store
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [], displayName: "Guard", knownPeers: [])
        store.flush()
        let state = try #require(store.load())
        #expect(state.sessions.isEmpty, "leftovers are removed once counted")
        #expect(state.shortSessions["hub.example"]?.count == 1)
        #expect(state.shortSessions["203.0.113.7"]?.count == 1)
        #expect(state.shortSessions["long.example"] == nil)
        #expect(state.shortSessions["203.0.113.8"] == nil)
        #expect(lines.all.contains { $0.hasPrefix("SHORT SESSION 1 on hub.example") && $0.contains("cut when the app ended") })
        #expect(await eventually { latestPacing(events)?.shortSessions["hub.example"]?.count == 1 })
        // A second engine of the next launch finds nothing left to count.
        await engine.stop()
        let next = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: guardConfiguration(), hubGuard: store
        )
        await next.start(servers: [], displayName: "Guard", knownPeers: [])
        store.flush()
        #expect(store.load()?.shortSessions["hub.example"]?.count == 1)
        await next.stop()
    }

    @Test("Two process deaths on a public hub pause it at the next start")
    func leftoversPausePublicHub() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let node = try FakeNode()
        let port = try await node.start()
        let opened = Date().addingTimeInterval(-60)
        store.save(HubGuardState(sessions: [
            .init(host: "127.0.0.1", address: "127.0.0.1", openedAt: opened, lastAlive: opened.addingTimeInterval(2), launch: "a"),
            .init(host: "127.0.0.1", address: "127.0.0.1", openedAt: opened.addingTimeInterval(10), lastAlive: opened.addingTimeInterval(13), launch: "b"),
        ]))
        store.flush()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: guardConfiguration(policy: .allPublic), hubGuard: store
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(_, let reason)? = events.connection.last { return reason.hasPrefix("Paused to protect") }
            return false
        })
        try await Task.sleep(for: .milliseconds(400))
        #expect(node.connections == 0)
        await engine.stop()
        node.stop()
    }

    // MARK: - Blocks

    // Changed with the reconnect fix: a block lasts 5 minutes (was 12 hours). A backbone that
    // blocks an address refuses its connections before they become sessions, so checking every
    // 5 minutes neither counts a flap nor makes the block longer.
    @Test("Two instant closes without a byte block the hub for 5 minutes from the first")
    func twoSignaturesBlock() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let node = try FakeNode()
        // Late enough that a loaded engine sees the connection ready first; on its standing
        // clock the session still lasts 0 s.
        node.closeAfter = 0.5
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock stands still: both closes are instant on it, however late a
        // loaded machine reads them.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: guardConfiguration(minimum: 0, policy: .allPublic), now: clock.now, logHandler: lines.handler, hubGuard: store
        )
        let events = EventLog(engine.events())
        let started = clock.now()
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(_, let reason)? = events.connection.last { return reason == ConnectionStatus.hubBlockedReason }
            return false
        })
        guard case .waitingToReconnect(let retryAt, _)? = events.connection.last else {
            Issue.record("no block reported")
            return
        }
        #expect(abs(retryAt.timeIntervalSince(started) - 300) < 1e-6, "5 minutes from the first close")
        #expect(lines.all.contains { $0.hasPrefix("SHORT SESSION 127.0.0.1 blocked by hub until ") })
        let line = try #require(lines.all.first { $0.contains("blocked by hub") })
        let classified = try #require(ActivityClassifier.classify(line))
        #expect(classified.severity == .error)
        #expect(classified.hint == .blockedByHub)
        #expect(ActivityPresentation.hintLine(.blockedByHub) == "This hub has blocked this network for a while. Other servers still work.")
        try await Task.sleep(for: .seconds(1))
        #expect(node.connections == 2, "no retry before the end of the block")
        store.flush()
        let blockedUntil = try #require(store.load()?.blocks["127.0.0.1"])
        #expect(abs(blockedUntil.timeIntervalSince(retryAt)) < 1, "the block is saved")
        await engine.stop()
        node.stop()

        // The saved block holds the next launch back too.
        let next = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: guardConfiguration(minimum: 0), hubGuard: store
        )
        let nextEvents = EventLog(next.events())
        await next.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(_, let reason)? = nextEvents.connection.last { return reason == ConnectionStatus.hubBlockedReason }
            return false
        })
        await next.stop()
    }

    @Test("One instant close followed by a normal session blocks nothing")
    func oneSignatureDoesNotBlock() async throws {
        let node = try FakeNode()
        node.closeAfter = 0.05
        let port = try await node.start()
        let lines = LogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: guardConfiguration(minimum: 0), logHandler: lines.handler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 1 })
        node.closeAfter = nil
        #expect(await eventually { node.connections == 2 && events.connection.last == .connected })
        try await Task.sleep(for: .milliseconds(300))
        #expect(!lines.all.contains { $0.contains("blocked by hub") })
        #expect(!events.connection.contains {
            if case .waitingToReconnect(_, let reason) = $0 { return reason == ConnectionStatus.hubBlockedReason }
            return false
        })
        await engine.stop()
        node.stop()
    }

    @Test("A blocked hub reads Blocked by the hub until HH:MM in the server status and notice")
    func blockedPresentation() {
        let until = Date(timeIntervalSince1970: 1_800_000_000)
        let utc = TimeZone(identifier: "UTC")!
        #expect(ConnectionPhase.hubBlockedText(until: until, timeZone: utc) == "Blocked by the hub until 08:00")
        let local = ConnectionPhase.hubBlockedText(until: until)
        let now = until.addingTimeInterval(-3600)
        let phase = ConnectionPhase.unreachable(retryAt: until, reason: ConnectionStatus.hubBlockedReason)
        #expect(phase.label == local, "the status says until when")
        #expect(ServerStatus.connection(phase).retryDetail(now: now) == nil, "no second copy after the status")
        #expect(ServerStatus.connection(phase).offersRetry)
        let server = ServerEntry(name: "Hub", host: "hub.example")
        let notice = ServerNotice.notice(for: phase, server: server, namesServer: false, now: now)
        #expect(notice?.text == local + ".")
        #expect(notice?.kind == .retry)
        let lost = ConnectionPhase.lost(retryAt: until, reason: ConnectionStatus.hubBlockedReason)
        #expect(ServerNotice.notice(for: lost, server: server, namesServer: true, now: now)?.text == "Hub: " + local + ".")
        #expect(ConnectionPhase.shortReason(ConnectionStatus.hubBlockedReason) == "Blocked by the hub.")
    }

    @Test("A server paused by the guard reads Paused until HH:MM, not Server unreachable")
    func pausedPresentation() {
        let until = Date(timeIntervalSince1970: 1_800_000_000)
        let utc = TimeZone(identifier: "UTC")!
        #expect(ConnectionPhase.pausedText(until: until, timeZone: utc) == "Paused until 08:00")
        let local = ConnectionPhase.pausedText(until: until)
        let now = until.addingTimeInterval(-3600)
        let reason = ConnectionStatus.pausedReason + ": the server closed several connections within seconds"
        let phase = ConnectionPhase.unreachable(retryAt: until, reason: reason)
        #expect(phase.isGuardWait)
        #expect(phase.label == local)
        #expect(ConnectionPhase.lost(retryAt: until, reason: reason).label == local)
        #expect(ConnectionPhase.unreachable(retryAt: nil, reason: reason).label == "Connecting…", "while the attempt runs")
        let status = ServerStatus.connection(phase)
        #expect(status.label == local)
        #expect(status.retryDetail(now: now) == nil)
        #expect(status.offersRetry)
        let server = ServerEntry(name: "rmap", host: "rmap.example")
        let notice = ServerNotice.notice(for: phase, server: server, namesServer: true, now: now)
        #expect(notice?.kind == .retry)
        #expect(notice?.text == "rmap: \(local) to protect your network address.")
        #expect(ConnectionPhase.shortReason(reason) == "Paused to protect your network address.")
        #expect(phase.announcement(from: .connecting) == local + ".")
        // A server that really did not respond keeps its own status.
        let failed = ConnectionPhase.unreachable(retryAt: until, reason: "Connection timed out after 10 seconds")
        #expect(!failed.isGuardWait)
        #expect(failed.label == "Server unreachable")
        // The simulator's refusal of public hubs offers no retry.
        #expect(!ServerStatus.connection(.unreachable(retryAt: until, reason: ConnectionStatus.publicHubsRefusedReason)).offersRetry)
    }

    // MARK: - The formula

    @Test("Spacing keeps two sessions to one hub 20 s apart by start")
    func delaySpacing() {
        let configuration = EngineConfiguration()
        #expect(configuration.publicHubSessionSpacing == 20)
        #expect(PublicHubDelay.spacing(sinceLastStart: nil, configuration: configuration) == 0)
        #expect(PublicHubDelay.spacing(sinceLastStart: 0, configuration: configuration) == 20)
        #expect(PublicHubDelay.spacing(sinceLastStart: 12, configuration: configuration) == 8)
        #expect(PublicHubDelay.spacing(sinceLastStart: 20, configuration: configuration) == 0)
        #expect(PublicHubDelay.spacing(sinceLastStart: 300, configuration: configuration) == 0)
    }

    @Test("The budget left sets the wait: two or more none, one 20 s, none the maximum")
    func delayBudgetLevels() {
        let configuration = EngineConfiguration()
        #expect(configuration.hubTolerance == 5)
        #expect(configuration.hubSafetyMargin == 3)
        #expect(PublicHubDelay.remainingBudget(recorded: 0, configuration: configuration) == 2)
        #expect(PublicHubDelay.remainingBudget(recorded: 1, configuration: configuration) == 1)
        #expect(PublicHubDelay.remainingBudget(recorded: 2, configuration: configuration) == 0)
        #expect(PublicHubDelay.remainingBudget(recorded: 3, configuration: configuration) == -1)
        #expect(PublicHubDelay.budgetDelay(remaining: 3, configuration: configuration) == 0)
        #expect(PublicHubDelay.budgetDelay(remaining: 2, configuration: configuration) == 0)
        #expect(PublicHubDelay.budgetDelay(remaining: 1, configuration: configuration) == 20)
        #expect(PublicHubDelay.budgetDelay(remaining: 0, configuration: configuration) == 30)
        #expect(PublicHubDelay.budgetDelay(remaining: -2, configuration: configuration) == 30)
    }

    @Test("The glance factor is 1 without history, falls with long visits and rises with quick ones")
    func delayGlanceFactor() {
        let configuration = EngineConfiguration()
        #expect(PublicHubDelay.glanceFactor(visits: [], configuration: configuration) == 1)
        #expect(PublicHubDelay.glanceFactor(visits: [300, 300, 300, 300], configuration: configuration) == 1, "fewer than 5 visits")
        #expect(PublicHubDelay.glanceFactor(visits: Array(repeating: 300, count: 5), configuration: configuration) == 0)
        #expect(PublicHubDelay.glanceFactor(visits: Array(repeating: 3, count: 8), configuration: configuration) == 1)
        #expect(PublicHubDelay.glanceFactor(visits: [3, 3, 3, 60, 60], configuration: configuration) == 0.6)
        // Only the latest 20 count.
        let history = Array(repeating: 3.0, count: 20) + Array(repeating: 60.0, count: 20)
        #expect(PublicHubDelay.glanceFactor(visits: history, configuration: configuration) == 0)
        // The budget wait follows the factor.
        #expect(PublicHubDelay.delay(spacing: 0, budgetDelay: 20, glanceFactor: 0.6, configuration: configuration) == 12)
        #expect(PublicHubDelay.delay(spacing: 0, budgetDelay: 20, glanceFactor: 0, configuration: configuration) == 0)
        #expect(PublicHubDelay.delay(spacing: 8, budgetDelay: 20, glanceFactor: 0.2, configuration: configuration) == 8)
    }

    @Test("The delay never exceeds the cap of 30 s")
    func delayCap() {
        var configuration = EngineConfiguration()
        #expect(configuration.publicHubMaximumDelay == 30)
        configuration.publicHubBudgetDelay = 100
        configuration.publicHubSessionSpacing = 90
        #expect(PublicHubDelay.delay(spacing: 0, budgetDelay: 100, glanceFactor: 1, configuration: configuration) == 30)
        #expect(PublicHubDelay.delay(spacing: 90, budgetDelay: 0, glanceFactor: 1, configuration: configuration) == 30)
        configuration.publicHubMaximumDelay = 0
        #expect(PublicHubDelay.delay(spacing: 20, budgetDelay: 20, glanceFactor: 1, configuration: configuration) == 0)
    }

    // MARK: - Delay of public hubs

    @Test("A public hub with no short sessions recorded connects at once")
    func noShortSessionsConnectsAtOnce() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock stands still: any delay would hold the connection forever, so a
        // connection at all proves there was none, however slowly the machine runs.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: delayConfiguration(budgetDelay: 30), now: clock.now, logHandler: lines.handler
        )
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 1 })
        #expect(lines.all.contains("PUBLIC HUB 127.0.0.1:\(port) connecting now (budget 2 of 2, quick visits not known yet)"))
        await engine.stop()
        node.stop()
    }

    @Test("One short session recorded: the hub waits and reads Connecting in N s; a local host does not")
    func oneShortSessionDelays() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock moves only when the test moves it, so the delay is exact.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: delayConfiguration(budgetDelay: 1.5), now: clock.now, logHandler: lines.handler
        )
        await engine.restorePacing(pacing(shortSessions: 1))
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { latestWait(events) != nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 0)
        let status = try #require(events.connection.last)
        guard case .waitingToReconnect(let until, let reason) = status else {
            Issue.record("expected a wait, got \(status)")
            return
        }
        #expect(reason == ConnectionStatus.publicHubDelayReason)
        #expect(abs(until.timeIntervalSince(clock.now()) - 1.5) < 1e-6, "the budget delay from the start of the stay")
        let phase = ConnectionPhase.classify(status: status, hasConnected: false, lastFailure: nil)
        #expect(phase == .delayed(until: until, reason: reason))
        #expect(phase.label(now: until.addingTimeInterval(-0.8)) == "Connecting in 1 s")
        #expect(lines.all.contains("PUBLIC HUB 127.0.0.1:\(port) connecting in 2 s (budget 1 of 2, quick visits not known yet)"))
        let decision = try #require(ActivityClassifier.classify("PUBLIC HUB rmap.world:4242 connecting in 12 s (budget 1 of 2, quick visits 60%)"))
        #expect(decision.summary == "{server}: connecting in 12 s (budget 1 of 2, quick visits 60%)")
        #expect(decision.server == "rmap.world:4242")
        // Not before the delay has passed on the engine's clock; at once after.
        clock.advance(by: 1.4)
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 0)
        clock.advance(by: 0.2)
        #expect(await eventually { node.connections == 1 })
        await engine.stop()

        var local = delayConfiguration(budgetDelay: 30)
        local.hubScopePolicy = .automatic
        let lan = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: local)
        await lan.restorePacing(pacing(shortSessions: 1))
        await lan.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 2 }, "a local host does not wait 30 s")
        await lan.stop()
        node.stop()
    }

    @Test("A reconnect right after a drop waits until the spacing from the last start has passed")
    func recentDropDelays() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        // The engine's clock moves only when the test moves it: the spacing is measured on it,
        // so a slow machine cannot eat into it.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: delayConfiguration(budgetDelay: 30, spacing: 1.5), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 1 }, "no session yet: at once")
        #expect(await eventually { events.connection.last == .connected })
        let started = clock.now()
        clock.advance(by: 0.2)
        node.dropClient()
        #expect(await eventually { latestWait(events)?.reason == ConnectionStatus.publicHubSpacingReason })
        #expect(abs((latestWait(events)?.retryAt ?? .distantPast).timeIntervalSince(started) - 1.5) < 1e-6, "1.5 s from the start of the last session")
        // Not before the spacing has passed on the engine's clock; at once after.
        clock.advance(by: 1.2)
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 1)
        clock.advance(by: 0.2)
        #expect(await eventually { node.connections == 2 })
        await engine.stop()
        node.stop()
    }

    @Test("A session cut by a kill is counted at the next launch, and the hub waits")
    func killedSessionDelaysNextLaunch() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let node = try FakeNode()
        let port = try await node.start()
        let opened = Date().addingTimeInterval(-600)
        store.save(HubGuardState(sessions: [
            .init(host: "127.0.0.1", address: "127.0.0.1", openedAt: opened, lastAlive: opened.addingTimeInterval(3), launch: "earlier"),
        ]))
        store.flush()
        let lines = LogLines()
        // The engine's clock moves only when the test moves it, so the delay is exact.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: delayConfiguration(budgetDelay: 1.2, minimum: 1), now: clock.now, logHandler: lines.handler, hubGuard: store
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { latestWait(events)?.reason == ConnectionStatus.publicHubDelayReason })
        #expect(abs((latestWait(events)?.retryAt ?? .distantPast).timeIntervalSince(clock.now()) - 1.2) < 1e-6)
        #expect(lines.all.contains { $0.hasPrefix("SHORT SESSION 1 on 127.0.0.1") })
        clock.advance(by: 1.1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 0)
        clock.advance(by: 0.2)
        #expect(await eventually { node.connections == 1 })
        await engine.stop()
        node.stop()
    }

    @Test("Retry now skips the delay of that server")
    func retryNowSkipsDelay() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock stands still: only the skip can let the connection through.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: delayConfiguration(budgetDelay: 30), now: clock.now, logHandler: lines.handler
        )
        await engine.restorePacing(pacing(shortSessions: 1))
        let events = EventLog(engine.events())
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        await engine.start(servers: [server], displayName: "Guard", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(_, let reason)? = events.connection.last { return ConnectionStatus.isPublicHubDelayReason(reason) }
            return false
        })
        #expect(ServerStatus.connection(.delayed(until: Date().addingTimeInterval(20), reason: ConnectionStatus.publicHubDelayReason)).offersRetry)
        #expect(await engine.retryServerNow(server.id))
        #expect(await eventually { node.connections == 1 }, "connected without waiting 30 s")
        #expect(lines.all.contains("RETRY requested by you for 127.0.0.1:\(port)"))
        await engine.stop()
        node.stop()
    }

    @Test("Moving to the background during the delay opens no socket; the delay starts again on return")
    func backgroundDuringDelay() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        // The engine's clock moves only when the test moves it, so the delay is exact.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: delayConfiguration(budgetDelay: 0.6), now: clock.now
        )
        await engine.restorePacing(pacing(shortSessions: 1))
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        await engine.setPublicHubAccess(.closed)
        clock.advance(by: 1.5)
        try await Task.sleep(for: .seconds(1.2))
        #expect(node.connections == 0, "no public hub in that window")
        await engine.setPublicHubAccess(.afterDelay)
        // The delay counts again from the return.
        clock.advance(by: 0.5)
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 0)
        clock.advance(by: 0.2)
        #expect(await eventually { node.connections == 1 })
        await engine.stop()
        node.stop()
    }

    @Test("Long visits teach the engine to connect at once even with one short session of budget left")
    func longVisitsConnectAtOnce() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let node = try FakeNode()
        let port = try await node.start()
        var configuration = delayConfiguration(budgetDelay: 30)
        configuration.quickVisitDuration = 0.2
        configuration.visitHistoryMinimum = 2
        let lines = LogLines()
        // The engine's clock moves only when the test moves it: the visits last exactly 0.3 s,
        // and, the clock then standing still, a connection at all proves there was no delay.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: configuration, now: clock.now, logHandler: lines.handler, hubGuard: store
        )
        await engine.restorePacing(pacing(shortSessions: 1))
        await engine.start(servers: [], displayName: "Guard", knownPeers: [])
        for _ in 0..<2 {
            clock.advance(by: 0.3)
            await engine.setPublicHubAccess(.closed)
            await engine.setPublicHubAccess(.afterDelay)
        }
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 1 })
        #expect(lines.all.contains("PUBLIC HUB 127.0.0.1:\(port) connecting now (budget 1 of 2, quick visits 0%)"))
        store.flush()
        #expect(store.load()?.visits.count == 2, "the visits are saved")
        await engine.stop()
        node.stop()
    }

    @Test("A process that ended during a visit leaves a quick visit for the next launch")
    func unfinishedVisitCountsAsQuick() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        store.save(HubGuardState(visits: [100, 100], visitStart: Date().addingTimeInterval(-50)))
        store.flush()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: guardConfiguration(), hubGuard: store
        )
        await engine.start(servers: [], displayName: "Guard", knownPeers: [])
        store.flush()
        let state = try #require(store.load())
        #expect(state.visits == [100, 100, 0])
        #expect(state.visitStart != nil, "this launch's visit is running")
        await engine.stop()
    }

    @Test("A delayed hub reads Connecting in N s with its reason, never as lost or unreachable")
    func delayedPresentation() {
        let now = Date()
        let until = now.addingTimeInterval(25)
        let status = ConnectionStatus.waitingToReconnect(retryAt: until, reason: ConnectionStatus.publicHubDelayReason)
        for hasConnected in [false, true] {
            let phase = ConnectionPhase.classify(status: status, hasConnected: hasConnected, lastFailure: "The node closed the connection")
            #expect(phase == .delayed(until: until, reason: ConnectionStatus.publicHubDelayReason))
            #expect(phase.label(now: now) == "Connecting in 25 s")
            #expect(phase.label(now: until) == "Connecting…")
            #expect(!phase.isProblem)
            #expect(!phase.isGuardWait)
            #expect(phase.summary == .reconnecting)
            let server = ServerStatus.connection(phase)
            #expect(server.label(now: now) == "Connecting in 25 s")
            #expect(server.retryDetail(now: now) == nil)
            #expect(server.offersRetry)
            let entry = ServerEntry(name: "rmap", host: "rmap.world", port: 4242)
            let notice = ServerNotice.notice(for: phase, server: entry, namesServer: false, now: now)
            #expect(notice?.text == "Waits a few seconds after opening the app to protect your network address.")
            #expect(notice?.kind == .retry)
            for text in [phase.label(now: now), notice?.text ?? ""] {
                #expect(!text.contains("Retrying") && !text.contains("Connection lost") && !text.contains("unreachable"))
            }
        }
        #expect(ConnectionPhase.delayCountdown(until: now.addingTimeInterval(90), now: now) == "Connecting in 2 min")
        let spacing = ConnectionPhase.classify(
            status: .waitingToReconnect(retryAt: until, reason: ConnectionStatus.publicHubSpacingReason), hasConnected: true, lastFailure: nil
        )
        #expect(spacing == .delayed(until: until, reason: ConnectionStatus.publicHubSpacingReason))
        #expect(ConnectionPhase.shortReason(ConnectionStatus.publicHubSpacingReason)
            == "Waits a few seconds after the last connection to protect your network address.")
    }

    @Test("Background work connects to public hubs at once only when it can hold the session")
    func backgroundHold() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        // A minimum session of 2 s: a task that ends in 1 s cannot hold it.
        // The engine's clock stands still: a connection at all proves there was no delay.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: guardConfiguration(minimum: 2, policy: .allPublic, delay: 30), now: clock.now
        )
        await engine.setPublicHubAccess(.heldUntil(clock.now().addingTimeInterval(1)))
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        try await Task.sleep(for: .seconds(1))
        #expect(node.connections == 0, "skipped: the task ends before the session is old enough")
        await engine.setPublicHubAccess(.heldUntil(clock.now().addingTimeInterval(29)))
        #expect(await eventually { node.connections == 1 }, "connected at once, without the launch delay")
        await engine.stop()
        node.stop()
    }

    // MARK: - Persistence

    @Test("The state survives a round trip through the file, and through the keychain alone")
    func persistenceRoundTrip() throws {
        let directory = try TemporaryDirectory()
        let keychain = InMemoryKeychain()
        let store = makeStore(directory, keychain: keychain)
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let state = HubGuardState(
            sessions: [.init(host: "hub.example", address: "203.0.113.7", openedAt: time, lastAlive: time.addingTimeInterval(5), launch: "x")],
            shortSessions: ["hub.example": .init(count: 3, last: time)],
            blocks: ["203.0.113.7": time.addingTimeInterval(43_200)],
            suspects: ["other.example": time],
            hostAddresses: ["hub.example": "203.0.113.7"]
        )
        store.save(state)
        store.flush()
        #expect(store.load() == state)
        let data = try #require(try keychain.readSecret(account: HubGuardStore.keychainAccount))
        #expect(data.count < 1024, "the keychain mirror stays small")
        // An app deletion removes the data folder, not the keychain.
        try FileManager.default.removeItem(at: directory.url.appendingPathComponent("hub-guard.json"))
        let reinstalled = makeStore(directory, keychain: keychain)
        #expect(reinstalled.load() == state)
        // The file and the mirror join: the newer count and the later block win.
        let newer = HubGuardState(shortSessions: ["hub.example": .init(count: 4, last: time.addingTimeInterval(60))])
        let joined = state.merged(with: newer)
        #expect(joined.shortSessions["hub.example"]?.count == 4)
        #expect(joined.blocks == state.blocks)
        // Writes are coalesced: a burst gives one write.
        let burst = HubGuardStore(file: directory.url.appendingPathComponent("burst.json"), keychain: keychain, minimumWriteInterval: 0.5)
        let before = keychain.writeCount
        for count in 1...20 {
            burst.save(HubGuardState(shortSessions: ["b": .init(count: count, last: time)]))
        }
        burst.flush()
        #expect(keychain.writeCount - before <= 2)
        #expect(burst.load()?.shortSessions["b"]?.count == 20)
    }

    // MARK: - Overrides

    @Test("Retry now gives a paused hub one attempt; a session that lasts verifies it and keeps the history")
    func retryNowVerifies() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock moves only when the test moves it: the session lasts exactly as
        // long as the test says, however slowly the machine runs.
        let clock = ManualClock(start: Date())
        let engine = await pausedEngine(lines: lines, clock: clock)
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { pausedWith(events, "Paused to protect") })
        await engine.retryPausedServersNow()
        #expect(await eventually { node.connections == 1 })
        #expect(await eventually { events.connection.last == .connected })
        try await Task.sleep(for: .milliseconds(300))
        #expect(!lines.all.contains { $0.contains("verified") }, "not before the session lasted the minimum")
        clock.advance(by: 1.5)
        #expect(lines.all.contains { $0.hasPrefix("RETRY requested by you for 127.0.0.1") })
        let retryLine = try #require(lines.all.first { $0.hasPrefix("RETRY requested") })
        let classified = try #require(ActivityClassifier.classify(retryLine))
        #expect(classified.summary == "Retry requested by you")
        #expect(await eventually { lines.all.contains { $0.contains("verified") } })
        // The count drops to one below the public limit: kept, so a new short session pauses at once.
        #expect(await eventually { latestPacing(events)?.shortSessions["127.0.0.1"]?.count == 1 })
        await engine.stop()
        node.stop()
    }

    @MainActor
    @Test("Retry now on one server gives that server exactly one attempt; the other stays paused")
    func retryOneServer() async throws {
        let first = try FakeNode()
        let firstPort = try await first.start()
        let second = try FakeNode()
        let secondPort = try await second.start()
        let lines = LogLines()
        // Longer than an overloaded Mac needs to get here, or both servers would connect again.
        let engine = await pausedEngine(lines: lines, pause: 1800)
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            shortSessions: ["localhost": .init(count: 2, last: Date())]
        ))
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Guard"
        let a = ServerEntry(name: "A", host: "127.0.0.1", port: firstPort)
        let b = ServerEntry(name: "B", host: "localhost", port: secondPort)
        settings.servers = try #require(ServerList(servers: [a, b]))
        store.updateSettings(settings)
        let model = MessengerModel(engine: engine, store: store)
        await model.launch()
        /// Whether a server reports the pause of the short sessions.
        func isPaused(_ id: UUID) -> Bool {
            if case .waitingToReconnect(_, let reason)? = model.serverStatuses[id] { return reason.hasPrefix("Paused to protect") }
            return false
        }
        #expect(await eventuallyOnMain { isPaused(a.id) && isPaused(b.id) })

        await model.retryServer(a.id)
        #expect(model.retryingServers.isEmpty || model.retryingServers == [a.id])
        // A second tap while the attempt runs does nothing.
        await model.retryServer(a.id)
        #expect(await eventually { first.connections == 1 })
        #expect(await eventuallyOnMain { model.serverStatuses[a.id] == .connected })
        #expect(await eventuallyOnMain { model.retryingServers.isEmpty }, "the button is available again")
        try await Task.sleep(for: .seconds(1))
        #expect(first.connections == 1, "one attempt only")
        #expect(second.connections == 0, "the other server keeps its pause")
        #expect(isPaused(b.id))
        #expect(lines.all.filter { $0.hasPrefix("RETRY requested by you") } == ["RETRY requested by you for 127.0.0.1:\(firstPort)"])
        await model.disconnect()
        first.stop()
        second.stop()
    }

    @Test("A short session on the retry pauses the hub again at once")
    func retryShortSessionPausesAgain() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock moves only when the test moves it: the session lasts exactly
        // 0.3 s, past the block-sign window and short of the minimum.
        let clock = ManualClock(start: Date())
        let engine = await pausedEngine(lines: lines, signatureWindow: 0.1, clock: clock)
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { pausedWith(events, "Paused to protect") })
        await engine.retryPausedServersNow()
        #expect(await eventually { node.connections == 1 })
        #expect(await eventually { events.connection.last == .connected })
        clock.advance(by: 0.3)
        node.dropClient()
        #expect(await eventually { lines.all.contains { $0.contains("failed; paused again") } })
        #expect(await eventually { pausedWith(events, "Paused to protect") })
        try await Task.sleep(for: .seconds(1))
        #expect(node.connections == 1, "one attempt only")
        #expect((latestPacing(events)?.shortSessions["127.0.0.1"]?.count ?? 0) >= 3, "the attempt is counted")
        await engine.stop()
        node.stop()
    }

    @Test("An instant zero-byte close on the retry blocks the hub at once")
    func retryBlockSignatureBlocks() async throws {
        let node = try FakeNode()
        // Late enough that a loaded engine sees the connection ready first; on its standing
        // clock the session still lasts 0 s.
        node.closeAfter = 0.5
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock stands still: the close is instant on it, however late a loaded
        // machine reads it.
        let clock = ManualClock(start: Date())
        let engine = await pausedEngine(lines: lines, clock: clock)
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { pausedWith(events, "Paused to protect") })
        await engine.retryPausedServersNow()
        #expect(await eventually { pausedWith(events, ConnectionStatus.hubBlockedReason) })
        #expect(lines.all.contains { $0.contains("blocked by hub until") })
        try await Task.sleep(for: .seconds(1))
        #expect(node.connections == 1)
        await engine.stop()
        node.stop()
    }

    // Changed with the reconnect fix: the careful attempt starts at once (it waited for the
    // public-hub delay of 30 s before), since a connection lost to a network change is no
    // short session for the hub.
    @Test("A new network path gives a paused hub one careful attempt at once")
    func networkChangeUnverifies() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock moves only when the test moves it: the delay is exact, and the
        // careful session cannot last long enough to be verified while the test looks.
        let clock = ManualClock(start: Date())
        let engine = await pausedEngine(lines: lines, delay: 0.8, clock: clock)
        let events = EventLog(engine.events())
        await engine.networkPathChanged(signature: "wifi:en0|192.168.1.1|192.168.1.20")
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        // The launch delay passes; the pause holds.
        clock.advance(by: 1.2)
        try await Task.sleep(for: .seconds(1.2))
        #expect(await eventually { pausedWith(events, "Paused to protect") })
        #expect(node.connections == 0)
        // The same path changes nothing.
        await engine.networkPathChanged(signature: "wifi:en0|192.168.1.1|192.168.1.20")
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 0)
        // Wi-Fi to cellular: one careful attempt, at once.
        await engine.networkPathChanged(signature: "cellular:pdp_ip0||10.20.30.40")
        #expect(lines.all.contains { $0.hasPrefix("NETWORK changed: 1 paused server") })
        #expect(await eventually { node.connections == 1 })
        #expect(await eventually { latestPacing(events)?.shortSessions["127.0.0.1"]?.count == 2 },
                "the history is kept: \(String(describing: latestPacing(events)?.shortSessions)), \(lines.all.suffix(8))")
        await engine.stop()
        node.stop()
    }

    // MARK: - Local hosts

    // Changed with the reconnect fix: the pause starts at 60 s (was 120 s) and is capped at
    // 5 minutes (was 15), so that a node that closed a few sessions is back within minutes.
    @Test("A LAN node pauses 1 minute at its limit, doubling per extra short session up to 5 minutes")
    func localPauseIsShort() async throws {
        let configuration = guardConfiguration()
        #expect(configuration.shortSessionPauseInitial == 60)
        #expect(configuration.shortSessionPauseMaximum == 300)
        for (count, seconds) in [(4, 60.0), (5, 120), (6, 240), (7, 300), (40, 300)] {
            let node = try FakeNode()
            let port = try await node.start()
            let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
            let events = EventLog(engine.events())
            let last = Date()
            await engine.restorePacing(EnginePacing(
                identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
                shortSessions: ["127.0.0.1": .init(count: count, last: last)]
            ))
            await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
            #expect(await eventually { pausedWith(events, "Paused to protect") })
            let until = try #require(pauseEnd(events))
            #expect(abs(until.timeIntervalSince(last) - seconds) < 2, "count \(count)")
            #expect(node.connections == 0)
            await engine.stop()
            node.stop()
        }
        // Once the short pause is over, the LAN node connects even though the count is kept.
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            shortSessions: ["127.0.0.1": .init(count: 4, last: Date().addingTimeInterval(-90))]
        ))
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 1 })
        await engine.stop()
        node.stop()
    }

    @Test("Sessions cut by process deaths never pause a LAN node past the short pause")
    func localProcessDeathsStayShort() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        let node = try FakeNode()
        let port = try await node.start()
        let opened = Date().addingTimeInterval(-15)
        // Already at the limit, then three more process deaths (an app reinstall, kills).
        store.save(HubGuardState(
            sessions: (0 ..< 3).map {
                .init(host: "127.0.0.1", address: "127.0.0.1", openedAt: opened.addingTimeInterval(Double($0)),
                      lastAlive: opened.addingTimeInterval(Double($0) + 10), launch: "old\($0)")
            },
            shortSessions: ["127.0.0.1": .init(count: 4, last: opened)]
        ))
        store.flush()
        let lines = LogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: guardConfiguration(),
            logHandler: lines.handler, hubGuard: store
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { pausedWith(events, "Paused to protect") })
        let until = try #require(pauseEnd(events))
        #expect(until.timeIntervalSinceNow <= 61, "at most the short LAN pause, not 12 hours")
        #expect(lines.all.contains { $0.contains("cut when the app ended") })
        #expect(latestPacing(events)?.shortSessions["127.0.0.1"]?.count == 4, "process deaths do not escalate a LAN pause")
        await engine.stop()
        node.stop()

        // A public hub still counts every process death, and pauses at its lower limit: for
        // minutes, no longer for the 12 hours of the count's memory (changed with the reconnect
        // fix).
        let publicStore = makeStore(try TemporaryDirectory())
        publicStore.save(HubGuardState(sessions: [
            .init(host: "127.0.0.1", address: "127.0.0.1", openedAt: opened, lastAlive: opened.addingTimeInterval(5), launch: "a"),
            .init(host: "127.0.0.1", address: "127.0.0.1", openedAt: opened, lastAlive: opened.addingTimeInterval(6), launch: "b"),
        ]))
        publicStore.flush()
        let hub = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: guardConfiguration(policy: .allPublic), hubGuard: publicStore
        )
        let hubEvents = EventLog(hub.events())
        await hub.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { pausedWith(hubEvents, "Paused to protect") })
        let hubUntil = try #require(pauseEnd(hubEvents)).timeIntervalSinceNow
        #expect(hubUntil > 30 && hubUntil <= 61, "pause \(hubUntil) s")
        await hub.stop()
    }

    // Changed with the reconnect fix: every block now lasts at most 5 minutes (was 15 for a
    // LAN node and 12 hours for a public hub).
    @Test("A saved 12-hour block of a LAN node is cut to the 5-minute maximum")
    func localBlockIsShort() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        store.save(HubGuardState(blocks: ["127.0.0.1": Date().addingTimeInterval(11 * 3600)]))
        store.flush()
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: guardConfiguration(), hubGuard: store
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { pausedWith(events, ConnectionStatus.hubBlockedReason) })
        #expect(try #require(pauseEnd(events)).timeIntervalSinceNow <= 301)
        await engine.stop()
        node.stop()
    }

    // MARK: - Grants of the user and the network

    @Test("A new network path covers restored pacing pauses and saved hub blocks alike")
    func networkChangeCoversBothSources() async throws {
        let directory = try TemporaryDirectory()
        let store = makeStore(directory)
        store.save(HubGuardState(blocks: ["localhost": Date().addingTimeInterval(3600)]))
        store.flush()
        let first = try FakeNode()
        let firstPort = try await first.start()
        let second = try FakeNode()
        let secondPort = try await second.start()
        let lines = LogLines()
        var configuration = guardConfiguration(policy: .allPublic)
        configuration.backboneFlapThreshold = 1
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
            logHandler: lines.handler, hubGuard: store
        )
        // The pause of the first server comes from the pacing file of an earlier version.
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            shortSessions: ["127.0.0.1": .init(count: 4, last: Date())]
        ))
        await engine.networkPathChanged(signature: "wifi:en0")
        await engine.start(servers: [
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: firstPort)),
            ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "localhost", port: secondPort)),
        ], displayName: "Guard", knownPeers: [])
        #expect(await eventually { lines.all.filter { $0.hasPrefix("Not connecting to ") }.count >= 2 })
        await engine.networkPathChanged(signature: "cellular:pdp_ip0")
        #expect(lines.all.contains { $0.hasPrefix("NETWORK changed: 2 paused servers to verify") })
        #expect(await eventually { first.connections == 1 && second.connections == 1 })
        try await Task.sleep(for: .seconds(1.5))
        #expect(first.connections == 1 && second.connections == 1, "one attempt each")
        await engine.stop()
        first.stop()
        second.stop()
    }

    @Test("Re-adding a paused server is a request of the user: one attempt")
    func reAddGrantsOneAttempt() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let lines = LogLines()
        // The engine's clock moves only when the test moves it: the session lasts exactly
        // 0.3 s, past the block-sign window and short of the minimum.
        let clock = ManualClock(start: Date())
        let engine = await pausedEngine(lines: lines, signatureWindow: 0.1, clock: clock)
        let events = EventLog(engine.events())
        let endpoint = NodeEndpoint(host: "127.0.0.1", port: port)
        let original = ServerEndpoint(id: UUID(), endpoint: endpoint)
        let other = try FakeNode()
        let otherPort = try await other.start()
        let keeper = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "localhost", port: otherPort))
        await engine.start(servers: [original, keeper], displayName: "Guard", knownPeers: [])
        #expect(await eventually { lines.all.contains { $0.hasPrefix("Not connecting to \(original.id.uuidString)") } })
        // Removed, then added again under a new id.
        await engine.updateServers([keeper])
        let readded = ServerEndpoint(id: UUID(), endpoint: endpoint)
        await engine.updateServers([keeper, readded])
        #expect(await eventually { node.connections == 1 })
        #expect(lines.all.contains { $0.hasPrefix("RETRY requested by you for 127.0.0.1") })
        #expect(await eventually {
            events.all.contains { if case .serverStatus(readded.id, .connected) = $0 { true } else { false } }
        })
        clock.advance(by: 0.3)
        node.dropClient()
        // The short session pauses it again at once: no second attempt.
        #expect(await eventually { lines.all.contains { $0.contains("failed; paused again") } })
        try await Task.sleep(for: .seconds(1))
        #expect(node.connections == 1)
        _ = events
        await engine.stop()
        node.stop()
        other.stop()
    }

    // MARK: - Simulator

    @Test("Simulator builds refuse public hubs unless RETICULUM_ALLOW_PUBLIC_HUBS=1")
    func simulatorRefusal() async throws {
        #expect(EngineConfiguration.refusesPublicHubsByDefault(isSimulator: true, environment: [:]))
        #expect(EngineConfiguration.refusesPublicHubsByDefault(isSimulator: true, environment: ["RETICULUM_ALLOW_PUBLIC_HUBS": "0"]))
        #expect(!EngineConfiguration.refusesPublicHubsByDefault(isSimulator: true, environment: ["RETICULUM_ALLOW_PUBLIC_HUBS": "1"]))
        #expect(!EngineConfiguration.refusesPublicHubsByDefault(isSimulator: false, environment: [:]))
        #expect(EngineConfiguration().refusesPublicHubs == EngineConfiguration.isSimulatorBuild
            && ProcessInfo.processInfo.environment["RETICULUM_ALLOW_PUBLIC_HUBS"] != "1"
            || !EngineConfiguration().refusesPublicHubs)

        let node = try FakeNode()
        let port = try await node.start()
        var configuration = guardConfiguration(minimum: 0, policy: .allPublic)
        configuration.refusesPublicHubs = true
        let lines = LogLines()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, logHandler: lines.handler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(_, let reason)? = events.connection.last { return reason == ConnectionStatus.publicHubsRefusedReason }
            return false
        })
        // A restart logs nothing new.
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 0)
        #expect(lines.all.filter { $0.hasPrefix("PUBLIC HUBS refused") }.count == 1)
        await engine.stop()

        // The same build connects to a local host.
        var localConfiguration = configuration
        localConfiguration.hubScopePolicy = .automatic
        let local = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: localConfiguration)
        await local.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Guard", knownPeers: [])
        #expect(await eventually { node.connections == 1 })
        await local.stop()
        node.stop()
    }
}

/// Polls a main-actor condition until it holds or `timeout` seconds pass.
@MainActor
private func eventuallyOnMain(timeout: TimeInterval = 30, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}
