// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
import RNSKit
import Testing
import os

/// Regression tests for the problems found while hardening the parsers of
/// bytes received from the network. Each test holds the smallest input that
/// showed the problem.
@Suite("Hardening: regressions")
struct HardeningRegressionTests {
    /// Seconds a single parse may take before it counts as a hang.
    private static let parseTimeLimit: Duration = .seconds(1)

    /// Runs `body` and returns how long it took.
    private func timed(_ body: () throws -> Void) rethrows -> Duration {
        let clock = ContinuousClock()
        let start = clock.now
        try body()
        return clock.now - start
    }

    @Test("Nested collections that each declare the whole input as their size are refused quickly")
    func nestedHugeDeclaredCounts() throws {
        // 32 nested arrays, each declaring as many elements as there are bytes
        // left, then 1 MiB of padding. Every level used to reserve room for the
        // whole input before reading a single element.
        let padding = 1 << 20
        var bytes: [UInt8] = []
        for level in 0 ..< MsgPack.maxDepth {
            let remaining = UInt32(padding + (MsgPack.maxDepth - level - 1) * 5)
            bytes += [0xDD, UInt8(remaining >> 24), UInt8(remaining >> 16 & 0xFF), UInt8(remaining >> 8 & 0xFF), UInt8(remaining & 0xFF)]
        }
        bytes += [UInt8](repeating: 0xC1, count: padding)
        let input = Data(bytes)
        let elapsed = try timed {
            #expect(throws: MsgPack.DecodeError.self) { try MsgPack.decode(input) }
        }
        #expect(elapsed < Self.parseTimeLimit)
    }

    @Test("A string that starts with a byte order mark keeps it, as the reference does")
    func stringByteOrderMarkIsKept() throws {
        // fixstr of 4 bytes: U+FEFF then "A". umsgpack decodes it to "﻿A"
        // and packs it back to the same bytes; a decoder that drops the mark
        // changes the hash of every LXMF message that carries such a field.
        let packed = Data([0xA4, 0xEF, 0xBB, 0xBF, 0x41])
        let value = try MsgPack.decode(packed)
        #expect(value == .string("\u{FEFF}A"))
        #expect(try MsgPack.encode(value) == packed)
    }

    @Test("The hash of a stamped LXMF message whose title starts with a byte order mark covers the original bytes")
    func stampedMessageHashKeepsByteOrderMark() throws {
        // LXMessage.unpack_from_bytes re-packs the first four elements when a
        // stamp is present; the reference keeps the mark, so the hash must too.
        let destination = Data(repeating: 0x11, count: 16)
        let source = Data(repeating: 0x22, count: 16)
        let fields: [MsgPackValue] = [.double(1_800_000_000.5), .string("\u{FEFF}Title"), .binary(Data("hi".utf8)), .map([])]
        let unstamped = try MsgPack.encode(.array(fields))
        let stamped = try MsgPack.encode(.array(fields + [.binary(Data(repeating: 0x33, count: 32))]))
        let message = try LXMFMessage.unpack(destination + source + Data(count: 64) + stamped)
        #expect(message.hash == RNSHash.full(destination + source + unstamped))
        #expect(message.title == Data("\u{FEFF}Title".utf8))
    }

    @Test("Boundary inputs are refused with an error, also as slices that do not start at index zero")
    func boundaryInputsAreRefused() throws {
        let hash = Data(repeating: 0xAB, count: 16)
        for raw in [Data(), Data([0x00]), Data([0x00, 0x00]) + hash, Data([0x40, 0x00]) + hash + hash] {
            #expect(throws: Packet.ParseError.tooShort) { try Packet(raw: raw) }
            #expect(throws: Packet.ParseError.tooShort) { try Packet(raw: offsetSlice(raw)) }
        }
        #expect(throws: Packet.ParseError.ifacProtected) { try Packet(raw: Data([0x80, 0x00]) + hash + Data([0x00])) }

        // An announce with the ratchet flag whose payload stops one byte short of the signature.
        let announceRaw = Data([0x21, 0x00]) + hash + Data([0x00]) + Data(count: 64 + 10 + 10 + 32 + 63)
        #expect(throws: Announce.ParseError.tooShort) { try Announce(packet: try Packet(raw: offsetSlice(announceRaw))) }

        let token = try Token(key: Data(repeating: 0x01, count: 64))
        for length in 0 ... 80 {
            #expect(throws: Token.Error.self) { try token.decrypt(offsetSlice(Data(repeating: 0x5A, count: length))) }
        }
        let identity = Identity()
        for length in 0 ... 100 {
            #expect(IdentityEncryption.decrypt(offsetSlice(Data(repeating: 0x09, count: length)), identity: identity) == nil)
        }
        for length in [0, 31, 33, 47, 49, 63, 65] {
            #expect(PathRequest(data: offsetSlice(Data(repeating: 0xC1, count: length))) == nil)
        }
        #expect(throws: LXMFMessage.UnpackError.tooShort) { try LXMFMessage.unpack(offsetSlice(Data(count: 96))) }
        #expect(throws: LXMFMessage.UnpackError.invalidPayload) { try LXMFMessage.unpack(offsetSlice(Data(count: 96) + Data([0xC1]))) }
        #expect(throws: LXMFMessage.UnpackError.invalidPayload) { try LXMFMessage.unpack(Data(count: 96) + Data([0x93, 0x00, 0xC4, 0x00])) }

        // A dangling escape, an escape right before the closing flag, and a frame that never ends.
        var deframer = HDLC.Deframer()
        #expect(deframer.feed(Data([0x7E, 0x7D])).isEmpty)
        #expect(deframer.feed(Data([0x7E, 0x41, 0x7D, 0x7E])) == [Data([0x41])])
        #expect(deframer.feed(Data(repeating: 0x41, count: HDLC.Deframer.maxFrameLength + 10)).isEmpty)
        #expect(deframer.feed(Data([0x7E, 0x42, 0x7E])) == [Data([0x42])])
    }

    @Test("Strings that are not valid UTF-8 are refused")
    func invalidUTF8IsRefused() {
        let invalid: [[UInt8]] = [
            [0xA1, 0xFF], [0xA1, 0xC0], [0xA2, 0xC0, 0x80], [0xA3, 0xED, 0xA0, 0x80], [0xA2, 0xE2, 0x82],
            [0xA4, 0xF4, 0x90, 0x80, 0x80], [0xA1, 0x80],
        ]
        for bytes in invalid {
            #expect(throws: MsgPack.DecodeError.invalid, "\(Data(bytes).hex)") { try MsgPack.decode(Data(bytes)) }
        }
    }
}

/// A TCP server on the loopback interface that writes whatever it is given
/// to the one client that connects, and discards what the client sends.
private final class FrameSendingNode: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "RNSKitTests.FrameSendingNode")

    // Queue-confined state.
    private var connection: NWConnection?
    private var waiting: [Data] = []
    private var portContinuation: CheckedContinuation<UInt16, any Error>?

    /// Creates a node that listens on a free port of the loopback interface.
    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.portContinuation = continuation
                self.listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if let port = self.listener.port?.rawValue {
                            self.portContinuation?.resume(returning: port)
                        } else {
                            self.portContinuation?.resume(throwing: NWError.posix(.EADDRNOTAVAIL))
                        }
                        self.portContinuation = nil
                    case .failed(let error):
                        self.portContinuation?.resume(throwing: error)
                        self.portContinuation = nil
                    default:
                        break
                    }
                }
                self.listener.newConnectionHandler = { connection in
                    self.connection = connection
                    connection.start(queue: self.queue)
                    self.discardIncoming(connection)
                    for data in self.waiting {
                        connection.send(content: data, completion: .idempotent)
                    }
                    self.waiting = []
                }
                self.listener.start(queue: self.queue)
            }
        }
    }

    /// Writes `data` to the client, or keeps it until a client connects.
    func send(_ data: Data) {
        queue.async {
            if let connection = self.connection {
                connection.send(content: data, completion: .idempotent)
            } else {
                self.waiting.append(data)
            }
        }
    }

    /// Reads and drops what the client sends (its keepalives). Runs on the queue.
    private func discardIncoming(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, isComplete, error in
            guard error == nil, !isComplete else { return }
            self.discardIncoming(connection)
        }
    }

    /// Closes the connection and stops listening.
    func stop() {
        queue.async {
            self.connection?.cancel()
            self.listener.cancel()
        }
    }
}

/// Polls `condition` every 10 ms until it is true or `timeout` seconds have passed.
private func eventually(timeout: TimeInterval = 20, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@Suite("Hardening: TCP receive buffer")
struct HardeningTCPBufferTests {
    @Test("Frames waiting for a slow consumer are capped in bytes, and the cap is released as they are taken")
    func undeliveredFramesAreCappedInBytes() async throws {
        let node = try FrameSendingNode()
        let port = try await node.start()
        defer { node.stop() }

        // 768 frames of the greatest length, 16 KiB: 12 MiB, half again the byte limit but
        // fewer frames than the count limit, which used to let all of them wait in memory. (No
        // more than that: deframing is slow in a debug build on a loaded machine.)
        let frameLength = HDLC.Deframer.maxFrameLength
        let frameCount = 768
        var generator = SeededGenerator(seed: 41)
        var framed = Data()
        for _ in 0 ..< frameCount {
            framed.append(HDLC.frame(generator.data(count: frameLength)))
        }
        let total = framed.count
        node.send(framed)

        let interface = TCPClientInterface(host: "127.0.0.1", port: port)
        let stream = interface.start()
        defer { interface.stop() }
        // Nobody reads the stream until every byte has arrived. Deframing 20 MiB can take
        // over a minute in a debug build on a loaded machine, and a consumer that started early
        // would free room in the buffer and keep more frames.
        try #require(await eventually(timeout: 600) { interface.statistics.bytesReceived >= total })

        let received = OSAllocatedUnfairLock(initialState: [Data]())
        let consumer = Task {
            for await event in stream {
                if case .frame(let frame) = event {
                    received.withLock { $0.append(frame) }
                }
            }
        }
        defer { consumer.cancel() }

        // Nobody read while the frames arrived, so the buffer kept as many whole frames as fit
        // in the byte limit and dropped the rest. Wait until the consumer has taken them all:
        // a pause in its progress proves nothing on a busy machine, where it can be starved
        // for seconds, and a marker sent while the buffer is still full would be dropped.
        let expectedCount = TCPClientInterface.eventBufferByteLimit / frameLength
        #expect(await eventually(timeout: 120) { received.withLock { $0.count } >= expectedCount })
        // Anything more would have been taken right after the kept frames.
        try await Task.sleep(for: .milliseconds(300))
        let kept = received.withLock { $0 }
        let keptBytes = kept.reduce(0) { $0 + $1.count }
        #expect(kept.count == expectedCount)
        #expect(kept.count < frameCount)
        #expect(keptBytes <= TCPClientInterface.eventBufferByteLimit)

        // Once taken, the bytes no longer count: a new frame gets through.
        let marker = Data("marker frame".utf8)
        node.send(HDLC.frame(marker))
        #expect(await eventually { received.withLock { $0.last == marker } })
    }
}
