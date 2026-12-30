// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import os
import RNSKit
import Testing

/// The markers the app puts on its messages, as an engine is told to.
enum MarkedMessage: String, CaseIterable, Sendable {
    case unmarked, receipt, photo, photoAndReceipt, status, statusAndReceipt

    /// Tells `engine` to mark new messages.
    func apply(to engine: LXMFMessengerEngine) async {
        if self != .unmarked, self != .receipt {
            await engine.setProfilePhotoMarker(since: .distantPast)
        }
        if self == .status || self == .statusAndReceipt {
            await engine.setPersonalStatusMarker(since: .distantPast)
        }
        await engine.setRequestsDeliveryReceipts(self == .receipt || self == .photoAndReceipt || self == .statusAndReceipt)
    }

    /// Whether `fields` carry these markers and no others.
    func matches(_ fields: MsgPackValue) -> Bool {
        LXMFProfilePhoto.carriesMarker(fields) == (self != .unmarked && self != .receipt)
            && LXMFPersonalStatus.carriesMarker(fields) == (self == .status || self == .statusAndReceipt)
            && LXMFDeliveryReceipt.carriesMarker(fields) == (self == .receipt || self == .photoAndReceipt || self == .statusAndReceipt)
    }
}

/// What a message carries: a text, or a contact card, whose map the profile marker joins.
enum ReusedContent: CaseIterable, Sendable {
    case text, card

    /// The card, nil for a text.
    var contact: SharedContact? {
        self == .card ? SharedContact(destination: Data(repeating: 0x21, count: 16), name: "Eli Brooks") : nil
    }

    /// The text of the message.
    var text: String { contact?.fallbackText ?? "Is anyone there?" }

    /// Whether `fields` carry the card of this content, or none.
    func matches(_ fields: MsgPackValue) -> Bool {
        SharedContact(LXMFContactCard.parse(fields: fields)) == contact
    }
}

/// An engine on a fake node that also plays the relay, and what the engine logged.
private struct ReuseHarness {
    let node: FakeNode
    let port: UInt16
    let engine: LXMFMessengerEngine
    let events: EventLog
    let log: OSAllocatedUnfairLock<[String]>

    /// Starts an engine that marks its messages, with the peer and the relay heard.
    static func start(_ marker: MarkedMessage, window: TimeInterval) async throws -> ReuseHarness {
        var configuration = testConfiguration()
        configuration.linkEstablishmentTimeout = 0.8
        configuration.depositProofTimeout = 1
        configuration.relayDiscoveryWait = 0.5
        configuration.deliveryWindow = window
        // Longer than a stop and a start, so that only `resume` can repeat something.
        configuration.retryInterval = 3
        let node = try FakeNode()
        let port = try await node.start()
        let log = OSAllocatedUnfairLock<[String]>(initialState: [])
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration,
            logHandler: { line in log.withLock { $0.append(line) } }
        )
        let harness = ReuseHarness(node: node, port: port, engine: engine, events: EventLog(engine.events()), log: log)
        await marker.apply(to: engine)
        try await harness.connect()
        node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { !harness.events.peers.isEmpty })
        try await harness.announceRelay()
        return harness
    }

    /// Starts the engine, also again after a stop.
    func connect() async throws {
        let connections = node.connections
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Reuse", knownPeers: [])
        #expect(await eventually { node.connections > connections })
    }

    /// Delivers the relay's announce.
    func announceRelay() async throws {
        let heard = events.relaysHeard.count
        node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
        #expect(await eventually { events.relaysHeard.count > heard })
    }

    /// The relay, which confirms a deposit or closes the link without a word. The deposit of a contact
    /// card is too long for one packet and comes as a resource.
    func relay(confirms: Bool) -> LinkAgent {
        let name = KnownAspect.lxmfPropagation.rawValue
        guard !confirms else { return LinkAgent(node: node, identity: RelayKeys.north, fullName: name) }
        let relay = LinkAgent(node: node, identity: RelayKeys.north, fullName: name, proveData: false) { linkID, _, responder in
            responder.close(linkID: linkID).packets
        }
        relay.closesOnResource()
        return relay
    }

    /// Hands a message to the engine, as new or tried again, or with `resuming` after a stop.
    func send(_ content: ReusedContent, id: UUID, sentAt: Date, resuming: Bool = false) async {
        if resuming {
            await engine.core.resume(
                id: id, to: PeerFactory.destination, content: content.text, sentAt: sentAt, retryUntil: nil, lastAttemptAt: nil,
                contact: content.contact
            )
        } else {
            await engine.core.send(
                id: id, to: PeerFactory.destination, content: content.text, sentAt: sentAt, retryUntil: nil, contact: content.contact
            )
        }
    }

    /// How many deposits were sealed and stamped.
    var preparedDeposits: Int {
        log.withLock { $0.count { $0.contains("preparing a deposit") } }
    }

    /// The hashes the engine reported for `id`.
    func builtHashes(_ id: UUID) -> [Data] {
        events.all.compactMap {
            if case .outboundMessage(id, let hash, _) = $0 { return hash }
            return nil
        }
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

/// The first deposit a relay got, as one packet or as a resource.
private func firstDeposit(_ relay: LinkAgent) -> Data? {
    relay.data.first ?? relay.resources.first?.data
}

/// The message inside a deposit, opened as the recipient would.
private func openDeposit(_ container: Data) throws -> LXMFMessage.Unpacked {
    let stamped = try #require(LXMFPropagationDeposit.parseContainer(container).messages.first)
    return try LXMFPropagationDownload.open(Data(stamped.dropLast(LXMFPropagationStamp.length)), identity: TestKeys.peer).get().message
}

/// A message that may already be on a relay goes there again as the same sealed copy, which the
/// relay recognizes, whatever markers it carries.
@Suite("Marked messages keep their deposit", .serialized)
struct MarkedMessageReuseTests {
    private static let north = RelayFactory.destination(RelayKeys.north)

    @Test("Try again sends the deposit already prepared", arguments: MarkedMessage.allCases, ReusedContent.allCases)
    func retry(marker: MarkedMessage, content: ReusedContent) async throws {
        let harness = try await ReuseHarness.start(marker, window: 0)
        let silent = harness.relay(confirms: false)
        let id = UUID()
        let sentAt = Date()
        await harness.send(content, id: id, sentAt: sentAt)
        #expect(await eventually { harness.events.outbound(id).last == .storageUnconfirmed(node: Self.north) })
        silent.stop()
        let first = try #require(firstDeposit(silent))
        let fields = try openDeposit(first).fields
        #expect(marker.matches(fields) && content.matches(fields))

        let confirming = harness.relay(confirms: true)
        await harness.send(content, id: id, sentAt: sentAt)
        #expect(await eventually { harness.events.outbound(id).contains(where: isStored) })
        #expect(firstDeposit(confirming) == first)
        #expect(harness.preparedDeposits == 1)
        #expect(Set(harness.builtHashes(id)).count == 1)
        await harness.finish()
    }

    @Test("After a stop the message stays with the relay and sends the same deposit", arguments: MarkedMessage.allCases, ReusedContent.allCases)
    func stopAndStart(marker: MarkedMessage, content: ReusedContent) async throws {
        let harness = try await ReuseHarness.start(marker, window: 3600)
        let silent = harness.relay(confirms: false)
        let id = UUID()
        let sentAt = Date()
        await harness.send(content, id: id, sentAt: sentAt)
        #expect(await eventually { harness.events.outbound(id).last == .storageUnconfirmed(node: Self.north) })
        silent.stop()
        let first = try #require(firstDeposit(silent))
        let direct = messagesToPeer(harness.node).count

        await harness.engine.stop()
        try await harness.connect()
        let confirming = harness.relay(confirms: true)
        try await harness.announceRelay()
        await harness.send(content, id: id, sentAt: sentAt, resuming: true)
        #expect(await eventually(timeout: 15) { harness.events.outbound(id).contains(where: isStored) })
        #expect(firstDeposit(confirming) == first)
        #expect(harness.preparedDeposits == 1)
        #expect(messagesToPeer(harness.node).count == direct, "a message that may be on a relay is not sent directly as well")
        #expect(Set(harness.builtHashes(id)).count == 1)
        await harness.finish()
    }
}
