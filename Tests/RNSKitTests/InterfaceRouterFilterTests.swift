// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

/// Packets and values shared by the `InterfaceRouter` tests.
enum RouterFixture {
    /// A fixed start time.
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    /// The first server.
    static let alpha: InterfaceID = "alpha"
    /// The second server.
    static let beta: InterfaceID = "beta"
    /// The third server.
    static let gamma: InterfaceID = "gamma"

    /// A 16-byte hash filled with `byte`.
    static func hash(_ byte: UInt8) -> Data {
        Data(repeating: byte, count: 16)
    }

    /// A packet built from its header fields, as a node would send it.
    static func packet(
        _ type: Packet.PacketType,
        destinationType: Packet.DestinationType = .single,
        hops: Int = 0,
        transportID: Data? = nil,
        destination: Data = hash(0xAB),
        context: UInt8 = 0,
        payload: Data = Data([0x01, 0x02, 0x03])
    ) throws -> Packet {
        var flags = destinationType.rawValue << 2 | type.rawValue
        if transportID != nil {
            flags |= 0x40 | 0x10
        }
        var raw = Data([flags, UInt8(hops)])
        if let transportID {
            raw.append(transportID)
        }
        raw.append(destination)
        raw.append(context)
        raw.append(payload)
        return try Packet(raw: raw)
    }

    /// A 10-byte announce random hash: 5 random-looking bytes, then the emission time.
    static func randomHash(emitted: UInt64, salt: UInt8 = 0x11) -> Data {
        var data = Data(repeating: salt, count: 5)
        for shift in stride(from: 32, through: 0, by: -8) {
            data.append(UInt8((emitted >> UInt64(shift)) & 0xFF))
        }
        return data
    }

    /// A router with the three servers connected.
    static func router(
        configuration: InterfaceRouter.Configuration = .messenger,
        localTransportID: Data? = nil
    ) -> InterfaceRouter {
        var router = InterfaceRouter(configuration: configuration, localTransportID: localTransportID)
        for interface in [alpha, beta, gamma] {
            router.interfaceConnected(interface)
        }
        return router
    }
}

@Suite("InterfaceRouter duplicate filter")
struct InterfaceRouterFilterTests {
    typealias F = RouterFixture

    @Test("A packet heard on two servers is processed once")
    func duplicateAcrossInterfaces() throws {
        var router = F.router()
        let packet = try F.packet(.data)
        #expect(router.filter(packet, on: F.alpha, at: F.start) == .accept)
        #expect(router.filter(packet, on: F.beta, at: F.start.addingTimeInterval(0.2)) == .duplicate)
        #expect(router.filter(packet, on: F.alpha, at: F.start.addingTimeInterval(1)) == .duplicate)
    }

    @Test("Hops and the transport header do not change the packet hash")
    func hashIgnoresHopsAndTransport() throws {
        let local = F.hash(0x77)
        var router = F.router(localTransportID: local)
        let direct = try F.packet(.data, hops: 1)
        let transported = try F.packet(.data, hops: 4, transportID: local)
        #expect(router.filter(direct, on: F.alpha, at: F.start) == .accept)
        #expect(router.filter(transported, on: F.beta, at: F.start) == .duplicate)
    }

    @Test("A repeated announce passes for the path table, as in the reference")
    func repeatedAnnounce() throws {
        var router = F.router()
        let announce = try F.packet(.announce, hops: 2, transportID: F.hash(0x01))
        #expect(router.filter(announce, on: F.alpha, at: F.start) == .accept)
        #expect(router.filter(announce, on: F.beta, at: F.start) == .acceptRepeatedAnnounce)
    }

    @Test("PLAIN and GROUP packets follow the reference rules")
    func plainAndGroup() throws {
        var router = F.router()
        let plainAnnounce = try F.packet(.announce, destinationType: .plain)
        #expect(router.filter(plainAnnounce, on: F.alpha, at: F.start) == .drop(.plainOrGroupAnnounce))
        let groupAnnounce = try F.packet(.announce, destinationType: .group)
        #expect(router.filter(groupAnnounce, on: F.alpha, at: F.start) == .drop(.plainOrGroupAnnounce))
        let farPlain = try F.packet(.data, destinationType: .plain, hops: 2)
        #expect(router.filter(farPlain, on: F.alpha, at: F.start) == .drop(.transportedPlainOrGroup))
        // A PLAIN packet one hop away is never filtered as a duplicate.
        let nearPlain = try F.packet(.data, destinationType: .plain, hops: 1)
        #expect(router.filter(nearPlain, on: F.alpha, at: F.start) == .accept)
        #expect(router.filter(nearPlain, on: F.beta, at: F.start) == .accept)
    }

    @Test("Link contexts that may repeat are never filtered")
    func linkContexts() throws {
        var router = F.router()
        for context in [LinkPacket.Context.keepalive, LinkPacket.Context.resource, LinkPacket.Context.resourceRequest,
                        LinkPacket.Context.resourceProof, LinkPacket.Context.cacheRequest, LinkPacket.Context.channel] {
            let packet = try F.packet(.data, destinationType: .link, context: context)
            #expect(router.filter(packet, on: F.alpha, at: F.start) == .accept)
            #expect(router.filter(packet, on: F.alpha, at: F.start) == .accept, "context \(context)")
        }
        let plainLinkData = try F.packet(.data, destinationType: .link, context: LinkPacket.Context.none)
        #expect(router.filter(plainLinkData, on: F.alpha, at: F.start) == .accept)
        #expect(router.filter(plainLinkData, on: F.alpha, at: F.start) == .duplicate)
    }

    @Test("A link request proof is not remembered, so a later copy still passes")
    func linkRequestProofNotRemembered() throws {
        var router = F.router()
        let proof = try F.packet(.proof, destinationType: .link, context: LinkPacket.Context.linkRequestProof)
        #expect(router.filter(proof, on: F.alpha, at: F.start) == .accept)
        #expect(router.filter(proof, on: F.beta, at: F.start) == .accept)
    }

    @Test("Packets in transport for another instance are dropped, announces are not")
    func foreignTransport() throws {
        var router = F.router(localTransportID: F.hash(0x77))
        let foreign = try F.packet(.data, hops: 1, transportID: F.hash(0x66))
        #expect(router.filter(foreign, on: F.alpha, at: F.start) == .drop(.foreignTransport))
        let announce = try F.packet(.announce, hops: 1, transportID: F.hash(0x66))
        #expect(router.filter(announce, on: F.alpha, at: F.start) == .accept)
    }

    @Test("Packets from an interface that is not online are dropped")
    func offlineInterface() throws {
        var router = F.router()
        router.interfaceDisconnected(F.beta)
        let packet = try F.packet(.data)
        #expect(router.filter(packet, on: F.beta, at: F.start) == .drop(.interfaceOffline))
        #expect(router.filter(packet, on: "unknown", at: F.start) == .drop(.interfaceOffline))
        // The dropped copy was not remembered.
        #expect(router.filter(packet, on: F.alpha, at: F.start) == .accept)
    }

    @Test("The hash filter keeps two generations and rotates at half its capacity")
    func generations() {
        var filter = PacketHashFilter(capacity: 8, generationLifetime: nil)
        let hashes = (0 ..< 12).map { Data([UInt8($0)]) }
        for hash in hashes.prefix(4) {
            let inserted = filter.insert(hash, at: F.start)
            #expect(inserted)
        }
        #expect(filter.count == 4)
        // The fifth insertion rotates: the first four move to the previous generation.
        let inserted = filter.insert(hashes[4], at: F.start)
        #expect(inserted)
        #expect(filter.contains(hashes[0]))
        for hash in hashes[5 ..< 8] {
            filter.insert(hash, at: F.start)
        }
        #expect(filter.count <= 8)
        // The ninth insertion rotates again: the first four are forgotten.
        filter.insert(hashes[8], at: F.start)
        #expect(!filter.contains(hashes[0]))
        #expect(filter.contains(hashes[4]))
        #expect(filter.contains(hashes[8]))
    }

    @Test("A hash refreshed from the previous generation stays filtered")
    func refresh() {
        var filter = PacketHashFilter(capacity: 4, generationLifetime: nil)
        let keep = Data([0xFF])
        filter.insert(keep, at: F.start)
        filter.insert(Data([1]), at: F.start)
        filter.insert(Data([2]), at: F.start)
        // Rotated: `keep` is in the previous generation; inserting it again is not new.
        let inserted = filter.insert(keep, at: F.start)
        #expect(!inserted)
        filter.insert(Data([3]), at: F.start)
        #expect(filter.contains(keep))
    }

    @Test("The hash filter also rotates by age")
    func ageRotation() {
        var filter = PacketHashFilter(capacity: 1000, generationLifetime: 60)
        let hash = Data([0x42])
        filter.insert(hash, at: F.start)
        filter.rotateIfNeeded(at: F.start.addingTimeInterval(59))
        #expect(filter.contains(hash))
        filter.rotateIfNeeded(at: F.start.addingTimeInterval(61))
        #expect(filter.contains(hash), "one rotation keeps it in the previous generation")
        filter.insert(Data([0x43]), at: F.start.addingTimeInterval(62))
        filter.rotateIfNeeded(at: F.start.addingTimeInterval(123))
        #expect(!filter.contains(hash))
    }

    @Test("A removed hash is accepted again")
    func removal() {
        var filter = PacketHashFilter()
        let hash = Data([0x01])
        filter.insert(hash, at: F.start)
        filter.remove(hash)
        #expect(!filter.contains(hash))
        let inserted = filter.insert(hash, at: F.start)
        #expect(inserted)
        filter.removeAll()
        #expect(filter.count == 0)
    }
}
