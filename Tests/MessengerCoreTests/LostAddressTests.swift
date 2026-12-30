// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Signatures of the network path before and after a move.
private enum Path {
    static let wifi = "satisfied|wifi:en0"
    static let cellular = "satisfied|cellular:pdp_ip0"
    static let none = "unsatisfied"
}

private extension EngineCore {
    /// Makes the device list only these addresses.
    func listAddresses(_ addresses: Set<String>) {
        deviceAddresses = { addresses }
    }

    /// The local addresses that the open connections remember.
    var connectionAddresses: [String?] {
        connections.values.map(\.localAddress)
    }
}

/// Connections whose local address goes away with the network.
@Suite("Connections without their address", .serialized)
struct LostAddressTests {
    /// Starts an engine on two servers and waits until both are connected.
    private func start() async throws -> RouteHarness {
        let route = try await RouteHarness.start(testConfiguration(), servers: 2)
        #expect(await eventually { route.nodes.allSatisfy { $0.connections == 1 } })
        for _ in 0 ..< 20 where await route.engine.core.connectionAddresses.count < 2 {
            await route.clock.pass(1)
        }
        #expect(await route.engine.core.connectionAddresses == ["127.0.0.1", "127.0.0.1"])
        await route.engine.networkPathChanged(signature: Path.wifi)
        return route
    }

    /// Whether no server got another connection.
    private func keptConnections(_ route: RouteHarness) -> Bool {
        route.nodes.allSatisfy { $0.connections == 1 }
    }

    @Test("After a move without the old address, every server is reconnected once, not before the grace")
    func addressGone() async throws {
        let route = try await start()
        await route.engine.core.listAddresses(["10.20.30.40"])
        await route.engine.networkPathChanged(signature: Path.cellular)
        await route.clock.pass(2)
        #expect(keptConnections(route))
        await route.clock.pass(5)
        #expect(await eventually { route.nodes.allSatisfy { $0.connections == 2 } })
        await route.clock.pass(60)
        #expect(route.nodes.allSatisfy { $0.connections == 2 })
        await route.stop()
    }

    @Test("A network that flickers and returns with the same address keeps the connections")
    func flicker() async throws {
        let route = try await start()
        for _ in 0 ..< 5 {
            await route.engine.core.listAddresses(["10.20.30.40"])
            await route.engine.networkPathChanged(signature: Path.cellular)
            await route.clock.pass(2)
            await route.engine.core.listAddresses(["127.0.0.1", "10.20.30.40"])
            await route.engine.networkPathChanged(signature: Path.wifi)
            await route.clock.pass(2)
        }
        #expect(keptConnections(route))
        await route.stop()
    }

    @Test("A change of the path that leaves the address in place closes nothing")
    func addressKept() async throws {
        let route = try await start()
        await route.engine.core.listAddresses(["127.0.0.1", "10.20.30.40"])
        await route.engine.networkPathChanged(signature: Path.cellular)
        await route.clock.pass(30)
        #expect(keptConnections(route))
        await route.stop()
    }

    @Test("Without any network the connections are closed after the grace, not before")
    func noNetwork() async throws {
        let route = try await start()
        await route.engine.core.listAddresses(["::1"])
        await route.engine.networkPathChanged(signature: Path.none)
        await route.clock.pass(2)
        #expect(keptConnections(route))
        await route.clock.pass(5)
        // The nodes of this test can be reached all the same, so there is a new connection at once.
        #expect(await eventually { route.nodes.allSatisfy { $0.connections == 2 } })
        await route.clock.pass(30)
        #expect(route.nodes.allSatisfy { $0.connections == 2 }, "a connection made without a network stays")
        await route.stop()
    }

    @Test("A failed query of the addresses closes nothing")
    func failedQuery() async throws {
        let route = try await start()
        await route.engine.core.listAddresses([])
        await route.engine.networkPathChanged(signature: Path.cellular)
        await route.clock.pass(30)
        #expect(keptConnections(route))
        await route.stop()
    }
}
