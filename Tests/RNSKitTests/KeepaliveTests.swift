// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
import RNSKit
import Testing
import os

/// The empty HDLC frame that nodes and the client use as a keepalive.
private let emptyFrame = Data([0x7E, 0x7E])

/// Polls `condition` until it is true or `timeout` seconds have passed.
/// Returns the last value of the condition.
private func waitUntil(timeout: TimeInterval = 30, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Problems reported by the loopback node of the tests.
private enum LoopbackError: Error {
    case noPort
    case cancelled
}

/// A TCP server on the loopback interface that stands in for a node.
///
/// It accepts one client and records every byte the client sends. Like
/// RGNode, it can stay silent until the client has sent a first byte and
/// reply only when that byte is the HDLC flag.
///
/// The listener and the connection are confined to a private serial queue.
/// The recorded values are protected by a lock.
private final class LoopbackNode: @unchecked Sendable {
    private let listener: NWListener
    private let replyAfterFirstByte: Data
    private let queue = DispatchQueue(label: "RNSKitTests.LoopbackNode")
    private let lock = NSLock()

    // Queue-confined state.
    private var connection: NWConnection?
    private var startContinuation: CheckedContinuation<UInt16, any Error>?

    // Lock-protected state.
    private var recordedBytes = Data()
    private var recordedArrivals: [(offset: Int, time: Date)] = []
    private var recordedClientClosed = false

    /// Creates a node that listens on a free port of the loopback interface.
    /// When the first byte from the client is the HDLC flag, the node answers
    /// with `replyAfterFirstByte`. Before that it sends nothing.
    init(replyAfterFirstByte: Data = Data()) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        self.replyAfterFirstByte = replyAfterFirstByte
    }

    /// Every byte received from the client so far.
    var received: Data {
        lock.withLock { recordedBytes }
    }

    /// When the byte at `offset` of the received stream arrived, or nil when
    /// it has not arrived yet.
    func arrival(ofByteAt offset: Int) -> Date? {
        lock.withLock {
            recordedArrivals.last { $0.offset <= offset && offset < recordedBytes.count }?.time
        }
    }

    /// True once the client has closed its side of the connection or the connection has failed.
    var clientClosed: Bool {
        lock.withLock { recordedClientClosed }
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

    /// Sends bytes to the connected client.
    func send(_ data: Data) {
        queue.async {
            self.connection?.send(content: data, completion: .contentProcessed { _ in })
        }
    }

    /// Closes the connection to the client and keeps listening.
    func closeConnection() {
        queue.async {
            self.connection?.cancel()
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
                continuation.resume(throwing: LoopbackError.noPort)
            }
        case .failed(let error):
            startContinuation = nil
            continuation.resume(throwing: error)
        case .cancelled:
            startContinuation = nil
            continuation.resume(throwing: LoopbackError.cancelled)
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
                let isFirstChunk = self.lock.withLock {
                    let wasEmpty = self.recordedBytes.isEmpty
                    self.recordedArrivals.append((offset: self.recordedBytes.count, time: Date()))
                    self.recordedBytes.append(data)
                    return wasEmpty
                }
                if isFirstChunk, data.first == 0x7E, !self.replyAfterFirstByte.isEmpty {
                    self.connection?.send(content: self.replyAfterFirstByte, completion: .contentProcessed { _ in })
                }
            }
            if isComplete || error != nil {
                self.lock.withLock { self.recordedClientClosed = true }
                return
            }
            self.receive()
        }
    }
}

/// Consumes the events of an interface in the background and keeps them for inspection.
private final class EventLog: Sendable {
    private struct Contents: Sendable {
        var states: [TCPClientInterface.State] = []
        var frames: [Data] = []
        var finished = false
    }

    private let contents = OSAllocatedUnfairLock(initialState: Contents())

    /// Starts consuming `stream`.
    init(_ stream: AsyncStream<TCPClientInterface.Event>) {
        Task { [contents] in
            for await event in stream {
                contents.withLock { contents in
                    switch event {
                    case .state(let state): contents.states.append(state)
                    case .frame(let frame): contents.frames.append(frame)
                    }
                }
            }
            contents.withLock { $0.finished = true }
        }
    }

    /// The states reported so far, in order.
    var states: [TCPClientInterface.State] {
        contents.withLock { $0.states }
    }

    /// The frames delivered so far, in order.
    var frames: [Data] {
        contents.withLock { $0.frames }
    }

    /// True once the stream has finished.
    var isFinished: Bool {
        contents.withLock { $0.finished }
    }
}

@Suite("Keepalive counting in the deframer")
struct DeframerKeepaliveTests {
    @Test("An empty frame is counted and never returned")
    func emptyFrameIsCounted() throws {
        var deframer = HDLC.Deframer()
        #expect(deframer.emptyFrameCount == 0)
        #expect(deframer.feed(emptyFrame).isEmpty)
        #expect(deframer.emptyFrameCount == 1)
        #expect(deframer.feed(HDLC.frame(Data())).isEmpty)
        #expect(deframer.emptyFrameCount == 2)
    }

    @Test("Each keepalive counts once, however the stream is split")
    func keepalivesAcrossChunks() throws {
        var deframer = HDLC.Deframer()
        for expected in 1 ... 50 {
            #expect(deframer.feed(Data([0x7E])).isEmpty)
            #expect(deframer.emptyFrameCount == expected - 1)
            #expect(deframer.feed(Data()).isEmpty)
            #expect(deframer.feed(Data([0x7E])).isEmpty)
            #expect(deframer.emptyFrameCount == expected)
        }
        var whole = HDLC.Deframer()
        #expect(whole.feed(Data(repeating: 0x7E, count: 100)).isEmpty)
        #expect(whole.emptyFrameCount == 50)
    }

    @Test("Frames sent back to back are not counted as keepalives")
    func backToBackFramesAreNotKeepalives() throws {
        let first = Data("first".utf8)
        let second = Data("second".utf8)

        var separate = HDLC.Deframer()
        #expect(separate.feed(HDLC.frame(first) + HDLC.frame(second)) == [first, second])
        #expect(separate.emptyFrameCount == 0)

        // The closing flag of the first frame is also the opening flag of the second.
        var shared = HDLC.Deframer()
        #expect(shared.feed(HDLC.frame(first) + HDLC.frame(second).dropFirst()) == [first, second])
        #expect(shared.emptyFrameCount == 0)

        var chunked = HDLC.Deframer()
        #expect(chunked.feed(HDLC.frame(first)) == [first])
        #expect(chunked.feed(HDLC.frame(second)) == [second])
        #expect(chunked.emptyFrameCount == 0)
    }

    @Test("Keepalives between packets are counted and the packets are still delivered")
    func keepalivesBetweenFrames() throws {
        let first = Data("first".utf8)
        let second = Data("second".utf8)
        let stream = emptyFrame + HDLC.frame(first) + emptyFrame + emptyFrame + HDLC.frame(second) + emptyFrame

        var deframer = HDLC.Deframer()
        #expect(deframer.feed(stream) == [first, second])
        #expect(deframer.emptyFrameCount == 4)

        var byteByByte = HDLC.Deframer()
        var frames: [Data] = []
        for byte in stream {
            frames.append(contentsOf: byteByByte.feed(Data([byte])))
        }
        #expect(frames == [first, second])
        #expect(byteByByte.emptyFrameCount == 4)
    }

    @Test("The empty reference frame is counted once in the reference stream")
    func referenceStreamKeepalives() throws {
        let vectors = try Vectors.load()
        let emptyVectors = try vectors.hdlc.filter { try bytes($0.payload).isEmpty }.count
        #expect(emptyVectors >= 1)
        let payloads = try vectors.hdlc.map { try bytes($0.payload) }.filter { !$0.isEmpty }
        let stream = try vectors.hdlc.reduce(into: Data()) { $0.append(try bytes($1.framed)) }

        var deframer = HDLC.Deframer()
        #expect(deframer.feed(stream) == payloads)
        #expect(deframer.emptyFrameCount == emptyVectors)

        for seed in 0 ..< 50 {
            var generator = SeededGenerator(seed: UInt64(seed))
            var split = HDLC.Deframer()
            var frames: [Data] = []
            var offset = 0
            while offset < stream.count {
                let length = min(Int.random(in: 1 ... 9, using: &generator), stream.count - offset)
                frames.append(contentsOf: split.feed(stream[offset ..< offset + length]))
                offset += length
            }
            #expect(frames == payloads, "seed \(seed)")
            #expect(split.emptyFrameCount == emptyVectors, "seed \(seed)")
        }
    }

    @Test("Noise and broken frames are not counted as keepalives")
    func noiseIsNotAKeepalive() throws {
        // Bytes before the first flag, then a single flag.
        var noise = HDLC.Deframer()
        #expect(noise.feed(Data("line noise".utf8) + Data([0x7E])).isEmpty)
        #expect(noise.emptyFrameCount == 0)

        // A frame that holds only a dangling escape byte is broken, not empty.
        var escape = HDLC.Deframer()
        #expect(escape.feed(Data([0x7E, 0x7D, 0x7E])).isEmpty)
        #expect(escape.emptyFrameCount == 0)

        // A frame that is dropped for its size is not an empty frame.
        var oversized = HDLC.Deframer()
        let body = Data(repeating: 0x41, count: HDLC.Deframer.maxFrameLength + 1)
        #expect(oversized.feed(Data([0x7E]) + body + Data([0x7E])).isEmpty)
        #expect(oversized.emptyFrameCount == 0)
        #expect(oversized.feed(Data([0x7E])).isEmpty)
        #expect(oversized.emptyFrameCount == 1)
    }
}

@Suite("Keepalives of the TCP client interface")
struct TCPClientKeepaliveTests {
    @Test("The client sends exactly one empty frame after connecting")
    func sendsOneEmptyFrameAfterConnecting() async throws {
        let node = try LoopbackNode()
        let port = try await node.start()
        defer { node.stop() }

        // The existing two-argument initializer: keepalive every 30 seconds.
        let interface = TCPClientInterface(host: "127.0.0.1", port: port)
        #expect(interface.statistics == TCPClientInterface.Statistics())
        let started = Date()
        let log = EventLog(interface.start())

        #expect(await waitUntil { node.received.count >= 2 })
        #expect(await waitUntil { interface.statistics.keepalivesSent >= 1 })
        // Leave time for anything else the client might send.
        try await Task.sleep(for: .milliseconds(600))
        // Exactly one frame within the first interval. A machine so loaded that the test got
        // here only after 30 s may have seen the next periodic frame: still only empty frames.
        let withinFirstInterval = Date().timeIntervalSince(started) < 29
        let statistics = interface.statistics
        if withinFirstInterval {
            #expect(node.received == emptyFrame)
            #expect(statistics.keepalivesSent == 1)
        } else {
            #expect(node.received == Data(repeating: 0x7E, count: node.received.count))
            #expect(statistics.keepalivesSent >= 1)
        }
        #expect(statistics.bytesSent == 2 * statistics.keepalivesSent)
        #expect(statistics.lastKeepaliveSentAt != nil)
        #expect(statistics.bytesReceived == 0)
        #expect(statistics.keepalivesReceived == 0)
        #expect(statistics.firstByteReceivedAt == nil)
        #expect(statistics.lastByteReceivedAt == nil)
        #expect(statistics.lastKeepaliveReceivedAt == nil)

        interface.stop()
        #expect(await waitUntil { log.isFinished })
        #expect(await waitUntil { node.clientClosed })
        #expect(log.states == [.connecting, .connected, .disconnected])
        #expect(log.frames.isEmpty)
        if withinFirstInterval {
            #expect(node.received == emptyFrame)
        }
    }

    @Test("The client repeats the empty frame at the keepalive interval and sends nothing else")
    func repeatsKeepalive() async throws {
        let interval: TimeInterval = 0.2
        let node = try LoopbackNode()
        let port = try await node.start()
        defer { node.stop() }

        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: interval)
        let started = Date()
        let log = EventLog(interface.start())

        // The first frame and four periodic ones.
        #expect(await waitUntil { node.received.count >= 10 })
        let first = try #require(node.arrival(ofByteAt: 0))
        let fifth = try #require(node.arrival(ofByteAt: 8))
        // Four intervals are 0.8 seconds. The bound is loose for a busy machine.
        #expect(fifth.timeIntervalSince(first) >= 0.5)

        // The counters can be read from any thread while the timer runs.
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 8 {
                group.addTask {
                    for _ in 0 ..< 500 {
                        let snapshot = interface.statistics
                        #expect(snapshot.bytesSent == 2 * snapshot.keepalivesSent)
                    }
                }
            }
        }

        interface.stop()
        #expect(await waitUntil { log.isFinished })
        #expect(await waitUntil { node.clientClosed })
        let elapsed = Date().timeIntervalSince(started)

        let statistics = interface.statistics
        let received = node.received
        #expect(statistics.keepalivesSent >= 5)
        #expect(statistics.bytesSent == 2 * statistics.keepalivesSent)
        // Not faster than the interval allows.
        #expect(statistics.keepalivesSent <= Int(elapsed / interval) + 2)
        // Nothing but empty frames reached the node, as many as were sent. A
        // frame written at the very moment of stop() may be delivered without
        // being counted, so one more is tolerated.
        #expect(received == Data(repeating: 0x7E, count: received.count))
        #expect(received.count == statistics.bytesSent || received.count == statistics.bytesSent + 2)
        #expect(log.states == [.connecting, .connected, .disconnected])

        // stop() also stops the timer.
        try await Task.sleep(for: .milliseconds(700))
        #expect(interface.statistics == statistics)
        #expect(node.received == received)
    }

    @Test("A node that stays silent until the first flag is heard, and its keepalives are counted")
    func countsReceivedKeepalives() async throws {
        let payload = Data("not a real packet, only a frame".utf8)
        // What RGNode does once it has detected the framing: keepalives and traffic.
        let reply = emptyFrame + emptyFrame + emptyFrame + HDLC.frame(payload) + emptyFrame
        let node = try LoopbackNode(replyAfterFirstByte: reply)
        let port = try await node.start()
        defer { node.stop() }

        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 60)
        let before = Date()
        let log = EventLog(interface.start())

        #expect(await waitUntil { interface.statistics.bytesReceived >= reply.count })
        #expect(await waitUntil { log.frames.count >= 1 })
        var statistics = interface.statistics
        #expect(statistics.bytesReceived == reply.count)
        #expect(statistics.keepalivesReceived == 4)
        #expect(log.frames == [payload])
        let firstByte = try #require(statistics.firstByteReceivedAt)
        let lastByte = try #require(statistics.lastByteReceivedAt)
        let lastKeepalive = try #require(statistics.lastKeepaliveReceivedAt)
        #expect(firstByte >= before)
        #expect(lastByte >= firstByte)
        #expect(lastKeepalive >= firstByte)
        // The node answered because the first thing it received was the empty frame.
        #expect(node.received == emptyFrame)

        // A later keepalive from the node, split in two chunks.
        node.send(Data([0x7E]))
        #expect(await waitUntil { interface.statistics.bytesReceived == reply.count + 1 })
        #expect(interface.statistics.keepalivesReceived == 4)
        node.send(Data([0x7E]))
        #expect(await waitUntil { interface.statistics.keepalivesReceived == 5 })
        statistics = interface.statistics
        #expect(statistics.bytesReceived == reply.count + 2)
        let newestKeepalive = try #require(statistics.lastKeepaliveReceivedAt)
        #expect(newestKeepalive >= lastKeepalive)
        #expect(statistics.firstByteReceivedAt == firstByte)

        // Keepalives are never delivered as frames, and receiving does not make the client send.
        #expect(log.frames == [payload])
        #expect(statistics.keepalivesSent == 1)
        #expect(node.received == emptyFrame)

        interface.stop()
        #expect(await waitUntil { log.isFinished })
    }

    @Test("The keepalive timer stops when the node closes the connection")
    func stopsWhenNodeCloses() async throws {
        let node = try LoopbackNode()
        let port = try await node.start()
        defer { node.stop() }

        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0.1)
        let log = EventLog(interface.start())
        #expect(await waitUntil { node.received.count >= 4 })

        node.closeConnection()
        #expect(await waitUntil { log.isFinished })
        let states = log.states
        #expect(states.prefix(2) == [.connecting, .connected])
        #expect(states.count == 3)
        // A keepalive can race with the close, so a reset is accepted as well.
        switch states.last {
        case .disconnected, .failed:
            break
        default:
            Issue.record("unexpected final state \(String(describing: states.last))")
        }

        let statistics = interface.statistics
        try await Task.sleep(for: .milliseconds(500))
        #expect(interface.statistics == statistics)
        #expect(node.received == Data(repeating: 0x7E, count: node.received.count))
    }

    @Test("Nothing is sent or counted when the connection fails")
    func nothingSentWhenConnectionFails() async throws {
        // Take a free port, then close the listener so that nothing answers on it.
        let node = try LoopbackNode()
        let port = try await node.start()
        node.stop()
        try await Task.sleep(for: .milliseconds(200))

        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0.05)
        let log = EventLog(interface.start())
        #expect(await waitUntil { log.isFinished })
        guard case .failed = log.states.last else {
            Issue.record("expected a failed state, got \(log.states)")
            return
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(interface.statistics == TCPClientInterface.Statistics())
        #expect(node.received.isEmpty)
    }

    @Test("A keepalive interval that is not positive keeps only the first empty frame")
    func periodicKeepalivesCanBeTurnedOff() async throws {
        let node = try LoopbackNode()
        let port = try await node.start()
        defer { node.stop() }

        let interface = TCPClientInterface(host: "127.0.0.1", port: port, keepaliveInterval: 0)
        let log = EventLog(interface.start())
        #expect(await waitUntil { interface.statistics.keepalivesSent >= 1 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(interface.statistics.keepalivesSent == 1)
        #expect(node.received == emptyFrame)

        interface.stop()
        #expect(await waitUntil { log.isFinished })
    }
}
