// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
import RNSKit
import Testing
import os

/// Polls `condition` until it is true or `timeout` seconds have passed.
/// Returns the last value of the condition.
private func eventually(timeout: TimeInterval = 15, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Problems reported by the recording node of the tests.
private enum RecordingNodeError: Error {
    case noPort
    case cancelled
}

/// A TCP server on the loopback interface that accepts one client and
/// records every byte it sends. It never sends anything back.
///
/// The listener and the connection are confined to a private serial queue.
/// The recorded bytes are protected by a lock.
private final class RecordingNode: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "RNSKitTests.RecordingNode")
    private let recorded = OSAllocatedUnfairLock(initialState: Data())

    // Queue-confined state.
    private var connection: NWConnection?
    private var startContinuation: CheckedContinuation<UInt16, any Error>?

    /// Creates a node that listens on a free port of the loopback interface.
    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Every byte received from the client so far.
    var received: Data {
        recorded.withLock { $0 }
    }

    /// Starts listening and returns the port that was assigned.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.startContinuation = continuation
                self.listener.stateUpdateHandler = { state in
                    self.handle(state)
                }
                self.listener.newConnectionHandler = { connection in
                    self.accept(connection)
                }
                self.listener.start(queue: self.queue)
            }
        }
    }

    /// Stops listening and closes the connection to the client.
    func stop() {
        queue.async {
            self.listener.cancel()
            self.connection?.cancel()
        }
    }

    /// Reports the outcome of `start()`. Runs on the queue.
    private func handle(_ state: NWListener.State) {
        guard let continuation = startContinuation else { return }
        switch state {
        case .ready:
            startContinuation = nil
            if let port = listener.port?.rawValue, port != 0 {
                continuation.resume(returning: port)
            } else {
                continuation.resume(throwing: RecordingNodeError.noPort)
            }
        case .failed(let error):
            startContinuation = nil
            continuation.resume(throwing: error)
        case .cancelled:
            startContinuation = nil
            continuation.resume(throwing: RecordingNodeError.cancelled)
        default:
            break
        }
    }

    /// Takes the first client and refuses the others. Runs on the queue.
    private func accept(_ newConnection: NWConnection) {
        guard connection == nil else {
            newConnection.cancel()
            return
        }
        connection = newConnection
        newConnection.start(queue: queue)
        receive()
    }

    /// Records the next chunk from the client and schedules itself again. Runs on the queue.
    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                self.recorded.withLock { $0.append(data) }
            }
            if isComplete || error != nil { return }
            self.receive()
        }
    }
}

/// Consumes the events of an interface in the background and keeps the states.
private final class StateLog: Sendable {
    private let contents = OSAllocatedUnfairLock(initialState: (states: [TCPClientInterface.State](), finished: false))

    /// Starts consuming `stream`.
    init(_ stream: AsyncStream<TCPClientInterface.Event>) {
        Task { [contents] in
            for await event in stream {
                if case .state(let state) = event {
                    contents.withLock { $0.states.append(state) }
                }
            }
            contents.withLock { $0.finished = true }
        }
    }

    /// The states reported so far, in order.
    var states: [TCPClientInterface.State] {
        contents.withLock { $0.states }
    }

    /// True once the stream has finished.
    var isFinished: Bool {
        contents.withLock { $0.finished }
    }
}

/// A DATA packet for a SINGLE destination whose header and payload contain
/// both bytes that HDLC must escape.
private let packetWithReservedBytes: Data = {
    var packet = Data([0x00, 0x00])
    packet.append(Data([0x7E, 0x01, 0x7D, 0x02] + [UInt8](repeating: 0x33, count: 12)))
    packet.append(0x00)
    packet.append(Data([0x7D, 0x7E, 0x7E, 0x41]))
    return packet
}()

@Suite("Sending one packet through the TCP client interface")
struct TCPClientSendTests {
    @Test("Exactly the HDLC-framed packet arrives after the keepalive, and the counters follow")
    func sendsFramedPacket() async throws {
        let node = try RecordingNode()
        let port = try await node.start()
        defer { node.stop() }

        // Periodic keepalives off: only the first one is sent.
        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0)
        let log = StateLog(interface.start())
        #expect(await eventually { node.received == Data([0x7E, 0x7E]) })
        #expect(await eventually { interface.statistics.keepalivesSent == 1 })

        try await interface.send(packet: packetWithReservedBytes)

        // Escaped by hand: 7E becomes 7D 5E and 7D becomes 7D 5D.
        let expectedFrame = Data([0x7E, 0x00, 0x00, 0x7D, 0x5E, 0x01, 0x7D, 0x5D, 0x02]
            + [UInt8](repeating: 0x33, count: 12)
            + [0x00, 0x7D, 0x5D, 0x7D, 0x5E, 0x7D, 0x5E, 0x41, 0x7E])
        #expect(HDLC.frame(packetWithReservedBytes) == expectedFrame)
        #expect(await eventually { node.received.count >= 2 + expectedFrame.count })
        // Leave time for anything else the client might send.
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.received == Data([0x7E, 0x7E]) + expectedFrame)

        var deframer = HDLC.Deframer()
        #expect(deframer.feed(node.received) == [packetWithReservedBytes])

        let statistics = interface.statistics
        #expect(statistics.packetsSent == 1)
        #expect(statistics.keepalivesSent == 1)
        #expect(statistics.bytesSent == 2 + expectedFrame.count)

        interface.stop()
        #expect(await eventually { log.isFinished })
        #expect(log.states == [.connecting, .connected, .disconnected])
    }

    @Test("A built announce goes out as one frame that parses back to the same announce")
    func sendsAnnounce() async throws {
        let vector = try StampFixture.load().stampAnnounce(named: "fresh_identity_configured_value")
        let identity = try Identity(privateKey: try bytes(vector.privateKey))
        let prepared = try LXMFDeliveryAnnounce.prepare(
            identity: identity, displayName: "RNSKit test", stamp: try bytes(try #require(vector.stamp))
        )

        let node = try RecordingNode()
        let port = try await node.start()
        defer { node.stop() }
        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0)
        let log = StateLog(interface.start())
        #expect(await eventually { interface.statistics.keepalivesSent == 1 })

        try await interface.send(packet: prepared.packet)
        let framed = HDLC.frame(prepared.packet)
        #expect(await eventually { node.received.count >= 2 + framed.count })
        try await Task.sleep(for: .milliseconds(300))
        #expect(node.received == Data([0x7E, 0x7E]) + framed)

        var deframer = HDLC.Deframer()
        let frames = deframer.feed(node.received)
        #expect(frames == [prepared.packet])
        let announce = try Announce(packet: try Packet(raw: try #require(frames.first)))
        #expect(announce.isAcceptedByDefaultNode)
        #expect(announce.destinationHash == prepared.destinationHash)
        #expect(interface.statistics.packetsSent == 1)
        #expect(interface.statistics.bytesSent == 2 + framed.count)

        interface.stop()
        #expect(await eventually { log.isFinished })
    }

    @Test("Sending after stop() throws and writes nothing")
    func sendAfterStopThrows() async throws {
        let node = try RecordingNode()
        let port = try await node.start()
        defer { node.stop() }

        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0)
        let log = StateLog(interface.start())
        #expect(await eventually { interface.statistics.keepalivesSent == 1 })
        interface.stop()

        await #expect(throws: TCPClientInterface.SendError.closed) {
            try await interface.send(packet: packetWithReservedBytes)
        }
        #expect(await eventually { log.isFinished })
        // Still refused once the stream has finished.
        await #expect(throws: TCPClientInterface.SendError.closed) {
            try await interface.send(packet: packetWithReservedBytes)
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(node.received == Data([0x7E, 0x7E]))
        #expect(interface.statistics.packetsSent == 0)
        #expect(interface.statistics.bytesSent == 2)
    }

    @Test("Several packets go in one write, each in its frame; an invalid one does not hold back the others")
    func sendsSeveralPackets() async throws {
        let node = try RecordingNode()
        let port = try await node.start()
        defer { node.stop() }
        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0)
        let log = StateLog(interface.start())
        #expect(await eventually { interface.statistics.keepalivesSent == 1 })
        let large = LinkPacket.build(
            destination: Data(repeating: 9, count: 16), packetType: .data, context: LinkPacket.Context.resource,
            payload: Data(repeating: 0x7E, count: 16_000)
        )
        // Only a packet of a link may be longer than the MTU of Reticulum.
        let tooLong = packetWithReservedBytes + Data(count: LinkRequest.defaultMTU)
        let results = await interface.send(packets: [packetWithReservedBytes, Data(), large, tooLong])
        #expect(results == [nil, .invalidPacket, nil, .packetTooLarge(tooLong.count)])
        let expected = HDLC.frame(Data()) + HDLC.frame(packetWithReservedBytes) + HDLC.frame(large)
        #expect(await eventually { node.received.count >= expected.count })
        #expect(node.received == expected)
        #expect(interface.statistics.packetsSent == 2)
        interface.stop()
        #expect(await eventually { log.isFinished })
        let closed = await interface.send(packets: [packetWithReservedBytes])
        #expect(closed == [.closed])
    }

    @Test("Sending before the connection exists throws")
    func sendBeforeConnectingThrows() async throws {
        let interface = TCPClientInterface(host: "127.0.0.1", port: 9)
        await #expect(throws: TCPClientInterface.SendError.notConnected) {
            try await interface.send(packet: packetWithReservedBytes)
        }
        #expect(interface.statistics == TCPClientInterface.Statistics())
    }

    @Test("Bytes that are not a packet, or too long, are refused before anything is written")
    func invalidPacketsAreRefused() async throws {
        let interface = TCPClientInterface(host: "127.0.0.1", port: 9)
        await #expect(throws: TCPClientInterface.SendError.invalidPacket) {
            try await interface.send(packet: Data())
        }
        await #expect(throws: TCPClientInterface.SendError.invalidPacket) {
            try await interface.send(packet: Data([0x00, 0x00, 0x01]))
        }
        let tooLong = packetWithReservedBytes + Data(count: TCPClientInterface.maximumPacketLength)
        await #expect(throws: TCPClientInterface.SendError.packetTooLarge(tooLong.count)) {
            try await interface.send(packet: tooLong)
        }
        #expect(interface.statistics == TCPClientInterface.Statistics())
    }
}

@Suite("Preparing the lxmf.delivery announce that rnsannounce sends")
struct LXMFDeliveryAnnounceTests {
    @Test("An announce prepared from a strong stamp is one a default node accepts")
    func preparedAnnounceIsAccepted() throws {
        let vector = try StampFixture.load().stampAnnounce(named: "fresh_identity_configured_value")
        let identity = try Identity(privateKey: try bytes(vector.privateKey))
        let stamp = try bytes(try #require(vector.stamp))
        let emitted = Date(timeIntervalSince1970: 1_800_000_000)

        let prepared = try LXMFDeliveryAnnounce.prepare(
            identity: identity, displayName: "RNSKit test", stamp: stamp, emitted: emitted
        )
        let expectedDestination = try bytes(vector.destinationHash)
        #expect(prepared.destinationHash == expectedDestination)
        #expect(prepared.identityHash == identity.hash)
        #expect(prepared.stampValue == vector.stampValue)
        #expect(prepared.stampValue >= Stamp.defaultDestinationCost)
        #expect(prepared.packet.count <= AnnounceBuilder.maximumPacketLength)

        let packet = try Packet(raw: prepared.packet)
        #expect(packet.headerType == .header1)
        #expect(packet.hops == 0)
        #expect(packet.packetType == .announce)
        let announce = try Announce(packet: packet)
        #expect(announce == prepared.announce)
        #expect(announce.isValid)
        #expect(announce.isAcceptedByDefaultNode)
        #expect(announce.aspect == .lxmfDelivery)
        #expect(announce.displayName == "RNSKit test")
        #expect(announce.stampCostValue == nil)
        #expect(announce.emittedAt == emitted)
        #expect(announce.appDataWithoutStamp == AnnounceBuilder.lxmfDeliveryAppData(displayName: "RNSKit test"))
    }

    @Test("A weak stamp is refused locally with its value")
    func weakStampIsRefused() throws {
        let vector = try StampFixture.load().stampAnnounce(named: "weak_stamp_0")
        let identity = try Identity(privateKey: try bytes(vector.privateKey))
        let stamp = try bytes(try #require(vector.stamp))
        let value = try #require(vector.stampValue)
        #expect(value < Stamp.defaultDestinationCost)
        #expect(throws: LXMFDeliveryAnnounce.PreparationError.stampTooWeak(value: value)) {
            try LXMFDeliveryAnnounce.prepare(identity: identity, displayName: "RNSKit test", stamp: stamp)
        }
    }

    @Test("A stamp of another identity, or of the wrong length, is refused")
    func foreignStampIsRefused() throws {
        let vector = try StampFixture.load().stampAnnounce(named: "fresh_identity_configured_value")
        let stamp = try bytes(try #require(vector.stamp))
        let other = Identity()
        #expect(throws: LXMFDeliveryAnnounce.PreparationError.self) {
            try LXMFDeliveryAnnounce.prepare(identity: other, displayName: "RNSKit test", stamp: stamp)
        }
        #expect(throws: AnnounceBuilder.BuildError.invalidStamp) {
            try LXMFDeliveryAnnounce.prepare(identity: other, displayName: "RNSKit test", stamp: stamp.prefix(10))
        }
    }

    @Test("The generating path checks the stamp it found against a default node")
    func generatedAtLowValue() async throws {
        let identity = Identity()
        let value = 8.0
        do {
            let result = try await LXMFDeliveryAnnounce.generate(identity: identity, displayName: "RNSKit test", value: value)
            // Only when the search was lucky enough to reach the default cost.
            #expect(result.search.value >= Stamp.defaultDestinationCost)
            #expect(result.announce.announce.isAcceptedByDefaultNode)
        } catch LXMFDeliveryAnnounce.PreparationError.stampTooWeak(let found) {
            let found = try #require(found)
            #expect(found >= value)
            #expect(found < Stamp.defaultDestinationCost)
        }
    }
}
