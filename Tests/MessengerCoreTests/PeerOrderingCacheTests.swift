// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// Checks that the peer order the store keeps up to date matches a full sort after every kind
/// of change, and that `peers.json` written off the main actor keeps every change.
@Suite("Store peer order and background peer writes")
struct PeerOrderingCacheTests {
    /// A 16-byte destination made from `index`.
    static func destination(_ index: Int) -> Data {
        var bytes = [UInt8](repeating: 0x3C, count: 16)
        bytes[0] = UInt8(truncatingIfNeeded: index)
        return Data(bytes)
    }

    /// An announce of peer `index` heard at `at`.
    static func announcement(_ index: Int, at: Date, name: String? = nil) -> PeerAnnouncement {
        let destination = destination(index)
        return PeerAnnouncement(
            destination: destination, displayName: name, identityHash: destination, heardAt: at, hops: index % 4,
            rawPacket: Data([0x01]) + destination
        )
    }

    @Test("The kept order matches a full sort after announces, messages, trims and pruning")
    func orderMatchesFullSort() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(
            directory: directory.url, limits: StoreLimits(peers: 60, peersAfterEviction: 45, strangerRetention: 500)
        )
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        _ = store.sortedPeers
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        /// A deterministic pseudo-random number below `bound`.
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        for step in 0..<1500 {
            let index = next(90)
            let at = base.addingTimeInterval(Double(next(1000)))
            switch next(10) {
            case 0:
                _ = store.addOutbound(id: UUID(), to: Self.destination(index), text: "Hello", at: at)
            case 1:
                store.markRead(Self.destination(index))
            case 2 where step % 50 == 0:
                store.pruneStrangers(now: base.addingTimeInterval(1200))
            default:
                // Equal times and older announces exercise the ties and the "fill in" path.
                store.recordAnnouncement(Self.announcement(index, at: at, name: next(3) == 0 ? nil : "Peer \(step)"))
            }
            #expect(store.sortedPeers == PeerOrdering.sorted(store.peers), "step \(step)")
        }
        // Peers in a conversation are never trimmed, so only the strangers keep the count down.
        #expect(store.sortedPeers.count <= 90)
    }

    @Test("Peers written off the main actor reach the disk, and a later flush waits for them")
    func backgroundWrite() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<20 {
            store.recordAnnouncement(Self.announcement(index, at: base.addingTimeInterval(Double(index))))
        }
        try store.flush(includingPeers: false)
        #expect(store.hasUnsavedChanges)
        let write = try #require(store.startPeersWrite())
        #expect(!store.hasUnsavedChanges)
        #expect(store.startPeersWrite() == nil)
        // A newer change written synchronously is not overtaken by the write still queued.
        store.recordAnnouncement(Self.announcement(99, at: base.addingTimeInterval(500)))
        try store.flush()
        #expect(await write.finish() == nil)
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.sortedPeers == store.sortedPeers)
        #expect(reopened.sortedPeers.count == 21)
    }

    @Test("A failed background write is retried by the next flush")
    func failedBackgroundWrite() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.recordAnnouncement(Self.announcement(1, at: Date(timeIntervalSince1970: 1_800_000_000)))
        // A non-empty directory in place of the file makes the atomic write fail.
        let blocker = directory.url.appendingPathComponent("peers.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data([1]).write(to: blocker.appendingPathComponent("keep"))
        let write = try #require(store.startPeersWrite())
        #expect(await write.finish() != nil)
        #expect(store.hasUnsavedChanges)

        try FileManager.default.removeItem(at: blocker)
        try store.flush()
        #expect(!store.hasUnsavedChanges)
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.peers.count == 1)
    }
}
