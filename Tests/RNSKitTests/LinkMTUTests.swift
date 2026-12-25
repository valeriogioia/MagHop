// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import CryptoKit
import Foundation
import RNSKit
import Testing

@Suite("Agreeing on the MTU of a link, and falling back to the default")
struct LinkMTUTests {
    let start = Date(timeIntervalSince1970: 1_796_901_000)
    let recipient = try! Identity(privateKey: Data((0 ..< 64).map { UInt8(truncatingIfNeeded: $0 &* 5 &+ 9) }))

    /// A responder that confirms up to `maximumMTU` and receives resources.
    private func responder(maximumMTU: Int = LinkRequest.maximumMTU) -> LinkResponder {
        LinkResponder(identity: recipient, linkCost: 0, maximumMTU: maximumMTU, rejectResources: false, maximumResourceSize: 30_000_000)
    }

    /// Opens a link that asks for `mtu`; `altering` is what the nodes on the way do to the request.
    private func open(
        _ responder: LinkResponder, asking mtu: Int = LinkRequest.maximumMTU, altering: (Data) -> Data = { $0 }
    ) throws -> LinkPair {
        try LinkPair.open(responder: responder, recipient: recipient, linkCost: 0, mtu: mtu, alteringRequest: altering, at: start)
    }

    /// The MTU the responder settled on.
    private func responderMTU(_ pair: LinkPair) -> Int? {
        pair.responder.sessions[pair.initiator.linkID]?.mtu
    }

    /// Bytes that do not compress.
    private func noise(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0 ..< count).map { _ in UInt8.random(in: 0 ... 255, using: &generator) })
    }

    @Test("Both ends agree on the lowest MTU of the two", arguments: [
        (16384, 16384, 16384), (16384, 500, 500), (500, 16384, 500), (16384, 1196, 1196), (8192, 16384, 8192),
    ])
    func agreement(asked: Int, confirmed: Int, expected: Int) throws {
        let pair = try open(responder(maximumMTU: confirmed), asking: asked)
        #expect(pair.initiator.state == .active)
        #expect(pair.initiator.mtu == expected)
        #expect(responderMTU(pair) == expected)
    }

    @Test("A node on the way can lower the MTU, or remove the signalling, without breaking the link")
    func transports() throws {
        // RNS.Transport clamps the signalled MTU to the next interface.
        let clamped = try open(responder()) { $0.dropLast(3) + LinkPacket.signallingBytes(mtu: 1064, mode: LinkRequest.modeAES256CBC) }
        #expect(clamped.initiator.mtu == 1064)
        #expect(responderMTU(clamped) == 1064)
        // It strips it for an interface without a configured MTU.
        let stripped = try open(responder()) { Data($0.dropLast(3)) }
        #expect(stripped.initiator.mtu == LinkRequest.defaultMTU)
        #expect(responderMTU(stripped) == LinkRequest.defaultMTU)
        // Zero counts as none.
        let zero = try open(responder()) { $0.dropLast(3) + LinkPacket.signallingBytes(mtu: 0, mode: LinkRequest.modeAES256CBC) }
        #expect(zero.initiator.mtu == LinkRequest.defaultMTU)
    }

    @Test("Whatever a peer signals, the MTU stays between the smallest and the largest supported")
    func bounds() throws {
        let huge = try open(responder(maximumMTU: .max)) {
            $0.dropLast(3) + LinkPacket.signallingBytes(mtu: LinkRequest.mtuMask, mode: LinkRequest.modeAES256CBC)
        }
        #expect(responderMTU(huge) == LinkRequest.maximumMTU)
        #expect(huge.initiator.mtu == LinkRequest.maximumMTU)

        for tiny in [1, 36, LinkRequest.minimumMTU - 1] {
            let refused = try open(responder()) {
                $0.dropLast(3) + LinkPacket.signallingBytes(mtu: tiny, mode: LinkRequest.modeAES256CBC)
            }
            #expect(refused.responder.sessions.isEmpty)
            #expect(refused.initiator.state == .pending)
            #expect(refused.responderEvents.contains { if case .requestRejected(_, .malformed) = $0 { true } else { false } })

            // A destination that confirms a tiny MTU with a valid signature gets no link either.
            var pair = try open(responder(), altering: { _ in Data() })
            let proof = try LinkHandshake.proofPacket(
                linkID: pair.initiator.linkID,
                ephemeralPublicKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation,
                identity: recipient, mtu: tiny
            )
            pair.toInitiator.append(proof)
            pair.run()
            #expect(pair.initiator.state == .pending)
        }
        let smallest = try open(responder(), asking: LinkRequest.minimumMTU)
        #expect(smallest.initiator.mtu == LinkRequest.minimumMTU)
    }

    @Test("The largest MTU a responder confirms can change while it runs, for the next links")
    func changingMaximum() throws {
        var endpoint = responder(maximumMTU: LinkRequest.defaultMTU)
        #expect(try open(endpoint).initiator.mtu == LinkRequest.defaultMTU)
        endpoint.maximumMTU = .max
        #expect(endpoint.maximumMTU == LinkRequest.maximumMTU)
        #expect(try open(endpoint).initiator.mtu == LinkRequest.maximumMTU)
    }

    @Test("A resource of several segments crosses a link with the largest MTU in few large packets")
    func largeResource() throws {
        var pair = try open(responder())
        let data = noise(2_500_000)
        var longest = 0
        var parts = 0
        pair.keep = { raw in
            longest = max(longest, raw.count)
            if raw.count > LinkRequest.defaultMTU { parts += 1 }
            return true
        }
        let sent = try pair.initiator.sendResource(data, at: pair.now)
        pair.absorb(sent.output)
        pair.run()
        #expect(pair.receivedByResponder.map(\.data) == [data])
        #expect(pair.initiatorTransfers.contains(.resourceSent(hash: sent.hash)))
        #expect(longest <= LinkRequest.maximumMTU)
        #expect((150 ... 160).contains(parts))
        #expect(pair.initiator.transfers?.largePacketsProven == true)
    }

    @Test("When large packets are lost on the way, the link ends within seconds and the next one is small")
    func blackHole() throws {
        for sending in [true, false] {
            var pair = try open(responder())
            #expect(pair.initiator.mtu == LinkRequest.maximumMTU)
            pair.keep = { $0.count <= LinkRequest.defaultMTU }
            let data = noise(100_000)
            pair.absorb(try pair.initiator.sendResource(data, at: pair.now).output)
            pair.run()
            if sending {
                // Only our own side runs its timers: the sender finds out alone.
                pair.absorb(pair.initiator.tick(at: pair.now.addingTimeInterval(7)))
                #expect(pair.initiator.isActive)
                pair.absorb(pair.initiator.tick(at: pair.now.addingTimeInterval(9)))
                #expect(pair.initiator.state == .closed(.initiatorClosed))
                #expect(pair.initiatorTransfers.contains(.largePacketsLost))
                continue
            }
            // Only the receiving side runs its timers.
            let output = pair.responder.tick(at: pair.now.addingTimeInterval(9))
            #expect(output.transfers.map(\.event).contains(.largePacketsLost))
            #expect(pair.responder.sessions.isEmpty)
            #expect(output.packets.contains { (try? Packet(raw: $0))?.context == LinkPacket.Context.linkClose })
            // The next links are small, whoever asks, until the period is over.
            var next = try LinkPair.open(
                responder: pair.responder, recipient: recipient, linkCost: 0, mtu: LinkRequest.maximumMTU,
                at: pair.now.addingTimeInterval(20)
            )
            #expect(next.initiator.mtu == LinkRequest.defaultMTU)
            next.keep = pair.keep
            next.absorb(try next.initiator.sendResource(data, at: next.now).output)
            next.run()
            #expect(next.receivedByResponder.map(\.data) == [data])
            let later = try LinkPair.open(
                responder: pair.responder, recipient: recipient, linkCost: 0, mtu: LinkRequest.maximumMTU,
                at: pair.now.addingTimeInterval(20 + LinkResponder.defaultMTUPeriod)
            )
            #expect(later.initiator.mtu == LinkRequest.maximumMTU)
        }
    }

    @Test("Parts still waiting to be written do not count as lost, and a link of 500 bytes never falls back")
    func noFalseAlarm() throws {
        var pair = try open(responder())
        pair.keep = { $0.count <= LinkRequest.defaultMTU }
        pair.absorb(try pair.initiator.sendResource(noise(100_000), at: pair.now).output)
        pair.run()
        for second in stride(from: 1.0, through: 60, by: 1) {
            pair.now = start.addingTimeInterval(second)
            pair.initiator.noteSendBacklog(at: pair.now)
            pair.absorb(pair.initiator.tick(at: pair.now))
            pair.run()
        }
        #expect(!pair.initiatorTransfers.contains(.largePacketsLost))
        #expect(pair.initiator.isActive)

        var small = try open(responder(maximumMTU: LinkRequest.defaultMTU))
        small.keep = { (try? Packet(raw: $0))?.context != LinkPacket.Context.resource }
        small.absorb(try small.initiator.sendResource(noise(100_000), at: small.now).output)
        small.run()
        small.tick(by: 9)
        #expect(!small.initiatorTransfers.contains(.largePacketsLost))
        #expect(small.initiator.isActive)
    }

    @Test("A suspension of the device is no sign that large packets are lost, on either side")
    func suspension() throws {
        var pair = try open(responder())
        pair.keep = { $0.count <= LinkRequest.defaultMTU }
        pair.absorb(try pair.initiator.sendResource(noise(100_000), at: pair.now).output)
        pair.run()
        #expect(pair.initiator.transfers?.awaitsLargePackets == true)
        #expect(pair.responder.awaitsLargePackets)
        pair.initiator.noteSuspension()
        pair.responder.noteSuspension()
        // A connection that ends now ended with the suspension.
        #expect(pair.initiator.transfers?.awaitsLargePackets == false)
        #expect(!pair.responder.awaitsLargePackets)
        let later = pair.now.addingTimeInterval(9)
        pair.absorb(pair.initiator.tick(at: later))
        #expect(!pair.initiatorTransfers.contains(.largePacketsLost))
        #expect(pair.initiator.isActive)
        #expect(!pair.responder.tick(at: later).transfers.map(\.event).contains(.largePacketsLost))
        #expect(pair.responder.defaultMTUUntil == nil)
    }

    @Test("An unanswered request on a link whose large packets are unproven closes it for a small one")
    func unansweredRequest() throws {
        // The answer may have been one packet as long as the link's MTU.
        var pair = try open(responder())
        pair.keep = { (try? Packet(raw: $0))?.context != LinkPacket.Context.request }
        pair.absorb(try pair.initiator.request(path: "/get", timeout: 5, at: pair.now).output)
        pair.run()
        pair.tick(by: 6)
        #expect(pair.initiatorTransfers.contains(.largePacketsLost))
        #expect(pair.initiatorTransfers.contains { if case .requestFailed(_, .timedOut) = $0 { true } else { false } })
        #expect(!pair.initiator.isActive)
    }

    @Test("A request that ran out over a suspension fails, but says nothing about large packets")
    func requestOverSuspension() throws {
        var pair = try open(responder())
        pair.keep = { (try? Packet(raw: $0))?.context != LinkPacket.Context.request }
        /// Requests that failed so far.
        func failures() -> Int {
            pair.initiatorTransfers.filter { if case .requestFailed(_, .timedOut) = $0 { true } else { false } }.count
        }
        pair.absorb(try pair.initiator.request(path: "/get", timeout: 5, at: pair.now).output)
        pair.run()
        pair.initiator.noteSuspension()
        pair.tick(by: 60)
        #expect(failures() == 1)
        // Nor does the next one while the link has been silent since: the connection may be dead.
        pair.absorb(try pair.initiator.request(path: "/get", timeout: 5, at: pair.now).output)
        pair.run()
        pair.tick(by: 6)
        #expect(failures() == 2)
        #expect(!pair.initiatorTransfers.contains(.largePacketsLost))
        #expect(pair.initiator.isActive)
        // Once the other side is heard again, an unanswered request counts as before.
        pair.absorb(try pair.initiator.send(Data("Hello".utf8), at: pair.now).output)
        pair.run()
        pair.absorb(try pair.initiator.request(path: "/get", timeout: 5, at: pair.now).output)
        pair.run()
        pair.tick(by: 6)
        #expect(failures() == 3)
        #expect(pair.initiatorTransfers.contains(.largePacketsLost))
    }

    @Test("A request longer than a small packet goes as a resource also on a large link")
    func requestsStaySmall() throws {
        var pair = try open(responder())
        let long = try pair.initiator.request(path: "/get", data: .binary(noise(600)), at: pair.now)
        #expect(long.output.packets.allSatisfy { $0.count <= LinkRequest.defaultMTU })
        let context = long.output.packets.first.flatMap { try? Packet(raw: $0) }?.context
        #expect(context == LinkPacket.Context.resourceAdvertisement)
    }
}
