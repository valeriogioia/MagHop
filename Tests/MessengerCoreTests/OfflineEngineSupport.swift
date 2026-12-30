// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import os

/// Propagation nodes the fake node plays, with destination stamps a default node accepts.
/// Test material only: these keys protect nothing.
enum RelayKeys {
    /// The first relay ("North Ridge").
    static let north = try! Identity(privateKey: hex(
        "f0f7ce40bb4141336f8702228cac973ece1ad2bb6554aa67f8b13bc2907baba9"
            + "e273819c40ed6b5ee59f9ac7fd7645850fce48ec37e74fe94f107e679171a608"
    ))
    /// Stamp of the `lxmf.propagation` destination of `north` (value 27.5).
    static let northStamp = hex("750ec90f47a60200000000107218")
    /// The second relay ("South Valley").
    static let south = try! Identity(privateKey: hex(
        "fa0249498c89bcfda6717ecf2368d76863ffb6026d7754a8c304fc8a965ca6e2"
            + "88b6a085f282347e648fc384b3519e2decdc5befc0e441833c1d8a5d58f2af12"
    ))
    /// Stamp of the `lxmf.propagation` destination of `south` (value 26.6).
    static let southStamp = hex("9b1b29a837410700000000080f1b")
    /// Propagation stamp cost the test relays ask for: cheap, so that deposits are quick.
    static let stampCost = 6.0
}

/// Builds `lxmf.propagation` announces of the test relays.
enum RelayFactory {
    /// The `lxmf.propagation` destination hash of a relay.
    static func destination(_ identity: Identity) -> Data {
        identity.destinationHash(fullName: KnownAspect.lxmfPropagation.rawValue)
    }

    /// The application data of an enabled LXMF 1.3.2 node that takes messages up to `transferLimit` kB.
    static func appData(name: String, stampCost: Double = RelayKeys.stampCost, transferLimit: Int64 = 256) throws -> Data {
        let costs: MsgPackValue = .array([.double(stampCost), .int(0), .int(16)])
        let metadata: MsgPackValue = .map([
            MsgPackPair(key: .int(0x00), value: .string("1.3.2")),
            MsgPackPair(key: .int(0x01), value: .binary(Data(name.utf8))),
            MsgPackPair(key: .int(0xFE), value: .string("lxmd")),
        ])
        return try MsgPack.encode(.array([
            .bool(false), .int(Int64(Date().timeIntervalSince1970)), .bool(true), .int(transferLimit), .int(10240),
            .array([.int(Int64(stampCost.rounded(.up))), .int(0), .int(16)]), metadata, costs,
        ]))
    }

    /// A relay's announce as the node delivers it: HEADER_2 through the node, with `hops` hops.
    static func announce(
        _ identity: Identity, stamp: Data, name: String, hops: UInt8 = 1, stampCost: Double = RelayKeys.stampCost, transferLimit: Int64 = 256
    ) throws -> Data {
        let raw = try AnnounceBuilder.build(
            identity: identity,
            fullName: KnownAspect.lxmfPropagation.rawValue,
            appData: try appData(name: name, stampCost: stampCost, transferLimit: transferLimit),
            stamp: stamp,
            linkCost: EngineConfiguration.lxmfDeliveryLinkCost
        )
        var relayed = PeerFactory.relayed(raw)
        relayed[1] = hops
        return relayed
    }
}

/// Plays the destination side of links on the fake node: a peer's `lxmf.delivery` or a relay's
/// `lxmf.propagation`. It reads what the engine sent, answers with a `LinkResponder`, and keeps
/// what happened. In `.silent` mode it answers nothing, like a destination that is offline.
final class LinkAgent: @unchecked Sendable {
    /// How the agent answers.
    enum Mode: Sendable {
        /// Answers link requests and traffic.
        case answer
        /// Answers nothing.
        case silent
    }

    /// What the node on the way does to a packet longer than it carries.
    enum Oversize: Sendable, CaseIterable {
        /// It drops the packet.
        case drop
        /// It passes on the beginning only.
        case cut
        /// It closes the connection.
        case close
    }

    /// Whether the agent stops reading in the middle of a resource.
    private enum Pause {
        case off
        /// It stops at the next resource part.
        case atNextPart
        case paused
    }

    /// What the agent saw.
    struct Seen: Sendable {
        var events: [LinkResponder.Event] = []
        var transfers: [LinkTransferEvent] = []
        var requests = 0
    }

    private struct State: @unchecked Sendable {
        var responder: LinkResponder
        var cursor = 0
        var seen = Seen()
        var mode: Mode
        var deadLinks: Set<Data> = []
        var largestPacket: Int
        var oversize: Oversize
        var pause = Pause.off
        var losesParts = false
        var closesOnResource = false
        var onData: (@Sendable (Data, Data, inout LinkResponder) -> [Data])?
    }

    private let node: FakeNode
    private let state: OSAllocatedUnfairLock<State>
    private var task: Task<Void, Never>?

    /// The destination hash the agent answers for.
    let destinationHash: Data

    /// Starts an agent for `identity`'s `fullName` destination.
    ///
    /// - Parameters:
    ///   - node: The fake node the engine is connected to.
    ///   - identity: The identity of the destination.
    ///   - fullName: The destination's full name.
    ///   - mode: How it answers.
    ///   - proveData: Whether data packets on its links are proved.
    ///   - maximumMTU: The largest link MTU it confirms.
    ///   - largestPacket: Longer packets never reach it whole, as behind a node that cannot carry them.
    ///   - oversize: What that node does to them.
    ///   - onData: Called for each data packet on a link with the link id and the plaintext;
    ///     returns raw packets to send back.
    init(
        node: FakeNode,
        identity: Identity,
        fullName: String,
        mode: Mode = .answer,
        proveData: Bool = true,
        maximumMTU: Int = LinkRequest.defaultMTU,
        largestPacket: Int = .max,
        oversize: Oversize = .drop,
        onData: (@Sendable (Data, Data, inout LinkResponder) -> [Data])? = nil
    ) {
        self.node = node
        let responder = LinkResponder(
            identity: identity, fullName: fullName, linkCost: 0, maximumMTU: maximumMTU, proveDataPackets: proveData,
            rejectResources: false
        )
        destinationHash = responder.destinationHash
        // Only what the engine sends from now on concerns this agent.
        state = OSAllocatedUnfairLock(initialState: State(responder: responder, cursor: node.packets.count, mode: mode, largestPacket: largestPacket, oversize: oversize, onData: onData))
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.pump()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    deinit {
        task?.cancel()
    }

    /// Stops reading.
    func stop() {
        task?.cancel()
    }

    /// What the agent saw so far.
    var seen: Seen {
        state.withLock { $0.seen }
    }

    /// Stops reading at the next resource part, so that the resource stays half sent until
    /// `resume()`.
    func pauseAtNextPart() {
        state.withLock { $0.pause = .atNextPart }
    }

    /// Whether the agent reached the part at which it stops reading.
    var isPaused: Bool {
        state.withLock { $0.pause == .paused }
    }

    /// Reads on, from the part at which it stopped.
    func resume() {
        state.withLock { $0.pause = .off }
    }

    /// The link requests the engine sent to this destination.
    var linkRequests: Int {
        node.parsed(.linkRequest).filter { $0.packet.destinationHash == destinationHash }.count
    }

    /// The resources received on the agent's links.
    var resources: [ReceivedResource] {
        seen.transfers.compactMap { if case .resourceReceived(let resource) = $0.event { return resource } else { return nil } }
    }

    /// The advertisements of the resources offered on the agent's links.
    var offers: [ResourceAdvertisement] {
        seen.transfers.compactMap { if case .resourceOffered(let offer, _) = $0.event { return offer } else { return nil } }
    }

    /// The plaintext of data packets received on the agent's links.
    var data: [Data] {
        seen.events.compactMap { if case .data(_, let plaintext, _, _) = $0 { return plaintext } else { return nil } }
    }

    /// Stops answering on the links established so far, without a LINKCLOSE, as a destination
    /// that lost them does. New links are answered.
    func abandonLinks() {
        state.withLock { state in
            state.deadLinks.formUnion(Self.openLinks(state.seen.events))
        }
    }

    /// Loses the parts of every resource from now on: the agent asks for them and gets none.
    func losesParts() {
        state.withLock { $0.losesParts = true }
    }

    /// Closes the link of every resource from now on once it is whole, without its proof: the sender
    /// never learns that it arrived.
    func closesOnResource() {
        state.withLock { $0.closesOnResource = true }
    }

    /// The links `events` report as established.
    private static func openLinks(_ events: [LinkResponder.Event]) -> Set<Data> {
        Set(events.compactMap { if case .established(let linkID, _) = $0 { return linkID } else { return nil } })
    }

    /// Closes every link with LINKCLOSE.
    func closeAll() {
        let packets = state.withLock { state in
            state.responder.closeAll().packets
        }
        packets.forEach(node.send)
    }

    /// A packet as the last transport node delivers it: a HEADER_2 packet loses its transport
    /// ID and becomes HEADER_1, one hop further.
    static func lastHop(_ raw: Data) -> Data {
        guard raw.count > 18, raw[raw.startIndex] & 0x40 != 0 else { return raw }
        let bytes = Data(raw)
        return Data([bytes[0] & 0x2F, bytes[1] &+ 1]) + bytes.dropFirst(18)
    }

    /// Handles the packets that arrived since the last call.
    private func pump() {
        let packets = node.packets
        let outgoing: [Data] = state.withLock { state in
            var outgoing: [Data] = []
            guard state.pause != .paused else { return outgoing }
            let start = min(state.cursor, packets.count)
            state.cursor = packets.count
            for (index, received) in packets[start...].enumerated() {
                var raw = received.raw
                if raw.count > state.largestPacket, state.oversize == .cut { raw = Data(raw.prefix(state.largestPacket)) }
                guard let packet = try? Packet(raw: LinkAgent.lastHop(raw)), state.responder.isAddressed(packet) else { continue }
                if state.pause == .atNextPart, packet.context == LinkPacket.Context.resource {
                    state.pause = .paused
                    state.cursor = start + index
                    break
                }
                guard raw.count <= state.largestPacket else {
                    // Only the connection that carried it: the packets of a round are read together.
                    if state.oversize == .close, received.connection == node.connections { node.dropClient() }
                    continue
                }
                guard state.mode == .answer, !state.deadLinks.contains(packet.destinationHash) else { continue }
                if state.losesParts, packet.context == LinkPacket.Context.resource { continue }
                let output = state.responder.receive(packet)
                state.seen.events += output.events
                state.seen.transfers += output.transfers
                let isWhole = output.transfers.contains { if case .resourceReceived = $0.event { return true } else { return false } }
                if state.closesOnResource, isWhole {
                    outgoing += state.responder.close(linkID: packet.destinationHash).packets
                    continue
                }
                outgoing += output.packets
                for event in output.events {
                    if case .data(let linkID, let plaintext, _, _) = event, let onData = state.onData {
                        outgoing += onData(linkID, plaintext, &state.responder)
                    }
                }
            }
            let ticked = state.responder.tick()
            state.seen.events += ticked.events
            outgoing += ticked.packets
            return outgoing
        }
        outgoing.forEach(node.send)
    }
}

/// Opens a link from the fake node's side to the engine's `lxmf.delivery` destination, as a
/// peer that sends a long message directly would.
final class InitiatorAgent: @unchecked Sendable {
    private let node: FakeNode
    private let state: OSAllocatedUnfairLock<(initiator: LinkInitiator, cursor: Int, events: [LinkInitiator.Event])>
    private var task: Task<Void, Never>?

    /// Starts a link to the engine that asks for `mtu`, and keeps reading the engine's answers.
    init(node: FakeNode, mtu: Int = LinkRequest.defaultMTU) async throws {
        self.node = node
        let initiator = try await LinkInitiator.open(
            destinationHash: TestKeys.engine.destinationHash(for: .lxmfDelivery),
            destinationPublicKey: TestKeys.engine.publicKey,
            linkCost: EngineConfiguration.lxmfDeliveryLinkCost,
            mtu: mtu
        )
        state = OSAllocatedUnfairLock(initialState: (initiator, node.packets.count, []))
        node.send(initiator.requestPacket)
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.pump()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    deinit {
        task?.cancel()
    }

    /// Stops reading: what the engine asks for from now on stays unanswered.
    func stop() {
        task?.cancel()
    }

    /// The id of the link.
    var linkID: Data {
        state.withLock { $0.initiator.linkID }
    }

    /// The MTU of the link, nil until it is established.
    var mtu: Int? {
        state.withLock { $0.initiator.mtu }
    }

    /// Whether the link is established.
    var isActive: Bool {
        state.withLock { $0.initiator.isActive }
    }

    /// The link's events so far.
    var events: [LinkInitiator.Event] {
        state.withLock { $0.events }
    }

    /// Sends `data` as a resource on the link and returns its hash.
    @discardableResult
    func sendResource(_ data: Data) throws -> Data {
        let sent = try state.withLock { state in
            try state.initiator.sendResource(data)
        }
        sent.output.packets.forEach(node.send)
        return sent.hash
    }

    /// Cancels a resource and tells the engine, as a sender that stops it does.
    func cancelResource(_ hash: Data) {
        state.withLock { $0.initiator.cancelResource(hash).packets }.forEach(node.send)
    }

    /// Closes the link with LINKCLOSE.
    func close() {
        state.withLock { $0.initiator.close().packets }.forEach(node.send)
    }

    /// Identifies on the link as the peer.
    func identify() throws {
        let packets = try state.withLock { state in
            try state.initiator.identify(as: TestKeys.peer).packets
        }
        packets.forEach(node.send)
    }

    /// Handles what the engine sent since the last call.
    private func pump() {
        let packets = node.packets
        let outgoing: [Data] = state.withLock { state in
            var outgoing: [Data] = []
            let start = min(state.cursor, packets.count)
            state.cursor = packets.count
            for received in packets[start...] {
                guard let packet = try? Packet(raw: received.raw), state.initiator.isAddressed(packet) else { continue }
                let output = state.initiator.receive(packet)
                state.events += output.events
                outgoing += output.packets
            }
            let ticked = state.initiator.tick()
            state.events += ticked.events
            outgoing += ticked.packets
            return outgoing
        }
        outgoing.forEach(node.send)
    }
}

extension EventLog {
    /// The propagation nodes reported so far.
    var relaysHeard: [PropagationNodeAnnouncement] {
        all.compactMap { if case .propagationNode(let node) = $0 { return node } else { return nil } }
    }

    /// The relay selections reported so far.
    var relaySelections: [RelaySelection?] {
        all.compactMap { if case .relay(let selection) = $0 { return .some(selection) } else { return nil } }
    }

    /// The inbox check states reported so far.
    var inboxSync: [InboxSyncState] {
        all.compactMap { if case .inboxSync(let state) = $0 { return state } else { return nil } }
    }
}

/// Whether a status is `.storedForDelivery`.
func isStored(_ status: OutboundStatus) -> Bool {
    if case .storedForDelivery = status { return true }
    return false
}
