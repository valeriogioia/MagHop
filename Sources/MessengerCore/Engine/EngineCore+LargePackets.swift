// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the engine measured about packets longer than the default MTU, by server
/// (`EnginePacing.key(for:)`).
///
/// Every link asks for the largest MTU, and the nodes on the way lower it to what they carry. This
/// is only for the nodes that agree to large packets and then do not carry them.
struct LargePacketState {
    /// Until when the links through a server get the default MTU.
    var smallUntil: [String: Date] = [:]
    /// The servers large packets crossed in this run. What is lost behind one of them is lost
    /// further on.
    var crossed: Set<String> = []
    /// The destinations large packets to which were lost, by server none has crossed yet.
    var losses: [String: Set<Data>] = [:]

    /// Destinations after which the losses are put down to the server. A single one does not tell
    /// the server from a node behind it.
    static let lossesOfServer = 2
}

extension EngineCore {
    /// The MTU to ask for on a link to a destination through a server, and what the nodes on the
    /// way may lower: the largest one, unless large packets were lost there lately.
    func linkMTU(to destination: Data, through interface: InterfaceID) -> Int {
        if let until = defaultMTUDestinations[destination], now() >= until {
            defaultMTUDestinations[destination] = nil
        }
        guard defaultMTUDestinations[destination] == nil, smallPacketsUntil(on: interface) == nil else {
            return LinkRequest.defaultMTU
        }
        return Self.largestLinkMTU(configuration)
    }

    /// The largest MTU of the links the engine opens and accepts.
    static func largestLinkMTU(_ configuration: EngineConfiguration) -> Int {
        max(LinkRequest.defaultMTU, min(configuration.maximumLinkMTU, LinkRequest.maximumMTU))
    }

    /// Until when the links through a server get the default MTU; nil when they do not.
    func smallPacketsUntil(on interface: InterfaceID) -> Date? {
        guard let key = announceKey(of: interface), let until = largePackets.smallUntil[key] else { return nil }
        guard now() < until else {
            largePackets.smallUntil[key] = nil
            return nil
        }
        return until
    }

    /// Records that large packets crossed a server.
    func noteLargePacketsCrossed(_ interface: InterfaceID) {
        guard let key = announceKey(of: interface), !largePackets.crossed.contains(key) else { return }
        largePackets.crossed.insert(key)
        largePackets.losses[key] = nil
    }

    /// Records that large packets to a destination were lost behind a server. Once that happened to
    /// `LargePacketState.lossesOfServer` destinations, and none ever crossed the server, the others
    /// behind it need not find out for themselves.
    func noteLargePacketsLost(to destination: Data, through interface: InterfaceID) {
        guard let key = announceKey(of: interface), !largePackets.crossed.contains(key) else { return }
        largePackets.losses[key, default: []].insert(destination)
        if largePackets.losses[key, default: []].count >= LargePacketState.lossesOfServer {
            useSmallPackets(on: interface, reason: "large packets to several destinations were lost")
        }
    }

    /// Whether the first large packets were on their way on a connection, on our links or on those of
    /// peers.
    func awaitsLargePackets(onConnection number: Int, of interface: InterfaceID) -> Bool {
        responders[interface]?.awaitsLargePackets == true || links.values.contains {
            $0.connection == number && $0.initiator.transfers?.awaitsLargePackets == true
        }
    }

    /// Seconds a destination gets small packets when large ones were lost while the network was gone:
    /// enough for the present messages, and nothing is learned from it.
    static let networkGoneMTUPeriod: TimeInterval = 60

    /// Whether the device has no network, or a connection lost its local address and is about to be
    /// closed (`closeWithoutAddress`). Then nothing gets through, whatever its size.
    func isNetworkGone(on interface: InterfaceID) -> Bool {
        networkSignature?.hasPrefix("unsatisfied") == true
            || connections[interface].map { addressWatch.missingSince[$0.number] != nil } == true
    }

    /// Whether a connection ended because we wrote to one the other side had closed already. It says as
    /// much about the packets on their way as the close itself (`isServerClose`).
    static func isBrokenPipe(_ reason: String) -> Bool {
        reason.localizedCaseInsensitiveContains("broken pipe")
    }

    /// Handles a server that closed the connection while the first large packets were on their way.
    /// The next one could end the next connection too, and a server may refuse an address after
    /// several short ones, so this counts at once.
    func largePacketsEndedConnection(to interface: InterfaceID) {
        guard let key = announceKey(of: interface), !largePackets.crossed.contains(key) else { return }
        useSmallPackets(on: interface, reason: "the server closed the connection on the first large packets")
    }

    /// Opens the links through a server with the default MTU for `defaultMTUPeriod`, and accepts
    /// those of peers with no more.
    private func useSmallPackets(on interface: InterfaceID, reason: String) {
        guard let key = announceKey(of: interface) else { return }
        let until = now().addingTimeInterval(configuration.defaultMTUPeriod)
        largePackets.smallUntil[key] = until
        largePackets.losses[key] = nil
        responders[interface]?.defaultMTUUntil = until
        log("SERVER \(interface): \(reason); links use packets of \(LinkRequest.defaultMTU) B"
            + " for \(Int(configuration.defaultMTUPeriod)) s")
    }

    /// The servers whose links get the default MTU, to be saved.
    func savedSmallPacketServers() -> [String: Date] {
        let current = largePackets.smallUntil.filter { $0.value > now() }
            .sorted { ($0.value, $0.key) > ($1.value, $1.key) }
            .prefix(EnginePacing.maximumSmallPacketServers)
        return Dictionary(uniqueKeysWithValues: current.map { ($0.key, $0.value) })
    }

    /// Takes back the servers saved by an earlier launch. A time that is over, or further away than
    /// the engine ever sets it, is ignored.
    func restoreSmallPacketServers(_ saved: [String: Date], at time: Date) {
        let latest = time.addingTimeInterval(configuration.defaultMTUPeriod)
        let valid = saved.filter { $0.value > time && $0.value <= latest }
        for (key, until) in valid.sorted(by: { $0.key < $1.key }).prefix(EnginePacing.maximumSmallPacketServers)
            where largePackets.smallUntil[key] == nil {
            largePackets.smallUntil[key] = until
        }
    }
}

extension LinkInitiator.Event {
    /// Whether the event reports that no large packet got through on the link.
    var isLossOfLargePackets: Bool {
        if case .transfer(.largePacketsLost) = self { true } else { false }
    }
}
