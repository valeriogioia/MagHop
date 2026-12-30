// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// The demo engine supports replies and reactions on our own messages: it reports the LXMF hash
/// of what it sends, and delivers reaction changes.
@Suite("Demo replies and reactions")
struct DemoReferenceTests {
    /// Collects the engine's events until `count` arrived. The minute only ends a test that hangs: the
    /// steps of the demo take longer than their pauses on a loaded machine.
    private func events(of engine: MockMessengerEngine, count: Int) async -> [MessengerEvent] {
        let stream = engine.events()
        let task = Task {
            var collected: [MessengerEvent] = []
            for await event in stream {
                collected.append(event)
                if collected.count >= count || Task.isCancelled { break }
            }
            return collected
        }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(60))
            task.cancel()
        }
        let result = await task.value
        timeout.cancel()
        return result
    }

    @Test("A demo send reports the message's hash before it is sent")
    func demoSendReportsHash() async {
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16), behavior: .demo)
        let id = UUID()
        let collector = Task { await events(of: engine, count: 4) }
        await engine.send(id: id, to: Data(repeating: 0xAB, count: 16), content: "Hello there", sentAt: Date(), retryUntil: nil)
        let received = await collector.value
        let hashes = received.compactMap { event -> Data? in
            if case .outboundMessage(let messageID, let hash, _) = event, messageID == id { return hash }
            return nil
        }
        #expect(hashes.count == 1)
        #expect(hashes.first?.count == LXMFReply.messageHashLength)
        let sentIndex = received.firstIndex {
            if case .outbound(let messageID, .sent) = $0 { return messageID == id }
            return false
        }
        let hashIndex = received.firstIndex {
            if case .outboundMessage = $0 { return true }
            return false
        }
        #expect(sentIndex != nil && hashIndex != nil && hashIndex! < sentIndex!)
    }

    @Test("A demo reaction change is queued, then delivered")
    func demoReactionDelivered() async {
        let engine = MockMessengerEngine(ownDestination: Data(repeating: 0x99, count: 16), behavior: .demo)
        let id = UUID()
        let collector = Task { await events(of: engine, count: 2) }
        await engine.sendReaction(
            id: id, to: Data(repeating: 0xAB, count: 16), target: Data(repeating: 0xC1, count: 32),
            change: .react(emoji: "👍", replacing: false), issuedAt: Date(), retryUntil: Date().addingTimeInterval(60)
        )
        let received = await collector.value
        #expect(received.contains {
            if case .outbound(let messageID, .delivered) = $0 { return messageID == id }
            return false
        })
    }
}
