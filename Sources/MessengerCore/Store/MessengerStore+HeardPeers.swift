// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The contents of `heard.json`: when each destination was last heard through each server, so
/// that the active peer counts survive a relaunch (see `MessengerModel.heardOn`).
struct HeardPeersFile: Codable, Equatable, Sendable {
    /// One server and the destinations heard through it.
    struct Server: Codable, Equatable, Sendable {
        /// The server's persistent id (`ServerEntry.id`).
        var id: UUID
        /// The destinations heard through the server.
        var peers: [Peer]
    }

    /// One destination and when it was last heard through the server.
    struct Peer: Codable, Equatable, Sendable {
        /// The destination hash.
        var destination: Data
        /// When its announce was last heard through the server.
        var heardAt: Date
    }

    /// Length of a destination hash; entries of another length are dropped when loading.
    static let destinationLength = 16
    /// Most destinations kept per server when loading, whatever the file holds: room for the
    /// 5000 peers the app keeps (`StoreLimits.peers`), bounded whatever the file holds.
    static let capacityPerServer = PathTable.defaultCapacity

    /// The servers, in no particular order.
    var servers: [Server]

    /// Creates the file contents from the in-memory map, newest entries first per server.
    init(_ entries: [UUID: [Data: Date]]) {
        servers = entries
            .sorted { $0.key.uuidString < $1.key.uuidString }
            .compactMap { id, heard in
                guard !heard.isEmpty else { return nil }
                let peers = heard
                    .map { Peer(destination: $0.key, heardAt: $0.value) }
                    .sorted { $0.heardAt > $1.heardAt }
                return Server(id: id, peers: peers)
            }
    }

    /// The in-memory map. Malformed destinations are dropped; a destination listed twice keeps
    /// its newest time; each server keeps at most `capacityPerServer` newest entries.
    var entries: [UUID: [Data: Date]] {
        var result: [UUID: [Data: Date]] = [:]
        for server in servers {
            var heard = result[server.id] ?? [:]
            for peer in server.peers where peer.destination.count == Self.destinationLength && peer.heardAt.timeIntervalSince1970.isFinite {
                heard[peer.destination] = max(peer.heardAt, heard[peer.destination] ?? .distantPast)
            }
            if heard.count > Self.capacityPerServer {
                let kept = heard.sorted { $0.value > $1.value }.prefix(Self.capacityPerServer)
                heard = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            if !heard.isEmpty {
                result[server.id] = heard
            }
        }
        return result
    }
}

extension MessengerStore {
    /// Replaces the destinations heard through each server, to be written by the next `flush()`.
    /// The caller passes only what should survive a relaunch (the active window).
    ///
    /// - Parameter heard: When each destination was last heard, per `ServerEntry.id`.
    public func updateHeardPeers(_ heard: [UUID: [Data: Date]]) {
        let kept = heard.filter { !$0.value.isEmpty }
        guard kept != heardPeers else { return }
        heardPeers = kept
        heardPeersDirty = true
    }

    /// The file of the destinations heard per server.
    var heardPeersFile: URL {
        directory.appendingPathComponent("heard.json")
    }

    /// Writes `heard.json`, excluded from backups since it is a short-lived cache, or removes it
    /// when nothing is kept.
    func writeHeardPeers() throws {
        let file = heardPeersFile
        heardPeersWrites += 1
        guard !heardPeers.isEmpty else {
            if FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
            return
        }
        try Self.save(HeardPeersFile(heardPeers), to: file)
        // An atomic write replaces the file, so the flag is set again after each write.
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
