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
/// the same address in time keeps its connections. Without any network they stay too, because there
/// is nothing to reconnect through.
extension EngineCore {
    /// How long after a change of the network path the addresses are compared, in seconds.
    static let addressWatchDuration: TimeInterval = 60

    /// Starts comparing the connections with the addresses of the device, after a change of the path.
    func watchAddresses() {
        guard configuration.lostAddressGrace.isFinite, configuration.lostAddressGrace >= 0 else { return }
        addressWatch.until = now().addingTimeInterval(Self.addressWatchDuration)
    }

    /// Closes the connections whose local address has been missing for `lostAddressGrace`.
    func closeWithoutAddress(at time: Date) {
        guard let until = addressWatch.until else { return }
        guard time < until, !connections.isEmpty else {
            addressWatch = AddressWatch()
            return
        }
        guard networkSignature?.hasPrefix("unsatisfied") != true else {
            addressWatch.missingSince = [:]
            return
        }
        let present = deviceAddresses()
        // No address at all is a failed query, not a device without its loopback address.
        guard !present.isEmpty else { return }
        for (id, connection) in connections where closeReasons[id] == nil {
            guard let address = connection.localAddress, !present.contains(address) else {
                addressWatch.missingSince[connection.number] = nil
                continue
            }
            let since = addressWatch.missingSince[connection.number] ?? time
            addressWatch.missingSince[connection.number] = since
            guard time.timeIntervalSince(since) >= configuration.lostAddressGrace else { continue }
            addressWatch.missingSince[connection.number] = nil
            let reason = "The network it used is gone"
            log("\(reason): closing the connection")
            closeReasons[id] = reason
            connection.interface.stop()
        }
    }

    /// The local address of a new connection, if the device lists it now: only then does its
    /// absence later say that it is gone (a translated address, for example, is never listed).
    func listedAddress(_ address: String?) -> String? {
        address.flatMap { deviceAddresses().contains($0) ? $0 : nil }
    }
}
