// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Testing
@testable import RNSKit

@Suite("Losses of a resource: the window and the wait")
struct ResourceLossTests {
    /// A route with a delay, a rate, and a node that drops packets, in simulated time.
    struct Route {
        /// The round trip, in seconds; each one takes 0.7 to 1.6 times as long.
        var rtt: TimeInterval
        /// Bytes per second from the sender to the node.
        var rate: Double
        /// Bytes the node holds for the receiver; nil for a node that never overflows.
        var buffer: Int?
        /// Free bytes the node wants before it takes a packet.
        var reserve = 0
        /// Seconds until the room of a packet is free again.
        var release: ClosedRange<Double> = 0 ... 0
        /// The chance that a packet is lost whatever the buffer holds.
        var loss = 0.0
        /// Extra seconds that some packets take, and all behind them.
        var stall = 0.0
        /// The chance of a packet to take them.
        var stallChance = 0.02
        /// The MTU of the link.
        var mtu = LinkRequest.defaultMTU
        /// Whether losses are noticed only once a second, as before.
        var ticksOnly = false
    }

    /// What a transfer over a route took.
    struct Outcome {
        var seconds: TimeInterval = 0
        var requests = 0
        var partsSent = 0
        var parts = 0
        var losses = 0
        var windows: [Int] = []
        /// Parts sent for each part of the resource.
        var sentShare: Double { Double(partsSent) / Double(max(1, parts)) }
    }

    /// Sends `size` random bytes over `route` with the real sender and receiver.
    func transfer(_ size: Int, over route: Route, seed: UInt64 = 1) throws -> Outcome {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        let start = Date(timeIntervalSince1970: 1_000)
        let data = resourceBytes("loss \(seed)", count: size)
        var sender = try ResourceSender(data: data, cipher: cipher, mtu: route.mtu, linkRTT: route.rtt)
        _ = sender.advertise(at: start)
        var receiver = try ResourceReceiver(
            advertisement: sender.advertisement, cipher: cipher, mtu: route.mtu, linkRTT: route.rtt, maximumSize: 25_000_000, at: start
        )
        var dice = SeededGenerator(seed: seed)
        var outcome = Outcome(parts: receiver.partCount)
        var now = start
        var nodeFree = start
        var lastArrival = start
        var held: [(until: Date, bytes: Int)] = []
        var toReceiver: [(at: Date, packet: Packet)] = []

        /// Hands requests to the sender, and its answer to the node.
        func send(_ packets: [Data]) throws {
            for raw in packets {
                outcome.requests += 1
                outcome.windows.append(receiver.window)
                let request = try Packet(raw: raw)
                let delay = route.rtt / 2 * Double.random(in: 0.7 ... 1.6, using: &dice)
                let plaintext = try #require(cipher.decrypt(request.data))
                let reachesSender = now.addingTimeInterval(delay)
                for part in sender.handleRequest(plaintext: plaintext, packetHash: request.packetHash, at: reachesSender) {
                    let packet = try Packet(raw: part)
                    if packet.context == LinkPacket.Context.resource { outcome.partsSent += 1 }
                    nodeFree = max(nodeFree, reachesSender).addingTimeInterval(Double(part.count) / route.rate)
                    if route.stall > 0, Double.random(in: 0 ... 1, using: &dice) < route.stallChance { nodeFree += route.stall }
                    held.removeAll { $0.until <= nodeFree }
                    if Double.random(in: 0 ... 1, using: &dice) < route.loss { continue }
                    if let buffer = route.buffer, buffer - held.reduce(0, { $0 + $1.bytes }) < route.reserve { continue }
                    held.append((nodeFree.addingTimeInterval(Double.random(in: route.release, using: &dice)), part.count))
                    lastArrival = max(lastArrival, nodeFree.addingTimeInterval(delay))
                    toReceiver.append((lastArrival, packet))
                }
            }
        }

        try send(receiver.start(at: now))
        while case .transferring = receiver.state, outcome.requests < 20_000 {
            var deadline = try #require(receiver.deadline)
            if route.ticksOnly { deadline = Date(timeIntervalSince1970: deadline.timeIntervalSince1970.rounded(.up)) }
            if let next = toReceiver.first, next.at <= deadline {
                toReceiver.removeFirst()
                now = max(now, next.at)
                if next.packet.context == LinkPacket.Context.resource {
                    try send(receiver.receivePart(next.packet.data, packetLength: 0, at: now).packets.filter { receiver.state == .transferring || $0.isEmpty })
                } else {
                    let plaintext = try #require(cipher.decrypt(next.packet.data))
                    try send(receiver.handleHashmapUpdate(plaintext: plaintext, at: now).packets)
                }
            } else {
                now = max(now, deadline)
                outcome.losses += 1
                try send(receiver.tick(at: now).packets)
            }
        }
        #expect(receiver.state == .complete)
        outcome.seconds = now.timeIntervalSince(start)
        return outcome
    }

    /// A small node that drops what does not fit its buffer of a few kilobytes.
    let smallNode = Route(rtt: 0.3, rate: 150_000, buffer: 5_744, reserve: 2_800, release: 0.02 ... 0.25)

    /// The first request is lost on a slow link. The sender repeats its advertisement, which brings the
    /// request again long before our own wait ends, but not within a round trip and not once parts came.
    @Test func repeatsALostFirstRequest() throws {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        let start = Date(timeIntervalSince1970: 1_000)
        var sender = try ResourceSender(data: resourceBytes("first request", count: 1_500), cipher: cipher, linkRTT: 1.3)
        _ = sender.advertise(at: start)
        var receiver = try ResourceReceiver(
            advertisement: sender.advertisement, cipher: cipher, linkRTT: 1.3, establishmentCost: 300, maximumSize: 10_000,
            asksAgainEarly: true, at: start
        )
        let first = try #require(receiver.start(at: start).first)
        #expect(receiver.handleRepeatedAdvertisement(at: start.addingTimeInterval(1)).isEmpty)
        let repeated = start.addingTimeInterval(8)
        #expect(try #require(receiver.deadline) > repeated)
        let packets = receiver.handleRepeatedAdvertisement(at: repeated)
        #expect(packets.count == 1)
        let request = try Packet(raw: try #require(packets.first))
        let plaintext = try #require(cipher.decrypt(request.data))
        #expect(try plaintext == cipher.decrypt(Packet(raw: first).data))
        let parts = sender.handleRequest(plaintext: plaintext, packetHash: request.packetHash, at: repeated)
        #expect(!parts.isEmpty)
        for part in parts {
            _ = receiver.receivePart(try Packet(raw: part).data, packetLength: part.count, at: repeated.addingTimeInterval(2))
        }
        #expect(receiver.receivedCount > 0)
        #expect(receiver.handleRepeatedAdvertisement(at: repeated.addingTimeInterval(20)).isEmpty)
    }

    @Test("Behind a node with a small buffer the window settles below what it holds, and few parts are lost",
          arguments: [500, 1_064])
    func smallBuffer(mtu: Int) throws {
        var route = smallNode
        route.mtu = mtu
        for seed in 1 ... 3 as ClosedRange<UInt64> {
            let outcome = try transfer(300_000, over: route, seed: seed)
            // Growing by one part after each round, a window lost some every 8 to 10 rounds: 30 to 40 times here.
            #expect(outcome.losses <= 14, "\(outcome.losses) losses, seed \(seed)")
            #expect(outcome.sentShare < 1.06)
            #expect(outcome.seconds < 60, "\(outcome.seconds) s")
            let late = outcome.windows.suffix(outcome.windows.count / 2)
            #expect(Double(late.reduce(0, +)) / Double(late.count) * Double(mtu) < 6_500)
        }
    }

    @Test("Losses that do not come from the window leave it large")
    func randomLosses() throws {
        let route = Route(rtt: 0.08, rate: 2_000_000, loss: 0.01)
        for seed in 1 ... 3 as ClosedRange<UInt64> {
            let outcome = try transfer(900_000, over: route, seed: seed)
            #expect((outcome.windows.suffix(20).max() ?? 0) >= 20, "windows \(outcome.windows.suffix(20))")
            #expect(outcome.sentShare < 1.05)
        }
    }

    @Test("Without losses nothing changes: the slow start reaches the largest window")
    func noLosses() throws {
        let outcome = try transfer(900_000, over: Route(rtt: 0.08, rate: 2_000_000))
        #expect(outcome.losses == 0)
        #expect(outcome.sentShare == 1)
        #expect(outcome.windows.max() == ResourceTransfer.maximumWindowFast)
    }

    @Test("A slow or radio link with pauses gets no early repeats", arguments: [
        Route(rtt: 2, rate: 1_000, stall: 1), Route(rtt: 6, rate: 125, stall: 8), Route(rtt: 0.4, rate: 6_000, stall: 0.8),
    ])
    func slowLinks(route: Route) throws {
        for seed in 1 ... 5 as ClosedRange<UInt64> {
            let outcome = try transfer(40_000, over: route, seed: seed)
            #expect(outcome.sentShare < 1.06, "\(outcome.sentShare) parts sent for each, \(outcome.losses) repeats, seed \(seed)")
        }
    }

    @Test("On a fast link with pauses of 100 to 200 ms no part is asked for twice", arguments: [0.1, 0.15, 0.2], [500, 1_064, 16_384])
    func fastLinkWithPauses(pause: TimeInterval, mtu: Int) throws {
        // The parts of a round follow each other within microseconds, so their gaps say nothing about a pause.
        let route = Route(rtt: 0.03, rate: 20_000_000, stall: pause, stallChance: mtu > 10_000 ? 0.05 : 0.002, mtu: mtu)
        for seed in 1 ... 5 as ClosedRange<UInt64> {
            let outcome = try transfer(900_000, over: route, seed: seed)
            #expect(outcome.sentShare < 1.005, "\(outcome.losses) repeats, seed \(seed)")
            #expect(outcome.losses <= 1)
        }
    }

    /// Four long parts by radio. One in the middle is lost: the last one shows it after a round trip. The
    /// last one is lost: the sender asks for the proof, which brings the request before our own wait ends.
    @Test(arguments: [1, 3]) func noticesALossByRadioSoon(lost: Int) throws {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        let start = Date(timeIntervalSince1970: 1_000)
        var sender = try ResourceSender(data: resourceBytes("by radio", count: 1_800), cipher: cipher, linkRTT: 4)
        _ = sender.advertise(at: start)
        var receiver = try ResourceReceiver(
            advertisement: sender.advertisement, cipher: cipher, linkRTT: 4, establishmentCost: 300, maximumSize: 10_000,
            asksAgainEarly: true, at: start
        )
        let request = try Packet(raw: try #require(receiver.start(at: start).first))
        let parts = sender.handleRequest(
            plaintext: try #require(cipher.decrypt(request.data)), packetHash: request.packetHash, at: start
        )
        #expect(parts.count == 4)
        var now = start.addingTimeInterval(2)
        for (index, part) in parts.enumerated() {
            now += 5
            guard index != lost else { continue }
            _ = receiver.receivePart(try Packet(raw: part).data, packetLength: part.count, at: now)
            #expect(receiver.handleProofQuery(at: now.addingTimeInterval(3)).isEmpty, "parts still come")
        }
        let wait = try #require(receiver.deadline).timeIntervalSince(now)
        var packets: [Data]
        if lost == 3 {
            #expect(wait > 20)
            packets = receiver.handleProofQuery(at: now.addingTimeInterval(15))
            #expect(receiver.handleProofQuery(at: now.addingTimeInterval(16)).isEmpty, "once in a round trip")
        } else {
            #expect(wait >= 4 && wait <= 10, "\(wait) s")
            packets = receiver.tick(at: now.addingTimeInterval(wait)).packets
        }
        let again = try Packet(raw: try #require(packets.first))
        let missing = sender.handleRequest(
            plaintext: try #require(cipher.decrypt(again.data)), packetHash: again.packetHash, at: now.addingTimeInterval(20)
        )
        #expect(missing == [parts[lost]])
        packets = receiver.receivePart(try Packet(raw: missing[0]).data, packetLength: 0, at: now.addingTimeInterval(25)).packets
        #expect(receiver.state == .complete && packets.count == 1)
    }

    /// Over a server nothing of the above holds: a repeated advertisement and a query for the proof bring no
    /// packet, and a few long parts are waited for in full.
    @Test func waitsAsBeforeOverAServer() throws {
        let cipher = try LinkCipher(linkID: Data(repeating: 7, count: 16), derivedKey: Data(repeating: 9, count: 64))
        let start = Date(timeIntervalSince1970: 1_000)
        var sender = try ResourceSender(data: resourceBytes("by server", count: 1_800), cipher: cipher, linkRTT: 4)
        _ = sender.advertise(at: start)
        var receivers = try [false, true].map { early in
            try ResourceReceiver(
                advertisement: sender.advertisement, cipher: cipher, linkRTT: 4, establishmentCost: 300, maximumSize: 10_000,
                asksAgainEarly: early, at: start
            )
        }
        let requests = receivers.indices.map { receivers[$0].start(at: start) }
        #expect(receivers[0].deadline == receivers[1].deadline)
        let late = start.addingTimeInterval(9)
        #expect(receivers[0].handleRepeatedAdvertisement(at: late).isEmpty)
        #expect(receivers[0].handleProofQuery(at: late).isEmpty)
        let request = try Packet(raw: try #require(requests[0].first))
        let parts = sender.handleRequest(
            plaintext: try #require(cipher.decrypt(request.data)), packetHash: request.packetHash, at: start
        )
        var now = start.addingTimeInterval(2)
        for (index, part) in parts.enumerated() where index != 1 {
            now += 5
            for receiver in receivers.indices {
                _ = receivers[receiver].receivePart(try Packet(raw: part).data, packetLength: part.count, at: now)
            }
        }
        let waits = try receivers.map { try #require($0.deadline).timeIntervalSince(now) }
        #expect(waits[1] <= 10 && waits[0] > 2 * waits[1], "\(waits)")
        #expect(receivers[0].handleProofQuery(at: now.addingTimeInterval(waits[0] - 1)).isEmpty)
        #expect(receivers[0].tick(at: now.addingTimeInterval(waits[0] - 1)).packets.isEmpty)
        #expect(receivers[0].tick(at: now.addingTimeInterval(waits[0])).packets.count == 1)
    }

    @Test("A pause taken for a loss is taken back, and the next one as long is waited out")
    func pauseTakenBack() {
        let partSize = LinkPacket.resourcePartSize(mtu: LinkRequest.defaultMTU)
        var flow = ResourceWindowController(partSize: partSize, linkRTT: 0.03, initialThroughput: 600_000)
        for _ in 0 ..< 10 { flow.recordRTT(0.03) }
        for _ in 0 ..< 40 { flow.recordGap(0.000_05) }
        for _ in 0 ..< 5 { flow.recordCompletedRound(bytes: 20 * partSize, duration: 0.05, parts: 20) }
        let shortest = flow.silenceTimeout(outstandingBytes: 35 * partSize, lastPartArrived: false) ?? 0
        #expect(shortest >= ResourceWindowController.timeoutFloor)
        let before = flow
        flow.recordLoss(parts: 40, arrived: 5, wait: 0.5)
        #expect(!flow.inSlowStart && flow.window < before.window && flow.losses.hasLosses)
        flow.recordEarlyRepeat(after: 0.5, before: before)
        #expect(flow.inSlowStart && flow.window == before.window && !flow.losses.hasLosses)
        for last in [false, true] {
            #expect((flow.silenceTimeout(outstandingBytes: partSize, lastPartArrived: last) ?? 0) >= 1)
        }
        #expect(flow.timeout(outstandingBytes: partSize, awaitingHashmap: false, retriesUsed: 0) >= 1)
        for _ in 0 ..< 40 { flow.recordCompletedRound(bytes: 20 * partSize, duration: 0.05, parts: 20) }
        #expect(flow.patience < 0.01, "it fades")
        flow.recordEarlyRepeat(after: .infinity)
        flow.recordEarlyRepeat(after: 9_999)
        #expect(flow.patience <= 2 * ResourceWindowController.longestPause)
    }

    @Test("Once parts arrived, a loss is noticed after their own rhythm; a repeat that came too early makes it more patient")
    func silence() {
        let partSize = LinkPacket.resourcePartSize(mtu: LinkRequest.defaultMTU)
        var flow = ResourceWindowController(partSize: partSize, linkRTT: 0.3, initialThroughput: 14_000)
        flow.recordRTT(0.3)
        #expect(flow.silenceTimeout(outstandingBytes: 4 * partSize, lastPartArrived: false) == nil, "no rhythm yet")
        for _ in 0 ..< 4 { flow.recordGap(0.04) }
        let present = flow.timeout(outstandingBytes: 4 * partSize, awaitingHashmap: false, retriesUsed: 0)
        let silence = flow.silenceTimeout(outstandingBytes: 4 * partSize, lastPartArrived: false) ?? .infinity
        #expect(silence < present / 2)
        #expect(silence > 0.3 + 4 * 0.04)
        // The last part of the request came: what is missing before it does not come any more.
        #expect((flow.silenceTimeout(outstandingBytes: 4 * partSize, lastPartArrived: true) ?? .infinity) < 0.2)
        // One long gap counts at once, and fades.
        flow.recordGap(3)
        #expect((flow.silenceTimeout(outstandingBytes: 0, lastPartArrived: true) ?? 0) >= 12)
        for _ in 0 ..< 60 { flow.recordGap(0.04) }
        #expect((flow.silenceTimeout(outstandingBytes: 0, lastPartArrived: true) ?? 0) < 0.2)
        for _ in 0 ..< 10 { flow.recordEarlyRepeat() }
        #expect(flow.silenceGaps == ResourceWindowController.maximumSilenceGaps)
        // Bad values are ignored.
        flow.recordGap(.nan)
        flow.recordGap(-1)
        #expect(flow.longestGap.isFinite)
    }

    @Test("A size that lost parts is left, and tried again after a while")
    func history() {
        var losses = ResourceLossHistory()
        #expect(!losses.hasLosses)
        /// The window chosen up to 13 parts.
        func best() -> Int { losses.bestWindow(upTo: 13, partSize: 464, rtt: 0.3, rate: 100_000) }
        for _ in 0 ..< 5 { losses.recordCompletedRound(window: 6) }
        #expect(best() == 13, "nothing speaks against a larger one")
        for _ in 0 ..< 3 { losses.recordLoss(window: 8, wait: 1) }
        #expect(losses.hasLosses)
        #expect(best() == 6)
        for _ in 0 ..< 300 { losses.recordCompletedRound(window: 6) }
        #expect(best() > 6, "old losses fade")
        losses.recordLoss(window: 0, wait: .nan)
        losses.recordLoss(window: 9_999, wait: .infinity)
        #expect((losses.wait ?? .infinity) <= ResourceLossHistory.longestWait)
        #expect(ResourceLossHistory.next(after: 75) == 75)
        #expect(ResourceLossHistory.next(after: 6) == 8)
    }
}
