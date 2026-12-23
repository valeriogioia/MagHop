// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@Suite("The send queue of a connection")
struct SendQueueTests {
    let link = Data(repeating: 0x4C, count: 16)
    let other = Data(repeating: 0x4D, count: 16)

    /// A packet of a link with `context`.
    private func packet(_ context: UInt8, on link: Data, count: Int = 100, tag: UInt8 = 0) -> OutgoingPacket {
        let raw = LinkPacket.build(destination: link, packetType: .data, context: context, payload: Data(repeating: tag, count: count))
        return OutgoingPacket(raw: raw, purpose: .link("LINK PACKET"))
    }

    @Test("Parts of a resource and its hashmap updates let everything else pass, and keep their order")
    func lanes() async throws {
        let queue = SendQueue()
        let first = packet(LinkPacket.Context.resource, on: link, count: 10_000, tag: 1)
        let update = packet(LinkPacket.Context.resourceHashmapUpdate, on: link, tag: 2)
        let second = packet(LinkPacket.Context.resource, on: link, count: 10_000, tag: 3)
        let request = packet(LinkPacket.Context.resourceRequest, on: link, tag: 4)
        let keepalive = packet(LinkPacket.Context.keepalive, on: other, tag: 5)
        for item in [first, update, second, request, keepalive] {
            queue.add(item)
        }
        #expect(queue.holdsParts(of: link))
        #expect(!queue.holdsParts(of: other))
        #expect(queue.waitingBytes(of: link) == [first, update, second].reduce(0) { $0 + $1.raw.count })
        #expect(queue.waitingBytes(of: other) == 0)
        // The first write takes the small packets and what fits of the parts.
        #expect(await queue.nextBatch()?.map(\.raw) == [request, keepalive, first, update].map(\.raw))
        #expect(queue.waitingBytes(of: link) == second.raw.count)
        // A short packet that comes now still goes before the rest of the parts.
        queue.add(keepalive)
        #expect(await queue.nextBatch()?.map(\.raw) == [keepalive, second].map(\.raw))
        #expect(!queue.holdsParts(of: link))
    }

    @Test("A packet longer than a write goes alone, and closing a link drops only its parts")
    func sizesAndDrops() async throws {
        let queue = SendQueue()
        let long = packet(LinkPacket.Context.resource, on: link, count: SendQueue.batchSize)
        let mine = packet(LinkPacket.Context.resource, on: link)
        let theirs = packet(LinkPacket.Context.resource, on: other)
        for item in [long, mine, theirs] { queue.add(item) }
        #expect(await queue.nextBatch()?.count == 1)
        queue.dropParts(of: link)
        #expect(await queue.nextBatch()?.map(\.raw) == [theirs.raw])
    }

    @Test("Once a round was slow, large parts leave at the measured rate, and a short packet passes them at once")
    func pacing() async throws {
        let queue = SendQueue()
        // One round of 32 kB that took a quarter of a second: about 130 kB/s.
        for _ in 0 ..< 2 { queue.add(packet(LinkPacket.Context.resource, on: link, count: 16_000)) }
        for _ in 0 ..< 2 { #expect(await queue.nextBatch()?.count == 1) }
        try await Task.sleep(for: .milliseconds(250))
        queue.noteAnswer(on: link, rtt: 0)

        for _ in 0 ..< 6 { queue.add(packet(LinkPacket.Context.resource, on: link, count: 16_000)) }
        let start = ContinuousClock.now
        // Two parts may run ahead; the third one has to wait for the connection.
        #expect(await queue.nextBatch()?.count == 1)
        #expect(await queue.nextBatch()?.count == 1)
        let short = packet(LinkPacket.Context.none, on: other, tag: 7)
        Task {
            try? await Task.sleep(for: .milliseconds(5))
            queue.add(short)
        }
        let passed = await queue.nextBatch()
        #expect(passed?.first?.raw == short.raw)
        // On a busy machine the short packet may come late enough to leave together with the third part.
        var parts = 2 + (passed?.filter { $0.bulkLink != nil }.count ?? 0)
        while parts < 6 { parts += await queue.nextBatch()?.filter { $0.bulkLink != nil }.count ?? 6 }
        // Six parts at 130 kB/s take 0.74 s, less the 0.2 s they may run ahead. A busy machine
        // measures a lower rate and only takes longer.
        #expect(ContinuousClock.now - start > .milliseconds(350))

        // The end of the queue holds nothing back.
        for _ in 0 ..< 3 { queue.add(packet(LinkPacket.Context.resource, on: link, count: 16_000)) }
        queue.finish()
        var rest = 0
        while let batch = await queue.nextBatch() { rest += batch.count }
        #expect(rest == 3)
    }

    @Test("A fast round holds nothing back, and small parts are never held back")
    func noPacing() async throws {
        let queue = SendQueue()
        for _ in 0 ..< 2 { queue.add(packet(LinkPacket.Context.resource, on: link, count: 16_000)) }
        for _ in 0 ..< 2 { _ = await queue.nextBatch() }
        // The answer came within the round trip.
        queue.noteAnswer(on: link, rtt: 60)
        for _ in 0 ..< 75 { queue.add(packet(LinkPacket.Context.resource, on: link, count: 16_000)) }
        let start = ContinuousClock.now
        for _ in 0 ..< 75 { _ = await queue.nextBatch() }
        #expect(ContinuousClock.now - start < .seconds(1))

        let slow = SendQueue()
        slow.add(packet(LinkPacket.Context.resource, on: link, count: 16_000))
        _ = await slow.nextBatch()
        try await Task.sleep(for: .milliseconds(300))
        slow.noteAnswer(on: link, rtt: 0)
        for _ in 0 ..< 75 { slow.add(packet(LinkPacket.Context.resource, on: other, count: 400)) }
        let second = ContinuousClock.now
        var taken = 0
        while taken < 75 { taken += await slow.nextBatch()?.count ?? 75 }
        #expect(ContinuousClock.now - second < .seconds(1))
    }

    @Test("The reader waits for a packet, gets what is left after the end, and stops when cancelled")
    func waiting() async throws {
        let queue = SendQueue()
        let reader = Task { () -> Int in
            var count = 0
            while let batch = await queue.nextBatch() { count += batch.count }
            return count
        }
        for tag in 0 ..< UInt8(200) {
            queue.add(packet(LinkPacket.Context.resource, on: link, count: 1_000, tag: tag))
            if tag % 50 == 0 { try await Task.sleep(for: .milliseconds(2)) }
        }
        queue.finish()
        #expect(!queue.add(packet(LinkPacket.Context.none, on: link)))
        #expect(await reader.value == 200)

        let idle = SendQueue()
        let waiting = Task { await idle.nextBatch() == nil }
        try await Task.sleep(for: .milliseconds(20))
        waiting.cancel()
        #expect(await waiting.value)
    }
}
