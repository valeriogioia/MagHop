// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// The engine's configuration with a short minimum session and a small short-session budget.
private func shortSessionConfiguration(minimum: TimeInterval, limit: Int = 4, memory: TimeInterval = 12 * 3600) -> EngineConfiguration {
    var configuration = testConfiguration()
    configuration.minimumSessionDuration = minimum
    configuration.shortSessionLimit = limit
    configuration.shortSessionMemory = memory
    return configuration
}

/// The latest pacing state the engine reported.
private func latestPacing(_ events: EventLog) -> EnginePacing? {
    events.all.compactMap { event -> EnginePacing? in
        if case .pacing(let pacing) = event { return pacing }
        return nil
    }.last
}

@Suite("Short sessions and the backbone's fast-flapping block")
struct ShortSessionTests {
    @Test("stop() ends the stream at once but keeps a young socket open for the minimum")
    func interfaceLingers() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let interface = TCPClientInterface(host: "127.0.0.1", port: port, minimumSessionDuration: 3)
        let stream = interface.start()
        var iterator = stream.makeAsyncIterator()
        while let event = await iterator.next() {
            if case .state(.connected) = event { break }
        }
        #expect(await eventually { node.connections == 1 })
        let accepted = try #require(node.connectionTimes.first)
        interface.stop()
        while await iterator.next() != nil {}
        let returned = Date()
        // Young: the stream ended with a second or more of the minimum still to go. (A machine
        // so loaded that the stop came later has nothing left to linger for: only the minimum
        // is checked then.)
        let young = returned.timeIntervalSince(accepted) < 2
        if young {
            #expect(interface.isLingering)
        }
        #expect(await eventually { node.endTimes[1] != nil })
        let ended = try #require(node.endTimes[1])
        #expect(ended.timeIntervalSince(accepted) >= 2.9, "the server saw a session of at least the minimum")
        if young {
            // The caller is not held up: the stream ended well before the socket closed, not
            // after it (a bound on how long stop() took would also measure how busy the machine is).
            #expect(ended.timeIntervalSince(returned) >= 0.9, "the caller is not held up")
        }
        #expect(!interface.isLingering)
        node.stop()
    }

    @Test("With no minimum, stop() closes the socket at once")
    func interfaceClosesAtOnce() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let interface = TCPClientInterface(host: "127.0.0.1", port: port)
        let stream = interface.start()
        for await event in stream {
            if case .state(.connected) = event { break }
        }
        #expect(await eventually { node.connections == 1 })
        interface.stop()
        #expect(!interface.isLingering)
        // Nothing else would ever close the socket: that it ends at all shows stop() closed it.
        #expect(await eventually { node.endTimes[1] != nil })
        node.stop()
    }

    @Test("Stopping the engine right after a connect keeps the session open for the minimum")
    func engineStopLingers() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: shortSessionConfiguration(minimum: 3)
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Short", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        await engine.stop()
        let returned = Date()
        #expect(await eventually { node.endTimes[1] != nil })
        let accepted = try #require(node.connectionTimes.first)
        let ended = try #require(node.endTimes[1])
        #expect(ended.timeIntervalSince(accepted) >= 2.9)
        if returned.timeIntervalSince(accepted) < 2 {
            // stop() returned well before the socket closed at the end of the minimum, not after
            // it (a bound on how long stop() took would also measure how busy the machine is).
            // A machine so loaded that stop() returned later leaves nothing to tell apart.
            #expect(ended.timeIntervalSince(returned) >= 0.9, "stop() returns without waiting for the minimum")
        }
        node.stop()
    }

    @Test("Short sessions closed by the server pause the host at the limit, then it resumes")
    func pausesAtTheLimit() async throws {
        let node = try FakeNode()
        // Late enough that a loaded engine sees the connection ready first; on its standing
        // clock the session still lasts 0 s.
        node.closeAfter = 0.5
        let port = try await node.start()
        // The engine's clock moves only when the test moves it: every session is short on it,
        // and the count expires only when the test says, however slowly the machine runs.
        let clock = ManualClock(start: Date())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: shortSessionConfiguration(minimum: 1, limit: 2, memory: 3), now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Short", knownPeers: [])
        #expect(await eventually { node.connections == 2 })
        #expect(await eventually {
            events.connection.contains {
                if case .waitingToReconnect(_, let reason) = $0 { return reason.hasPrefix("Paused to protect") }
                return false
            }
        })
        let pacing = try #require(latestPacing(events))
        #expect(pacing.shortSessions["127.0.0.1"]?.count == 2)
        // Paused: no third connection while the count is remembered.
        try await Task.sleep(for: .seconds(1.5))
        #expect(node.connections == 2)
        // The count expires 3 s after the latest short session: the engine connects again.
        node.closeAfter = nil
        clock.advance(by: 2.9)
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.connections == 2)
        clock.advance(by: 0.2)
        #expect(await eventually { node.connections == 3 })
        #expect(await eventually { events.connection.last == .connected })
        await engine.stop()
        node.stop()
    }

    @Test("A restored short-session count pauses the host from the first attempt")
    func restoredCountPauses() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        // A public hub. Changed with the reconnect fix: it pauses for minutes too (4 short
        // sessions over its limit of 2: 60 s doubled twice, 240 s), no longer for the 12 hours of
        // the count's memory.
        var configuration = shortSessionConfiguration(minimum: 1, limit: 4)
        configuration.hubScopePolicy = .allPublic
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: configuration
        )
        let events = EventLog(engine.events())
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            shortSessions: ["127.0.0.1": .init(count: 4, last: Date())]
        ))
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Short", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(let retryAt, let reason)? = events.connection.last {
                return reason.hasPrefix("Paused to protect") && retryAt.timeIntervalSinceNow > 200 && retryAt.timeIntervalSinceNow <= 241
            }
            return false
        })
        try await Task.sleep(for: .seconds(0.5))
        #expect(node.connections == 0)
        await engine.stop()
        node.stop()
    }

    @Test("The interface reports the address a host name resolved to")
    func interfaceReportsRemoteAddress() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let interface = TCPClientInterface(host: "localhost", port: port)
        #expect(interface.remoteAddress == nil)
        for await event in interface.start() {
            if case .state(.connected) = event { break }
        }
        #expect(interface.remoteAddress == "127.0.0.1")
        interface.stop()
        node.stop()
    }

    @Test("Short sessions count under the host and under the address it resolved to")
    func countsByAddress() async throws {
        let node = try FakeNode()
        // Late enough that a loaded engine sees the connection ready first; on its standing
        // clock the session still lasts 0 s.
        node.closeAfter = 0.5
        let port = try await node.start()
        // The engine's clock stands still: every session is short on it, however late a
        // loaded machine reads the close.
        let clock = ManualClock(start: Date())
        var configuration = shortSessionConfiguration(minimum: 1, limit: 2)
        // Every server public, without a launch delay: the engine then does not look up the
        // scope of the name first, a lookup on a low-priority queue that a loaded machine can
        // starve for longer than the test waits. The address still comes from the connection.
        configuration.hubScopePolicy = .allPublic
        configuration.publicHubMaximumDelay = 0
        configuration.refusesPublicHubs = false
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "localhost", port: port), displayName: "Short", knownPeers: [])
        #expect(await eventually { latestPacing(events)?.shortSessions["127.0.0.1"]?.count == 2 },
                "pacing: \(String(describing: latestPacing(events))), states: \(events.connection.suffix(6))")
        let pacing = try #require(latestPacing(events))
        #expect(pacing.shortSessions["localhost"]?.count == 2)
        #expect(pacing.hostAddresses["localhost"] == "127.0.0.1")
        await engine.stop()
        node.stop()
    }

    @Test("A paused address holds back another host name that resolved to it")
    func pausedAddressHoldsHost() async throws {
        let node = try FakeNode()
        let port = try await node.start()
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp,
            configuration: shortSessionConfiguration(minimum: 1, limit: 4)
        )
        let events = EventLog(engine.events())
        await engine.restorePacing(EnginePacing(
            identity: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            shortSessions: ["127.0.0.1": .init(count: 4, last: Date())],
            hostAddresses: ["localhost": "127.0.0.1"]
        ))
        await engine.start(endpoint: NodeEndpoint(host: "localhost", port: port), displayName: "Short", knownPeers: [])
        #expect(await eventually {
            if case .waitingToReconnect(_, let reason)? = events.connection.last {
                return reason.hasPrefix("Paused to protect")
            }
            return false
        })
        try await Task.sleep(for: .milliseconds(500))
        #expect(node.connections == 0)
        await engine.stop()
        node.stop()
    }

    @Test("Pacing saved before short sessions existed still decodes")
    func decodesOlderPacing() throws {
        let json = #"{"identity":"AAAAAAAAAAAAAAAAAAAAAA==","announces":{},"relayBackoffs":[]}"#
        let pacing = try JSONDecoder().decode(EnginePacing.self, from: Data(json.utf8))
        #expect(pacing.shortSessions.isEmpty)
        let round = try JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(
            EnginePacing(identity: Data(count: 16), shortSessions: ["h": .init(count: 3, last: Date(timeIntervalSince1970: 5))])
        ))
        #expect(round.shortSessions["h"] == .init(count: 3, last: Date(timeIntervalSince1970: 5)))
    }

    @MainActor
    @Test("Becoming active right after launch does not start the engine a second time")
    func launchStartsOnce() async throws {
        let harness = try StoreModelTests.Harness()
        await harness.model.launch()
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 1)
    }
}
