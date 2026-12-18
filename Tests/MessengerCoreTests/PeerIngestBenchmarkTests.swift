// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Measures what announces cost a store that holds 5000 peers, as the app model handles them:
/// each announce is recorded and the sorted peer list is read back for the screen, and the
/// changes are then saved once as the scheduled save does it (`peers.json` on the store's
/// background queue). The numbers are printed so they can be recorded in
/// `CHANGELOG.md`; the bounds only catch a gross regression.
@Suite("Announce ingest with 5000 peers")
struct PeerIngestBenchmarkTests {
    typealias Bench = PeerCapacityBenchmarkTests

    @Test("1000 announces into a store with 5000 peers stay within bounds")
    func ingestThousand() async throws {
        let directory = try TemporaryDirectory()
        let limits = StoreLimits(peers: Bench.count)
        let store = try MessengerStore(directory: directory.url, limits: limits)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let packet = Data((0..<300).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        for index in 0..<Bench.count {
            let destination = Bench.destination(index)
            store.recordAnnouncement(PeerAnnouncement(
                destination: destination, displayName: "Peer \(index)", identityHash: destination,
                heardAt: base.addingTimeInterval(Double(index)), hops: index % 8, rawPacket: packet + destination
            ))
        }
        try store.flush()
        _ = store.sortedPeers

        // Known peers announce again, so each one moves to the top of the list.
        var ingest = 0.0
        var list: [StoredPeer] = []
        for step in 0..<1000 {
            let destination = Bench.destination((step * 37) % Bench.count)
            let announcement = PeerAnnouncement(
                destination: destination, displayName: "Peer again \(step)", identityHash: destination,
                heardAt: base.addingTimeInterval(Double(Bench.count + step)), hops: 2, rawPacket: packet + destination
            )
            ingest += Bench.seconds {
                if store.recordAnnouncement(announcement) != nil {
                    list = store.sortedPeers
                }
            }
        }
        #expect(list.count == Bench.count)
        #expect(list == PeerOrdering.sorted(store.peers))
        var write: PeersWrite?
        let saveMain = try Bench.seconds {
            try store.flush(includingPeers: false)
            write = store.startPeersWrite()
        }
        let started = DispatchTime.now().uptimeNanoseconds
        let error = await write?.finish()
        let saveBackground = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000_000
        #expect(write != nil)
        #expect(error == nil)
        #expect(!store.hasUnsavedChanges)
        let reopened = try MessengerStore(directory: directory.url, limits: limits)
        #expect(reopened.sortedPeers == list)
        print("PEERINGEST announces=1000 ingestMain=\(ingest)s perAnnounce=\(ingest / 1000 * 1000)ms saveMain=\(saveMain)s saveBackground=\(saveBackground)s")
        #expect(ingest < 120)
    }
}
