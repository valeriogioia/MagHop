// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
@testable import RNSKit
import Testing

/// What the write of an earlier copy reports.
private enum LateResult: CaseIterable, CustomTestStringConvertible {
    case written, closed, failed

    /// The error of the write, or nil.
    var error: TCPClientInterface.SendError? {
        switch self {
        case .written: nil
        case .closed: .closed
        case .failed: .failed("reset")
        }
    }

    var testDescription: String { "\(self)" }
}

private extension EngineCore {
    /// Sends a text and removes the server its path goes through before the packet is written, so that
    /// the queue of that server reports it when the text already left through the other one.
    func sendAndLose(_ id: UUID, server lost: ServerEndpoint) {
        send(id: id, to: PeerFactory.destination, content: "Hi", sentAt: now(), retryUntil: nil)
        closeServer(Self.interfaceID(lost), forget: true)
    }

    /// The same, and reports `error` for the first copy before the second one is written. Returns
    /// whether the second one is still on its way.
    func keepsSecondCopy(_ id: UUID, server lost: ServerEndpoint, after error: TCPClientInterface.SendError?) -> Bool {
        let interface = Self.interfaceID(lost)
        guard let number = connections[interface]?.number else { return false }
        send(id: id, to: PeerFactory.destination, content: "Hi", sentAt: now(), retryUntil: nil)
        guard let first = outbound[id]?.latestCopy, outbound[id]?.transmissionConnection == number else { return false }
        closeServer(interface, forget: true)
        didWrite(OutgoingPacket(raw: Data(), purpose: .message(id, copy: first)), on: interface, connection: number, error: error)
        return outbound[id]?.phase == .sending && outbound[id]?.transmissions == 1
    }

    /// Leaves a message in the queue without a next step.
    func strand(_ id: UUID) {
        outbound[id]?.phase = .queued
    }

    /// Makes a message look as if its copy were still being written.
    func holdWrite(_ id: UUID) {
        outbound[id]?.phase = .sending
    }

    /// Whether a message waits for its proof.
    func awaitsProof(_ id: UUID) -> Bool {
        if case .awaitingProof? = outbound[id]?.phase { true } else { false }
    }

    /// Ends a stamp search that was cancelled while the message waits for another one. Returns the task
    /// that ends when its result was taken.
    func endCancelledSearch(_ id: UUID) -> Task<Void, Never> {
        outbound[id]?.phase = .preparing
        let search = Task { stampPrepared(id, cost: 8, stamp: nil) }
        search.cancel()
        return search
    }

    /// Whether a message waits for a stamp.
    func awaitsStamp(_ id: UUID) -> Bool { outbound[id]?.phase == .preparing }
}

/// Results of a write that come when the message already went on.
@Suite("Late results of a write", .serialized)
struct LateWriteTests {
    @Test("A text whose server is lost before it was written goes through the other server and stays on its way")
    func lostBeforeWritten() async throws {
        let two = try await TwoRoutes.start(slowAnswer: nil, isFastOnFirst: false)
        let core = two.route.engine.core
        let id = UUID()
        await core.sendAndLose(id, server: two.route.servers[1])
        #expect(await eventually { two.texts(0) == 1 })
        // The queue of the lost server has reported its packet by then.
        try await Task.sleep(for: .milliseconds(300))
        #expect(await core.awaitsProof(id))
        #expect(two.texts(0) == 1)
        // The ordinary second copy after 30 s, besides the extra ones after 5 and 12 s.
        await two.pass(33)
        #expect(two.texts(0) >= 4, "\(two.texts(0))")
        await two.route.stop()
    }

    @Test("Whatever the lost server reports, the copy on the other one is neither taken back nor counted as sent",
          arguments: LateResult.allCases)
    private func lateResult(_ result: LateResult) async throws {
        let two = try await TwoRoutes.start(slowAnswer: nil, isFastOnFirst: false)
        #expect(await two.route.engine.core.keepsSecondCopy(UUID(), server: two.route.servers[1], after: result.error))
        #expect(await eventually { two.texts(0) == 1 })
        await two.route.stop()
    }

    @Test("A queued text without a next step goes on with the next tick while a server is connected")
    func strandedText() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        let id = await harness.sendFirstCopy()
        await harness.engine.core.strand(id)
        #expect(await harness.clock.advance(upTo: 3) { harness.copies.count == 2 })
        await harness.finish()
    }

    @Test("A text whose copy is still being written does not go again with a tick")
    func beingWritten() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        let id = await harness.sendFirstCopy()
        await harness.engine.core.holdWrite(id)
        await harness.pass(5)
        #expect(await harness.settledCopies() == 1)
        await harness.finish()
    }

    @Test("A cancelled search for a stamp does not fail the message that waits for the next one")
    func cancelledSearch() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        let id = await harness.sendFirstCopy()
        await harness.engine.core.endCancelledSearch(id).value
        #expect(await harness.engine.core.awaitsStamp(id))
        await harness.finish()
    }

    @Test("On a slow radio, texts sent together go once each when their proofs come one after the other")
    func slowRadio() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        await harness.engine.setRelayChoice(.off, previous: nil)
        for _ in 0 ..< 6 { _ = await harness.sendFirstCopy() }
        for copy in harness.copies {
            await harness.pass(4)
            try harness.prove(copy)
            #expect(await harness.settledCopies() == 6)
        }
        #expect(harness.events.all.filter { if case .outbound(_, let status) = $0 { isDelivered(status) } else { false } }.count == 6)
        await harness.finish()
    }

    @Test("A text that left long before the answered one still goes at once")
    func longBefore() async throws {
        let harness = try await WaitHarness.start(hearsRelay: false)
        await harness.engine.setRelayChoice(.off, previous: nil)
        _ = await harness.sendFirstCopy()
        await harness.pass(14)
        _ = await harness.sendFirstCopy()
        await harness.pass(6)
        try harness.prove(harness.copies[1])
        #expect(await eventually { harness.copies.count == 3 })
        await harness.finish()
    }
}
