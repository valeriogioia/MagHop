// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The rules of a Bluetooth LE connection to an RNode radio, without Bluetooth itself.
///
/// The caller passes on what CoreBluetooth reports and does the actions, in order. A link serves one
/// connection as the user sees it, which may take several of Bluetooth: after a pairing the radio
/// disconnects by itself, and the link connects again.
///
/// The radio offers the Nordic UART service: we write to one characteristic, and it notifies on the
/// other. It answers only on a paired connection. The first encrypted write makes the system ask for
/// the code on the radio's display, so the link writes one empty frame end first, and only when that
/// is through reports `opened`. The time a person needs for the code then counts for nobody else.
public struct BLERadioLink: Sendable {
    /// The Nordic UART service.
    public static let serviceUUID = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
    /// The characteristic we write to.
    public static let writeUUID = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
    /// The characteristic that notifies us.
    public static let notifyUUID = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"
    /// Seconds until the radio must have answered the search of the system. One that is on takes a few;
    /// the system itself would wait for ever for one that is off, and nobody would learn why.
    static let connectTimeout: TimeInterval = 15
    /// Seconds each step after the connection may take.
    static let stepTimeout: TimeInterval = 10
    /// Seconds for entering the code: the radio takes one for 35 s.
    static let pairingTimeout: TimeInterval = 40
    /// A first write that took this many seconds waited for the code.
    static let pairingSign: TimeInterval = 2
    /// Seconds to wait for the radio to disconnect after a pairing; it does so after about 2.
    static let settleTime: TimeInterval = 5
    /// How often a connection that breaks before it is open is tried again.
    static let maximumRetries = 3
    /// Most bytes that wait to be written.
    static let maximumPendingBytes = 8192

    /// Something for the caller to do.
    public enum Action: Sendable, Equatable {
        /// Connect. The system waits without a limit, so the link has one (`connectTimeout`).
        case connect
        /// Find the service and its two characteristics.
        case discover
        /// Ask for the notifications.
        case subscribe
        /// Write one piece to the write characteristic, with a response: the next one waits for it, so
        /// the radio never gets more than it takes.
        case write(Data)
        /// Disconnect, or give up connecting.
        case disconnect
        /// Pass this on to the owner of the transport.
        case report(RadioTransportEvent)
    }

    /// Whether Bluetooth can be used.
    public enum Availability: Sendable, Equatable {
        case unknown
        case on
        case off
        case notAllowed
    }

    /// What CoreBluetooth says about an error.
    public enum LinkError: Error, Sendable, Equatable {
        /// The connection is not paired, or the code was wrong.
        case authentication
        /// The radio no longer knows the pairing.
        case pairingRemoved
        case other(String?)
    }

    /// Where the link is.
    public enum State: Sendable, Equatable {
        case waitingForBluetooth
        case connecting
        /// Disconnecting after an error, to connect again.
        case retrying
        case discovering
        case subscribing
        /// The first write is on its way; the system may be asking for the code.
        case pairing
        /// Paired just now: the radio is about to disconnect.
        case settling
        case open
        /// The last bytes are on their way.
        case closing
        case closed
    }

    /// Where the link is.
    public private(set) var state = State.waitingForBluetooth
    private var stepStartedAt = Date.distantPast
    private var maximumWriteLength: Int?
    private var pending = Data()
    private var isWriting = false
    private var retries = 0

    /// Creates a link that waits for Bluetooth.
    public init() {}

    /// Takes whether Bluetooth can be used, at the start and at each change.
    public mutating func availability(_ availability: Availability, at now: Date) -> [Action] {
        guard state != .closed else { return [] }
        switch availability {
        case .unknown: return []
        case .off: return end(.bluetoothOff)
        case .notAllowed: return end(.notAllowed)
        case .on: return state == .waitingForBluetooth ? enter(.connecting, [.connect], at: now) : []
        }
    }

    /// The system connected.
    public mutating func connected(at now: Date) -> [Action] {
        guard state == .connecting else { return [] }
        return enter(.discovering, [.discover], at: now)
    }

    /// The search for the service ended.
    ///
    /// - Parameter maximumWriteLength: Most bytes of one write that fit into one packet of this
    ///   connection, as the system says it, never a guess. Nil when something is missing.
    public mutating func discovered(maximumWriteLength: Int?, at now: Date) -> [Action] {
        guard state == .discovering else { return [] }
        guard let maximumWriteLength, maximumWriteLength > 0 else { return end(.notARadio) }
        self.maximumWriteLength = maximumWriteLength
        return enter(.subscribing, [.subscribe], at: now)
    }

    /// The radio notifies us from now on, or the reason why not.
    public mutating func subscribed(error: LinkError? = nil, at now: Date) -> [Action] {
        guard state == .subscribing else { return [] }
        if let error { return failed(error, isConnected: true, at: now) }
        return enter(.pairing, [.write(Data([KISS.frameEnd]))], at: now)
    }

    /// The radio confirmed the last write, or refused it.
    public mutating func written(error: LinkError? = nil, at now: Date) -> [Action] {
        switch state {
        case .pairing:
            if let error { return failed(error, isConnected: true, at: now) }
            guard now.timeIntervalSince(stepStartedAt) < Self.pairingSign else {
                return enter(.settling, [], at: now)
            }
            return open()
        case .open, .closing:
            isWriting = false
            if let error { return failed(error, isConnected: true, at: now) }
            return writeNext()
        default:
            return []
        }
    }

    /// Bytes arrived.
    public func received(_ bytes: Data) -> [Action] {
        state == .open && !bytes.isEmpty ? [.report(.received(bytes))] : []
    }

    /// The connection ended.
    public mutating func disconnected(error: LinkError? = nil, at now: Date) -> [Action] {
        switch state {
        case .waitingForBluetooth, .closed: return []
        case .closing: return end(nil)
        case .settling, .retrying: return enter(.connecting, [.connect], at: now)
        default: return failed(error ?? .other(nil), isConnected: false, at: now)
        }
    }

    /// The system does not know the radio (any more).
    public mutating func missing() -> [Action] {
        end(.unreachable(nil))
    }

    /// The owner does not take the bytes that arrive.
    public mutating func overflowed() -> [Action] {
        end(.overflow)
    }

    /// Runs the timers. Waiting for Bluetooth itself has no limit: the system may be asking for the
    /// permission.
    public mutating func tick(at now: Date) -> [Action] {
        let age = now.timeIntervalSince(stepStartedAt)
        switch state {
        case .connecting: return age >= Self.connectTimeout ? end(.unreachable(nil)) : []
        case .discovering, .subscribing: return age >= Self.stepTimeout ? end(.unreachable(nil)) : []
        case .pairing: return age >= Self.pairingTimeout ? end(.pairingFailed) : []
        case .settling: return age >= Self.settleTime ? open() : []
        // The system did not say that it disconnected.
        case .retrying: return age >= Self.settleTime ? enter(.connecting, [.connect], at: now) : []
        case .closing: return age >= TCPRadioTransport.closeTimeout ? end(nil) : []
        case .waitingForBluetooth, .open, .closed: return []
        }
    }

    /// Writes bytes after those that wait already.
    public mutating func write(_ bytes: Data) -> [Action] {
        guard state == .open, !bytes.isEmpty else { return [] }
        guard pending.count + bytes.count <= Self.maximumPendingBytes else { return end(.overflow) }
        pending.append(bytes)
        return writeNext()
    }

    /// Closes the link once the waiting bytes are out.
    public mutating func close(at now: Date) -> [Action] {
        guard state == .open, isWriting else { return end(nil) }
        return enter(.closing, [], at: now)
    }

    // MARK: - Steps

    /// Goes to the next step.
    private mutating func enter(_ next: State, _ actions: [Action], at now: Date) -> [Action] {
        state = next
        stepStartedAt = now
        return actions
    }

    /// Reports that bytes go both ways.
    private mutating func open() -> [Action] {
        state = .open
        retries = 0
        return [.report(.opened)]
    }

    /// Writes the next piece, one at a time, or ends a closing link when none is left.
    private mutating func writeNext() -> [Action] {
        guard !isWriting, let maximumWriteLength else { return [] }
        guard !pending.isEmpty else { return state == .closing ? end(nil) : [] }
        let piece = Data(pending.prefix(maximumWriteLength))
        pending = Data(pending.dropFirst(piece.count))
        isWriting = true
        return [.write(piece)]
    }

    /// Reacts to an error: tries again while the link never opened, unless the pairing is the reason.
    /// Another try would only show the system's question for the code again.
    private mutating func failed(_ error: LinkError, isConnected: Bool, at now: Date) -> [Action] {
        switch error {
        case .authentication: return end(.pairingFailed)
        case .pairingRemoved: return end(.pairingRemoved)
        case .other(let reason):
            guard state != .open, state != .closing else { return end(.lost(reason)) }
            guard retries < Self.maximumRetries else { return end(.unreachable(reason)) }
            retries += 1
            return isConnected ? enter(.retrying, [.disconnect], at: now) : enter(.connecting, [.connect], at: now)
        }
    }

    /// Ends the link, once.
    private mutating func end(_ failure: RadioTransportFailure?) -> [Action] {
        guard state != .closed else { return [] }
        let needsDisconnect = state != .waitingForBluetooth
        state = .closed
        pending = Data()
        return (needsDisconnect ? [.disconnect] : []) + [.report(.closed(failure))]
    }
}
