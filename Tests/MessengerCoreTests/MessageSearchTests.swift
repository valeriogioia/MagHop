// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// Chats search in message text: matching rules, privacy exclusions, index updates through
/// the model, ordering, and the time of one search over 20,000 messages.
@MainActor
@Suite("Chats search in message text")
struct MessageSearchTests {
    /// The model's clock.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// The peers of the conversations.
    static let luca = Fixture.destination(0x1C)
    static let maya = Fixture.destination(0x3A)

    /// A message from or to `peer`, `minutesAgo` before now.
    static func message(
        _ text: String, title: String = "", peer: Data = luca, minutesAgo: Double = 0,
        direction: StoredMessage.Direction = .inbound, signature: SignatureState? = .valid,
        attachments: [StoredAttachment]? = nil
    ) -> StoredMessage {
        var message = StoredMessage(
            peer: peer, direction: direction, title: title, text: text, date: now.addingTimeInterval(-minutesAgo * 60),
            signature: direction == .inbound ? signature : nil
        )
        message.attachments = attachments
        return message
    }

    /// An index holding `messages`, grouped by peer.
    static func index(_ messages: [StoredMessage]) -> MessageSearchIndex {
        let index = MessageSearchIndex()
        for (peer, list) in Dictionary(grouping: messages, by: \.peer) {
            index.update(peer, messages: list)
        }
        return index
    }

    @Test("The caption of a video is found once its check has ended")
    func captionAfterCheck() {
        var message = Self.message("The lake this morning", attachments: [
            StoredAttachment(kind: .file, name: "Lake.mov", size: 900, video: .unchecked),
        ])
        let index = Self.index([message])
        #expect(index.search("lake").isEmpty)
        message.attachments?[0].video = .playable
        index.update(message.peer, messages: [message])
        #expect(index.search("lake").count == 1)
    }

    /// A model over a store in a temporary directory, launched.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let model: MessengerModel

        /// Creates and launches the harness.
        @MainActor
        init() async throws {
            directory = try TemporaryDirectory()
            store = try MessengerStore(directory: directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
            model = MessengerModel(engine: engine, store: store, now: { MessageSearchTests.now })
            await model.launch()
        }

        /// A verified message from `source`.
        @MainActor
        func receive(_ text: String, from source: Data = MessageSearchTests.luca, hash: UInt8, minutesAgo: Double = 1) {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: hash, count: 31) + source.prefix(1), source: source,
                sentAt: MessageSearchTests.now.addingTimeInterval(-minutesAgo * 60),
                receivedAt: MessageSearchTests.now.addingTimeInterval(-minutesAgo * 60), title: "",
                content: text, signature: .valid, route: .direct
            )))
        }

        /// The texts found for `query`, newest first.
        @MainActor
        func found(_ query: String) async -> [String] {
            await model.searchMessages(query).map(\.text)
        }
    }

    // MARK: - Matching rules

    @Test("Matching ignores case and diacritics in both directions")
    func diacritics() {
        let index = Self.index([Self.message("Caffè al bar più tardi?"), Self.message("Meet at the CAFE", peer: Self.maya)])
        #expect(index.search("caffe").count == 1)
        #expect(index.search("CAFFÈ").count == 1)
        #expect(index.search("PIU").count == 1)
        #expect(index.search("café").map(\.text) == ["Meet at the CAFE"])
        #expect(index.search("  ").isEmpty)
        #expect(index.search("tea").isEmpty)
        let repeated = Self.index([Self.message("bar, bar and bar"), Self.message("crowbar", peer: Self.maya)])
        #expect(repeated.search("bar").count == 2)
    }

    @Test("The title is searched; automatic photo file name labels are not")
    func photoLabelsIgnored() {
        let photo = StoredAttachment(kind: .image, name: "IMG_2048.JPG", size: 92_000, format: "jpg")
        let index = Self.index([
            Self.message("[IMG_2048.JPG]\nSunset at the pier", title: "[IMG_2048.JPG]", attachments: [photo]),
            Self.message("Body", title: "Harbour plan", peer: Self.maya),
        ])
        #expect(index.search("IMG_2048").isEmpty)
        #expect(index.search("jpg").isEmpty)
        #expect(index.search("sunset").map(\.text) == ["Sunset at the pier"])
        #expect(index.search("harbour").map(\.text) == ["Harbour plan\nBody"])
    }

    @Test("Messages hidden behind an invalid signature are never matched")
    func invalidSignatureExcluded() {
        let index = Self.index([
            Self.message("secret plan", signature: .invalid),
            Self.message("public plan", signature: .unknownSender),
        ])
        #expect(index.search("plan").map(\.text) == ["public plan"])
        #expect(index.search("secret").isEmpty)
    }

    @Test("The excerpt keeps the words around the match, on one line, with the match marked")
    func excerpt() throws {
        let hit = try #require(Self.index([Self.message("First line\nsee you at the Café tomorrow")]).search("cafe").first)
        let excerpt = hit.excerpt(for: "cafe")
        #expect(excerpt.text == "First line see you at the Café tomorrow")
        let range = try #require(excerpt.highlight)
        #expect(excerpt.text[range] == "Café")
    }

    @Test("Results come newest first across chats")
    func ordering() {
        let index = Self.index([
            Self.message("plan A", minutesAgo: 30),
            Self.message("plan B", peer: Self.maya, minutesAgo: 10),
            Self.message("plan C", minutesAgo: 20, direction: .outbound),
            Self.message("plan D", peer: Self.maya, minutesAgo: 40),
        ])
        #expect(index.search("plan").map(\.text) == ["plan B", "plan C", "plan A", "plan D"])
        #expect(index.search("plan", excluding: [Self.maya]).map(\.text) == ["plan C", "plan A"])
    }

    @Test("A changed message is folded again; a removed conversation is forgotten")
    func indexUpdates() {
        var message = Self.message("old words")
        let index = Self.index([message, Self.message("other", peer: Self.maya)])
        #expect(index.search("old").count == 1)
        message.text = "new words"
        index.update(Self.luca, messages: [message])
        #expect(index.search("old").isEmpty)
        #expect(index.search("new").count == 1)
        index.update(Self.luca, messages: [])
        #expect(index.search("words").isEmpty)
        index.retain(only: [])
        #expect(index.search("other").isEmpty)
        #expect(index.count == 0)
    }

    // MARK: - Through the model

    @Test("A received message is found; blocked contacts are left out until unblocked")
    func receiveAndBlock() async throws {
        let harness = try await Harness()
        #expect(await harness.found("pier").isEmpty)
        harness.receive("Meet at the pier", hash: 1, minutesAgo: 2)
        harness.receive("The pier is closed", from: Self.maya, hash: 2, minutesAgo: 1)
        #expect(await harness.found("pier") == ["The pier is closed", "Meet at the pier"])
        #expect(await harness.model.block(Self.maya) == .changed)
        #expect(await harness.found("pier") == ["Meet at the pier"])
        #expect(await harness.model.unblock(Self.maya) == .changed)
        #expect(await harness.found("pier").count == 2)
    }

    @Test("A deleted message and a deleted chat leave the results")
    func deleteAndDeleteChat() async throws {
        let harness = try await Harness()
        harness.receive("lunch at noon", hash: 1)
        let id = UUID()
        harness.store.addOutbound(id: id, to: Self.luca, text: "lunch tomorrow", at: Self.now)
        harness.model.handle(.outbound(id: id, status: .waitingForPath))
        #expect(await harness.found("lunch").count == 2)
        await harness.model.stopSending(messageID: id)
        _ = await harness.model.deleteMessage(messageID: id)
        #expect(await harness.found("lunch") == ["lunch at noon"])
        _ = await harness.model.deleteChat(with: Self.luca)
        #expect(await harness.found("lunch").isEmpty)
    }

    @Test("Opening a result marks read only up to the match; the end of the chat reads the rest")
    func openingResultKeepsSkippedUnread() async throws {
        let harness = try await Harness()
        harness.receive("Breakfast?", hash: 1, minutesAgo: 5)
        harness.receive("The north gate opens at nine", hash: 2, minutesAgo: 4)
        harness.receive("Bring a torch", hash: 3, minutesAgo: 3)
        harness.receive("And water", hash: 4, minutesAgo: 2)
        #expect(harness.model.peer(Self.luca).unreadCount == 4)
        let hit = try #require(await harness.model.searchMessages("north").first)

        // The two messages after the match were skipped over: they stay unread.
        harness.model.openConversation(with: Self.luca, at: hit.messageID)
        #expect(harness.model.peer(Self.luca).unreadCount == 2)
        // A message arriving before the reader reaches the end stays unread too.
        harness.receive("See you", hash: 5, minutesAgo: 1)
        #expect(harness.model.peer(Self.luca).unreadCount == 3)
        // Coming back from the background keeps them unread.
        harness.model.appDidEnterBackground()
        await harness.model.appDidBecomeActive()
        #expect(harness.model.peer(Self.luca).unreadCount == 3)

        // Reaching the end reads everything, and later arrivals stay read.
        harness.model.readConversationToEnd(with: Self.luca)
        #expect(harness.model.peer(Self.luca).unreadCount == 0)
        harness.receive("On my way", hash: 6, minutesAgo: 0)
        #expect(harness.model.peer(Self.luca).unreadCount == 0)
        harness.model.closeConversation(with: Self.luca)

        // A plain open, after a result visit that was left early, reads the whole chat.
        harness.receive("Late again", hash: 7, minutesAgo: 0)
        harness.receive("Sorry", hash: 8, minutesAgo: 0)
        harness.model.openConversation(with: Self.luca, at: hit.messageID)
        #expect(harness.model.peer(Self.luca).unreadCount == 2)
        harness.model.closeConversation(with: Self.luca)
        #expect(harness.model.peer(Self.luca).unreadCount == 2)
        harness.model.openConversation(with: Self.luca)
        #expect(harness.model.peer(Self.luca).unreadCount == 0)
    }

    @Test("Opening a result that is gone marks nothing read; the latest message leaves nothing unread")
    func openingResultEdges() async throws {
        let harness = try await Harness()
        harness.receive("The north gate opens at nine", hash: 1, minutesAgo: 2)
        harness.receive("Last one", hash: 2, minutesAgo: 1)
        harness.model.openConversation(with: Self.luca, at: UUID())
        #expect(harness.model.peer(Self.luca).unreadCount == 2)
        harness.model.closeConversation(with: Self.luca)
        let last = try #require(harness.model.messages(with: Self.luca).last)
        harness.model.openConversation(with: Self.luca, at: last.id)
        #expect(harness.model.peer(Self.luca).unreadCount == 0)
    }

    // MARK: - Performance

    @Test("One search over 20,000 messages in 200 chats takes under 50 ms")
    func performance() {
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliett",
                     "kilo", "lima", "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango"]
        let index = MessageSearchIndex()
        var total = 0
        for chat in 0 ..< 200 {
            let peer = Fixture.destination(UInt8(chat))
            let messages = (0 ..< 100).map { number -> StoredMessage in
                let seed = chat * 100 + number
                var text = (0 ..< 12).map { words[(seed &* 7 &+ $0 &* 13) % words.count] }.joined(separator: " ")
                if seed % 97 == 0 {
                    text += " the rendezvous at the café"
                }
                return Self.message(text, peer: peer, minutesAgo: Double(seed))
            }
            total += messages.count
            index.update(peer, messages: messages)
        }
        let firstStart = Date()
        let first = index.search("rendezvous")
        let firstDuration = Date().timeIntervalSince(firstStart)
        var best = Double.infinity
        var found = 0
        for _ in 0 ..< 5 {
            let start = Date()
            found = index.search("Rendezvous at the cafe").count
            best = min(best, Date().timeIntervalSince(start))
        }
        // A message arrives in a 100-message chat: only the new message is folded.
        var changed = (0 ..< 100).map { Self.message("filler \($0)", peer: Fixture.destination(0), minutesAgo: Double($0)) }
        index.update(Fixture.destination(0), messages: changed)
        _ = index.search("filler")
        changed.append(Self.message("one more rendezvous", peer: Fixture.destination(0)))
        index.update(Fixture.destination(0), messages: changed)
        let updateStart = Date()
        let afterArrival = index.search("rendezvous")
        let updateDuration = Date().timeIntervalSince(updateStart)
        print("Chats search: \(total) messages, first search with folding \(Int(firstDuration * 1000)) ms, best search \(String(format: "%.2f", best * 1000)) ms, \(first.count) hits, search after an arrival \(String(format: "%.2f", updateDuration * 1000)) ms")
        #expect(afterArrival.first?.text == "one more rendezvous")
        #expect(total == 20_000)
        #expect(first.count == 207)
        #expect(found == 207)
        #expect(best < 0.05)
    }
}
