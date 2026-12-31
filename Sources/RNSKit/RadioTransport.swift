// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Network

/// Why a connection to a radio ended or never came up.
public enum RadioTransportFailure: Error, Sendable, Equatable {
    /// The radio was not reached in time. Carries the reason of the system, when it gave one.
    case unreachable(String?)
    /// The connection broke. Carries the reason of the system, when it gave one.
    case lost(String?)
    /// Bytes came or were written faster than they could be taken.
    case overflow
    /// Bluetooth is off.
    case bluetoothOff
    /// The user does not let the app use Bluetooth.
    case notAllowed
    /// The device has no serial service of an RNode.
    case notARadio
    /// The code was wrong or not entered in time.
    case pairingFailed
    /// The radio forgot the pairing, for example after new firmware. The user must remove it in the
    /// Bluetooth settings of the system and pair again.
    case pairingRemoved
}

/// What happens on a connection to a radio.
public enum RadioTransportEvent: Sendable, Equatable {
    /// Bytes go both ways from now on.
    case opened
    /// Bytes from the radio, in chunks of any size.
    case received(Data)
    /// The connection ended, by `close()` when there is no failure. Always the last event.
    case closed(RadioTransportFailure?)
}

/// A byte stream to one radio, over Wi-Fi or Bluetooth LE. It serves one connection.
public protocol RadioTransport: AnyObject, Sendable {
    /// Seconds between keepalives that the radio needs on this connection, or nil for none.
    var keepaliveInterval: TimeInterval? { get }
    /// Connects. Call once. The stream ends after `closed`.
    func open() -> AsyncStream<RadioTransportEvent>
    /// Writes bytes after those written before. Ignored unless the connection is open.
    func write(_ bytes: Data)
    /// Closes the connection once the bytes written before are out, or after a second.
    func close()
}

/// A connection to the Wi-Fi port of an RNode radio. The port has no password and takes one client.
///
/// All mutable state is confined to a private serial queue.
public final class TCPRadioTransport: RadioTransport, @unchecked Sendable {
    /// The port of the RNode firmware.
    public static let defaultPort: UInt16 = 7633
    /// Seconds to wait for the connection.
    public static let connectTimeout: TimeInterval = 10
    /// Seconds that `close()` waits for bytes that are not out yet.
    static let closeTimeout: TimeInterval = 1
    /// Most chunks kept for a consumer that does not read.
    static let eventLimit = 1024

    public let keepaliveInterval: TimeInterval? = RNodeSession.wifiKeepaliveInterval

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "RNSKit.TCPRadioTransport")
    private var connection: NWConnection?
    private var continuation: AsyncStream<RadioTransportEvent>.Continuation?
    private var isOpen = false
    /// Whether the connection came up at all.
    private var wasOpen = false
    private var isFinished = false
    private var waitingReason: String?

    /// Creates a transport that has not connected.
    public init(host: String, port: UInt16 = TCPRadioTransport.defaultPort) {
        self.host = host
        self.port = port
    }

    public func open() -> AsyncStream<RadioTransportEvent> {
        let (stream, continuation) = AsyncStream<RadioTransportEvent>.makeStream(
            bufferingPolicy: .bufferingOldest(Self.eventLimit)
        )
        continuation.onTermination = { [weak self] _ in self?.close() }
        queue.async { self.connect(continuation) }
        return stream
    }

    public func write(_ bytes: Data) {
        guard !bytes.isEmpty else { return }
        queue.async {
            guard self.isOpen, let connection = self.connection else { return }
            connection.send(content: bytes, completion: .contentProcessed { error in
                guard let error else { return }
                self.finish(.lost(error.localizedDescription))
            })
        }
    }

    public func close() {
        queue.async {
            guard !self.isFinished else { return }
            guard self.isOpen, let connection = self.connection else {
                self.finish(nil)
                return
            }
            self.isOpen = false
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                self.finish(nil)
            })
            self.queue.asyncAfter(deadline: .now() + Self.closeTimeout) { self.finish(nil) }
        }
    }

    /// Starts the connection. Runs on the queue.
    private func connect(_ continuation: AsyncStream<RadioTransportEvent>.Continuation) {
        guard connection == nil, !isFinished, let port = NWEndpoint.Port(rawValue: port), !host.isEmpty else {
            continuation.yield(.closed(isFinished ? nil : .unreachable(nil)))
            continuation.finish()
            return
        }
        self.continuation = continuation
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: nil, tcp: options))
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in self?.handle(state) }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectTimeout) { [weak self] in
            guard let self, !self.wasOpen else { return }
            self.finish(.unreachable(self.waitingReason))
        }
    }

    /// Follows the state of the connection. Runs on the queue.
    private func handle(_ state: NWConnection.State) {
        guard !isFinished else { return }
        switch state {
        case .ready:
            isOpen = true
            wasOpen = true
            continuation?.yield(.opened)
            receive()
        case .waiting(let error):
            // Goes on by itself, for example once the user allows the local network.
            waitingReason = error.localizedDescription
        case .failed(let error):
            finish(isOpen ? .lost(error.localizedDescription) : .unreachable(error.localizedDescription))
        case .cancelled:
            finish(.lost(nil))
        default:
            break
        }
    }

    /// Takes the next bytes. Runs on the queue.
    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self, !self.isFinished else { return }
            if let data, !data.isEmpty, case .dropped = self.continuation?.yield(.received(data)) {
                self.finish(.overflow)
            } else if isComplete || error != nil {
                self.finish(.lost(error?.localizedDescription))
            } else {
                self.receive()
            }
        }
    }

    /// Ends the connection and the stream, once. Runs on the queue.
    private func finish(_ failure: RadioTransportFailure?) {
        guard !isFinished else { return }
        isFinished = true
        isOpen = false
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        let continuation = continuation
        self.continuation = nil
        continuation?.yield(.closed(failure))
        continuation?.finish()
    }
}
