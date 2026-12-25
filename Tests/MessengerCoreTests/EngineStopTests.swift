// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing
import os

/// Stopping the engine while a server no longer reads: the writes on that connection never end.
@Suite("Stopping the engine on a stalled connection")
struct EngineStopTests {
    /// An engine whose connection to `node` holds far more than the system takes.
    private struct Stalled {
        let node: FakeNode
        let engine: LXMFMessengerEngine
        let events: EventLog
        let servers: [ServerEndpoint]

        /// Connects, stops the node's reading and fills the connection.
        static func start() async throws -> Stalled {
            let node = try FakeNode()
            let port = try await node.start()
            let engine = LXMFMessengerEngine(
                identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration()
            )
            let events = EventLog(engine.events())
            let servers = [ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))]
            await engine.start(servers: servers, displayName: "Stalled", knownPeers: [])
            #expect(await eventually { events.connectedCount == 1 && node.connections == 1 })
            node.isReading = false
            // Data packets for a link nobody opened, 20 MB in all.
            let packet = Data([0x0C, 0x00]) + Data(repeating: 0x11, count: 16) + Data(count: 8000)
            let interface = EngineCore.interfaceID(servers[0])
            for _ in 0..<2500 {
                #expect(await engine.core.enqueue(packet, purpose: .link("test"), on: [interface]))
            }
            return Stalled(node: node, engine: engine, events: events, servers: servers)
        }
    }

    @Test("stop() waits half a second for the last packets, not for the server")
    func limit() async throws {
        let stalled = try await Stalled.start()
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let stopping = Task {
            await stalled.engine.stop()
            stopped.withLock { $0 = true }
        }
        #expect(await eventually(timeout: 20) { stopped.withLock { $0 } })
        // Reported before stop() returns, but another task reads the stream.
        #expect(await eventually { stalled.events.connection.last == .disconnected })
        // Ends the connection in any case.
        stalled.node.stop()
        await stopping.value
    }

    @Test("stop() gives the last packets their time also in a cancelled task")
    func cancelledCaller() async throws {
        let stalled = try await Stalled.start()
        let stopping = Task {
            while !Task.isCancelled { await Task.yield() }
            let start = ContinuousClock.now
            await stalled.engine.stop()
            return ContinuousClock.now - start
        }
        stopping.cancel()
        #expect(await stopping.value >= .milliseconds(400))
        stalled.node.stop()
    }

    @Test("A start while the engine is still stopping keeps its connection")
    func startDuringStop() async throws {
        let stalled = try await Stalled.start()
        let core = stalled.engine.core
        let stopping = Task { await stalled.engine.stop() }
        while await core.running { try await Task.sleep(for: .milliseconds(1)) }
        stalled.node.isReading = true
        await stalled.engine.start(servers: stalled.servers, displayName: "Stalled", knownPeers: [])
        await stopping.value
        #expect(await core.running)
        // The second `.connected`: the first may still be the last one read from the stream.
        #expect(await eventually { stalled.events.connectedCount >= 2 && stalled.events.connection.last == .connected })
        #expect(await core.isConnected)
        await stalled.engine.stop()
        stalled.node.stop()
    }
}
