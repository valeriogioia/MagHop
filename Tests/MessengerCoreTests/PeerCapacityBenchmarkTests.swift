// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Measures the cost of a store that holds 5000 peers: loading `peers.json` and `heard.json`
/// at launch, sorting the peer list, and writing `peers.json`. The numbers are printed so they
/// can be recorded in `CHANGELOG.md`; the bounds only catch a gross regression.
@Suite("Store with 5000 peers")
struct PeerCapacityBenchmarkTests {
    /// Number of peers in the benchmark.
    static let count = 5000

    /// A 16-byte destination made from `index`.
    static func destination(_ index: Int) -> Data {
        var bytes = [UInt8](repeating: 0x5A, count: 16)
        bytes[0] = UInt8(truncatingIfNeeded: index >> 8)
        bytes[1] = UInt8(truncatingIfNeeded: index)
        return Data(bytes)
    }

    /// Seconds taken by `body`.
    static func seconds(_ body: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
    }

    @Test("5000 peers and 5000 heard entries load, sort and save within bounds")
    func loadFiveThousand() throws {
        let directory = try TemporaryDirectory()
        let limits = StoreLimits(peers: Self.count)
        let store = try MessengerStore(directory: directory.url, limits: limits)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        // A realistic LXMF announce: about 300 bytes on the wire.
        let packet = Data((0..<300).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        var heard: [Data: Date] = [:]
        for index in 0..<Self.count {
            let destination = Self.destination(index)
            let at = base.addingTimeInterval(Double(index))
            store.recordAnnouncement(PeerAnnouncement(
                destination: destination, displayName: "Peer \(index)", identityHash: destination,
                heardAt: at, hops: index % 8, rawPacket: packet + destination
            ))
            heard[destination] = at
        }
        store.updateHeardPeers([UUID(): heard])
        let save = try Self.seconds { try store.flush() }
        #expect(store.peers.count == Self.count)

        var reloaded: MessengerStore?
        let load = try Self.seconds { reloaded = try MessengerStore(directory: directory.url, limits: limits) }
        let reopened = try #require(reloaded)
        #expect(reopened.peers.count == Self.count)
        #expect(reopened.heardPeers.values.first?.count == Self.count)

        let file = try Data(contentsOf: directory.url.appendingPathComponent("heard.json"))
        let heardDecode = try Self.seconds {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .millisecondsSince1970
            _ = try decoder.decode(HeardPeersFile.self, from: file).entries
        }
        let sort = Self.seconds { _ = reopened.sortedPeers }
        let peersSize = (try? FileManager.default.attributesOfItem(atPath: directory.url.appendingPathComponent("peers.json").path)[.size] as? Int) ?? 0
        print("PEERS5000 load=\(load)s heardDecode=\(heardDecode)s sort=\(sort)s save=\(save)s peersBytes=\(peersSize) heardBytes=\(file.count)")
        #expect(load < 5)
    }
}
