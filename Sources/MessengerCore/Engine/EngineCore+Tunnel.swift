// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The tunnel synthesis of RNS 1.6.1+: on every new TCP connection the engine presents itself
/// to the server as RNSKit, with its version, transport disabled, and the stamp costs it
/// applies, signed by the engine's transport identity. A reference server answers once with
/// its own synthesis, which is verified and logged.
///
/// Nothing here closes a connection or schedules a reconnect: a server that does not answer
/// (an older version) or answers with something invalid is only logged, so the presentation
/// can never start a reconnect loop.
extension EngineCore {
    /// Announce stamp cost the client requires: `learn(announce:)` drops every announce whose
    /// stamp does not reach it, as a Python node with default settings does, and the tunnel
    /// synthesis declares it. One constant for both, so the declaration stays true.
    static let requiredAnnounceCost = Stamp.defaultDestinationCost
    /// Path request stamp cost declared in the synthesis: the client is not a transport node
    /// and answers path requests only for its own destination (`answerPathRequest`), at most
    /// one per `pathResponseInterval`, so it requires none.
    static let declaredPathRequestCost = 0.0

    /// Sends the signed synthesis on the connection `id`, which must have just connected.
    func presentTunnel(on id: InterfaceID) {
        guard let connection = connections[id] else { return }
        do {
            let ext = try TunnelSynthesis.extensionPayload(
                transport: false,
                destinationCost: Self.requiredAnnounceCost,
                pathRequestCost: Self.declaredPathRequestCost
            )
            let synthesis = try TunnelSynthesis(
                identity: transportIdentity, interfaceHash: connection.tunnelInterfaceHash, extensionPayload: ext
            )
            if enqueue(try synthesis.packet(), purpose: .tunnelSynthesis, on: [id]) {
                tunnelSynthesesSent += 1
            }
        } catch {
            log("TUNNEL SYNTHESIS not built: \(error)")
        }
    }

    /// Handles a packet to `rnstransport.tunnel.synthesize`: the server's answer to ours. Only
    /// the first one on a connection counts; it is verified like the reference does.
    func receiveTunnelSynthesis(_ packet: Packet, from id: InterfaceID) {
        guard var connection = connections[id] else { return }
        guard !connection.synthesisReceived else {
            log("TUNNEL SYNTHESIS <  repeated on the same connection, ignored")
            return
        }
        connection.synthesisReceived = true
        defer { connections[id] = connection }
        do {
            let synthesis = try TunnelSynthesis(parsing: packet.data)
            let info = try synthesis.verifiedInfo()
            connection.serverInfo = info
            connection.serverTransportID = synthesis.transportIdentityHash
            responders[id]?.maximumMTU = Self.linkMTU(through: info, configuration: configuration)
            log(String(
                format: "TUNNEL SYNTHESIS <  server %@ %@, transport %@, announce cost %.2f, path request cost %.2f, transport id %@",
                info.implementation, info.version, info.transport ? "on" : "off",
                info.destinationCost, info.pathRequestCost, synthesis.transportIdentityHash.hex
            ))
        } catch {
            log("TUNNEL SYNTHESIS <  invalid answer (\(error)), \(packet.data.count) B; connection kept")
        }
    }

    /// What each connected server said about itself, by server.
    var tunnelServerInfo: [InterfaceID: TunnelSynthesis.Info] {
        connections.compactMapValues(\.serverInfo)
    }
}
