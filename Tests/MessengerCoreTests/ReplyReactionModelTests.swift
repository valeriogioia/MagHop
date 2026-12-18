// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// An engine that records the reply and reaction calls of the app model.
final class ReferenceRecordingEngine: MessengerEngine, MessageReferencing, @unchecked Sendable {
    /// One call the model made.
    enum Call: Equatable {
        case send(id: UUID, content: String)
        case reply(id: UUID, content: String, reply: OutgoingReply, resumed: Bool)
        case reaction(id: UUID, to: Data, target: Data, change: ReactionChange, issuedAt: Date)
        case stopSending(UUID)
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    let ownDestination = Data(repeating: 0x99, count: 16)
    let maximumContentLength = 1000

    /// Every call so far.
    var calls: [Call] {
        lock.withLock { recorded }
    }

    /// The reaction changes handed over so far.
    var reactions: [(id: UUID, change: ReactionChange, issuedAt: Date)] {
        calls.compactMap {
            if case .reaction(let id, _, _, let change, let issuedAt) = $0 { return (id, change, issuedAt) }
            return nil
        }
    }

    /// The replies handed over so far.
    var replies: [(id: UUID, reply: OutgoingReply)] {
        calls.compactMap {
            if case .reply(let id, _, let reply, _) = $0 { return (id, reply) }
            return nil
        }
    }

    /// The ids stopped so far.
    var stopped: [UUID] {
        calls.compactMap { if case .stopSending(let id) = $0 { return id } else { return nil } }
    }

    /// Records a call.
    private func record(_ call: Call) {
        lock.withLock { recorded.append(call) }
    }

    /// Returns a stream that never yields: the tests hand events to the model directly.
    func events() -> AsyncStream<MessengerEvent> {
        AsyncStream { _ in }
    }

    /// Does nothing.
    func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {}

    /// Does nothing.
    func updateServers(_ servers: [ServerEndpoint]) async {}

    /// Does nothing.
    func stop() async {}

    /// Does nothing.
    func announce() async {}

    /// Records the message.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {
        record(.send(id: id, content: content))
    }

    /// Records the stop.
    func stopSending(id: UUID) async {
        record(.stopSending(id))
    }

    /// Does nothing.
    func checkForMessages() async {}

    /// Records the reply.
    func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool,
        reply: OutgoingReply, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        record(.reply(id: id, content: content, reply: reply, resumed: lastAttemptAt != nil))
    }

    /// Records the reaction.
    func sendReaction(id: UUID, to destination: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date) async {
        record(.reaction(id: id, to: destination, target: target, change: change, issuedAt: issuedAt))
    }
}

@MainActor
@Suite("Replies and reactions in the app model")
struct ReplyReactionModelTests {
    nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let peer = Data(repeating: 0x11, count: 16)

    /// A model over a fresh store and a recording engine, launched.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: ReferenceRecordingEngine
        let model: MessengerModel
        let clock: StatusClock

        @MainActor
        init(directory: TemporaryDirectory? = nil) async throws {
            self.directory = try directory ?? TemporaryDirectory()
            let clock = StatusClock(ReplyReactionModelTests.start)
            self.clock = clock
            store = try MessengerStore(directory: self.directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = ReferenceRecordingEngine()
            model = MessengerModel(engine: engine, store: store, now: { clock.now })
            await model.launch()
        }

        /// A message from the peer with hash `hash`, stored and returned.
        @MainActor
        @discardableResult
        func receive(
            _ text: String, hash: UInt8, signature: MessageSignature = .valid, reply: InboundReply? = nil
        ) throws -> StoredMessage {
            clock.advance(1)
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: hash, count: 32), source: ReplyReactionModelTests.peer, sentAt: clock.now,
                receivedAt: clock.now, title: "", content: text, signature: signature, route: .direct, reply: reply
            )))
            return try #require(model.messages(with: ReplyReactionModelTests.peer).last { $0.messageHash == Data(repeating: hash, count: 32) })
        }

        /// One of our messages, sent and reported with hash `hash`.
        @MainActor
        func sent(_ text: String, hash: UInt8) async throws -> StoredMessage {
            clock.advance(1)
            #expect(await model.send(text, to: ReplyReactionModelTests.peer))
            let message = try #require(model.messages(with: ReplyReactionModelTests.peer).last { $0.direction == .outbound })
            model.handle(.outboundMessage(id: message.id, messageHash: Data(repeating: hash, count: 32), requestsReceipt: false))
            model.handle(.outbound(id: message.id, status: .sent(at: clock.now)))
            return try #require(model.message(message.id, with: ReplyReactionModelTests.peer))
        }

        /// A reaction from the peer.
        @MainActor
        func peerReacts(
            _ emoji: String?, to target: Data, at offset: TimeInterval, hash: UInt8, signature: MessageSignature = .valid
        ) {
            model.handle(.reaction(IncomingReaction(
                messageHash: Data(repeating: hash, count: 32), source: ReplyReactionModelTests.peer, target: target, emoji: emoji,
                sentAt: ReplyReactionModelTests.start.addingTimeInterval(offset), receivedAt: clock.now, signature: signature
            )))
        }
    }

    // MARK: Replies

    @Test("Only verified incoming and stable outgoing messages can be answered")
    func eligibility() async throws {
        let harness = try await Harness()
        let model = harness.model
        let verified = try harness.receive("Hello", hash: 0x01)
        let pending = try harness.receive("Maybe", hash: 0x02, signature: .unknownSender)
        let invalid = try harness.receive("Forged", hash: 0x03, signature: .invalid)
        #expect(model.canReference(verified))
        #expect(!model.canReference(pending) && !model.canReference(invalid))
        #expect(!model.setReplyTarget(invalid.id, in: Self.peer))
        // Our message is eligible only once it was built and sent.
        #expect(await model.send("Queued", to: Self.peer))
        let queued = try #require(model.messages(with: Self.peer).last)
        #expect(!model.canReference(queued))
        let sent = try await harness.sent("Out", hash: 0x04)
        #expect(model.canReference(sent))
        model.handle(.outbound(id: sent.id, status: .failed(reason: "No path")))
        #expect(!model.canReference(try #require(model.message(sent.id, with: Self.peer))))
        // A blocked chat is read-only.
        #expect(await model.block(Self.peer) == .changed)
        #expect(!model.canReference(verified))
    }

    @Test("A reply carries the reference and an excerpt; the quote alone cannot send")
    func sendsReply() async throws {
        let harness = try await Harness()
        let model = harness.model
        let original = try harness.receive("Are we still on for six?\nLet me know", hash: 0x05)
        #expect(model.setReplyTarget(original.id, in: Self.peer))
        let target = try #require(model.replyTarget(for: Self.peer))
        #expect(target.author == .peer(Self.peer) && target.excerpt == "Are we still on for six?\nLet me know")
        // A blank text never sends, and the target stays.
        #expect(await model.send("   ", to: Self.peer) == false)
        #expect(model.replyTarget(for: Self.peer) != nil)
        #expect(await model.send("Yes!", to: Self.peer))
        let reply = try #require(harness.engine.replies.last)
        #expect(reply.reply.messageHash == Data(repeating: 0x05, count: 32))
        #expect(reply.reply.quote == "Are we still on for six? Let me know")
        #expect(model.replyTarget(for: Self.peer) == nil)
        let stored = try #require(model.message(reply.id, with: Self.peer))
        #expect(stored.text == "Yes!" && stored.reply?.messageHash == Data(repeating: 0x05, count: 32))
        // Our own reply shows the quote of the original.
        #expect(model.replyQuote(for: stored) == .original(messageID: original.id, author: .peer(Self.peer), excerpt: original.text))
        // Cancel reply keeps the draft.
        model.setDraft("Draft", for: Self.peer)
        #expect(model.setReplyTarget(original.id, in: Self.peer))
        model.cancelReply(in: Self.peer)
        #expect(model.replyTarget(for: Self.peer) == nil && model.draft(for: Self.peer) == "Draft")
    }

    @Test("A source that became unavailable stops the send and keeps the draft")
    func unavailableSource() async throws {
        let harness = try await Harness()
        let model = harness.model
        let mine = try await harness.sent("Mine", hash: 0x06)
        #expect(model.setReplyTarget(mine.id, in: Self.peer))
        #expect(model.replyTarget(for: Self.peer)?.author == .you)
        model.handle(.outbound(id: mine.id, status: .failed(reason: "No path")))
        #expect(model.replyTarget(for: Self.peer) == nil)
        let before = harness.engine.calls.count
        #expect(await model.send("Answer", to: Self.peer) == false)
        #expect(harness.engine.calls.count == before)
        #expect(model.replyNotice(for: Self.peer) == .originalUnavailable)
        #expect(ReplyDraftNotice.originalUnavailable.text == "Original message unavailable")
        // Reviewed, it goes as an ordinary message.
        #expect(await model.send("Answer", to: Self.peer))
        #expect(harness.engine.replies.isEmpty)
    }

    @Test("Try again and a relaunch keep the reference")
    func retryKeepsReference() async throws {
        let directory = try TemporaryDirectory()
        let harness = try await Harness(directory: directory)
        let original = try harness.receive("Original", hash: 0x07)
        #expect(harness.model.setReplyTarget(original.id, in: Self.peer))
        #expect(await harness.model.send("Reply", to: Self.peer))
        let first = try #require(harness.engine.replies.last)
        harness.model.handle(.outbound(id: first.id, status: .failed(reason: "No path")))
        #expect(await harness.model.retry(messageID: first.id))
        let again = try #require(harness.engine.replies.last)
        #expect(again.id == first.id && again.reply == first.reply && harness.engine.replies.count == 2)
        harness.model.saveNow()

        // A relaunch hands the pending reply back with its reference.
        let relaunched = try await Harness(directory: directory)
        let resumed = try #require(relaunched.engine.calls.last)
        #expect(resumed == .reply(id: first.id, content: "Reply", reply: first.reply, resumed: true))
        let stored = try #require(relaunched.model.message(first.id, with: Self.peer))
        #expect(stored.reply == StoredReply(messageHash: first.reply.messageHash, quote: first.reply.quote))
    }

    @Test("Incoming references resolve within the conversation, or are unavailable")
    func resolvesIncoming() async throws {
        let harness = try await Harness()
        let model = harness.model
        let mine = try await harness.sent("Lunch?", hash: 0x08)
        let toMine = try harness.receive("Sure", hash: 0x09, reply: .reference(messageHash: Data(repeating: 0x08, count: 32), quote: "Lunch?"))
        #expect(model.replyQuote(for: toMine) == .original(messageID: mine.id, author: .you, excerpt: "Lunch?"))
        #expect(model.originalMessage(forReply: toMine)?.id == mine.id)
        // Missing, malformed, and an original with an invalid signature are unavailable.
        let missing = try harness.receive("Hm", hash: 0x0A, reply: .reference(messageHash: Data(repeating: 0x0B, count: 32), quote: "Secret"))
        #expect(model.replyQuote(for: missing) == .unavailable)
        #expect(model.originalMessage(forReply: missing) == nil)
        let malformed = try harness.receive("Odd", hash: 0x0C, reply: .malformed)
        #expect(model.replyQuote(for: malformed) == .unavailable)
        _ = try harness.receive("Forged", hash: 0x0D, signature: .invalid)
        let toForged = try harness.receive("Re", hash: 0x0E, reply: .reference(messageHash: Data(repeating: 0x0D, count: 32), quote: nil))
        #expect(model.replyQuote(for: toForged) == .unavailable)
        // A plain message is not a reply.
        let plain = try harness.receive("Plain", hash: 0x0F)
        #expect(model.replyQuote(for: plain) == nil)
        // The missing original arriving later resolves locally.
        let late = try harness.receive("Late original", hash: 0x0B)
        let refreshed = try #require(model.message(missing.id, with: Self.peer))
        #expect(model.replyQuote(for: refreshed) == .original(messageID: late.id, author: .peer(Self.peer), excerpt: "Late original"))
        // An attachment-only original is quoted with a safe label.
        var photo = StoredMessage(peer: Self.peer, direction: .inbound, text: "", date: Self.start)
        photo.attachments = [StoredAttachment(kind: .image, name: "photo.jpg", size: 10)]
        #expect(MessengerModel.excerpt(of: photo) == "Photo")
    }

    @Test("Stores of earlier versions read without replies or reactions")
    func backwardCompatibility() throws {
        let json = #"{"id":"6E0F3C1A-5B2D-4C8E-9A71-2F4D6B8C0E13","peer":"EREREREREREREREREREREQ==","direction":"inbound","title":"","text":"Hi","date":0}"#
        let message = try JSONDecoder().decode(StoredMessage.self, from: Data(json.utf8))
        #expect(message.reply == nil && message.text == "Hi")
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        #expect(store.reactions(with: Self.peer).isEmpty && store.allPendingReactions.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("reactions.json").path))
    }

    // MARK: Reactions

    @Test("A reaction is pending until delivered, then replaced and removed")
    func reactsAndConfirms() async throws {
        let harness = try await Harness()
        let model = harness.model
        let message = try harness.receive("Photo from the hike", hash: 0x21)
        #expect(await model.react("👍", to: message))
        let first = try #require(harness.engine.reactions.last)
        #expect(first.change == .react(emoji: "👍", replacing: false))
        #expect(first.change.fallbackText == "Reacted 👍 to a message.")
        var reactions = model.reactions(for: message)
        #expect(reactions.ownEmoji == "👍" && reactions.isPending)
        #expect(reactions.chips == [ReactionChip(emoji: "👍", count: 1, includesYou: true, isPending: true)])
        model.handle(.outbound(id: first.id, status: .delivered(at: harness.clock.now)))
        reactions = model.reactions(for: message)
        #expect(reactions.ownEmoji == "👍" && !reactions.isPending && reactions.failure == nil)
        // The same choice again sends nothing; a different one replaces it.
        #expect(await model.react("👍", to: message))
        #expect(harness.engine.reactions.count == 1)
        harness.clock.advance(5)
        #expect(await model.react("❤️", to: message))
        let second = try #require(harness.engine.reactions.last)
        #expect(second.change == .react(emoji: "❤️", replacing: true) && second.issuedAt > first.issuedAt)
        #expect(second.change.fallbackText == "Changed reaction to ❤️.")
        model.handle(.outbound(id: second.id, status: .storedForDelivery(at: harness.clock.now, node: Data(repeating: 1, count: 16))))
        #expect(model.reactions(for: message).ownEmoji == "❤️")
        // Removal.
        #expect(await model.removeReaction(from: message))
        let removal = try #require(harness.engine.reactions.last)
        #expect(removal.change == .remove && removal.change.fallbackText == "Removed a reaction.")
        #expect(model.reactions(for: message).ownEmoji == nil)
        model.handle(.outbound(id: removal.id, status: .delivered(at: harness.clock.now)))
        #expect(model.reactions(for: message).isEmpty)
        #expect(await model.removeReaction(from: message) == false)
        // Not a reaction: text, and ineligible messages.
        #expect(await model.react("ok", to: message) == false)
        let invalid = try harness.receive("Forged", hash: 0x22, signature: .invalid)
        #expect(await model.react("👍", to: invalid) == false)
    }

    @Test("A failed change restores the confirmed choice; Try again retries only it")
    func failureAndRetry() async throws {
        let harness = try await Harness()
        let model = harness.model
        let message = try await harness.sent("Dinner at eight", hash: 0x23)
        #expect(await model.react("👍", to: message))
        let first = try #require(harness.engine.reactions.last)
        model.handle(.outbound(id: first.id, status: .delivered(at: harness.clock.now)))
        harness.clock.advance(1)
        #expect(await model.react("😂", to: message))
        let change = try #require(harness.engine.reactions.last)
        model.handle(.outbound(id: change.id, status: .failed(reason: "No path")))
        var reactions = model.reactions(for: message)
        #expect(reactions.ownEmoji == "👍" && !reactions.isPending)
        #expect(reactions.failure?.text == "Couldn’t send 😂")
        #expect(await model.retryReaction(for: message))
        let retried = try #require(harness.engine.reactions.last)
        #expect(retried.id == change.id && retried.issuedAt == change.issuedAt && retried.change == change.change)
        reactions = model.reactions(for: message)
        #expect(reactions.ownEmoji == "😂" && reactions.isPending && reactions.failure == nil)
        // A failed removal, dismissed, keeps the confirmed choice and sends nothing.
        model.handle(.outbound(id: change.id, status: .delivered(at: harness.clock.now)))
        harness.clock.advance(1)
        #expect(await model.removeReaction(from: message))
        let removal = try #require(harness.engine.reactions.last)
        model.handle(.outbound(id: removal.id, status: .relayFailed(.noRelay)))
        #expect(model.reactions(for: message).failure?.text == "Couldn’t remove reaction")
        let count = harness.engine.reactions.count
        model.dismissReactionFailure(for: message)
        #expect(model.reactions(for: message).ownEmoji == "😂" && model.reactions(for: message).failure == nil)
        #expect(harness.engine.reactions.count == count)
    }

    @Test("A new choice supersedes a pending one; its late completion is ignored")
    func staleCompletion() async throws {
        let harness = try await Harness()
        let model = harness.model
        let message = try harness.receive("Hi", hash: 0x24)
        #expect(await model.react("😮", to: message))
        let first = try #require(harness.engine.reactions.last)
        #expect(await model.react("🙏", to: message))
        let second = try #require(harness.engine.reactions.last)
        #expect(harness.engine.stopped.contains(first.id))
        #expect(second.change == .react(emoji: "🙏", replacing: true))
        model.handle(.outbound(id: first.id, status: .delivered(at: harness.clock.now)))
        let reactions = model.reactions(for: message)
        #expect(reactions.ownEmoji == "🙏" && reactions.isPending)
    }

    @Test("Peer reactions are verified, deduplicated and ordered by the author's time")
    func incomingOrdering() async throws {
        let harness = try await Harness()
        let model = harness.model
        let message = try await harness.sent("Look at this", hash: 0x25)
        let target = Data(repeating: 0x25, count: 32)
        let peerBefore = model.peer(Self.peer)
        let lastBefore = model.lastMessage(with: Self.peer)
        harness.peerReacts("❤️", to: target, at: 10, hash: 0x31)
        #expect(model.reactions(for: message).entries == [MessageReaction(author: .peer(Self.peer), emoji: "❤️", isPending: false)])
        // An older change arriving late, and a duplicate, change nothing.
        harness.peerReacts("😢", to: target, at: 5, hash: 0x32)
        harness.peerReacts("❤️", to: target, at: 10, hash: 0x31)
        #expect(model.reactions(for: message).entries.map(\.emoji) == ["❤️"])
        // A newer removal wins; a stale add after it does not resurrect the reaction.
        harness.peerReacts(nil, to: target, at: 20, hash: 0x33)
        #expect(model.reactions(for: message).isEmpty)
        harness.peerReacts("👍", to: target, at: 15, hash: 0x34)
        #expect(model.reactions(for: message).isEmpty)
        // Unverified: held until the signature checks out; an invalid one never applies.
        harness.peerReacts("😂", to: target, at: 30, hash: 0x35, signature: .unknownSender)
        #expect(model.reactions(for: message).isEmpty)
        model.handle(.signatureUpdated(messageHash: Data(repeating: 0x35, count: 32), signature: .valid))
        #expect(model.reactions(for: message).entries.map(\.emoji) == ["😂"])
        harness.peerReacts("🙏", to: target, at: 40, hash: 0x36, signature: .invalid)
        #expect(model.reactions(for: message).entries.map(\.emoji) == ["😂"])
        // Matching choices combine into one chip.
        #expect(await model.react("😂", to: message))
        #expect(model.reactions(for: message).chips.first?.count == 2)
        // Reactions never touch Chats order, previews, unread counts or messages.
        #expect(model.peer(Self.peer).unreadCount == peerBefore.unreadCount)
        #expect(model.lastMessage(with: Self.peer)?.id == lastBefore?.id)
        #expect(model.messages(with: Self.peer).count == 1)
    }

    @Test("Reactions persist across launches; a pending change is handed back")
    func persistence() async throws {
        let directory = try TemporaryDirectory()
        let harness = try await Harness(directory: directory)
        let message = try harness.receive("Saved", hash: 0x26)
        let target = Data(repeating: 0x26, count: 32)
        harness.peerReacts("❤️", to: target, at: 1, hash: 0x41)
        #expect(await harness.model.react("👍", to: message))
        let pending = try #require(harness.engine.reactions.last)
        harness.model.saveNow()
        let relaunched = try await Harness(directory: directory)
        let reloaded = try #require(relaunched.model.message(message.id, with: Self.peer))
        let reactions = relaunched.model.reactions(for: reloaded)
        #expect(reactions.entries.map(\.emoji) == ["❤️", "👍"] && reactions.isPending)
        #expect(relaunched.engine.reactions.last?.id == pending.id)
        #expect(relaunched.engine.reactions.last?.issuedAt == pending.issuedAt)
    }

    @Test("Blocking cancels pending changes, keeps chips read-only and drops new reactions")
    func blocked() async throws {
        let harness = try await Harness()
        let model = harness.model
        let message = try harness.receive("Hi", hash: 0x27)
        let target = Data(repeating: 0x27, count: 32)
        harness.peerReacts("❤️", to: target, at: 1, hash: 0x51)
        #expect(await model.react("👍", to: message))
        let pending = try #require(harness.engine.reactions.last)
        #expect(await model.block(Self.peer) == .changed)
        #expect(harness.engine.stopped.contains(pending.id))
        let reactions = model.reactions(for: message)
        #expect(reactions.entries.map(\.emoji) == ["❤️"] && !reactions.isPending)
        #expect(!model.canReact(to: message))
        #expect(await model.react("😂", to: message) == false)
        harness.peerReacts("😢", to: target, at: 2, hash: 0x52)
        #expect(model.reactions(for: message).entries.map(\.emoji) == ["❤️"])
        // Nothing is replayed after unblocking.
        let count = harness.engine.reactions.count
        #expect(await model.unblock(Self.peer) == .changed)
        #expect(harness.engine.reactions.count == count)
    }

    @Test("Quiet alerts for verified reactions to our messages, honoring mute and previews")
    func notifications() async throws {
        let harness = try await Harness()
        let model = harness.model
        _ = try await harness.sent("Our message", hash: 0x28)
        try harness.receive("Their message", hash: 0x29)
        model.openConversation(with: Self.peer)
        model.closeConversation(with: Self.peer)
        let notifier = RecordingNotifier()
        var preview = NotificationPreview.nameAndMessage
        model.enableNotifications(notifier, senderName: { _ in "Maya" }, preview: { preview })
        model.isInForeground = false
        let delivered = notifier.delivered.count
        harness.peerReacts("❤️", to: Data(repeating: 0x28, count: 32), at: 1, hash: 0x61)
        #expect(notifier.delivered.count == delivered + 1)
        let alert = try #require(notifier.delivered.last)
        #expect(alert.title == "Maya" && alert.body == "Reacted ❤️ to your message" && alert.isQuiet)
        #expect(alert.identifier == MessageNotification.reactionIdentifier(peer: Self.peer, target: Data(repeating: 0x28, count: 32)))
        #expect(alert.threadIdentifier == Self.peer.hex)
        // A reaction to the peer's own message is not alerted.
        harness.peerReacts("👍", to: Data(repeating: 0x29, count: 32), at: 2, hash: 0x62)
        #expect(notifier.delivered.count == delivered + 1)
        // Previews follow the device choice.
        preview = .nameOnly
        harness.peerReacts("😂", to: Data(repeating: 0x28, count: 32), at: 3, hash: 0x63)
        #expect(notifier.delivered.last?.title == "Maya" && notifier.delivered.last?.body == "New activity")
        preview = .hidden
        harness.peerReacts("😮", to: Data(repeating: 0x28, count: 32), at: 4, hash: 0x64)
        #expect(notifier.delivered.last?.displayTitle == "MagHop" && notifier.delivered.last?.body == "New activity")
        // Muted: nothing; in the foreground: nothing.
        #expect(model.setMuted(true, for: Self.peer))
        harness.peerReacts("🙏", to: Data(repeating: 0x28, count: 32), at: 5, hash: 0x65)
        #expect(notifier.delivered.count == delivered + 3)
        #expect(model.setMuted(false, for: Self.peer))
        model.isInForeground = true
        harness.peerReacts("❤️", to: Data(repeating: 0x28, count: 32), at: 6, hash: 0x66)
        #expect(notifier.delivered.count == delivered + 3)
        // The badge never changes for reactions.
        #expect(Set(notifier.delivered.suffix(3).map(\.badge)).count == 1)
    }

    @Test("The reaction alert builder reveals only what the preview allows")
    func notificationBuilder() {
        let target = Data(repeating: 0xAB, count: 32)
        let full = MessageNotification.reaction(peer: Self.peer, target: target, emoji: "❤️", senderName: "Maya", badge: 3)
        #expect(full.displayTitle == "Maya" && full.body == "Reacted ❤️ to your message" && full.isQuiet && full.badge == 3)
        let name = MessageNotification.reaction(peer: Self.peer, target: target, emoji: "❤️", senderName: "Maya", badge: 3, preview: .nameOnly)
        #expect(name.displayTitle == "Maya" && name.body == "New activity")
        let hidden = MessageNotification.reaction(peer: Self.peer, target: target, emoji: "❤️", senderName: "Maya", badge: 3, preview: .hidden)
        #expect(hidden.displayTitle == "MagHop" && hidden.body == "New activity")
        let unnamed = MessageNotification.reaction(peer: Self.peer, target: target, emoji: "❤️", senderName: nil, badge: 0, preview: .nameOnly)
        #expect(unnamed.displayTitle == "MagHop")
        #expect(full.identifier != MessageNotification.identifier(for: Self.peer))
        #expect(full.identifier == name.identifier)
    }
}
