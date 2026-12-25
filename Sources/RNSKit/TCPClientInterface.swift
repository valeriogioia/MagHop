// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network
import os

/// TCP client for a Reticulum node (the peer of the reference
/// `TCPServerInterface`).
///
/// The interface connects, removes the HDLC framing from the bytes it
/// receives, and delivers one event per packet.
///
/// On its own it never sends a Reticulum packet. The only bytes it writes by
/// itself are empty HDLC frames (`7E 7E`): one as soon as the connection is
/// ready, then one every `keepaliveInterval` seconds. A Reticulum packet is
/// written only when a caller passes one to `send(packet:)`, which is the only
/// way to send one. The app does not call it yet. Empty frames are
/// needed because some nodes (RGNode) detect the framing of a TCP client from
/// the first byte it sends, send it nothing until then, and drop a client
/// that stays silent for too long. An empty frame carries no packet: the
/// reference implementation and RGNode both discard it before it reaches the
/// transport layer.
///
/// All mutable state is confined to a private serial queue, which is also the
/// queue that Network.framework calls back on. The `statistics` counters are
/// the exception: they are protected by a lock and can be read from any thread.
public final class TCPClientInterface: @unchecked Sendable {
    public enum State: Sendable, Equatable {
        /// The connection attempt is in progress.
        case connecting
        /// The TCP connection is established and packets can arrive.
        case connected
        /// The connection could not be established or was lost. Carries a readable reason.
        case failed(String)
        /// The connection was closed by `stop()` or by the node.
        case disconnected
    }

    public enum Event: Sendable {
        /// The connection state changed.
        case state(State)
        /// One de-framed packet.
        case frame(Data)
    }

    /// Counters of the traffic on the connection. A snapshot: read
    /// `statistics` again to get newer values.
    public struct Statistics: Sendable, Equatable {
        /// Bytes received from the node, framing included.
        public var bytesReceived = 0
        /// Bytes written to the node, framing included: the empty keepalive
        /// frames plus the framed packets written by `send(packet:)`.
        public var bytesSent = 0
        /// Reticulum packets written by `send(packet:)`. Keepalives are not counted here.
        public var packetsSent = 0
        /// Empty frames (`7E 7E`) received from the node.
        public var keepalivesReceived = 0
        /// Empty frames (`7E 7E`) written to the node.
        public var keepalivesSent = 0
        /// When the first bytes arrived, or nil when nothing has been received.
        public var firstByteReceivedAt: Date?
        /// When the most recent bytes arrived, or nil when nothing has been received.
        public var lastByteReceivedAt: Date?
        /// When the most recent empty frame arrived, or nil when none has been received.
        public var lastKeepaliveReceivedAt: Date?
        /// When the most recent empty frame was written, or nil when none has been sent.
        public var lastKeepaliveSentAt: Date?

        /// Creates counters that are all zero.
        public init() {}
    }

    /// Why `send(packet:)` did not write a packet.
    public enum SendError: Error, Sendable, Equatable {
        /// The bytes are not a Reticulum packet: they are empty or too short to parse.
        case invalidPacket
        /// The packet is longer than `maximumPacketLength`, or than the Reticulum MTU when it
        /// does not belong to a link. Carries its length.
        case packetTooLarge(Int)
        /// The connection is not established yet.
        case notConnected
        /// The connection has ended, by `stop()`, by the node, or by an error.
        case closed
        /// The connection failed while the packet was being written. The node
        /// may or may not have received it. Carries a readable reason.
        case failed(String)
    }

    /// Seconds to wait for the connection to be established.
    public static let connectTimeout: TimeInterval = 10
    /// The reason of `State.failed` when the system refuses the connection because the app has no
    /// local network access, as Network.framework itself reports it.
    public static let localNetworkDeniedReason = "Host unreachable: local network access is off"
    /// Default number of seconds between two keepalive frames. RGNode sends
    /// its own keepalive at the same pace and drops a client that sends
    /// nothing for 10 minutes.
    public static let defaultKeepaliveInterval: TimeInterval = 30
    /// Shortest and longest accepted time between two keepalive frames, in seconds.
    public static let keepaliveIntervalRange: ClosedRange<TimeInterval> = 0.01 ... 86400
    /// Longest packet of a link that `send(packet:)` accepts, in bytes, before framing: the
    /// largest link MTU MagHop agrees to. Any other packet is at most `LinkRequest.defaultMTU`
    /// bytes long, the MTU of Reticulum.
    public static let maximumPacketLength = LinkRequest.maximumMTU
    /// Maximum number of undelivered events. When the consumer falls this far
    /// behind, new events are dropped. Reticulum tolerates a dropped frame like
    /// packet loss, and the stream still finishes when the connection ends.
    public static let eventBufferLimit = 4096
    /// Most bytes of received frames waiting for the consumer. A frame that
    /// would go past it is dropped, as when `eventBufferLimit` is reached, so a
    /// node that sends large frames to a slow consumer cannot make the buffer
    /// grow to `eventBufferLimit` frames of `HDLC.Deframer.maxFrameLength` bytes.
    /// Always at least `HDLC.Deframer.maxFrameLength`, so a frame of any accepted size fits.
    public static let eventBufferByteLimit = max(8 << 20, HDLC.Deframer.maxFrameLength)

    /// The only bytes the interface writes by itself: an empty HDLC frame, `7E 7E`.
    private static let keepaliveFrame = HDLC.frame(Data())

    private let host: String
    private let port: UInt16
    private let keepaliveInterval: TimeInterval
    private let queue = DispatchQueue(label: "RNSKit.TCPClientInterface")
    private let counters = OSAllocatedUnfairLock(initialState: Statistics())
    /// Bytes of the frames yielded to the event stream and not taken by the consumer yet.
    private let pendingFrameBytes = OSAllocatedUnfairLock(initialState: 0)

    // Queue-confined state.
    private var connection: NWConnection?
    private var continuation: AsyncStream<Event>.Continuation?
    private var deframer = HDLC.Deframer()
    private var keepaliveTimer: DispatchSourceTimer?
    private var keepaliveInFlight = false
    private var started = false
    private var connected = false
    private var finished = false
    /// When the connection became ready.
    private var readyAt: DispatchTime?
    /// Whether `stop()` was called while connecting: the socket, once ready, lingers for
    /// `minimumSessionDuration` before it closes.
    private var lingerWhenReady = false
    /// The address of the node the connection reached, set once it is ready.
    private var connectedAddress: String?
    /// The address of this device that the connection uses, set once it is ready.
    private var ownAddress: String?

    /// Shortest time, in seconds, a connection stays open after it became ready when `stop()`
    /// closes it. A Python `BackboneInterface` (what public hubs run) counts every session
    /// shorter than 20 s as a "fast flap" of the client's IP address and refuses the address
    /// for 12 hours after the sixth (`fast_flapping_threshold`, `fast_flapping_grace`,
    /// `fast_flapping_block_time`). With a value above 20, `stop()` on a younger connection
    /// ends the event stream at once, as usual, but keeps the socket open, still sending
    /// keepalives and discarding what arrives, until the connection is that old. Zero closes
    /// at once. A connection the node closes, or that fails, ends at once either way.
    public let minimumSessionDuration: TimeInterval

    /// Creates an interface for the node at `host` and `port`. Nothing happens until `start()`.
    ///
    /// `keepaliveInterval` is the number of seconds between two empty HDLC
    /// frames sent to the node. The first one is always sent as soon as the
    /// connection is ready. A value that is not finite or not greater than
    /// zero turns off the periodic frames and keeps only the first one. Other
    /// values are clamped to `keepaliveIntervalRange`.
    ///
    /// `minimumSessionDuration` is the shortest life of a connection that `stop()` closes (see
    /// the property); zero, the default, closes at once.
    public init(
        host: String,
        port: UInt16,
        keepaliveInterval: TimeInterval = TCPClientInterface.defaultKeepaliveInterval,
        minimumSessionDuration: TimeInterval = 0
    ) {
        self.host = host
        self.port = port
        self.keepaliveInterval = keepaliveInterval
        self.minimumSessionDuration = minimumSessionDuration.isFinite ? max(0, min(minimumSessionDuration, 3600)) : 0
    }

    /// A snapshot of the traffic counters. Safe to read from any thread, at
    /// any time, including after the connection has ended.
    public var statistics: Statistics {
        counters.withLock { $0 }
    }

    /// Starts connecting and returns the stream of events.
    ///
    /// Once connected, the interface sends empty HDLC frames as keepalives
    /// (see the type description), and nothing else unless `send(packet:)` is called.
    ///
    /// Call once. The stream finishes after a `.failed` or `.disconnected`
    /// state. The connection stays open until then, so either call `stop()`
    /// or cancel the task that consumes the stream.
    public func start() -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream<Event>.makeStream(
            bufferingPolicy: .bufferingOldest(Self.eventBufferLimit)
        )
        continuation.onTermination = { [weak self] _ in
            self?.stop()
        }
        queue.async {
            self.begin(continuation)
        }
        // The consumer reads through this outer stream, which counts the bytes
        // of the frames it takes, so that `eventBufferByteLimit` can be enforced.
        let source = EventSource(stream.makeAsyncIterator())
        let pending = pendingFrameBytes
        return AsyncStream(unfolding: {
            let event = await source.next()
            if case .frame(let frame) = event {
                pending.withLock { $0 -= frame.count }
            }
            return event
        }, onCancel: { [weak self] in
            self?.stop()
        })
    }

    /// Owns the iterator of the inner event stream for the stream that
    /// `start()` returns. Only that stream's single consumer calls `next()`,
    /// one call at a time.
    private final class EventSource: @unchecked Sendable {
        private var iterator: AsyncStream<Event>.Iterator

        /// Wraps the iterator of the inner stream.
        init(_ iterator: AsyncStream<Event>.Iterator) {
            self.iterator = iterator
        }

        /// The next event, or nil when the inner stream has finished.
        func next() async -> Event? {
            await iterator.next()
        }
    }

    /// Hands one frame to the consumer, unless the frames it has not taken yet
    /// already hold `eventBufferByteLimit` bytes. Runs on the queue.
    private func deliver(_ frame: Data) {
        guard let continuation else { return }
        let admitted = pendingFrameBytes.withLock { pending -> Bool in
            guard pending + frame.count <= Self.eventBufferByteLimit else { return false }
            pending += frame.count
            return true
        }
        guard admitted else { return }
        if case .enqueued = continuation.yield(.frame(frame)) { return }
        // Dropped by the count limit, or the stream has ended: nobody will take it.
        pendingFrameBytes.withLock { $0 -= frame.count }
    }

    /// Closes the connection and stops the keepalive timer. The stream
    /// reports `.disconnected` and finishes at once. When the connection is younger than
    /// `minimumSessionDuration` (or still connecting), the socket itself stays open until it
    /// is that old (see `minimumSessionDuration`).
    public func stop() {
        queue.async {
            self.requestStop()
        }
    }

    /// Ends the event stream, and closes the socket now or once it is old enough. Runs on the queue.
    private func requestStop() {
        guard !finished else { return }
        guard minimumSessionDuration > 0, started, connection != nil else {
            finish(.disconnected)
            return
        }
        if connected, let readyAt {
            let closeAt = readyAt + minimumSessionDuration
            guard closeAt > .now() else {
                finish(.disconnected)
                return
            }
            endStream()
            queue.asyncAfter(deadline: closeAt) {
                self.finish(.disconnected)
            }
        } else {
            // Still connecting: the server may already have accepted the connection.
            endStream()
            lingerWhenReady = true
        }
    }

    /// Reports `.disconnected` and finishes the event stream, leaving the socket as it is.
    /// Runs on the queue.
    private func endStream() {
        if let continuation {
            continuation.yield(.state(.disconnected))
            continuation.finish()
        }
        continuation = nil
    }

    /// Until when the socket must stay open so that it lives at least `minimumSessionDuration`,
    /// by the system clock; nil when it already did, never connected, or is closed.
    ///
    /// A socket still connecting counts from now: it reaches the minimum no earlier than that.
    /// The app reads it to keep its background task until then, so that the system does not
    /// suspend or end the app while a short-lived socket is still open.
    /// Safe to read from any thread.
    public var holdUntil: Date? {
        queue.sync {
            guard started, !finished, minimumSessionDuration > 0 else { return nil }
            let now = DispatchTime.now()
            let readyMark = readyAt ?? now
            let end = readyMark + minimumSessionDuration
            guard end > now else { return nil }
            let remaining = Double(end.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000
            return Date().addingTimeInterval(remaining)
        }
    }

    /// The IP address of the node this connection reached (for a host name, the address it
    /// resolved to), in lowercase and without an IPv6 zone; nil before the connection is
    /// ready. A backbone counts short sessions per client address, so the engine also keys
    /// its own count by the server address it actually used. Safe to read from any thread.
    public var remoteAddress: String? {
        queue.sync { connectedAddress }
    }

    /// The IP address of this device that the connection uses, without an IPv6 zone; nil before the
    /// connection is ready. The connection is dead for good once the device has lost this address.
    /// Safe to read from any thread.
    public var localAddress: String? {
        queue.sync { ownAddress }
    }

    /// The host part of an endpoint as text: the IP address in its usual notation, without an
    /// IPv6 zone, in lowercase. Nil for an endpoint that has no host.
    static func address(of endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        let text: String
        switch host {
        case .ipv4(let address):
            text = "\(address)"
        case .ipv6(let address):
            text = "\(address)"
        case .name(let name, _):
            text = name
        @unknown default:
            return nil
        }
        let bare = text.split(separator: "%", maxSplits: 1).first.map(String.init) ?? text
        return bare.isEmpty ? nil : bare.lowercased()
    }

    /// Whether the socket is open: started and not closed yet, also while it lingers after the
    /// event stream ended (see `minimumSessionDuration`). The engine keeps its record of an open
    /// session (for sessions cut by the end of the process) until this turns false. Safe to
    /// read from any thread.
    public var isOpen: Bool {
        queue.sync { started && !finished }
    }

    /// Whether the event stream ended while the socket stays open for `minimumSessionDuration`.
    /// Safe to read from any thread; for tests and logs.
    public var isLingering: Bool {
        queue.sync { !finished && continuation == nil && (lingerWhenReady || readyAt != nil) && started }
    }

    /// Writes one already-built Reticulum packet to the node, framed with HDLC.
    ///
    /// This is the only way to send a Reticulum packet through the interface.
    /// The app does not call it yet: only the `rnsannounce` command-line tool does.
    ///
    /// The packet is written exactly once. There is no retry and no queue: the
    /// call returns when Network.framework has handed the bytes to the system,
    /// and throws without writing anything when the connection is not
    /// established or has already ended. When the write itself fails, the
    /// connection is closed and the node may or may not have received the packet.
    ///
    /// - Parameter packet: The raw packet, without framing. It must parse as a
    ///   Reticulum packet and be at most `maximumPacketLength` bytes long.
    /// - Throws: `SendError`.
    public func send(packet: Data) async throws {
        try await write(try Self.frame(packet), packets: 1)
    }

    /// Writes several already-built Reticulum packets with one write, in order, each in a
    /// frame of its own. Like `send(packet:)`, it writes them once and returns when the system
    /// has taken them.
    ///
    /// - Parameter packets: The raw packets, without framing.
    /// - Returns: For each packet, why it was not written, or nil when it was. A packet that is
    ///   not valid does not hold back the others.
    public func send(packets: [Data]) async -> [SendError?] {
        var results: [SendError?] = []
        var frames = Data()
        for packet in packets {
            do {
                frames.append(try Self.frame(packet))
                results.append(nil)
            } catch {
                results.append(error)
            }
        }
        let valid = results.filter { $0 == nil }.count
        guard valid > 0 else { return results }
        do {
            try await write(frames, packets: valid)
            return results
        } catch {
            let failure = error as? SendError ?? .failed("\(error)")
            return results.map { $0 ?? failure }
        }
    }

    /// Checks a packet and wraps it in an HDLC frame.
    private static func frame(_ packet: Data) throws(SendError) -> Data {
        let bytes = Data(packet)
        guard bytes.count <= maximumPacketLength else { throw .packetTooLarge(bytes.count) }
        guard let parsed = try? Packet(raw: bytes) else { throw .invalidPacket }
        guard bytes.count <= LinkRequest.defaultMTU || parsed.destinationType == .link else {
            throw .packetTooLarge(bytes.count)
        }
        return HDLC.frame(bytes)
    }

    /// Hands framed packets to the queue and waits until they have left.
    private func write(_ frames: Data, packets: Int) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                self.write(frames, packets: packets, continuation: continuation)
            }
        }
    }

    /// Writes framed packets and resumes `continuation` when they have left or
    /// failed. Runs on the queue.
    private func write(_ frame: Data, packets: Int, continuation: CheckedContinuation<Void, any Error>) {
        guard !finished else {
            continuation.resume(throwing: SendError.closed)
            return
        }
        guard connected, let connection else {
            continuation.resume(throwing: SendError.notConnected)
            return
        }
        connection.send(content: frame, completion: .contentProcessed { error in
            if let error {
                let reason = Self.describe(error)
                // Has no effect when the connection has already ended.
                self.finish(.failed("Connection lost: \(reason)"))
                continuation.resume(throwing: SendError.failed(reason))
                return
            }
            self.counters.withLock { statistics in
                statistics.bytesSent += frame.count
                statistics.packetsSent += packets
            }
            continuation.resume()
        })
    }

    /// Opens the connection. Runs on the queue.
    private func begin(_ continuation: AsyncStream<Event>.Continuation) {
        guard !started else {
            continuation.finish()
            return
        }
        started = true
        self.continuation = continuation
        guard !finished else {
            // stop() was called before start().
            continuation.yield(.state(.disconnected))
            continuation.finish()
            self.continuation = nil
            return
        }
        continuation.yield(.state(.connecting))

        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            finish(.failed("The host name is empty"))
            return
        }
        guard port != 0, let endpointPort = NWEndpoint.Port(rawValue: port) else {
            finish(.failed("The port number is not valid"))
            return
        }

        // Same keepalive settings as the reference TCPClientInterface.
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 12
        tcp.connectionTimeout = Int(Self.connectTimeout)
        // As the reference sets TCP_NODELAY: with Nagle's algorithm the last bytes of a round of
        // resource parts can wait until the node acknowledged the bytes before them.
        // `send(packets:)` joins packets instead.
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)

        let connection = NWConnection(host: NWEndpoint.Host(trimmedHost), port: endpointPort, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { state in
            self.handle(state)
        }
        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + Self.connectTimeout) {
            guard !self.connected else { return }
            self.finish(.failed("Connection timed out after \(Int(Self.connectTimeout)) seconds"))
        }
    }

    /// Reacts to a connection state change. Runs on the queue.
    private func handle(_ state: NWConnection.State) {
        guard !finished else { return }
        switch state {
        case .ready:
            guard !connected else { return }
            connected = true
            readyAt = .now()
            connectedAddress = connection?.currentPath?.remoteEndpoint.flatMap(Self.address(of:))
            ownAddress = connection?.currentPath?.localEndpoint.flatMap(Self.address(of:))
            continuation?.yield(.state(.connected))
            receive()
            startKeepalives()
            if lingerWhenReady {
                queue.asyncAfter(deadline: .now() + minimumSessionDuration) {
                    self.finish(.disconnected)
                }
            }
        case .waiting(let error):
            // Network.framework would keep retrying; report the problem instead.
            if connection?.currentPath?.unsatisfiedReason == .localNetworkDenied {
                // An IP address reports only "network is down": the path tells the real reason.
                finish(.failed(Self.localNetworkDeniedReason))
                return
            }
            finish(.failed("Host unreachable: \(Self.describe(error))"))
        case .failed(let error):
            let prefix = connected ? "Connection lost" : "Connection failed"
            finish(.failed("\(prefix): \(Self.describe(error))"))
        case .cancelled:
            finish(.disconnected)
        case .setup, .preparing:
            break
        @unknown default:
            break
        }
    }

    /// Asks for the next chunk of bytes and schedules itself again. Runs on the queue.
    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            guard !self.finished else { return }
            if let data, !data.isEmpty {
                let emptyFramesBefore = self.deframer.emptyFrameCount
                let frames = self.deframer.feed(data)
                let keepalives = self.deframer.emptyFrameCount - emptyFramesBefore
                let now = Date()
                self.counters.withLock { statistics in
                    statistics.bytesReceived += data.count
                    statistics.keepalivesReceived += keepalives
                    if statistics.firstByteReceivedAt == nil {
                        statistics.firstByteReceivedAt = now
                    }
                    statistics.lastByteReceivedAt = now
                    if keepalives > 0 {
                        statistics.lastKeepaliveReceivedAt = now
                    }
                }
                for frame in frames {
                    self.deliver(frame)
                }
            }
            if let error {
                self.finish(.failed("Connection lost: \(Self.describe(error))"))
            } else if isComplete {
                self.finish(.disconnected)
            } else {
                self.receive()
            }
        }
    }

    /// Sends the first keepalive and schedules the periodic ones. Runs on the
    /// queue, once, when the connection becomes ready.
    ///
    /// The first frame is what makes a node that auto-detects the framing
    /// (RGNode) start sending: its opening `7E` selects HDLC.
    private func startKeepalives() {
        sendKeepalive()
        guard keepaliveInterval.isFinite, keepaliveInterval > 0 else { return }
        let interval = min(max(keepaliveInterval, Self.keepaliveIntervalRange.lowerBound), Self.keepaliveIntervalRange.upperBound)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // A tenth of the interval (at least 10 ms) of leeway lets the system coalesce the
        // keepalive with other timers in the background; it stays far inside any idle timeout
        // of the node, and the first keepalive above goes out at once.
        let leeway = DispatchTimeInterval.nanoseconds(Int(max(0.01, interval / 10) * 1_000_000_000))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
        timer.setEventHandler {
            self.sendKeepalive()
        }
        keepaliveTimer = timer
        timer.resume()
    }

    /// Writes one empty HDLC frame (`7E 7E`) to the node. Runs on the queue.
    ///
    /// It takes no argument on purpose: the bytes are a fixed constant. The
    /// only other place that writes to the connection is `write(_:packets:continuation:)`,
    /// reached only through `send(packet:)` and `send(packets:)`. A keepalive is
    /// skipped while the previous one has not left yet, so nothing piles up
    /// when the node stops reading.
    private func sendKeepalive() {
        guard !finished, connected, !keepaliveInFlight, let connection else { return }
        keepaliveInFlight = true
        let frame = Self.keepaliveFrame
        connection.send(content: frame, completion: .contentProcessed { error in
            self.keepaliveInFlight = false
            if let error {
                // Has no effect when the connection has already ended.
                self.finish(.failed("Connection lost: \(Self.describe(error))"))
                return
            }
            let now = Date()
            self.counters.withLock { statistics in
                statistics.bytesSent += frame.count
                statistics.keepalivesSent += 1
                statistics.lastKeepaliveSentAt = now
            }
        })
    }

    /// Reports the final state, finishes the stream, stops the keepalive
    /// timer, and releases the connection. Runs on the queue. Only the first
    /// call has an effect.
    private func finish(_ state: State) {
        guard !finished else { return }
        finished = true
        keepaliveTimer?.cancel()
        keepaliveTimer = nil
        if let continuation {
            continuation.yield(.state(state))
            continuation.finish()
        }
        continuation = nil
        if let connection {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        connection = nil
    }

    /// Turns a Network.framework error into a short readable reason.
    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            if let message = strerror(code.rawValue) {
                return String(cString: message)
            }
            return "POSIX error \(code.rawValue)"
        case .dns(let code):
            // -65538 is kDNSServiceErr_NoSuchName and -65554 is kDNSServiceErr_NoSuchRecord.
            if code == -65538 || code == -65554 {
                return "Host name not found"
            }
            return "DNS lookup failed (error \(code))"
        case .tls(let status):
            return "TLS error \(status)"
        default:
            return error.localizedDescription
        }
    }
}
