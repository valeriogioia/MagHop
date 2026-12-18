// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The Delivery path screen (RM-082): the current path, the server that heard it, and the
/// recorded methods of the latest deliveries. Nothing here sends a packet.
extension MessengerModel {
    /// The current path to a contact and the round-trip time of an open contact link, read from
    /// the engine's tables without any network traffic; `.unavailable` when the engine does not
    /// report paths or is not running.
    public func deliveryPathReport(to destination: Data) async -> DeliveryPathReport {
        guard isEngineRunning, let engine = engine as? any DeliveryPathInspecting else { return .unavailable }
        return await engine.deliveryPathReport(to: destination)
    }

    /// The name and the address of the server a path was heard through: the saved name (or the
    /// host when unnamed) and `host:port`, from the server list when the server is still in it.
    public func serverLabel(_ server: ServerEndpoint) -> (name: String, address: String) {
        if let entry = settings.servers.server(server.id) {
            return (entry.label, entry.address)
        }
        let host = server.endpoint.host
        return (host, ServerList.address(host: host, port: server.endpoint.port))
    }

    /// The most recent deliveries of our messages to a contact, with their recorded methods.
    public func recentDeliveries(to destination: Data, limit: Int = 3) -> [RecentDelivery] {
        RecentDelivery.list(from: messages(with: destination), limit: limit)
    }

    #if DEBUG
    /// The scripted demo engine, when the model runs one (screenshots and tests); nil with the
    /// LXMF engine.
    public var demoEngine: MockMessengerEngine? {
        engine as? MockMessengerEngine
    }
    #endif

    /// The name of a relay for Recent deliveries and Offline delivery: its announced name, else
    /// its short address. Resolved by the full propagation address, whatever relay is chosen now.
    public func relayLabel(_ destination: Data) -> String {
        relaySummary(destination).trimmedName ?? RelayPresentation.shortAddress(destination)
    }
}
