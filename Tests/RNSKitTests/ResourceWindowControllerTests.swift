// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Testing
@testable import RNSKit

@Suite("Resource window controller")
struct ResourceWindowControllerTests {
    /// Part size on a link with the default MTU.
    let partSize = LinkPacket.resourcePartSize(mtu: LinkRequest.defaultMTU)

    /// Runs `rounds` clean rounds on a link of `rate` bytes per second and `rtt` seconds.
    func run(_ controller: inout ResourceWindowController, rounds: Int, rate: Double, rtt: TimeInterval) {
        for _ in 0 ..< rounds {
            let bytes = controller.window * partSize
            controller.recordRTT(rtt)
            controller.recordCompletedRound(bytes: bytes, duration: rtt + Double(bytes) / rate)
        }
    }

    @Test("A fast link grows the window to the protocol maximum, quickly in slow start")
    func growthOnFastLink() {
        var controller = ResourceWindowController(partSize: partSize, linkRTT: 0.05)
        #expect(controller.window == ResourceTransfer.initialWindow)
        run(&controller, rounds: 20, rate: 1_000_000, rtt: 0.05)
        #expect(controller.window == ResourceTransfer.maximumWindowFast)
        #expect(controller.inSlowStart)
        #expect(controller.throughput.map { $0 > 100_000 } == true)
    }

    @Test("A slow link keeps rounds near the target duration")
    func slowLinkCeiling() {
        // 2 kbit/s: four parts already take longer than the target round.
        var verySlow = ResourceWindowController(partSize: partSize, linkRTT: 1)
        run(&verySlow, rounds: 30, rate: 250, rtt: 1)
        #expect(verySlow.window == ResourceTransfer.initialWindow)

        // 20 kbit/s: the window settles where a round lasts about the target.
        var medium = ResourceWindowController(partSize: partSize, linkRTT: 0.3)
        run(&medium, rounds: 40, rate: 2_500, rtt: 0.3)
        #expect(medium.window > ResourceTransfer.initialWindow)
        #expect(medium.window < 20)
        let roundDuration = 0.3 + Double(medium.window * partSize) / 2_500
        #expect(roundDuration < ResourceWindowController.targetRoundDuration * 1.6)
    }

    @Test("Large parts keep the rounds of a slow connection short, and still fill a fast one")
    func largeParts() {
        let partSize = LinkPacket.resourcePartSize(mtu: LinkRequest.maximumMTU)
        /// The window after 40 rounds at `rate` bytes per second.
        func settled(rate: Double, rtt: TimeInterval, from window: Int? = nil) -> Int {
            var controller = ResourceWindowController(partSize: partSize, linkRTT: rtt, initialWindow: window)
            for _ in 0 ..< 40 {
                let bytes = controller.window * partSize
                controller.recordRTT(rtt)
                controller.recordCompletedRound(bytes: bytes, duration: rtt + Double(bytes) / rate)
            }
            return controller.window
        }
        #expect(settled(rate: 20_000_000, rtt: 0.08) == ResourceTransfer.maximumWindowFast)
        // 1 Mbit/s: about half a second of data, also after a window that was far too large.
        for start in [nil, ResourceTransfer.maximumWindowFast] {
            let window = settled(rate: 125_000, rtt: 0.08, from: start)
            let seconds = Double(window * partSize) / 125_000
            #expect((0.3 ... 0.8).contains(seconds), "\(window) parts, \(seconds) s")
        }
        // Slower still: never more bytes than the largest window of small parts.
        let slow = settled(rate: 10_000, rtt: 0.08)
        #expect(slow == ResourceTransfer.minimumWindow)
        #expect(slow * partSize <= ResourceTransfer.maximumWindowFast * self.partSize)
        // A long round trip does not hold the window down.
        #expect(settled(rate: 2_000_000, rtt: 0.6) >= 60)
    }

    @Test("The first loss halves the window and ends the slow start; then it grows by one size at a time")
    func shrinkOnLoss() {
        var controller = ResourceWindowController(partSize: partSize, linkRTT: 0.05, initialWindow: 40, initialThroughput: 1_000_000)
        controller.recordLoss()
        #expect(controller.window == 20)
        #expect(!controller.inSlowStart)
        controller.recordCompletedRound(bytes: 20 * partSize, duration: 0.06)
        #expect(controller.window == 25)
        for _ in 0 ..< 10 { controller.recordLoss() }
        #expect(controller.window == ResourceTransfer.minimumWindow)
    }

    @Test("The window stays within the protocol bounds")
    func bounds() {
        let high = ResourceWindowController(partSize: partSize, linkRTT: 0.1, initialWindow: 500)
        #expect(high.window == ResourceTransfer.maximumWindowFast)
        let low = ResourceWindowController(partSize: partSize, linkRTT: 0.1, initialWindow: 0)
        #expect(low.window == ResourceTransfer.minimumWindow)
        var huge = ResourceWindowController(partSize: partSize, linkRTT: 0.001, initialThroughput: 1e12)
        #expect(huge.ceiling == ResourceTransfer.maximumWindowFast)
        for _ in 0 ..< 100 { huge.recordCompletedRound(bytes: 1_000_000, duration: 0.001) }
        #expect(huge.window == ResourceTransfer.maximumWindowFast)
        let tiny = ResourceWindowController(partSize: partSize, linkRTT: 10, initialThroughput: 1)
        #expect(tiny.ceiling == ResourceTransfer.initialWindow)
        // Bad samples are ignored.
        var noisy = ResourceWindowController(partSize: partSize, linkRTT: 0.2)
        noisy.recordRTT(-1)
        noisy.recordRTT(.nan)
        #expect(!noisy.hasRTTSample)
        #expect(noisy.smoothedRTT == 0.2)
    }

    @Test("The RTT estimate is an EWMA of the samples")
    func rttEstimator() {
        var controller = ResourceWindowController(partSize: partSize, linkRTT: 1)
        controller.recordRTT(0.2)
        #expect(controller.smoothedRTT == 0.2)
        controller.recordRTT(1.0)
        #expect(abs(controller.smoothedRTT - 0.3) < 1e-9)
        for _ in 0 ..< 200 { controller.recordRTT(0.5) }
        #expect(abs(controller.smoothedRTT - 0.5) < 1e-3)
        #expect(controller.rttDeviation < 0.01)
    }

    @Test("Timeouts cover the expected delivery, shrink once the RTT is measured, and back off per retry")
    func timeouts() {
        var controller = ResourceWindowController(partSize: partSize, linkRTT: 0.5, initialThroughput: 1_000)
        let outstanding = 4 * partSize
        let first = controller.timeout(outstandingBytes: outstanding, awaitingHashmap: false, retriesUsed: 0)
        let delivery = 0.5 + Double(outstanding) / 1_000
        #expect(first > delivery * 2)
        controller.recordRTT(0.5)
        let measured = controller.timeout(outstandingBytes: outstanding, awaitingHashmap: false, retriesUsed: 0)
        #expect(measured < first)
        #expect(measured > delivery)
        let withHashmap = controller.timeout(outstandingBytes: outstanding, awaitingHashmap: true, retriesUsed: 0)
        #expect(withHashmap > measured)
        let retried = controller.timeout(outstandingBytes: outstanding, awaitingHashmap: false, retriesUsed: 4)
        #expect(abs(retried - measured - 4 * ResourceWindowController.backoffPerRetry) < 1e-9)
        // With no throughput known, the conservative fallback applies.
        let unknown = ResourceWindowController(partSize: partSize, linkRTT: 0)
        let fallback = unknown.timeout(outstandingBytes: outstanding, awaitingHashmap: false, retriesUsed: 0)
        #expect(fallback >= Double(outstanding) / ResourceWindowController.fallbackThroughput)
    }

    @Test("The receiver times out, shrinks its window, asks again, and fails after the last retry")
    func receiverTimeouts() throws {
        let fixture = try ResourceFixture.load()
        let vector = try fixture.resource("random_40k")
        let cipher = try fixture.cipher()
        let advertisement = try ResourceAdvertisement(plaintext: try bytes(vector.advertisementPlaintext))
        let start = Date(timeIntervalSince1970: 1_000)
        var receiver = try ResourceReceiver(advertisement: advertisement, cipher: cipher, linkRTT: 0.2,
                                            maximumSize: 1_000_000, previousWindow: 8, at: start)
        #expect(receiver.start(at: start).count == 1)
        var now = start
        var requests = 0
        while case .transferring = receiver.state, requests < 100 {
            now = now.addingTimeInterval(1)
            let result = receiver.tick(at: now)
            requests += result.packets.count
        }
        #expect(requests == ResourceTransfer.maximumRetries + 1)
        #expect(receiver.state == .failed(.timedOut))
        #expect(receiver.window == ResourceTransfer.minimumWindow)
    }
}
