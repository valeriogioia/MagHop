// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Network
import RNSKit
import os

/// Polls `condition` until it is true or `timeout` seconds have passed.
/// Returns the last value of the condition.
///
/// The default deadline is generous on purpose: it costs nothing when the condition holds
/// soon, and a machine under heavy load (parallel test runs, other jobs) can take many
/// seconds for steps that take milliseconds when it is idle.
func eventually(timeout: TimeInterval = 60, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// A clock for the engine that stands still until the test moves it.
///
/// Pass `now` as the engine's clock: every time the engine compares (delays, pauses, how long
/// a session lasted, retry windows) then depends only on how far the test moved the clock, not
/// on how fast a loaded machine runs. The engine still sleeps in real time between checks, so
/// a wait ends at most a check interval after the test advances the clock past its end.
final class ManualClock: Sendable {
    /// The time, and how often it was read.
    private struct State {
        var time: Date
        var reads = 0
        var moveAfterRead: TimeInterval?
    }

    private let current: OSAllocatedUnfairLock<State>

    /// Creates a clock that reads `start` until it is advanced.
    init(start: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) {
        current = OSAllocatedUnfairLock(initialState: State(time: start))
    }

    /// The current time; pass it as the engine's `now`.
    func now() -> Date {
        current.withLock { state in
            state.reads += 1
            defer {
                state.time.addTimeInterval(state.moveAfterRead ?? 0)
                state.moveAfterRead = nil
            }
            return state.time
        }
    }

    /// Moves the clock forward by `seconds`.
    func advance(by seconds: TimeInterval) {
        current.withLock { $0.time = $0.time.addingTimeInterval(seconds) }
    }

    /// Moves the clock forward by `seconds` right after it is read the next time, as time goes on
    /// while the engine works.
    func advanceAfterNextRead(by seconds: TimeInterval) {
        current.withLock { $0.moveAfterRead = seconds }
    }

    /// Moves the clock by `seconds` in steps of 1 s, for a test that nothing more happens.
    func pass(_ seconds: Int) async {
        for _ in 0 ..< seconds {
            await step()
            try? await Task.sleep(for: .milliseconds(120))
        }
    }

    /// Moves the clock by `seconds` and waits until the engine read it again, so that the clock
    /// cannot run ahead of an engine on a loaded machine. Steps under 5 s are no suspension.
    ///
    /// - Parameter isStopped: Whether the engine is stopped: it reads the clock no more, and only what is
    ///   called directly can still act, so a short wait is enough.
    func step(by seconds: TimeInterval = 1, isStopped: Bool = false) async {
        let reads = current.withLock { state in
            state.time = state.time.addingTimeInterval(seconds)
            return state.reads
        }
        _ = await eventually(timeout: isStopped ? 0.1 : 5) { current.withLock { $0.reads } >= reads + 2 }
    }

    /// Moves the clock in steps of 1 s, leaving the engine time to act on each, until
    /// `condition`. Returns false when it does not hold after `seconds` of this clock.
    ///
    /// The engine stamps its link requests with the system clock, so every second this clock
    /// falls behind it puts off the timeout of the next link by as much. What a slow machine
    /// loses in that way is added to `seconds`.
    func advance(upTo seconds: TimeInterval, until condition: @Sendable () -> Bool) async -> Bool {
        let giveUp = Date().addingTimeInterval(600)
        var passed: TimeInterval = 0
        var lost = max(0, Date().timeIntervalSince(current.withLock { $0.time }))
        while passed < seconds + lost, Date() < giveUp {
            let started = Date()
            for _ in 0 ..< 12 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
            await step()
            passed += 1
            lost += max(0, Date().timeIntervalSince(started) - 1)
        }
        return await eventually(timeout: 5, condition)
    }
}

extension EngineCore {
    /// Whether no stamp is being computed.
    var isIdle: Bool {
        announceStampValue != nil && stampTask == nil && contactPaths.otherStamps == 0
    }

    /// Waits until no stamp is being computed. Returns false when that takes five minutes, which only
    /// end a test that hangs.
    func becomesIdle() async -> Bool {
        let giveUp = Date().addingTimeInterval(300)
        while !isIdle, Date() < giveUp {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return isIdle
    }

    /// Sends a path request for nobody through every connected server, and returns the packet. The
    /// packets of a connection arrive in order: once a node has this one, it has taken the connection
    /// and read all that was sent before.
    func sendLast() -> Data? {
        let tag = Data((0 ..< RNSHash.truncatedLength).map { _ in UInt8.random(in: .min ... .max) })
        guard let packet = PathRequest.packet(
            destinationHash: Data(repeating: 0, count: RNSHash.truncatedLength), transportID: transportID, tag: tag,
            stamp: Data(repeating: 0, count: Stamp.length)
        ) else { return nil }
        enqueue(packet, purpose: .link("LAST PACKET"), on: Array(connections.keys))
        return packet
    }
}

/// Decodes hexadecimal test constants.
func hex(_ text: String) -> Data {
    Data(hex: text)!
}

/// Identities with destination stamps worth at least 24, generated once with
/// a plain SHA-256 search (any stamp that a default node accepts would do).
/// Test material only: these keys protect nothing.
enum TestKeys {
    /// The identity of the engine under test.
    static let engine = try! Identity(privateKey: hex(
        "480132ca6ae138e63e12890bdfa99630d94361198ec8251cc2ee899a7b5ccf75"
            + "c024fa2a07340015c9d829f3578ec37e5c6df359802b2291d9e4fd8347386d2e"
    ))
    /// Stamp of the `lxmf.delivery` destination of `engine`.
    static let engineStamp = hex("a78067ec739e0006000000092eb7")
    /// The identity of the peer the fake node plays.
    static let peer = try! Identity(privateKey: hex(
        "b8a5e6a6dc7fb5cb4288d906b96817e66e0f3beedf2753b0929629d371c8b25f"
            + "dec06562e5cacf31baedd4cc49452c946943fdabccb97ca3f706ff3dba60b9af"
    ))
    /// Stamp of the `lxmf.delivery` destination of `peer`.
    static let peerStamp = hex("96d99f1c3d3d00050000002fd978")
    /// Transport ID of the fake node.
    static let nodeTransportID = Data(repeating: 0x5A, count: 16)
}

/// Builds announces and messages of the peer the fake node plays.
enum PeerFactory {
    /// The peer's `lxmf.delivery` destination hash.
    static var destination: Data { TestKeys.peer.destinationHash(for: .lxmfDelivery) }

    /// What a server answers to the engine's tunnel synthesis: its own, signed by its transport
    /// identity. By default the one of a reference node.
    static func serverPresentation(implementation: String = "RNS", version: String = "1.6.2") throws -> Data {
        let ext = try TunnelSynthesis.extensionPayload(
            implementation: implementation, version: version, transport: true, destinationCost: 23.5, pathRequestCost: 15.8
        )
        return try TunnelSynthesis(
            identity: Identity(), interfaceHash: TunnelSynthesis.interfaceHash(host: "server", port: 4242), extensionPayload: ext
        ).packet()
    }

    /// A fresh announce of the peer as it leaves the peer: HEADER_1, zero hops.
    static func announce(name: String = "Peer", emitted: Date = Date(), stampCost: Double? = nil) throws -> Data {
        try LXMFDeliveryAnnounce.prepare(
            identity: TestKeys.peer, displayName: name, stamp: TestKeys.peerStamp, stampCost: stampCost,
            linkCost: EngineConfiguration.lxmfDeliveryLinkCost, emitted: emitted
        ).packet
    }

    /// The same announce as a transport node rebroadcasts it: HEADER_2 with
    /// the node's transport ID, one hop.
    static func relayed(_ announce: Data) -> Data {
        var raw = Data([announce[0] | 0x40 | 0x10, 1])
        raw.append(TestKeys.nodeTransportID)
        raw.append(announce.dropFirst(2))
        return raw
    }

    /// Our own announce, built with the engine's identity.
    static func ownAnnounce() throws -> Data {
        try LXMFDeliveryAnnounce.prepare(
            identity: TestKeys.engine, displayName: "Me", stamp: TestKeys.engineStamp, linkCost: 3.25
        ).packet
    }

    /// An opportunistic message from the peer to the engine, as a node delivers it (one hop).
    static func message(_ content: String, timestamp: Double = Date().timeIntervalSince1970) throws -> (packet: Data, hash: Data) {
        let engineIdentity = TestKeys.engine
        let recipient = LXMFRecipient(
            destinationHash: engineIdentity.destinationHash(for: .lxmfDelivery),
            publicKey: engineIdentity.publicKey,
            ratchet: nil,
            stampCost: nil,
            displayName: nil,
            pathHops: 1,
            receivedFrom: engineIdentity.destinationHash(for: .lxmfDelivery)
        )
        let message = LXMFMessage(
            destinationHash: recipient.destinationHash, sourceHash: destination, timestamp: timestamp, content: content
        )
        let built = try LXMFOpportunisticDelivery.build(message: message, signer: TestKeys.peer, recipient: recipient)
        var raw = built.packet
        raw[1] = 1
        return (raw, built.packed.hash)
    }
}

/// Problems of the fake node.
enum FakeNodeError: Error {
    case noPort
    case cancelled
}

/// A TCP server on the loopback interface that plays a Reticulum node: it
/// accepts clients one after the other, records the packets each one sends,
/// and sends framed packets to the current client on request.
///
/// The listener and the connections are confined to a private serial queue.
/// Recorded data is protected by a lock.
final class FakeNode: @unchecked Sendable {
    /// One packet received from a client.
    struct Received: Sendable {
        /// Number of the client connection, from 1.
        let connection: Int
        /// The de-framed packet.
        let raw: Data
        /// When the node read the packet.
        var time = Date()
    }

    private struct Recorded {
        var packets: [Received] = []
        var connections = 0
        var connectionTimes: [Date] = []
        var endTimes: [Int: Date] = [:]
    }

    private let listener: NWListener
    /// Seconds after which every accepted client is closed, or nil to keep clients.
    private let closeDelay: OSAllocatedUnfairLock<TimeInterval?>
    private let queue = DispatchQueue(label: "MessengerCoreTests.FakeNode")
    private let recorded = OSAllocatedUnfairLock(initialState: Recorded())
    /// Whether the node reads what its clients send.
    private let reading = OSAllocatedUnfairLock(initialState: true)

    /// Whether what clients send is lost on the way, although their writes succeed.
    private let losing = OSAllocatedUnfairLock(initialState: false)

    // Queue-confined state.
    private var connection: NWConnection?
    /// The client whose packets are lost from some moment on.
    private var lostClient: NWConnection?
    /// What was sent before the first client was accepted.
    private var waiting: [Data] = []
    private var deframer = HDLC.Deframer()
    private var startContinuation: CheckedContinuation<UInt16, any Error>?

    /// Creates a node on a free port of the loopback interface, or on `port`.
    ///
    /// - Parameter closeAfter: Closes every client this many seconds after accepting it,
    ///   without sending anything, like a server that refuses the client; nil keeps clients.
    init(port: UInt16? = nil, closeAfter: TimeInterval? = nil) throws {
        closeDelay = OSAllocatedUnfairLock(initialState: closeAfter)
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let endpointPort = port.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: endpointPort)
        listener = try NWListener(using: parameters)
    }

    /// Every packet received so far, in order.
    var packets: [Received] {
        recorded.withLock { $0.packets }
    }

    /// Forgets the packets received so far.
    func forgetPackets() {
        recorded.withLock { $0.packets = [] }
    }

    /// Number of client connections accepted so far.
    var connections: Int {
        recorded.withLock { $0.connections }
    }

    /// Whether the node reads what its clients send. A connection it stops reading stays open and
    /// is never read again; a client accepted after it reads again is.
    var isReading: Bool {
        get { reading.withLock { $0 } }
        set { reading.withLock { $0 = newValue } }
    }

    /// Whether what clients send is lost on the way, as when this end is gone without a word: their
    /// connections stay open and take every write.
    var losesPackets: Bool {
        get { losing.withLock { $0 } }
        set { losing.withLock { $0 = newValue } }
    }

    /// Seconds after which new clients are closed, or nil to keep them; applies to clients
    /// accepted from now on.
    var closeAfter: TimeInterval? {
        get { closeDelay.withLock { $0 } }
        set { closeDelay.withLock { $0 = newValue } }
    }

    /// When each client connection was accepted, in order.
    var connectionTimes: [Date] {
        recorded.withLock { $0.connectionTimes }
    }

    /// When the client closed each connection (end of stream or error), by connection number.
    var endTimes: [Int: Date] {
        recorded.withLock { $0.endTimes }
    }

    /// The received packets that parse, with the time the node read each, optionally only of one type.
    func timedPackets(_ type: Packet.PacketType? = nil) -> [(time: Date, packet: Packet)] {
        packets.compactMap { received in
            guard let packet = try? Packet(raw: received.raw) else { return nil }
            if let type, packet.packetType != type { return nil }
            return (received.time, packet)
        }
    }

    /// The received packets that parse, optionally only of one type.
    func parsed(_ type: Packet.PacketType? = nil) -> [(connection: Int, packet: Packet)] {
        packets.compactMap { received in
            guard let packet = try? Packet(raw: received.raw) else { return nil }
            if let type, packet.packetType != type { return nil }
            return (received.connection, packet)
        }
    }

    /// Starts listening and returns the port.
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

    /// Stops listening and closes the current client.
    func stop() {
        queue.async {
            self.listener.cancel()
            self.connection?.cancel()
            self.connection = nil
        }
    }

    /// Closes the current client connection; the listener keeps accepting.
    func dropClient() {
        queue.async {
            self.connection?.cancel()
            self.connection = nil
        }
    }

    /// Loses all that the current client sends from now on, also what arrives after the next client
    /// came: its connection stays open and takes every write. The next clients are heard again.
    func loseClient() {
        queue.sync { lostClient = connection }
    }

    /// Sends one packet, framed, to the current client.
    func send(_ packet: Data) {
        write(HDLC.frame(packet))
    }

    /// Sends an empty frame (`7E 7E`), as RGNode does every 30 seconds.
    func sendKeepalive() {
        write(HDLC.frame(Data()))
    }

    /// Writes raw bytes to the current client. The system connects a client before the listener hands
    /// it over, so on a busy Mac the engine can be connected while the node has no client yet: what is
    /// sent before the first one goes to it once it is there.
    private func write(_ bytes: Data) {
        queue.async {
            guard self.connections > 0 else {
                self.waiting.append(bytes)
                return
            }
            self.connection?.send(content: bytes, completion: .contentProcessed { _ in })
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
                continuation.resume(throwing: FakeNodeError.noPort)
            }
        case .failed(let error):
            startContinuation = nil
            continuation.resume(throwing: error)
        case .cancelled:
            startContinuation = nil
            continuation.resume(throwing: FakeNodeError.cancelled)
        default:
            break
        }
    }

    /// Takes a new client, replacing the previous one. Runs on the queue.
    private func accept(_ newConnection: NWConnection) {
        connection?.cancel()
        connection = newConnection
        deframer = HDLC.Deframer()
        let number = recorded.withLock { recorded in
            recorded.connections += 1
            recorded.connectionTimes.append(Date())
            return recorded.connections
        }
        newConnection.start(queue: queue)
        receive(on: newConnection, number: number)
        for bytes in waiting {
            newConnection.send(content: bytes, completion: .contentProcessed { _ in })
        }
        waiting = []
        if let closeAfter = closeDelay.withLock({ $0 }) {
            queue.asyncAfter(deadline: .now() + closeAfter) {
                newConnection.cancel()
                if self.connection === newConnection {
                    self.connection = nil
                }
            }
        }
    }

    /// Records the packets of a client. Runs on the queue.
    private func receive(on client: NWConnection, number: Int) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            if isComplete || error != nil {
                self.recorded.withLock { recorded in
                    if recorded.endTimes[number] == nil { recorded.endTimes[number] = Date() }
                }
            }
            guard client === self.connection else { return }
            if let data, !data.isEmpty, !self.losesPackets, client !== self.lostClient {
                let frames = self.deframer.feed(data).filter { !$0.isEmpty }
                self.recorded.withLock { recorded in
                    recorded.packets += frames.map { Received(connection: number, raw: $0) }
                }
            }
            if isComplete || error != nil { return }
            guard self.isReading else { return }
            self.receive(on: client, number: number)
        }
    }
}

/// Collects the events of an engine in the background.
final class EventLog: Sendable {
    private let contents = OSAllocatedUnfairLock(initialState: [MessengerEvent]())

    /// Starts consuming the engine's stream.
    init(_ stream: AsyncStream<MessengerEvent>) {
        Task { [contents] in
            for await event in stream {
                contents.withLock { $0.append(event) }
            }
        }
    }

    /// Every event so far, in order.
    var all: [MessengerEvent] {
        contents.withLock { $0 }
    }

    /// The connection states so far, in order.
    var connection: [ConnectionStatus] {
        all.compactMap { if case .connection(let status) = $0 { return status } else { return nil } }
    }

    /// The peers reported so far, in order.
    var peers: [PeerAnnouncement] {
        all.compactMap { if case .peer(let peer) = $0 { return peer } else { return nil } }
    }

    /// The messages received so far, in order.
    var received: [InboundMessage] {
        all.compactMap { if case .received(let message) = $0 { return message } else { return nil } }
    }

    /// The states reported for one outbound message, in order.
    func outbound(_ id: UUID) -> [OutboundStatus] {
        all.compactMap {
            if case .outbound(let eventID, let status) = $0, eventID == id { return status } else { return nil }
        }
    }

    /// The number of `.connected` states so far.
    var connectedCount: Int {
        connection.filter { $0 == .connected }.count
    }
}

/// Timings short enough for tests.
func testConfiguration() -> EngineConfiguration {
    var configuration = EngineConfiguration()
    configuration.announceDelay = 0.1
    // No extra copies on a route without an answer, as the tests that count the copies expect; they
    // have their own tests (`RepeatedTextsTests`).
    configuration.extraCopyTimes = []
    // Every connect announces at once, as the tests of single connections expect; the gap
    // after a recent announce has its own tests.
    configuration.reconnectAnnounceGap = 0
    // The path response at each connect is an announce packet too: the tests that count the
    // announces go without it, and it has its own tests (`LostRouteTests`).
    configuration.presentsPathOnConnect = false
    configuration.proofTimeout = 0.6
    // Every direct attempt comes before a relay, as the tests of the relay stage expect; the wait
    // for the recipient has its own tests.
    configuration.relayDelay = 3600
    configuration.pathTimeout = 1.5
    configuration.pathRequestRetryTimes = [1.5, 3 * 1.5]
    configuration.pathRequestBackoff = 4 * 1.5
    configuration.pathRequestGate = 1.5
    configuration.reconnectInitialDelay = 0.2
    configuration.reconnectMaximumDelay = 1
    configuration.tickInterval = 0.05
    configuration.silenceTimeout = 0
    // Connections close at once and short sessions do not pause a server, as the tests of
    // reconnects expect; both have their own tests.
    configuration.minimumSessionDuration = 0
    // The fake nodes of the reconnect tests close connections at once without a byte, which
    // is also the sign of a hub block; the block detection has its own tests.
    configuration.hubBlockSignatureThreshold = 0
    configuration.monitorsNetworkPath = false
    configuration.pathRequestSpacing = 0
    configuration.pathRequestConnectDelay = 0
    // Without a retry window a message fails at its first failure, as the tests of single
    // attempts expect; the retry window has its own tests.
    configuration.deliveryWindow = 0
    // Deposits are stamped at the low cost of the fake nodes; the minimum has its own test.
    configuration.minimumRelayStampCost = 0
    return configuration
}

/// The packet hash and kind of the DATA packets the engine sent to the peer.
func messagesToPeer(_ node: FakeNode) -> [Packet] {
    node.parsed(.data).map(\.packet).filter { $0.destinationHash == PeerFactory.destination }
}

/// Whether a status is `.delivered`.
func isDelivered(_ status: OutboundStatus) -> Bool {
    if case .delivered = status { return true }
    return false
}

/// Whether a status is `.failed`.
func isFailed(_ status: OutboundStatus) -> Bool {
    if case .failed = status { return true }
    return false
}

/// Whether a status is `.sent`.
func isSent(_ status: OutboundStatus) -> Bool {
    if case .sent = status { return true }
    return false
}
