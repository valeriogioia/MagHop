// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
@testable import RNSKit
import Testing

/// A `FakeRNode` behind a TCP port of the loopback interface. Its state is confined to its queue.
private final class FakeRadioServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "RNSKitTests.FakeRadioServer")
    private var radio = FakeRNode()
    private var connection: NWConnection?
    private var unread = Data()
    private var isClosed = false

    /// Creates a server on a free port.
    init(behavior: FakeRNode.Behavior = .init()) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        radio.behavior = behavior
    }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { connection in
            self.connection = connection
            connection.start(queue: self.queue)
            self.receive(connection)
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Answers whole frames as they arrive.
    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
            self.unread.append(data ?? Data())
            if let end = self.unread.lastIndex(of: 0xC0) {
                let answer = self.radio.answer(Data(self.unread[...end]))
                self.unread = Data(self.unread[(end + 1)...])
                // In two parts, as a network may deliver it.
                for part in [answer.prefix(answer.count / 2), answer.suffix(answer.count - answer.count / 2)] where !part.isEmpty {
                    connection.send(content: Data(part), completion: .contentProcessed { _ in })
                }
            }
            if isComplete || error != nil {
                self.isClosed = true
            } else {
                self.receive(connection)
            }
        }
    }

    /// Lets the radio say something by itself.
    func say(_ bytes: Data) {
        queue.async { self.connection?.send(content: bytes, completion: .contentProcessed { _ in }) }
    }

    /// Ends the connection from the side of the radio.
    func hangUp() {
        queue.async { self.connection?.cancel() }
    }

    /// The radio, and whether the client closed the connection.
    var snapshot: (radio: FakeRNode, isClosed: Bool) {
        queue.sync { (radio, isClosed) }
    }

    /// Stops listening.
    func stop() {
        listener.cancel()
        queue.async { self.connection?.cancel() }
    }
}

@Suite("Radio over Wi-Fi")
struct RadioConnectionTests {
    private static let settings = RNodeSettings(
        frequency: 867_200_000, bandwidth: 125_000, txPower: 14, spreadingFactor: 8, codingRate: 5
    )

    /// Waits until a condition holds, at most ten seconds.
    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0 ..< 1000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("A radio gets ready over TCP, carries packets both ways, stays connected, and is turned off", .timeLimit(.minutes(1)))
    func wholeConnection() async throws {
        let server = try FakeRadioServer()
        defer { server.stop() }
        let port = try await server.start()
        let connection = RadioConnection(settings: Self.settings, transport: TCPRadioTransport(host: "127.0.0.1", port: port))
        #expect(throws: RNodeSession.SendError.notReady) { try connection.send(Data([1])) }
        var events = connection.start().makeAsyncIterator()
        guard case .session(.detected) = await events.next() else {
            Issue.record("not detected")
            return
        }
        #expect(await events.next() == .session(.ready(Self.settings)))

        let packet = Data([0xC0, 0xDB, 7])
        try connection.send(packet)
        #expect(await waitUntil { server.snapshot.radio.packets == [[UInt8](packet)] })
        server.say(FakeRNode.frame(0x23, [57]) + FakeRNode.frame(0, [1, 0xC0]))
        #expect(await events.next() == .session(.packet(Data([1, 0xC0]), .init(rssi: -100, snr: nil))))

        // The next detect request is the keepalive, about 3.5 s after the last write.
        let before = Date()
        #expect(await waitUntil { server.snapshot.radio.commands.filter { $0 == 0x08 }.count == 2 })
        #expect(Date().timeIntervalSince(before) < 6)

        connection.stop()
        #expect(await events.next() == .closed(nil))
        #expect(await waitUntil { server.snapshot.isClosed })
        #expect(!server.snapshot.radio.isOn)
        #expect(server.snapshot.radio.commands.suffix(2) == [0x06, 0x0A])
        #expect(await events.next() == nil)
    }

    @Test("A refused setting and a radio that hangs up end the connection", .timeLimit(.minutes(1)))
    func failures() async throws {
        var behavior = FakeRNode.Behavior()
        behavior.reportedPower = 20
        var server = try FakeRadioServer(behavior: behavior)
        var port = try await server.start()
        var connection = RadioConnection(settings: Self.settings, transport: TCPRadioTransport(host: "127.0.0.1", port: port))
        var events: [RadioConnection.Event] = []
        for await event in connection.start() { events.append(event) }
        #expect(events.suffix(2) == [.session(.failed(.settingsRejected([.txPower]))), .closed(nil)])
        server.stop()

        server = try FakeRadioServer()
        port = try await server.start()
        defer { server.stop() }
        connection = RadioConnection(settings: Self.settings, transport: TCPRadioTransport(host: "127.0.0.1", port: port))
        events = []
        for await event in connection.start() {
            if case .session(.ready) = event { server.hangUp() }
            events.append(event)
        }
        guard case .closed(.lost) = events.last else {
            Issue.record("expected a lost connection, got \(String(describing: events.last))")
            return
        }
        #expect(throws: RNodeSession.SendError.notReady) { try connection.send(Data([1])) }
    }

    @Test("Nobody at the port is told as unreachable", .timeLimit(.minutes(1)))
    func unreachable() async throws {
        let server = try FakeRadioServer()
        let port = try await server.start()
        server.stop()
        try await Task.sleep(for: .milliseconds(200))
        let connection = RadioConnection(settings: Self.settings, transport: TCPRadioTransport(host: "127.0.0.1", port: port))
        var events: [RadioConnection.Event] = []
        for await event in connection.start() { events.append(event) }
        #expect(events.count == 1)
        guard case .closed(.unreachable) = events.last else {
            Issue.record("expected unreachable, got \(events)")
            return
        }
    }
}
