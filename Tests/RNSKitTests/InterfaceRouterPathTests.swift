// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("InterfaceRouter path table")
struct InterfaceRouterPathTests {
    typealias F = RouterFixture

    let peer = F.hash(0xAB)
    let nodeA = F.hash(0x0A)
    let nodeB = F.hash(0x0B)

    /// Learns an announce of `peer` on `interface`.
    @discardableResult
    func learn(
        _ router: inout InterfaceRouter,
        emitted: UInt64,
        salt: UInt8 = 0x11,
        hops: Int,
        from node: Data?,
        on interface: InterfaceID,
        at offset: TimeInterval = 0
    ) -> PathUpdate {
        router.learnPath(
            destination: peer,
            randomHash: F.randomHash(emitted: emitted, salt: salt),
            announceHops: hops,
            receivedFrom: node,
            on: interface,
            at: F.start.addingTimeInterval(offset)
        )
    }

    @Test("An unknown destination takes the announce's path; hops count as in the reference")
    func firstAnnounce() {
        var router = F.router()
        #expect(learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha) == .added)
        let entry = router.path(to: peer, at: F.start)
        #expect(entry?.interface == F.alpha)
        #expect(entry?.hops == 2)
        #expect(entry?.nextHop == nodeA)

        // Heard directly (no transport header, 0 hops): one hop away, plain broadcast header.
        let near = F.hash(0xCD)
        router.learnPath(destination: near, randomHash: F.randomHash(emitted: 5), announceHops: 0, receivedFrom: nil, on: F.beta, at: F.start)
        #expect(router.path(to: near, at: F.start)?.hops == 1)
        #expect(router.path(to: near, at: F.start)?.nextHop == nil)
        #expect(router.path(to: near, at: F.start)?.receivedFrom == near)
    }

    @Test("The same announce on a second server leaves the path where it was")
    func sameAnnounceElsewhere() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        #expect(learn(&router, emitted: 100, hops: 1, from: nodeB, on: F.beta) == .kept(.alreadyHeard))
        #expect(learn(&router, emitted: 100, hops: 0, from: nodeB, on: F.beta) == .kept(.alreadyHeard))
        #expect(router.path(to: peer, at: F.start)?.interface == F.alpha)
    }

    @Test("A newer announce with no more hops moves the path to its server")
    func newerEqualHops() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 2, from: nodeA, on: F.alpha)
        let update = learn(&router, emitted: 101, salt: 0x22, hops: 2, from: nodeB, on: F.beta, at: 10)
        #expect(update == .replaced(previousInterface: F.alpha, previousHops: 3, reason: .newerEmission))
        #expect(router.path(to: peer, at: F.start)?.interface == F.beta)
        #expect(router.path(to: peer, at: F.start)?.nextHop == nodeB)
        #expect(learn(&router, emitted: 102, salt: 0x33, hops: 0, from: nil, on: F.gamma) ==
            .replaced(previousInterface: F.beta, previousHops: 3, reason: .newerEmission))
    }

    @Test("An older or equally old announce never replaces a path, even with fewer hops")
    func olderFewerHops() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 4, from: nodeA, on: F.alpha)
        #expect(learn(&router, emitted: 99, salt: 0x22, hops: 1, from: nodeB, on: F.beta) == .kept(.notNewer))
        // Same emission second, different random hash: without interface gravity, no change.
        #expect(learn(&router, emitted: 100, salt: 0x33, hops: 1, from: nodeB, on: F.beta) == .kept(.notNewer))
        #expect(router.path(to: peer, at: F.start)?.interface == F.alpha)
    }

    @Test("More hops replace a valid path only when the announce is newer")
    func moreHops() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        #expect(learn(&router, emitted: 100, salt: 0x22, hops: 5, from: nodeB, on: F.beta) == .kept(.moreHopsNotNewer))
        #expect(learn(&router, emitted: 90, salt: 0x23, hops: 5, from: nodeB, on: F.beta) == .kept(.moreHopsNotNewer))
        #expect(learn(&router, emitted: 101, salt: 0x24, hops: 5, from: nodeB, on: F.beta) ==
            .replaced(previousInterface: F.alpha, previousHops: 2, reason: .newerEmissionMoreHops))
        #expect(router.path(to: peer, at: F.start)?.hops == 6)
    }

    @Test("An expired path is replaced by any new announce")
    func expiredPath() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        router.expirePath(peer)
        #expect(router.path(to: peer, at: F.start) == nil)
        // A copy of the announce already heard does not bring the path back.
        #expect(learn(&router, emitted: 100, hops: 3, from: nodeB, on: F.beta) == .kept(.alreadyHeard))
        #expect(learn(&router, emitted: 50, salt: 0x22, hops: 3, from: nodeB, on: F.beta) ==
            .replaced(previousInterface: F.alpha, previousHops: 2, reason: .expired))
        #expect(router.path(to: peer, at: F.start)?.interface == F.beta)
    }

    @Test("A path marked unresponsive yields to the same announce on another server")
    func unresponsivePath() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        // Not heard on another server yet, so the path stays until the announce arrives there
        // (`failedPathMoves` covers a server that heard it before).
        router.markPathUnresponsive(peer)
        #expect(router.path(to: peer, at: F.start)?.state == .unresponsive)
        #expect(learn(&router, emitted: 100, hops: 2, from: nodeB, on: F.beta) ==
            .replaced(previousInterface: F.alpha, previousHops: 2, reason: .unresponsivePath))
        #expect(router.path(to: peer, at: F.start)?.state == .unknown)
    }

    @Test("The emission check stops at the first random hash no older than the announce, as the reference does")
    func referenceEarlyStop() {
        var router = F.router()
        learn(&router, emitted: 200, salt: 0x01, hops: 2, from: nodeA, on: F.alpha)
        learn(&router, emitted: 300, salt: 0x02, hops: 2, from: nodeA, on: F.alpha)
        router.markPathUnresponsive(peer)
        // A full maximum would be 300 and keep the path; the reference compares with 200.
        #expect(learn(&router, emitted: 200, salt: 0x03, hops: 6, from: nodeB, on: F.beta) ==
            .replaced(previousInterface: F.alpha, previousHops: 3, reason: .unresponsivePath))
    }

    @Test("Announces beyond the hop limit and malformed random hashes are ignored")
    func limits() {
        var router = F.router()
        #expect(learn(&router, emitted: 1, hops: 128, from: nodeA, on: F.alpha) == .kept(.tooManyHops))
        #expect(learn(&router, emitted: 1, hops: 127, from: nodeA, on: F.alpha) == .added)
        let short = router.learnPath(destination: F.hash(0x01), randomHash: Data([1, 2, 3]), announceHops: 0, receivedFrom: nil, on: F.alpha, at: F.start)
        #expect(short == .kept(.malformed))
        let unknown = router.learnPath(destination: F.hash(0x02), randomHash: F.randomHash(emitted: 1), announceHops: 0, receivedFrom: nil, on: "nowhere", at: F.start)
        #expect(unknown == .kept(.unknownInterface))
    }

    @Test("At most 64 random hashes are kept per destination")
    func randomBlobCap() {
        var router = F.router()
        for index in 0 ..< 70 {
            learn(&router, emitted: UInt64(100 + index), salt: UInt8(index), hops: 1, from: nodeA, on: F.alpha)
        }
        #expect(router.path(to: peer, at: F.start)?.randomBlobs.count == PathTable.maximumRandomBlobs)
        #expect(router.path(to: peer, at: F.start)?.timebase == 169)
    }

    @Test("The emission time is read from the last five bytes of the random hash")
    func timebase() {
        #expect(PathTable.emissionTimebase(of: F.randomHash(emitted: 0x01_0203_0405)) == 0x01_0203_0405)
        #expect(PathTable.emissionTimebase(of: Data([1, 2])) == 0)
        let sliced = (Data([0xEE]) + F.randomHash(emitted: 77)).dropFirst()
        #expect(PathTable.emissionTimebase(of: sliced) == 77)
    }

    @Test("Packets follow the known path, or go to every online server")
    func routing() {
        var router = F.router()
        #expect(router.route(to: peer, at: F.start) == .unknown([F.alpha, F.beta, F.gamma]))
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.beta)
        #expect(router.route(to: peer, at: F.start) == .path(F.beta, hops: 2, nextHop: nodeA))
        #expect(router.path(to: peer, at: F.start)?.lastUsed == F.start)

        router.interfaceDisconnected(F.beta)
        #expect(router.route(to: peer, at: F.start) == .unknown([F.alpha, F.gamma]))
        #expect(router.route(to: peer, at: F.start).interfaces == [F.alpha, F.gamma])
        router.interfaceConnected(F.beta)
        #expect(router.route(to: peer, at: F.start) == .path(F.beta, hops: 2, nextHop: nodeA))

        router.removeInterface(F.beta)
        #expect(router.path(to: peer, at: F.start) == nil)
        #expect(router.route(to: peer, at: F.start) == .unknown([F.alpha, F.gamma]))
    }

    @Test("A path learned before a reconnection is not fresh")
    func freshness() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        #expect(router.hasFreshPath(to: peer, at: F.start))
        router.interfaceDisconnected(F.alpha)
        #expect(!router.hasFreshPath(to: peer, at: F.start))
        #expect(router.interfaceConnected(F.alpha) == 2)
        #expect(!router.hasFreshPath(to: peer, at: F.start))
        learn(&router, emitted: 101, salt: 0x22, hops: 1, from: nodeA, on: F.alpha, at: 5)
        #expect(router.hasFreshPath(to: peer, at: F.start.addingTimeInterval(5)))
    }

    @Test("After a reconnection the same announce makes the path fresh again, an older one does not")
    func sameAnnounceAfterReconnection() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        router.interfaceDisconnected(F.alpha)
        router.interfaceConnected(F.alpha)
        #expect(!learn(&router, emitted: 99, salt: 0x22, hops: 1, from: nodeA, on: F.alpha, at: 5).changedPath)
        #expect(!router.hasFreshPath(to: peer, at: F.start.addingTimeInterval(5)))
        #expect(learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha, at: 6) ==
            .replaced(previousInterface: F.alpha, previousHops: 2, reason: .serverUnavailable))
        #expect(router.hasFreshPath(to: peer, at: F.start.addingTimeInterval(6)))
    }

    @Test("A disconnected or removed server hands its paths to the best other server", arguments: [true, false])
    func pathsMoveToOtherServer(removed: Bool) {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        learn(&router, emitted: 100, hops: 4, from: nodeB, on: F.beta)
        learn(&router, emitted: 100, hops: 2, from: nodeB, on: F.gamma)
        #expect(router.path(to: peer, at: F.start)?.interface == F.alpha)
        if removed {
            router.removeInterface(F.alpha)
        } else {
            router.interfaceDisconnected(F.alpha)
        }
        #expect(router.path(to: peer, at: F.start)?.interface == F.gamma)
        #expect(router.path(to: peer, at: F.start)?.hops == 3)
        #expect(router.path(to: peer, at: F.start)?.nextHop == nodeB)
        #expect(router.hasFreshPath(to: peer, at: F.start))
        router.interfaceDisconnected(F.gamma)
        #expect(router.path(to: peer, at: F.start)?.interface == F.beta)
    }

    @Test("A path that failed moves to another server that heard the destination")
    func failedPathMoves() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        router.markPathUnresponsive(peer)
        #expect(router.path(to: peer, at: F.start)?.interface == F.alpha, "no other server knows it")
        learn(&router, emitted: 100, hops: 1, from: nodeB, on: F.beta)
        router.markPathUnresponsive(peer)
        #expect(router.path(to: peer, at: F.start)?.interface == F.beta)
        // A route from an earlier connection is not used.
        router.interfaceDisconnected(F.alpha)
        router.interfaceConnected(F.alpha)
        router.markPathUnresponsive(peer)
        #expect(router.path(to: peer, at: F.start)?.interface == F.beta)
    }

    @Test("Paths expire, and a proven delivery renews them")
    func expiry() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        let week = PathTable.defaultPathTimeout
        #expect(router.path(to: peer, at: F.start.addingTimeInterval(week)) != nil)
        #expect(router.path(to: peer, at: F.start.addingTimeInterval(week + 1)) == nil)
        router.markPathResponsive(peer, at: F.start.addingTimeInterval(week - 10))
        #expect(router.path(to: peer, at: F.start.addingTimeInterval(week + 1))?.state == .responsive)
        router.cull(at: F.start.addingTimeInterval(2 * week))
        #expect(router.paths.count == 0)
    }

    @Test("The reference drops never-used paths after the leaf linger; the messenger keeps them")
    func unusedLinger() {
        var reference = F.router(configuration: .reference)
        learn(&reference, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        let used = F.hash(0xEE)
        reference.learnPath(destination: used, randomHash: F.randomHash(emitted: 1), announceHops: 1, receivedFrom: nodeA, on: F.alpha, at: F.start)
        _ = reference.route(to: used, at: F.start)
        reference.cull(at: F.start.addingTimeInterval(PathTable.referenceUnusedPathLinger + 1))
        #expect(reference.path(to: peer, at: F.start) == nil)
        #expect(reference.path(to: used, at: F.start) != nil)

        var messenger = F.router(configuration: .messenger)
        learn(&messenger, emitted: 100, hops: 1, from: nodeA, on: F.alpha)
        messenger.cull(at: F.start.addingTimeInterval(PathTable.referenceUnusedPathLinger + 1))
        #expect(messenger.path(to: peer, at: F.start) != nil)
    }

    @Test("Over capacity, never-used paths go first")
    func capacity() {
        var table = PathTable(unusedPathLinger: nil, capacity: 2)
        let first = F.hash(0x01), second = F.hash(0x02), third = F.hash(0x03)
        table.learn(destination: first, randomHash: F.randomHash(emitted: 1), announceHops: 1, receivedFrom: nil, on: F.alpha, connection: 1, at: F.start)
        table.learn(destination: second, randomHash: F.randomHash(emitted: 1), announceHops: 1, receivedFrom: nil, on: F.alpha, connection: 1, at: F.start)
        table.markUsed(first, at: F.start)
        table.learn(destination: third, randomHash: F.randomHash(emitted: 1), announceHops: 1, receivedFrom: nil, on: F.alpha, connection: 1, at: F.start)
        #expect(table.count == 2)
        #expect(table.path(to: first, at: F.start) != nil)
        #expect(table.path(to: second, at: F.start) == nil)
        #expect(table.path(to: third, at: F.start) != nil)
    }

    @Test("Destinations heard per server are counted for the server list")
    func heardBookkeeping() {
        var router = F.router()
        learn(&router, emitted: 100, hops: 1, from: nodeA, on: F.alpha, at: 0)
        learn(&router, emitted: 100, hops: 1, from: nodeB, on: F.beta, at: 30)
        router.learnPath(destination: F.hash(0x01), randomHash: F.randomHash(emitted: 1), announceHops: 1, receivedFrom: nodeB, on: F.beta, at: F.start.addingTimeInterval(60))
        #expect(router.destinations(heardOn: F.alpha, since: F.start) == [peer])
        #expect(router.destinations(heardOn: F.beta, since: F.start) == [F.hash(0x01), peer])
        #expect(router.destinations(heardOn: F.beta, since: F.start.addingTimeInterval(45)) == [F.hash(0x01)])
        #expect(router.lastAnnounceHeard(on: F.beta) == F.start.addingTimeInterval(60))
        #expect(router.lastHeard(peer, on: F.alpha) == F.start)
        #expect(router.lastAnnounceHeard(on: F.gamma) == nil)
    }

    @Test("A real announce from the fixtures updates the path through its packet fields")
    func realAnnounce() throws {
        let vector = try Vectors.load().announce(named: "lxmf_delivery_empty_name")
        let packet = try Packet(raw: try bytes(vector.raw))
        let announce = try Announce(packet: packet)
        var router = F.router()
        #expect(router.filter(packet, on: F.alpha, at: F.start) == .accept)
        #expect(router.learnPath(from: packet, announce: announce, on: F.alpha, at: F.start) == .added)
        let entry = router.path(to: announce.destinationHash, at: F.start)
        #expect(entry?.hops == packet.hops + 1)
        #expect(entry?.receivedFrom == (packet.transportID ?? announce.destinationHash))
        #expect(router.filter(packet, on: F.beta, at: F.start) == .acceptRepeatedAnnounce)
        #expect(router.learnPath(from: packet, announce: announce, on: F.beta, at: F.start) == .kept(.alreadyHeard))
    }
}
