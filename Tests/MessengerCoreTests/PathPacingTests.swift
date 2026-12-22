// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing
import os

/// The engine's own destination.
private let ownDestination = TestKeys.engine.destinationHash(for: .lxmfDelivery)

/// A path request for `destination` as a transport node forwards it to us.
private func pathRequest(for destination: Data, tag: Data) -> Data {
    PathRequest.packet(
        destinationHash: destination, transportID: TestKeys.nodeTransportID, tag: tag,
        stamp: Data(repeating: 0, count: Stamp.length)
    )!
}

/// The announces the node received that are path responses, with their connection.
private func pathResponses(_ node: FakeNode) -> [(connection: Int, packet: Packet)] {
    node.parsed(.announce).filter { $0.packet.context == AnnounceBuilder.pathResponseContext }
}

/// The latest pacing state the engine reported.
private func latestPacing(_ events: EventLog) -> EnginePacing? {
    events.all.compactMap { event -> EnginePacing? in
        if case .pacing(let pacing) = event { return pacing }
        return nil
    }.last
}

/// A server on a fresh fake node.
private func startServer() async throws -> (node: FakeNode, server: ServerEndpoint) {
    let node = try FakeNode()
    let port = try await node.start()
    return (node, ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port)))
}

@Suite("Path request pacing, path responses, and announce rates across launches", .serialized)
struct PathPacingTests {
    @Test("Path requests on one connection wait the connect delay, then go out spaced")
    func pathRequestsArePaced() async throws {
        var configuration = testConfiguration()
        configuration.pathRequestSpacing = 0.4
        configuration.pathRequestConnectDelay = 1
        configuration.deliveryWindow = 3600
        configuration.pathTimeout = 30
        configuration.pathRequestRetryTimes = [30, 3 * 30]
        configuration.pathRequestBackoff = 4 * 30
        configuration.pathRequestGate = 30
        let (node, server) = try await startServer()
        // When the engine connected, from its own log. A loaded machine can run either side late,
        // so the earlier of this and the node's own time counts.
        let connectedAt = OSAllocatedUnfairLock<Date?>(initialState: nil)
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
            logHandler: { line in
                guard line.hasSuffix("Connected") else { return }
                connectedAt.withLock { $0 = $0 ?? Date() }
            }
        )
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Paced", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        let destinations = (1 ... 3).map { Data(repeating: UInt8(0x60 + $0), count: 16) }
        for destination in destinations {
            await engine.send(id: UUID(), to: destination, content: "Hi", sentAt: Date(), retryUntil: nil)
        }
        // When each request arrived, as the node read it, and for which destination (the stamps
        // of path requests take a while on a busy machine: the deadline is generous). On the
        // connect the engine also asks for the preferred relay, in the same slots.
        let asked = Set(destinations + [configuration.magHopInbox])
        let pathRequests: @Sendable () -> [(time: Date, destination: Data)] = {
            node.timedPackets(.data).filter { $0.packet.destinationHash == PathRequest.controlDestinationHash }
                .map { ($0.time, Data($0.packet.data.prefix(RNSHash.truncatedLength))) }
        }
        #expect(await eventually(timeout: 60) { Set(pathRequests().map(\.destination)) == asked })
        let requests = pathRequests()
        #expect(requests.count == asked.count, "one request for each destination")
        let arrivals = requests.map(\.time)
        let connected = min(try #require(connectedAt.withLock { $0 }), try #require(node.connectionTimes.first))
        let first = try #require(arrivals.first)
        #expect(first.timeIntervalSince(connected) >= 0.9, "the first request waits the connect delay")
        // Each request has its own slot, 0.4 s after the one before, and never leaves before it.
        // (The gap between two arrivals can shrink when a loaded machine wakes the sender of an
        // earlier slot late, so the slots are checked from the connection.)
        for (index, arrival) in arrivals.enumerated() {
            #expect(arrival.timeIntervalSince(connected) >= 0.9 + 0.4 * Double(index), "request \(index + 1) waits for its slot")
        }
        await engine.stop()
        node.stop()
    }

    @Test("A path request for our destination gets one path response; repeats and others get none")
    func answersPathRequestsOnce() async throws {
        let (node, server) = try await startServer()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Answer", knownPeers: [])
        #expect(await eventually { node.parsed(.announce).count == 1 })
        #expect(pathResponses(node).isEmpty, "the periodic announce is not a path response")

        let tag = Data(repeating: 0xA1, count: 16)
        node.send(pathRequest(for: ownDestination, tag: tag))
        #expect(await eventually { pathResponses(node).count == 1 })
        let response = try #require(pathResponses(node).first)
        #expect(response.connection == 1)
        let announce = try Announce(packet: response.packet)
        #expect(announce.destinationHash == ownDestination)
        #expect(announce.isValid)

        // The same tag again (heard through another node), a new tag within the interval, and a
        // request for someone else: no answer.
        node.send(pathRequest(for: ownDestination, tag: tag))
        node.send(pathRequest(for: ownDestination, tag: Data(repeating: 0xA2, count: 16)))
        node.send(pathRequest(for: Data(repeating: 0x33, count: 16), tag: Data(repeating: 0xA3, count: 16)))
        try await Task.sleep(for: .milliseconds(600))
        #expect(pathResponses(node).count == 1)
        _ = events
        await engine.stop()
        node.stop()
    }

    @Test("A new path request after the interval gets a new answer")
    func answersAgainAfterInterval() async throws {
        var configuration = testConfiguration()
        configuration.pathResponseInterval = 0.5
        let (node, server) = try await startServer()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration)
        await engine.start(servers: [server], displayName: "Answer", knownPeers: [])
        #expect(await eventually { node.parsed(.announce).count == 1 })
        node.send(pathRequest(for: ownDestination, tag: Data(repeating: 0xB1, count: 16)))
        #expect(await eventually { pathResponses(node).count == 1 })
        try await Task.sleep(for: .milliseconds(700))
        node.send(pathRequest(for: ownDestination, tag: Data(repeating: 0xB2, count: 16)))
        #expect(await eventually { pathResponses(node).count == 2 })
        await engine.stop()
        node.stop()
    }

    @Test("Emission times never go backwards, even when the clock went back since the last launch")
    func emissionTimeIsMonotonic() async throws {
        let (node, server) = try await startServer()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let ahead = Date().addingTimeInterval(600)
        await engine.restorePacing(EnginePacing(identity: ownDestination, announces: [EnginePacing.key(for: server.endpoint): ahead]))
        await engine.start(servers: [server], displayName: "Clock", knownPeers: [])
        #expect(await eventually { node.parsed(.announce).count == 1 })
        let first = try Announce(packet: try #require(node.parsed(.announce).first?.packet))
        let firstEmitted = try #require(first.emittedAt)
        #expect(firstEmitted > ahead.addingTimeInterval(-1), "later than the saved emission time")
        node.send(pathRequest(for: ownDestination, tag: Data(repeating: 0xC1, count: 16)))
        #expect(await eventually { pathResponses(node).count == 1 })
        let response = try Announce(packet: try #require(pathResponses(node).first?.packet))
        #expect(try #require(response.emittedAt) > firstEmitted)
        await engine.stop()
        node.stop()
    }

    @Test("Announce rate records are reported with the pacing state")
    func announceRatesArePersisted() async throws {
        let (node, server) = try await startServer()
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        await engine.start(servers: [server], displayName: "Rates", knownPeers: [])
        #expect(await eventually { node.parsed(.announce).count == 1 })
        #expect(await eventually {
            latestPacing(events)?.announceRates?.record(for: ownDestination, on: InterfaceRouter.sharedAnnounceInterface) != nil
        })
        let saved = await engine.currentPacing()
        #expect(saved.announceRates?.record(for: ownDestination, on: InterfaceID(server.id.uuidString)) != nil)
        await engine.stop()
        node.stop()
    }

    @Test("Restored announce records hold the announce after a relaunch, on every server")
    func restoredRatesDeferAnnounce() async throws {
        let (firstNode, one) = try await startServer()
        let (secondNode, two) = try await startServer()
        // Six announces in the last minutes, as an earlier launch recorded them.
        var rates = AnnounceRateTable()
        for minute in (1 ... 6).reversed() {
            rates.recordAnnounce(ownDestination, on: InterfaceRouter.sharedAnnounceInterface, at: Date(timeIntervalSinceNow: -Double(minute) * 60))
        }
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
        let events = EventLog(engine.events())
        await engine.restorePacing(EnginePacing(identity: ownDestination, announceRates: rates))
        #expect(await engine.currentPacing().announceRates?.record(for: ownDestination, on: InterfaceRouter.sharedAnnounceInterface) != nil)
        await engine.start(servers: [one, two], displayName: "Rates", knownPeers: [])
        #expect(await eventually { firstNode.connections == 1 && secondNode.connections == 1 })
        try await Task.sleep(for: .milliseconds(800))
        #expect(firstNode.parsed(.announce).isEmpty, "the shared budget is spent")
        #expect(secondNode.parsed(.announce).isEmpty, "a server that never carried it shares the budget")
        await engine.stop()
        _ = events
        firstNode.stop()
        secondNode.stop()
    }

    @Test("Pacing saved before announce rates and host addresses existed still decodes")
    func decodesOlderPacing() throws {
        let json = #"{"identity":"AAAAAAAAAAAAAAAAAAAAAA==","announces":{},"relayBackoffs":[],"shortSessions":{}}"#
        let pacing = try JSONDecoder().decode(EnginePacing.self, from: Data(json.utf8))
        #expect(pacing.announceRates == nil)
        #expect(pacing.hostAddresses.isEmpty)
        var rates = AnnounceRateTable()
        rates.recordAnnounce(ownDestination, on: InterfaceRouter.sharedAnnounceInterface, at: Date(timeIntervalSince1970: 100))
        let original = EnginePacing(identity: Data(count: 16), hostAddresses: ["h": "10.0.0.1"], announceRates: rates)
        let round = try JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(original))
        #expect(round == original)
    }
}
