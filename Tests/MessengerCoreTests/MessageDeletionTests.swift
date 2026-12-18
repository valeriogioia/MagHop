// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// Delete message on a failed, expired, or stopped message (`mvp-failed-message-*` boards):
/// eligibility, what stays, the chat preview, day separators, races with a retry or delivery
/// evidence, stale engine reports, and durability.
@MainActor
@Suite("Local message deletion")
struct MessageDeletionTests {
    /// The model's clock.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// The peer of the conversation.
    static let bob = Fixture.destination(0xB0)

    /// A model over a store in a temporary directory and a recording mock engine.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: MockMessengerEngine
        let model: MessengerModel

        /// Creates the harness with complete settings.
        @MainActor
        init() throws {
            directory = try TemporaryDirectory()
            store = try MessengerStore(directory: directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 100)
            model = MessengerModel(engine: engine, store: store, now: { MessageDeletionTests.now })
        }

        /// Stores one of our messages sent `minutesAgo` before now and moves it to `state`.
        @MainActor
        @discardableResult
        func outgoing(_ text: String, minutesAgo: Double, state: OutboundStatus? = nil) -> UUID {
            let id = UUID()
            store.addOutbound(id: id, to: MessageDeletionTests.bob, text: text, at: MessageDeletionTests.now.addingTimeInterval(-minutesAgo * 60))
            if let state {
                model.handle(.outbound(id: id, status: state))
            }
            return id
        }

        /// Stores one of our messages sent `minutesAgo` before now and stops it (Stop sending).
        @MainActor
        @discardableResult
        func stopped(_ text: String, minutesAgo: Double) async -> UUID {
            let id = outgoing(text, minutesAgo: minutesAgo, state: .waitingForPath)
            await model.stopSending(messageID: id)
            return id
        }

        /// The texts of the conversation, oldest first.
        @MainActor
        var texts: [String] {
            model.messages(with: MessageDeletionTests.bob).map(\.text)
        }
    }

    /// A message of ours in `state`.
    static func outgoing(_ state: DeliveryState) -> StoredMessage {
        StoredMessage(peer: bob, direction: .outbound, text: "Hi", date: now, delivery: state)
    }

    @Test("Only failed, expired, and stopped messages of ours offer Delete message, last in the menu")
    func eligibilityByState() {
        let deletable: [DeliveryState] = [
            .failed(reason: "No path to the recipient after 24 hours"), .stopped, .relayFailed(.declined),
        ]
        for state in deletable {
            let message = Self.outgoing(state)
            #expect(message.isLocallyDeletable)
            #expect(MessageAction.actions(for: message) == [.copy, .tryAgain, .info, .deleteMessage])
            #expect(DeliveryReceipt(state).canRetry)
        }
        let kept: [DeliveryState] = [
            .queued, .waitingForPath, .sent(at: Self.now), .delivered(at: Self.now), .preparing, .sendingToRelay,
            .storedForDelivery(at: Self.now), .storageUnconfirmed, .retrying(.noRelay),
        ]
        for state in kept {
            let message = Self.outgoing(state)
            #expect(!message.isLocallyDeletable)
            #expect(!MessageAction.actions(for: message).contains(.deleteMessage))
        }
        var received = StoredMessage(peer: Self.bob, direction: .inbound, text: "Hi", date: Self.now, signature: .invalid)
        #expect(!received.isLocallyDeletable)
        received.delivery = .failed(reason: "x")
        #expect(!received.isLocallyDeletable)
        #expect(MessageAction.deleteMessage.title == "Delete message")
        #expect(MessageAction.deleteMessage.systemImage == "trash")
        #expect(MessageAction.deleteMessage.isDestructive)
        #expect(!MessageAction.tryAgain.isDestructive)
        #expect(LocalMessageDeletion.title == "Delete this message?")
        #expect(LocalMessageDeletion.message == "This removes the message from this device.")
        #expect(LocalMessageDeletion.confirm == "Delete for me")
        #expect(LocalMessageDeletion.announcement == "Message deleted.")
    }

    @Test("Delete for me removes only that message: the thread, draft, other messages, peer, and contact stay")
    func deleteKeepsEverythingElse() async throws {
        let harness = try Harness()
        let contacts = ContactStore(file: harness.directory.url.appendingPathComponent("contacts.json"))
        contacts.insert(SavedContact(destination: Self.bob, alias: "Bob", savedAt: Self.now))
        try contacts.flush()
        harness.store.recordAnnouncement(Fixture.announce(Self.bob, name: "Bob", heardAt: Self.now))
        harness.store.addInbound(Fixture.inbound(Fixture.hash(1), from: Self.bob, text: "Map?", at: Self.now.addingTimeInterval(-600)))
        harness.outgoing("Here", minutesAgo: 9, state: .delivered(at: Self.now))
        let failed = harness.outgoing("Testing", minutesAgo: 8, state: .failed(reason: "No path"))
        harness.outgoing("Later", minutesAgo: 7, state: .sent(at: Self.now))
        harness.model.setDraft("Unsent words", for: Self.bob)

        #expect(await harness.model.deleteMessage(messageID: failed) == .deleted)
        #expect(harness.texts == ["Map?", "Here", "Later"])
        #expect(harness.model.draft(for: Self.bob) == "Unsent words")
        #expect(harness.model.peer(Self.bob).trimmedName == "Bob")
        #expect(harness.model.chats().map(\.id) == [Self.bob])
        #expect(ContactStore(file: harness.directory.url.appendingPathComponent("contacts.json")).contact(Self.bob)?.alias == "Bob")
        // Cancelled pending attempts, one announcement, and the next surviving message to focus.
        #expect(harness.engine.calls.contains(.stopSending(failed)))
        #expect(harness.model.announcement?.text == "Message deleted.")
        let deletion = try #require(harness.model.lastDeletion)
        #expect(deletion.messageID == failed)
        #expect(deletion.peer == Self.bob)
        #expect(deletion.focusMessageID == harness.model.messages(with: Self.bob).last?.id)
    }

    @Test("Focus goes to the next message, else the previous one, else the chat header")
    func focusAfterDeletion() async throws {
        let harness = try Harness()
        let first = await harness.stopped("One", minutesAgo: 3)
        let second = await harness.stopped("Two", minutesAgo: 2)
        #expect(await harness.model.deleteMessage(messageID: second) == .deleted)
        #expect(harness.model.lastDeletion?.focusMessageID == first)
        #expect(await harness.model.deleteMessage(messageID: first) == .deleted)
        #expect(harness.model.lastDeletion?.focusMessageID == nil)
        #expect(harness.model.lastDeletion?.sequence == 2)
    }

    @Test("The chat preview moves to the previous message, or No messages yet, and the chat stays")
    func previewUpdates() async throws {
        let harness = try Harness()
        // Written in this order: conversations are in arrival order, ours by when we wrote them.
        harness.outgoing("Earlier", minutesAgo: 60, state: .delivered(at: Self.now))
        let only = harness.outgoing("Only one", minutesAgo: 30, state: .failed(reason: "No path"))
        let last = harness.outgoing("Testing my new messenger", minutesAgo: 5, state: .failed(reason: "No path"))
        harness.model.openConversation(with: Self.bob)
        #expect(harness.model.chats().first?.preview == "You: Testing my new messenger")

        #expect(await harness.model.deleteMessage(messageID: last) == .deleted)
        #expect(harness.model.chats().first?.preview == "You: Only one")
        #expect(harness.model.peer(Self.bob).lastMessageAt == Self.now.addingTimeInterval(-30 * 60))

        #expect(await harness.model.deleteMessage(messageID: only) == .deleted)
        let earlier = try #require(harness.model.messages(with: Self.bob).first)
        #expect(await harness.model.deleteMessage(messageID: earlier.id) == .kept)
        #expect(harness.model.chats().first?.preview == "You: Earlier")
    }

    @Test("Deleting the last message keeps an empty chat, also after a reload")
    func emptyChatStays() async throws {
        let harness = try Harness()
        let id = await harness.stopped("Alone", minutesAgo: 5)
        #expect(await harness.model.deleteMessage(messageID: id) == .deleted)
        #expect(harness.model.messages(with: Self.bob).isEmpty)
        #expect(harness.model.chats().first?.preview == "No messages yet")

        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.messages(with: Self.bob).isEmpty)
        #expect(reloaded.peer(Self.bob)?.hasConversation == true)
    }

    @Test("A day left without messages loses its date separator; the other days keep theirs")
    func emptyDaySeparatorsDisappear() async throws {
        let harness = try Harness()
        let day: TimeInterval = 24 * 60
        let first = harness.outgoing("Two days ago", minutesAgo: 2 * day, state: .delivered(at: Self.now))
        let lonely = harness.outgoing("Yesterday", minutesAgo: day, state: .failed(reason: "No path"))
        let today = harness.outgoing("Today", minutesAgo: 1, state: .sent(at: Self.now))
        let calendar = Calendar(identifier: .gregorian)
        #expect(ConversationDays.firstOfDay(in: harness.model.messages(with: Self.bob), calendar: calendar) == [first, lonely, today])

        #expect(await harness.model.deleteMessage(messageID: lonely) == .deleted)
        #expect(ConversationDays.firstOfDay(in: harness.model.messages(with: Self.bob), calendar: calendar) == [first, today])
        #expect(ConversationDays.firstOfDay(in: [], calendar: calendar).isEmpty)
    }

    @Test("A retry or delivery evidence before the confirmation keeps the message with its new receipt")
    func stateChangeBeforeConfirmingKeepsMessage() async throws {
        let harness = try Harness()
        let retried = harness.outgoing("Retried", minutesAgo: 10, state: .failed(reason: "No path"))
        let delivered = await harness.stopped("Proved", minutesAgo: 9)

        // The alert is open for both; meanwhile one is retried and the other gets its proof.
        #expect(await harness.model.retry(messageID: retried))
        harness.model.handle(.outbound(id: delivered, status: .delivered(at: Self.now)))

        #expect(await harness.model.deleteMessage(messageID: retried) == .kept)
        #expect(await harness.model.deleteMessage(messageID: delivered) == .kept)
        let messages = harness.model.messages(with: Self.bob)
        #expect(messages.map(\.text) == ["Retried", "Proved"])
        #expect(messages.first?.delivery == .queued)
        #expect(messages.last?.delivery == .delivered(at: Self.now))
        #expect(harness.model.lastDeletion == nil)
        #expect(!harness.engine.calls.contains(.stopSending(retried)))
        #expect(await harness.model.deleteMessage(messageID: UUID()) == .kept)
    }

    @Test("Stale engine reports for a deleted message are ignored, and it cannot be retried")
    func staleCallbacksIgnored() async throws {
        let harness = try Harness()
        let id = harness.outgoing("Gone", minutesAgo: 5, state: .failed(reason: "No path"))
        harness.outgoing("Stays", minutesAgo: 4, state: .sent(at: Self.now))
        #expect(await harness.model.deleteMessage(messageID: id) == .deleted)

        harness.model.handle(.outbound(id: id, status: .delivered(at: Self.now)))
        harness.model.handle(.outbound(id: id, status: .storedForDelivery(at: Self.now, node: Fixture.destination(0x77))))
        harness.model.handle(.outboundAttempt(id: id, at: Self.now))
        #expect(harness.texts == ["Stays"])
        #expect(harness.store.outboundMessage(id: id) == nil)
        #expect(!harness.store.hasUnsavedChanges)
        #expect(await harness.model.retry(messageID: id) == false)
        #expect(await harness.model.deleteMessage(messageID: id) == .kept)
        #expect(!harness.engine.calls.contains(.send(id: id, to: Self.bob, content: "Gone")))
    }

    @Test("The deletion is written before success and survives a reload")
    func deletionPersists() async throws {
        let harness = try Harness()
        harness.outgoing("First", minutesAgo: 5, state: .delivered(at: Self.now))
        let id = harness.outgoing("Second", minutesAgo: 4, state: .failed(reason: "No path"))
        #expect(await harness.model.deleteMessage(messageID: id) == .deleted)

        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.messages(with: Self.bob).map(\.text) == ["First"])
        #expect(reloaded.outboundMessage(id: id) == nil)
        #expect(reloaded.peer(Self.bob)?.lastMessageAt == Self.now.addingTimeInterval(-5 * 60))
        #expect(reloaded.resumeOutbound(now: Self.now).isEmpty)
    }

    @Test("A failed write keeps the message and reports the failure")
    func failedWriteKeepsMessage() async throws {
        let harness = try Harness()
        let id = harness.outgoing("Keep me", minutesAgo: 5, state: .failed(reason: "No path"))
        let conversations = harness.directory.url.appendingPathComponent("conversations")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: conversations.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: conversations.path)
        }

        #expect(await harness.model.deleteMessage(messageID: id) == .failed)
        #expect(harness.texts == ["Keep me"])
        #expect(harness.store.outboundMessage(id: id)?.delivery == .failed(reason: "No path"))
        #expect(harness.model.storageError != nil)
        #expect(harness.model.lastDeletion == nil)
        #expect(!harness.engine.calls.contains(.stopSending(id)))
    }

    @Test("Try again removes both recovery actions: the receipt no longer offers them")
    func retryRemovesControls() async throws {
        let harness = try Harness()
        let id = harness.outgoing("Again", minutesAgo: 5, state: .failed(reason: "No path"))
        let failed = try #require(harness.model.messages(with: Self.bob).first)
        #expect(DeliveryReceipt(message: failed, now: Self.now).canRetry)

        #expect(await harness.model.retry(messageID: id))
        let retried = try #require(harness.model.messages(with: Self.bob).first)
        #expect(retried.id == id)
        #expect(retried.date == failed.date)
        #expect(retried.retryDeadline == Self.now.addingTimeInterval(24 * 3600))
        #expect(!DeliveryReceipt(message: retried, now: Self.now).canRetry)
        #expect(!retried.isLocallyDeletable)
        #expect(harness.model.actions(for: retried) == [.copy, .stopSending, .info])
    }
}
