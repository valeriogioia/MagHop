// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// The engine's own destination.
private let ownDestination = TestKeys.engine.destinationHash(for: .lxmfDelivery)

private extension EngineCore {
    /// Runs the timers once, as each second of an open app does.
    func runTick() {
        _ = tick(run: runNumber)
    }

    /// Whether every server is connected, each by a connection newer than `number`.
    func isConnected(after number: Int) -> Bool {
        connections.count == servers.count && connections.values.allSatisfy { $0.number > number }
    }

    /// The number of the connection to a server, 0 without one. The servers connect side by side, so
    /// the order of their first connections differs from run to run.
    func connectionNumber(to server: ServerEndpoint) -> Int {
        connections[Self.interfaceID(server)]?.number ?? 0
    }

    /// Closes every socket before the engine learns of it: the next write fails.
    func breakSockets() {
        connections.values.forEach { $0.interface.stop() }
    }

    /// Ends every connection as the system does when it gives up on one: no server closed it.
    func loseConnections() {
        for (id, connection) in connections {
            closeReasons[id] = "Connection lost: Operation timed out"
            connection.interface.stop()
        }
    }

    /// Takes the stamp away, as while it is still being generated, or gives it back.
    func setStamp(_ stamp: Data?) {
        stampTask = stamp == nil ? Task {} : nil
        announceStampValue = stamp
        sendAnnounceIfReady()
    }
}

/// An engine with the app's announce times on one or two fake nodes, on a clock that only the test
/// moves, and the minutes at which its announces arrived.
private final class Coverage {
    let clock = ManualClock()
    let nodes: [FakeNode]
    let servers: [ServerEndpoint]
    let start: Date
    private(set) var engine: LXMFMessengerEngine
    /// When each node got an announce, in minutes from the start.
    private(set) var arrivals: [[Double]]
    /// Announces written to a node that was gone.
    private(set) var lost = 0
    /// The nodes whose connection is dead: what is written to them is lost.
    var dead: Set<Int> = []
    private var marks: [String: Date] = [:]

    /// The times of the app, without the packets other suites look at.
    static var configuration: EngineConfiguration {
        let app = EngineConfiguration()
        var configuration = testConfiguration()
        configuration.announceDelay = app.announceDelay
        configuration.reconnectAnnounceGap = app.reconnectAnnounceGap
        configuration.tickInterval = app.tickInterval
        configuration.reconnectInitialDelay = 0.05
        return configuration
    }

    /// Creates an engine on the clock of the test.
    private static func makeEngine(_ clock: ManualClock) -> LXMFMessengerEngine {
        LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
    }

    /// Connects to `count` nodes and waits for the first announce.
    init(servers count: Int) async throws {
        var nodes: [FakeNode] = []
        var servers: [ServerEndpoint] = []
        for _ in 0 ..< count {
            let node = try FakeNode()
            servers.append(ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: try await node.start())))
            nodes.append(node)
        }
        self.nodes = nodes
        self.servers = servers
        start = clock.now()
        arrivals = Array(repeating: [], count: count)
        engine = Self.makeEngine(clock)
        await engine.start(servers: servers, displayName: "Coverage", knownPeers: [])
        await connected(after: 0)
        await pass(seconds: 4)
        #expect(arrivals.allSatisfy { $0.count == 1 })
    }

    /// Minutes since the start.
    var minute: Double { clock.now().timeIntervalSince(start) / 60 }

    /// The number of the latest connection.
    var connection: Int { get async { await engine.core.connectionCount } }

    /// Waits until every server is connected again.
    func connected(after number: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0 ..< 3000 where await !engine.core.isConnected(after: number) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await engine.core.isConnected(after: number), "no new connection", sourceLocation: sourceLocation)
    }

    /// Runs the timers once and notes the announces that arrived.
    func tick() async {
        await engine.core.runTick()
        for _ in 0 ..< 3000 where await !engine.core.announceBookings.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let times = await engine.core.ownAnnounceTimes
        for (index, server) in servers.enumerated() {
            let key = EnginePacing.key(for: server.endpoint)
            guard let time = times[key], time != marks[key] else { continue }
            let isLater = marks[key].map { abs(time.timeIntervalSince($0)) > 0 && time >= clock.now().addingTimeInterval(-1) } ?? true
            marks[key] = time
            // An older time is one that was given back.
            guard isLater else { continue }
            if dead.contains(index) {
                lost += 1
                continue
            }
            let node = nodes[index]
            let count = arrivals[index].count + 1
            #expect(await eventually(timeout: 10) { node.parsed(.announce).count >= count })
            arrivals[index].append(minute)
        }
    }

    /// Lets the connections to the nodes at `indices` die without a word: they take every write, and
    /// nothing arrives.
    func die(_ indices: [Int]) {
        indices.forEach { nodes[$0].loseClient() }
        dead.formUnion(indices)
    }

    /// Lets the app run for a while, with a tick every `step` seconds.
    func pass(minutes: Double = 0, seconds: Double = 0, step: Double = 4) async {
        var left = minutes * 60 + seconds
        while left > 0 {
            clock.advance(by: min(step, left))
            left -= step
            await tick()
        }
    }

    /// Lets the app run until `minute`.
    func pass(until minute: Double) async {
        await pass(minutes: minute - self.minute)
    }

    /// Closes the app, and opens it again after `minutes` with what it saved.
    func relaunch(after minutes: Double) async {
        let pacing = await engine.currentPacing()
        await engine.stop()
        clock.advance(by: minutes * 60)
        engine = Self.makeEngine(clock)
        await engine.restorePacing(pacing)
        await engine.start(servers: servers, displayName: "Coverage", knownPeers: [])
        await connected(after: 0)
    }

    /// Stops the engine in the background and starts it again after `minutes`, as a refresh does.
    func refresh(after minutes: Double) async {
        let number = await connection
        await engine.stop()
        clock.advance(by: minutes * 60)
        await engine.start(servers: servers, displayName: "Coverage", knownPeers: [])
        await connected(after: number)
    }

    /// Loses the connections, by an end of the servers or of our side, and waits for new ones.
    func reconnect(closedByServer: Bool) async {
        let number = await connection
        if closedByServer {
            // A node can only drop a connection it has taken, which on a loaded machine is later than
            // the engine is connected. A dead one was taken: it carried the first announce.
            if dead.isEmpty {
                let last = await engine.core.sendLast(), nodes = nodes
                #expect(await eventually { nodes.allSatisfy { $0.packets.contains { $0.raw == last } } })
            }
            nodes.forEach { $0.dropClient() }
        } else {
            await engine.core.loseConnections()
        }
        dead = []
        await connected(after: number)
    }

    /// The minutes of the arrivals after the first one, rounded, at the first node.
    var rounded: [Int] { arrivals[0].map { Int($0.rounded()) } }

    /// Expects that every server got its second announce when it was due, 15 minutes after the first,
    /// or within ten seconds of `ready`, when the app was back and connected; and only one.
    func expectSecond(ready: Double, sourceLocation: SourceLocation = #_sourceLocation) async {
        let due = arrivals[0][0] + 15
        await pass(until: max(due, ready) + 10.0 / 60)
        for (index, times) in arrivals.enumerated() {
            #expect(times.count == 2, "server \(index): \(times), due \(due), ready \(ready)", sourceLocation: sourceLocation)
            #expect(times.last! >= due - 0.01, "server \(index): \(times)", sourceLocation: sourceLocation)
        }
        await finish(sourceLocation: sourceLocation)
    }

    /// Expects that no node would have blocked an announce, and that all announces were noted; stops
    /// everything.
    func finish(sourceLocation: SourceLocation = #_sourceLocation) async {
        await engine.stop()
        for (index, times) in arrivals.enumerated() {
            #expect(nodes[index].parsed(.announce).count == times.count, sourceLocation: sourceLocation)
            var table = AnnounceRateTable()
            let blocked = times.filter {
                table.recordAnnounce(ownDestination, on: InterfaceRouter.sharedAnnounceInterface, at: start.addingTimeInterval($0 * 60))
            }
            #expect(blocked.isEmpty, "blocked by the node: \(blocked) of \(times)", sourceLocation: sourceLocation)
        }
        nodes.forEach { $0.stop() }
    }
}

/// How a connection fares while the app is suspended.
private enum Fate: String, CaseIterable, Sendable {
    /// It is still there.
    case alive
    /// Its next write fails.
    case failsOnWrite
    /// It takes the write, then the server's end or reset arrives.
    case endsAfterWrite
    /// It takes the write, then TCP gives up.
    case timesOutAfterWrite
}

/// A suspension or a time with the app closed: when it starts and how long it lasts, in minutes. The
/// first announce is due again at minute 15.
private let absences: [(start: Double, length: Double)] = [(5, 1), (14.5, 1), (5, 14), (5, 16), (5, 120)]

@Suite("Announce coverage: every 15 minutes, as soon as the app is back, or when the nodes allow it", .serialized)
struct AnnounceCoverageTests {
    @Test("Open for three hours: every 15 minutes until the budget is used, then two in 75 minutes", arguments: [1, 2])
    func open(servers: Int) async throws {
        let app = try await Coverage(servers: servers)
        await app.pass(until: 181)
        #expect(app.rounded == [0, 15, 30, 45, 60, 75, 135, 150])
        #expect(app.arrivals.allSatisfy { $0 == app.arrivals[0] })
        await app.finish()
    }

    @Test("Suspended", arguments: [1, 2], Fate.allCases)
    private func suspended(servers: Int, fate: Fate) async throws {
        for absence in absences {
            let app = try await Coverage(servers: servers)
            await app.pass(until: absence.start)
            let number = await app.connection
            app.clock.advance(by: absence.length * 60)
            var ready = app.minute
            switch fate {
            case .alive:
                break
            case .failsOnWrite:
                await app.engine.core.breakSockets()
                await app.tick()
                await app.connected(after: number)
            case .endsAfterWrite, .timesOutAfterWrite:
                app.die(Array(0 ..< servers))
                await app.pass(seconds: fate == .endsAfterWrite ? 3 : 32)
                #expect(app.lost == (ready > 15.1 ? servers : 0))
                await app.reconnect(closedByServer: fate == .endsAfterWrite)
                ready = app.minute
            }
            await app.expectSecond(ready: ready)
        }
    }

    @Test("Suspended, with one of two connections dead")
    func oneOfTwoIsDead() async throws {
        let app = try await Coverage(servers: 2)
        await app.pass(until: 5)
        let number = await app.engine.core.connectionNumber(to: app.servers[0])
        app.clock.advance(by: 20 * 60)
        app.die([0])
        await app.pass(seconds: 4)
        #expect(app.lost == 1)
        #expect(app.arrivals.map(\.count) == [1, 2])
        app.dead = []
        app.nodes[0].dropClient()
        for _ in 0 ..< 3000 where await app.engine.core.connectionNumber(to: app.servers[0]) <= number {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await app.engine.core.connectionNumber(to: app.servers[0]) > number, "no new connection")
        await app.pass(seconds: 12)
        #expect(app.arrivals[0].count == 2, "the server that lost it has one: \(app.arrivals)")
        #expect(app.arrivals[1].count <= 3)
        await app.finish()
    }

    @Test("Closed and opened again", arguments: [1, 2])
    func closed(servers: Int) async throws {
        for absence in absences {
            let app = try await Coverage(servers: servers)
            await app.pass(until: absence.start)
            await app.relaunch(after: absence.length)
            await app.expectSecond(ready: app.minute)
        }
    }

    @Test("Background refresh: one that connects when an announce is due sends it", arguments: [1, 2])
    func backgroundRefresh(servers: Int) async throws {
        let app = try await Coverage(servers: servers)
        await app.pass(until: 2)
        await app.refresh(after: 6)
        await app.pass(seconds: 25)
        #expect(app.arrivals[0].count == 1)
        await app.refresh(after: 12)
        await app.expectSecond(ready: app.minute)
    }

    @Test("A drop just before the due time, and one just after it", arguments: [1, 2], [true, false])
    func drops(servers: Int, closedByServer: Bool) async throws {
        let before = try await Coverage(servers: servers)
        await before.pass(until: 14.95)
        await before.reconnect(closedByServer: closedByServer)
        await before.expectSecond(ready: before.minute)

        let after = try await Coverage(servers: servers)
        await after.pass(until: 15.5)
        #expect(after.arrivals.allSatisfy { $0.count == 2 })
        // The nodes are there: something was received since the announce.
        try await Task.sleep(for: .seconds(1.2))
        after.nodes.forEach { $0.sendKeepalive() }
        try await Task.sleep(for: .milliseconds(300))
        await after.reconnect(closedByServer: closedByServer)
        await after.pass(until: 29)
        #expect(after.arrivals.allSatisfy { $0.count == 2 }, "\(after.arrivals)")
        await after.pass(until: 30.5)
        #expect(after.arrivals.allSatisfy { $0.count == 3 }, "\(after.arrivals)")
        await after.finish()
    }

    @Test("The network is gone when an announce is due, then changes", arguments: [1, 2])
    func networkChange(servers: Int) async throws {
        let app = try await Coverage(servers: servers)
        await app.engine.networkPathChanged(signature: "satisfied wifi")
        await app.pass(until: 14.9)
        app.die(Array(0 ..< servers))
        await app.pass(seconds: 30)
        #expect(app.lost == servers)
        app.dead = []
        await app.engine.networkPathChanged(signature: "satisfied cellular")
        await app.reconnect(closedByServer: false)
        await app.expectSecond(ready: app.minute)
    }

    @Test("The stamp is not ready at the due time", arguments: [1, 2])
    func lateStamp(servers: Int) async throws {
        let app = try await Coverage(servers: servers)
        await app.pass(until: 14)
        await app.engine.core.setStamp(nil)
        await app.pass(until: 17)
        #expect(app.arrivals.allSatisfy { $0.count == 1 })
        await app.engine.core.setStamp(TestKeys.engineStamp)
        await app.tick()
        await app.expectSecond(ready: app.minute)
    }

    @Test("A reconnect with the budget used up announces when the nodes allow it", arguments: [1, 2], [true, false])
    func budget(servers: Int, relaunch: Bool) async throws {
        let app = try await Coverage(servers: servers)
        await app.pass(until: 100)
        #expect(app.rounded == [0, 15, 30, 45, 60, 75])
        if relaunch {
            await app.relaunch(after: 1)
        } else {
            await app.reconnect(closedByServer: true)
        }
        await app.pass(until: 136)
        #expect(app.rounded == [0, 15, 30, 45, 60, 75, 135])
        #expect(app.arrivals.allSatisfy { $0 == app.arrivals[0] })
        await app.finish()
    }

    @Test("Late ticks, as under App Nap", arguments: [1, 2], [20.0, 70.0])
    func lateTicks(servers: Int, step: Double) async throws {
        let app = try await Coverage(servers: servers)
        await app.pass(minutes: 76.5, step: step)
        for times in app.arrivals {
            #expect(times.count == 6, "\(times)")
            #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 <= 15 + step / 60 + 0.01 }, "\(times)")
        }
        await app.finish()
    }

    @Test("The clock is set forward, or back", arguments: [1, 2])
    func clockChange(servers: Int) async throws {
        let forward = try await Coverage(servers: servers)
        await forward.pass(until: 5)
        forward.clock.advance(by: 3600)
        await forward.expectSecond(ready: forward.minute)

        let back = try await Coverage(servers: servers)
        await back.pass(until: 5)
        back.clock.advance(by: -3600)
        await back.pass(minutes: 15.2)
        #expect(back.arrivals.allSatisfy { $0.count == 2 }, "\(back.arrivals)")
        await back.engine.stop()
        back.nodes.forEach { $0.stop() }
    }

    @Test("Connections that end again and again cause no burst", arguments: [1, 2], [true, false])
    func noBurst(servers: Int, closedByServer: Bool) async throws {
        let app = try await Coverage(servers: servers)
        for _ in 0 ..< 20 {
            await app.reconnect(closedByServer: closedByServer)
            await app.pass(seconds: 20)
        }
        // An end that is no server's gives back one announce, at most once per interval.
        #expect(app.arrivals.allSatisfy { $0.count == (closedByServer ? 1 : 2) }, "\(app.arrivals)")
        await app.finish()
    }

    @Test("Suspensions that each end the connection after its announce give back one per interval", arguments: [1, 2])
    func noBurstAfterSuspensions(servers: Int) async throws {
        let app = try await Coverage(servers: servers)
        for _ in 0 ..< 20 {
            app.clock.advance(by: 60)
            await app.pass(seconds: 4)
            await app.reconnect(closedByServer: true)
            await app.pass(seconds: 12)
        }
        for times in app.arrivals {
            for (index, time) in times.enumerated() {
                #expect(times[..<index].filter { time - $0 < 14.9 }.count <= 1, "\(times)")
            }
        }
        await app.finish()
    }

    @Test("The phone opened every 20 minutes for a day: six announces, then two in 80 minutes")
    func everyTwentyMinutes() async throws {
        let app = try await Coverage(servers: 1)
        for _ in 1 ..< 72 {
            await app.relaunch(after: 20 - app.minute.truncatingRemainder(dividingBy: 20))
            await app.pass(seconds: 20)
        }
        #expect(app.rounded.prefix(10) == [0, 20, 40, 60, 80, 100, 160, 180, 240, 260])
        #expect(app.rounded.count == 38)
        await app.finish()
    }
}
