// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit
import Testing

@Suite("LXMF source filter")
struct LXMFSourceFilterTests {
    let start = Date(timeIntervalSince1970: 1_796_901_000)
    let recipient = try! Identity(privateKey: Data((0 ..< 64).map { UInt8(truncatingIfNeeded: $0 &* 11 &+ 5) }))
    let blocked = Data(repeating: 0xB0, count: 16)
    let allowed = Data(repeating: 0xA1, count: 16)

    /// A packed LXMF message layout from `source`: destination, source, then filler.
    func packed(from source: Data, size: Int = 200) -> Data {
        var generator = SeededGenerator(seed: UInt64(size))
        return recipient.destinationHash(for: .lxmfDelivery) + source + generator.data(count: max(0, size - 32))
    }

    /// A responder that receives resources and refuses `blocked`.
    func responder(maximumResourceSize: Int = 1_000_000) -> LinkResponder {
        var responder = LinkResponder(
            identity: recipient, linkCost: 3.25, rejectResources: false, maximumResourceSize: maximumResourceSize
        )
        responder.refusedSources = LXMFSourceFilter(blockedSources: [blocked])
        return responder
    }

    @Test("The source is read from bytes 16 to 32, without reading past short input")
    func sourceHash() {
        let filter = LXMFSourceFilter(blockedSources: [blocked, Data([1, 2, 3])])
        #expect(filter.blockedSources == [blocked])
        #expect(LXMFSourceFilter.sourceHash(ofPacked: packed(from: blocked)) == blocked)
        #expect(filter.refuses(packed: packed(from: blocked)))
        #expect(!filter.refuses(packed: packed(from: allowed)))
        for length in 0..<32 {
            #expect(LXMFSourceFilter.sourceHash(ofPacked: Data(repeating: 0xB0, count: length)) == nil)
            #expect(!filter.refuses(packed: Data(repeating: 0xB0, count: length)))
        }
        // A slice that does not start at index 0.
        let framed = Data([9, 9, 9]) + packed(from: blocked)
        #expect(filter.refuses(packed: framed.dropFirst(3)))
        #expect(!LXMFSourceFilter().refuses(packed: packed(from: blocked)))
    }

    @Test("A data packet from a refused source gets no proof and no data event; others are proved")
    func dataPackets() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let refused = try pair.initiator.send(packed(from: blocked), at: pair.now)
        pair.absorb(refused.output)
        pair.run()
        #expect(!pair.responderEvents.contains { if case .data = $0 { true } else { false } })
        #expect(pair.responderEvents.contains(.dropped(linkID: pair.initiator.linkID, reason: "data from a refused source")))
        #expect(!pair.initiatorTransfers.contains(.packetDelivered(packetHash: refused.packetHash)))

        let accepted = try pair.initiator.send(packed(from: allowed), at: pair.now)
        pair.absorb(accepted.output)
        pair.run()
        #expect(pair.initiatorTransfers.contains(.packetDelivered(packetHash: accepted.packetHash)))
    }

    @Test("A change of the filter applies to links already open, both ways")
    func changeAppliesToOpenLinks() throws {
        var open = LinkResponder(identity: recipient, linkCost: 3.25, rejectResources: false)
        open.refusedSources = LXMFSourceFilter()
        var pair = try LinkPair.open(responder: open, recipient: recipient, at: start)
        pair.responder.refusedSources = LXMFSourceFilter(blockedSources: [blocked])
        #expect(pair.responder.sessions[pair.initiator.linkID]?.transfers.configuration.refusedSources.blockedSources == [blocked])
        let refused = try pair.initiator.send(packed(from: blocked), at: pair.now)
        pair.absorb(refused.output)
        pair.run()
        #expect(!pair.initiatorTransfers.contains(.packetDelivered(packetHash: refused.packetHash)))

        // Unblocking resumes future exchanges only.
        pair.responder.refusedSources = LXMFSourceFilter()
        let later = try pair.initiator.send(packed(from: blocked, size: 180), at: pair.now)
        pair.absorb(later.output)
        pair.run()
        #expect(pair.initiatorTransfers.contains(.packetDelivered(packetHash: later.packetHash)))
    }

    @Test("A resource from a refused source is dropped without its proof; others are received")
    func resources() throws {
        var pair = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let refused = try pair.initiator.sendResource(packed(from: blocked, size: 5_000), at: pair.now)
        pair.absorb(refused.output)
        pair.run()
        #expect(pair.receivedByResponder.isEmpty)
        #expect(pair.responderTransfers.contains(.resourceFailed(hash: refused.hash, outgoing: false, .rejected)))
        #expect(!pair.initiatorTransfers.contains(.resourceSent(hash: refused.hash)))

        // The sender waits for the missing proof; another link carries an allowed source.
        var other = try LinkPair.open(responder: responder(), recipient: recipient, at: start)
        let accepted = try other.initiator.sendResource(packed(from: allowed, size: 5_000), at: other.now)
        other.absorb(accepted.output)
        other.run()
        #expect(other.receivedByResponder.count == 1)
        #expect(other.initiatorTransfers.contains(.resourceSent(hash: accepted.hash)))
    }

    @Test("A split resource from a refused source is dropped at its first segment, later segments silently")
    func splitResource() throws {
        var pair = try LinkPair.open(responder: responder(maximumResourceSize: 3_000_000), recipient: recipient, at: start)
        let size = ResourceTransfer.maximumEfficientSize + 50_000
        let refused = try pair.initiator.sendResource(packed(from: blocked, size: size), at: pair.now)
        pair.absorb(refused.output)
        pair.run()
        pair.tick(by: 5)
        #expect(pair.receivedByResponder.isEmpty)
        #expect(pair.responderTransfers.contains { event in
            if case .resourceFailed(_, false, .rejected) = event { return true }
            return false
        })
        #expect(!pair.initiatorTransfers.contains(.resourceSent(hash: refused.hash)))
    }
}
