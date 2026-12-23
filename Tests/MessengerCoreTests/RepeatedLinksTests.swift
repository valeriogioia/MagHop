// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

private extension WaitHarness {
    /// Starts with a recipient that answered one text after `answer` seconds.
    static func measured(_ answer: TimeInterval = 0.1, relays: Bool = false) async throws -> WaitHarness {
        let harness = try await WaitHarness.start(hearsRelay: relays)
        if !relays { await harness.engine.setRelayChoice(.off, previous: nil) }
        _ = try await harness.sendAnswered(after: answer)
        return harness
    }

    /// An agent that answers the link requests to the recipient from now on.
    func peerAgent() -> LinkAgent {
        LinkAgent(node: node, identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue)
    }

    /// Whether the latest status of a message is `.delivered`.
    func isDone(_ id: UUID) -> Bool {
        events.outbound(id).last.map(isDelivered) == true
    }

    /// Delivers a long text over a new link, and lets the link rest for 4 s.
    func openLink(to agent: LinkAgent) async {
        let id = await send(textOverALink)
        #expect(await eventually { isDone(id) })
        #expect(agent.linkRequests == linksToPeer)
        await pass(4)
    }
}

/// Links to a contact that was away: what needs one arrives moments after the contact is back.
@Suite("Repeated link requests", .serialized)
struct RepeatedLinksTests {
    @Test("A link request without an answer goes again every 2 s, and the message arrives once")
    func repeatsUntilAnswered() async throws {
        let harness = try await WaitHarness.measured()
        let id = await harness.send(textOverALink)
        #expect(await eventually { harness.linksToPeer == 1 })
        await harness.pass(12)
        #expect((5 ... 7).contains(harness.linksToPeer), "\(harness.linksToPeer)")
        let peer = harness.peerAgent()
        let taken = try #require(await harness.seconds(upTo: 10) { harness.isDone(id) })
        #expect(taken <= 3)
        let sent = harness.linksToPeer
        await harness.pass(20)
        #expect(harness.linksToPeer == sent)
        #expect(peer.resources.count == 1)
        peer.stop()
        await harness.finish()
    }

    @Test("The proof of an earlier request still opens its link")
    func lateProof() async throws {
        let harness = try await WaitHarness.measured()
        await harness.send(textOverALink)
        #expect(await eventually { harness.linksToPeer == 1 })
        await harness.pass(5)
        #expect(harness.linksToPeer >= 2)
        let received = harness.node.packets.compactMap { try? Packet(raw: LinkAgent.lastHop($0.raw)) }
        let first = try #require(received.first { $0.packetType == .linkRequest && $0.destinationHash == PeerFactory.destination })
        var responder = LinkResponder(identity: TestKeys.peer, fullName: KnownAspect.lxmfDelivery.rawValue, linkCost: 0)
        let output = responder.receive(first, at: harness.clock.now())
        let linkID = try #require(responder.sessions.keys.first)
        output.packets.forEach(harness.node.send)
        #expect(await eventually { harness.node.parsed(.data).contains { $0.packet.destinationHash == linkID } })
        let sent = harness.linksToPeer
        await harness.pass(1)
        #expect(harness.linksToPeer == sent)
        await harness.finish()
    }

    @Test("No repeats without a measured answer or on a slow route, and fewer on one in between")
    func slowRoutes() async throws {
        let unknown = try await WaitHarness.start(hearsRelay: false)
        for (harness, expected) in [(unknown, 1), (try await .measured(3), 1), (try await .measured(0.8), 2)] {
            await harness.send(textOverALink)
            #expect(await eventually { harness.linksToPeer == 1 })
            await harness.pass(12)
            #expect(harness.linksToPeer == expected)
            await harness.finish()
        }
    }

    @Test("With a relay the message is stored as soon as before, and that ends the repeats")
    func besideTheRelay() async throws {
        let harness = try await WaitHarness.measured(relays: true)
        let taken = try #require(await harness.secondsToStorage(textOverALink))
        #expect((10 ... 13).contains(taken), "\(taken)")
        let sent = harness.linksToPeer
        #expect((4 ... 7).contains(sent), "\(sent)")
        await harness.pass(30)
        #expect(harness.linksToPeer <= sent + 1)
        await harness.finish()
    }

    @Test("When another server heard the recipient too, the requests go through it after 5 s")
    func otherServer() async throws {
        var configuration = testConfiguration()
        configuration.proofTimeout = 30
        let harness = try await RouteHarness.start(configuration, servers: 2)
        let nodes = harness.nodes
        let announce = PeerFactory.relayed(try PeerFactory.announce(emitted: harness.clock.now()))
        for node in nodes { node.send(announce) }
        #expect(await eventually {
            harness.events.all.filter { if case .heard = $0 { true } else { false } }.count == 2
        })
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: "Hi", sentAt: harness.clock.now(), retryUntil: nil)
        #expect(await eventually { nodes.contains { !messagesToPeer($0).isEmpty } })
        let used = try #require(nodes.firstIndex { !messagesToPeer($0).isEmpty })
        let copy = try #require(messagesToPeer(nodes[used]).first)
        nodes[used].send(try #require(PacketProof.packet(provingPacketHash: copy.packetHash, identity: TestKeys.peer)))
        #expect(await eventually { harness.events.all.contains { if case .outbound(_, let status) = $0 { isDelivered(status) } else { false } } })
        /// The link requests to the recipient that a server got.
        @Sendable func requests(_ node: FakeNode) -> Int {
            node.parsed(.linkRequest).filter { $0.packet.destinationHash == PeerFactory.destination }.count
        }
        await harness.engine.send(id: UUID(), to: PeerFactory.destination, content: textOverALink, sentAt: harness.clock.now(), retryUntil: nil)
        #expect(await eventually { requests(nodes[used]) == 1 })
        await harness.clock.pass(3)
        #expect(requests(nodes[1 - used]) == 0)
        #expect(await harness.clock.advance(upTo: 6) { requests(nodes[1 - used]) >= 1 })
        await harness.stop()
    }

    @Test("A contact that never answers: at most 120 requests in 5 minutes, and later attempts repeat nothing")
    func neverAnswers() async throws {
        let harness = try await WaitHarness.measured()
        await harness.send(textOverALink)
        await harness.pass(302)
        let all = harness.linksToPeer
        #expect((85 ... 120).contains(all), "\(all)")
        await harness.pass(300)
        #expect(harness.linksToPeer <= all + 10, "\(harness.linksToPeer - all)")
        await harness.finish()
    }

    @Test("A link from before the message on which nothing comes back is replaced after 1 s")
    func deadLink() async throws {
        let harness = try await WaitHarness.measured()
        let peer = harness.peerAgent()
        await harness.openLink(to: peer)
        #expect(harness.linksToPeer == 1)
        peer.abandonLinks()
        let id = await harness.send(textOverALink)
        let taken = try #require(await harness.seconds(upTo: 20) { harness.isDone(id) })
        #expect(taken <= 3, "\(taken)")
        #expect(harness.linksToPeer == 2)
        #expect(peer.resources.count == 2)
        peer.stop()
        await harness.finish()
    }

    @Test("A link on which the recipient asked for parts stays, also without another sign of life")
    func slowTransfer() async throws {
        let harness = try await WaitHarness.measured()
        let peer = harness.peerAgent()
        await harness.openLink(to: peer)
        peer.losesParts()
        let id = await harness.send(textOverALink)
        #expect(await eventually { peer.offers.count == 2 })
        await harness.pass(6)
        #expect(!harness.isDone(id))
        #expect(harness.linksToPeer == 1)
        peer.stop()
        await harness.finish()
    }
}
