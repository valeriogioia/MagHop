// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What the engine watches after a change of the network path (see `EngineCore+LostAddress`).
struct AddressWatch: Sendable {
    /// Until when connections are compared with the addresses of the device; nil when nothing is watched.
    var until: Date?
    /// Since when the local address of a connection has been missing, by connection number.
    var missingSince: [Int: Date] = [:]
    /// Since when the device has had no network at all; nil while it has one.
    var networkLostAt: Date?
}

/// Connections whose own address is gone.
///
/// A TCP connection is tied to the local address it was opened from. When a phone leaves its Wi-Fi,
/// that address goes away and the connection can never carry anything again, but it looks open until
/// TCP gives up about half a minute later. So for a while after a change of the network path, the
/// engine closes a connection whose address has been missing for `lostAddressGrace`; the connection
/// loop then reconnects with its usual delays and limits.
///
/// The change of the path alone closes nothing: while the address is there the connection may work,
/// as on a Wi-Fi that stays up next to the mobile network. A Wi-Fi that flickers and comes back with
/// the same address in time keeps its connections.
///
/// Without any network, as in airplane mode, a VPN keeps its address but carries nothing, so a
/// connection that was open before counts as one without its address. One to this device itself, or
/// through a Wi-Fi or Ethernet that still has its address, does not: a Wi-Fi without the internet, as
/// that of a radio, still carries it when the mobile data beside it goes away.
///
/// The system still takes what is written to such a connection, and reports no error. So from the
/// moment its address is missing nothing is written to it: its packets wait, and leave when the
/// address is back in time. With no other connection the messages stay queued, as without any.
extension EngineCore {
    /// How long after a change of the network path the addresses are compared, in seconds.
    static let addressWatchDuration: TimeInterval = 60

    /// Starts comparing the connections with the addresses of the device, after a change of the path.
    func watchAddresses() {
        guard configuration.lostAddressGrace.isFinite, configuration.lostAddressGrace >= 0 else { return }
        let time = now()
        addressWatch.until = time.addingTimeInterval(Self.addressWatchDuration)
        if networkSignature?.hasPrefix("unsatisfied") == true {
            addressWatch.networkLostAt = addressWatch.networkLostAt ?? time
        } else {
            addressWatch.networkLostAt = nil
        }
        // At once, not at the next tick: a message written meanwhile would count as sent.
        closeWithoutAddress(at: time)
        reportAttemptStates(at: time)
    }

    /// Whether at least one connection can carry something, as far as the engine knows.
    var canWrite: Bool {
        connections.values.contains { addressWatch.missingSince[$0.number] == nil }
    }

    /// Whether the network a connection was opened through is gone. `present` are the addresses of
    /// the device, empty when it did not tell them.
    private func hasLostNetwork(_ connection: Connection, present: Set<String>) -> Bool {
        guard let address = connection.localAddress else { return addressWatch.networkLostAt.map { connection.connectedAt < $0 } ?? false }
        // No address at all is a failed query, not a device without its loopback address.
        if !present.isEmpty, !present.contains(address) { return true }
        guard let lostAt = addressWatch.networkLostAt, connection.connectedAt < lostAt else { return false }
        return !address.hasPrefix("127.") && address != "::1" && !localNetworkAddresses().contains(address)
    }

    /// Lets the packets held back for a connection leave, and the messages that waited with them.
    private func resumeWriting(to connections: [Connection]) {
        guard !connections.isEmpty else { return }
        for connection in connections {
            addressWatch.missingSince[connection.number] = nil
            connection.queue.hold(false)
        }
        for id in outboundOrder where outbound[id]?.phase == .queued {
            advance(id)
        }
    }

    /// Holds the packets for the connections whose network is gone, and closes those for which it has
    /// been gone for `lostAddressGrace`.
    ///
    /// What that changes for the messages is left to the caller to report. A tick does so at its end:
    /// here a search for a path that is over would show as ended, just before the tick asks again.
    func closeWithoutAddress(at time: Date) {
        guard let until = addressWatch.until else { return }
        guard time < until, !connections.isEmpty else {
            addressWatch.until = nil
            resumeWriting(to: connections.values.filter { addressWatch.missingSince[$0.number] != nil })
            addressWatch.missingSince = [:]
            return
        }
        let present = deviceAddresses()
        var returned: [Connection] = []
        for (id, connection) in connections where closeReasons[id] == nil {
            guard hasLostNetwork(connection, present: present) else {
                if addressWatch.missingSince[connection.number] != nil { returned.append(connection) }
                continue
            }
            let since = addressWatch.missingSince[connection.number] ?? time
            addressWatch.missingSince[connection.number] = since
            connection.queue.hold(true)
            // It stays marked until its end is reported: nothing starts on it meanwhile.
            guard time.timeIntervalSince(since) >= configuration.lostAddressGrace else { continue }
            let reason = "The network it used is gone"
            log("\(reason): closing the connection")
            closeReasons[id] = reason
            connection.interface.stop()
        }
        resumeWriting(to: returned)
    }

    /// The local address of a new connection, if the device lists it now: only then does its
    /// absence later say that it is gone (a translated address, for example, is never listed).
    func listedAddress(_ address: String?) -> String? {
        address.flatMap { deviceAddresses().contains($0) ? $0 : nil }
    }
}
