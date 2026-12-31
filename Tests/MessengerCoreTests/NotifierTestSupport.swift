// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import os

/// The notification service the fake node plays. Test material only: the key protects nothing.
enum NotifierKeys {
    /// The identity with the private key `01 02 … 40`, as in the vectors.
    static let identity = try! Identity(privateKey: Data(1 ... 64))
    /// Its service.
    static let service = NotifierDestination(publicKey: identity.publicKey)!
    /// Stamp of its `maghop.notifier` destination (value 29.7).
    static let stamp = hex("28a7c2a0c6980000000000edcabd")
    /// Another service, whose key the app does not have.
    static let stranger = try! Identity(privateKey: Data(2 ... 65))

    /// The announce of the service as the node delivers it.
    static func announce(linkCost: Double = 1) throws -> Data {
        PeerFactory.relayed(try AnnounceBuilder.build(
            identity: identity, fullName: NotifierDestination.fullName, appData: Data(), stamp: stamp, linkCost: linkCost
        ))
    }
}

/// Plays the notification service on the fake node: it answers requests on its links as told and
/// keeps what it learned.
final class NotifierAgent: @unchecked Sendable {
    /// One request as the service sees it.
    struct Request: Sendable {
        /// The path.
        let path: String
        /// The data.
        let value: MsgPackValue
        /// The public key the link was identified with, if any.
        let identity: Data?
        /// The link it came on.
        let link: Data
    }

    private struct State: @unchecked Sendable {
        var responder: LinkResponder
        var cursor: Int
        var requests: [Request] = []
        var closed = 0
        var answer: @Sendable (Request) -> MsgPackValue?
    }

    private let node: FakeNode
    private let state: OSAllocatedUnfairLock<State>
    private var task: Task<Void, Never>?

    /// Starts the service. It gives each request the result of `answer`; nil is no answer.
    init(node: FakeNode, answer: @escaping @Sendable (Request) -> MsgPackValue? = { _ in .array([.int(0), .int(0)]) }) {
        self.node = node
        let responder = LinkResponder(identity: NotifierKeys.identity, fullName: NotifierDestination.fullName, linkCost: 0, rejectResources: true)
        state = OSAllocatedUnfairLock(initialState: State(responder: responder, cursor: node.packets.count, answer: answer))
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.pump()
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    deinit {
        task?.cancel()
    }

    /// The requests so far, in order.
    var requests: [Request] {
        state.withLock { $0.requests }
    }

    /// The links the app closed.
    var closedLinks: Int {
        state.withLock { $0.closed }
    }

    /// The message ids named as silent so far.
    var silenced: [Data] {
        requests.filter { $0.path == "/v1/silent" }.flatMap { ($0.value.arrayValue?.first?.arrayValue ?? []).compactMap(\.binaryValue) }
    }

    /// The requests for links to this service.
    var linkRequests: Int {
        node.parsed(.linkRequest).filter { $0.packet.destinationHash == NotifierKeys.service.hash }.count
    }

    /// Changes how it answers from now on.
    func answer(_ answer: @escaping @Sendable (Request) -> MsgPackValue?) {
        state.withLock { $0.answer = answer }
    }

    /// The path with this hash.
    private static func path(_ hash: Data) -> String {
        ["/v1/link", "/v1/remove", "/v1/silent"].first { RNSHash.truncated(Data($0.utf8)) == hash } ?? "?"
    }

    /// Handles the packets that arrived since the last call.
    private func pump() {
        let packets = node.packets
        let outgoing: [Data] = state.withLock { state in
            var outgoing: [Data] = []
            let start = min(state.cursor, packets.count)
            state.cursor = packets.count
            for received in packets[start...] {
                guard let packet = try? Packet(raw: LinkAgent.lastHop(received.raw)), state.responder.isAddressed(packet) else { continue }
                guard packet.packetType == .data, packet.context == LinkPacket.Context.request else {
                    let output = state.responder.receive(packet)
                    outgoing += output.packets
                    state.closed += output.events.filter { if case .closed = $0 { true } else { false } }.count
                    continue
                }
                guard let session = state.responder.sessions[packet.destinationHash], let plaintext = session.decrypt(packet.data),
                      let items = (try? MsgPack.decode(plaintext))?.arrayValue, items.count == 3,
                      let hash = items[1].binaryValue else { continue }
                let request = Request(
                    path: Self.path(hash), value: items[2], identity: session.remoteIdentityPublicKey, link: session.linkID
                )
                state.requests.append(request)
                let id = Data(LinkPacket.packetHash(of: packet).prefix(RNSHash.truncatedLength))
                guard let answer = state.answer(request),
                      let payload = try? MsgPack.encode(.array([.binary(id), answer])) else { continue }
                outgoing.append(LinkPacket.build(
                    destination: session.linkID, packetType: .data, context: LinkPacket.Context.response,
                    payload: session.encrypt(payload)
                ))
            }
            return outgoing
        }
        outgoing.forEach(node.send)
    }
}
