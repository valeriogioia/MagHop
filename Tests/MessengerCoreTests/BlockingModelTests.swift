// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Blocking in the app model")
struct BlockingModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let own = Data(repeating: 0x99, count: 16)
    nonisolated static let peer = Data(repeating: 0x11, count: 16)
    nonisolated static let other = Data(repeating: 0x22, count: 16)

    /// A model over a fresh store and a recording mock engine.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: MockMessengerEngine
        let model: MessengerModel
        let contacts: ContactsModel
        let activity: ActivityLines

        @MainActor
        init(directory: TemporaryDirectory? = nil, saved: [Data] = [], launch: Bool = true, owner: Data = BlockingModelTests.own) async throws {
            self.directory = try directory ?? TemporaryDirectory()
            store = try MessengerStore(directory: self.directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = MockMessengerEngine(ownDestination: owner)
            model = MessengerModel(engine: engine, store: store, now: { BlockingModelTests.now })
            let activity = ActivityLines()
            model.activityLineHandler = { activity.append($0) }
            self.activity = activity
            contacts = ContactsModel.shared(for: model)
            for peer in saved {
                contacts.save(peer)
            }
            if launch {
                await model.launch()
            }
        }

        /// A verified message from `source`.
        @MainActor
        func receive(_ text: String, from source: Data = BlockingModelTests.peer, hash: UInt8 = 1, marker: Bool = true) {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: hash, count: 31) + source.prefix(1), source: source,
                sentAt: BlockingModelTests.now.addingTimeInterval(-60), receivedAt: BlockingModelTests.now, title: "",
                content: text, signature: .valid, route: .direct, requestsDeliveryReceipt: marker,
                supportsProfilePhotos: marker, supportsPersonalStatus: marker
            )))
        }
    }

    /// Collects the model's activity lines.
    final class ActivityLines: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []

        /// Every line so far.
        var lines: [String] {
            lock.withLock { stored }
        }

        /// Records a line.
        func append(_ line: String) {
            lock.withLock { stored.append(line) }
        }
    }

    // MARK: - Address validation

    @Test("Block by address accepts exactly 32 hex digits in any case, trims whitespace, rejects our own and duplicates")
    func validatesPastedAddress() async throws {
        let harness = try await Harness()
        let model = harness.model
        #expect(model.validateBlockAddress("  \(Self.other.hex.uppercased())\n") == .success(Self.other))
        for bad in ["", "   ", "xyz", String(repeating: "g", count: 32), String(repeating: "a", count: 31), String(repeating: "a", count: 33)] {
            guard case .failure(.invalid) = model.validateBlockAddress(bad) else {
                Issue.record("accepted \(bad)")
                continue
            }
        }
        #expect(model.validateBlockAddress(Self.own.hex) == .failure(.invalid(.ownAddress)))
        #expect(await model.block(Self.other) == .changed)
        #expect(model.validateBlockAddress(Self.other.hex) == .failure(.alreadyBlocked))
        #expect(await model.block(Self.own) == .invalid)
        #expect(await model.block(Data([1, 2])) == .invalid)
    }

    // MARK: - Drops

    @Test("Messages, profile and status messages and transfers from a blocked destination are dropped without a trace")
    func dropsInbound() async throws {
        let harness = try await Harness(saved: [Self.peer])
        #expect(await harness.model.block(Self.peer) == .changed)
        harness.receive("Spam")
        harness.model.handle(.profileMessage(IncomingProfileMessage(
            source: Self.peer, payload: .request(heldRevision: 0), receivedAt: Self.now, route: .direct
        )))
        harness.model.handle(.statusMessage(IncomingStatusMessage(
            source: Self.peer, payload: .status(revision: 3, text: "Buy now"), receivedAt: Self.now, route: .direct
        )))
        harness.model.handle(.inboundTransfer(InboundTransfer(
            id: Data(repeating: 5, count: 32), sender: Self.peer, state: .receiving(TransferProgress(completed: 1, total: 10))
        )))
        #expect(harness.model.messages(with: Self.peer).isEmpty)
        #expect(harness.model.personalStatus(for: Self.peer) == nil)
        #expect(harness.model.profilePhoto(for: Self.peer) == nil)
        #expect(harness.model.inboundTransfers[Self.peer] == nil)
        #expect(harness.model.totalUnreadCount == 0)
        await harness.model.flushProfiles()
        await harness.model.flushStatuses()
        #expect(!harness.engine.calls.contains { call in
            switch call {
            case .sendProfile(_, let to, _), .sendStatus(_, let to, _): return to == Self.peer
            default: return false
            }
        })
        let drops = harness.activity.lines.filter { $0.hasPrefix("DROP <  ") }
        #expect(drops.count == 3)
        #expect(!drops.contains { $0.contains("Spam") || $0.contains("Buy now") })
        // Others are unaffected.
        harness.receive("Hello", from: Self.other, hash: 2)
        #expect(harness.model.messages(with: Self.other).count == 1)
    }

    @Test("A delivery receipt from a blocked destination is ignored, and none is sent to it")
    func receiptsBothWays() async throws {
        let harness = try await DeliveryReceiptModelTests.Harness()
        let model = harness.model
        let (id, hash) = await harness.sendMessage("Hello")
        // A receipt queued for the peer before the block is dropped by the block.
        model.handle(.received(DeliveryReceiptModelTests.Harness.inbound(Data(repeating: 4, count: 32))))
        #expect(await model.block(DeliveryReceiptModelTests.peer) == .changed)
        model.handle(.deliveryReceipt(IncomingDeliveryReceipt(
            source: DeliveryReceiptModelTests.peer, messageHashes: [hash], receivedAt: DeliveryReceiptModelTests.now, route: .direct
        )))
        if case .delivered = harness.message(id)?.delivery { Issue.record("a blocked receipt delivered the message") }
        model.handle(.received(DeliveryReceiptModelTests.Harness.inbound(Data(repeating: 6, count: 32))))
        await model.flushReceipts()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(harness.engine.receipts.isEmpty)
        #expect(harness.store.pendingReceipts.allSatisfy { $0.peer != DeliveryReceiptModelTests.peer })
    }

    // MARK: - Chats, sending and the engine

    @Test("Blocking hides the chat and its unread count, stops pending sends and refuses new ones")
    func blockingHidesAndRefuses() async throws {
        let harness = try await Harness()
        let model = harness.model
        harness.receive("Hi")
        #expect(await model.send("Pending", to: Self.peer))
        let pending = try #require(model.messages(with: Self.peer).last)
        #expect(model.chats().contains { $0.peer.destination == Self.peer })
        #expect(model.unreadChatCount == 1)

        #expect(await model.block(Self.peer) == .changed)
        #expect(await model.block(Self.peer) == .unchanged)
        #expect(!model.chats().contains { $0.peer.destination == Self.peer })
        #expect(model.unreadChatCount == 0)
        #expect(model.totalUnreadCount == 0)
        #expect(harness.engine.calls.contains(.stopSending(pending.id)))
        #expect(model.messages(with: Self.peer).first { $0.id == pending.id }?.delivery == .stopped)
        #expect(!(await model.send("Again", to: Self.peer)))
        #expect(!(await model.retry(messageID: pending.id)))
        #expect(model.recipientAvailability(of: Self.peer) == .blocked)
        #expect(model.recipientAvailability(of: Self.own) == .ownAddress)
        #expect(model.recipientAvailability(of: Self.other) == .available)
        #expect(!model.canSend(to: Self.peer))
        #expect(model.conversationSafety(with: Self.peer) == .blocked)
        #expect(model.conversationSafety(with: Self.peer).isReadOnly)
        // The transcript stays.
        #expect(model.messages(with: Self.peer).count == 2)
        #expect(harness.engine.calls.last == .setBlockedDestinations([Self.peer]) || harness.engine.calls.contains(.setBlockedDestinations([Self.peer])))
        #expect(harness.activity.lines.contains("BLOCK \(Self.peer.hex): applied on this device, nothing sent"))
    }

    @Test("A saved contact stays saved and shows as blocked; pickers mark blocked matches")
    func savedContactStays() async throws {
        let harness = try await Harness(saved: [Self.peer])
        #expect(await harness.model.block(Self.peer) == .changed)
        #expect(harness.contacts.isSaved(Self.peer))
        #expect(harness.contacts.detail(for: Self.peer).isBlocked)
        #expect(harness.contacts.blockedContacts().map(\.destination) == [Self.peer])
        #expect(harness.contacts.blockedContacts().first?.isSaved == true)
    }

    @Test("Unblock resumes future exchanges only, without a backfill or a signal")
    func unblockResumesFutureOnly() async throws {
        let harness = try await Harness(saved: [Self.peer])
        #expect(await harness.model.block(Self.peer) == .changed)
        harness.receive("Dropped", hash: 1)
        let callsBefore = harness.engine.calls.count
        #expect(await harness.model.unblock(Self.peer) == .changed)
        #expect(await harness.model.unblock(Self.peer) == .unchanged)
        // Only the block list reached the engine.
        #expect(Array(harness.engine.calls.dropFirst(callsBefore)) == [.setBlockedDestinations([])])
        #expect(harness.model.messages(with: Self.peer).isEmpty)
        harness.receive("Later", hash: 2)
        #expect(harness.model.messages(with: Self.peer).map(\.text) == ["Later"])
        #expect(harness.activity.lines.contains("UNBLOCK \(Self.peer.hex): applied on this device, nothing sent"))
    }

    @Test("A stranger who wrote first gets the first-contact state until we reply or save them")
    func firstContactState() async throws {
        let harness = try await Harness()
        #expect(harness.model.conversationSafety(with: Self.peer) == .normal)
        harness.receive("Hi there")
        #expect(harness.model.conversationSafety(with: Self.peer) == .firstContact)
        #expect(await harness.model.send("Hello", to: Self.peer))
        #expect(harness.model.conversationSafety(with: Self.peer) == .normal)
        harness.receive("Hi", from: Self.other, hash: 3)
        harness.contacts.save(Self.other)
        #expect(harness.model.conversationSafety(with: Self.other) == .normal)
    }

    @Test("Delete chat removes the messages but keeps the contact and the block")
    func deleteChatKeepsBlock() async throws {
        let harness = try await Harness(saved: [Self.peer])
        harness.receive("One", hash: 1)
        harness.receive("Two", hash: 2)
        #expect(await harness.model.block(Self.peer) == .changed)
        #expect(await harness.model.deleteChat(with: Self.peer) == .deleted(count: 2))
        // The engine forgets how fast the contact answered and its files went.
        #expect(harness.engine.calls.contains(.forgetRoutes([Self.peer])))
        #expect(harness.model.messages(with: Self.peer).isEmpty)
        #expect(harness.model.isBlocked(Self.peer))
        #expect(harness.contacts.isSaved(Self.peer))
        let reopened = try MessengerStore(directory: harness.directory.url)
        #expect(reopened.messages(with: Self.peer).isEmpty)
    }

    @Test("Delete chat also stops a message a relay holds: its direct copies go on until then")
    func deleteChatStopsStored() async throws {
        let harness = try await Harness()
        #expect(await harness.model.send("Hello", to: Self.peer))
        let id = try #require(harness.model.messages(with: Self.peer).last?.id)
        harness.model.handle(.outbound(id: id, status: .storedForDelivery(at: Date(), node: Data(repeating: 7, count: 16))))
        guard case .storedForDelivery? = harness.model.messages(with: Self.peer).last?.delivery else {
            Issue.record("Not stored")
            return
        }
        _ = await harness.model.deleteChat(with: Self.peer)
        #expect(harness.engine.calls.contains(.stopSending(id)))
    }

    @Test("Delete chat removes the row from Chats, across a relaunch, and the next message starts a fresh chat")
    func deleteChatRemovesRow() async throws {
        let harness = try await Harness()
        // Started from New chat before the first message, as on the device.
        harness.contacts.startConversation(with: Self.peer)
        harness.receive("Other", from: Self.other, hash: 9)
        harness.receive("One", hash: 1)
        harness.receive("Two", hash: 2)
        _ = await harness.model.send("Reply", to: Self.peer)
        harness.model.setDraft("Unsent", for: Self.peer)
        #expect(harness.model.chats().map(\.peer.destination).contains(Self.peer))
        guard case .deleted = await harness.model.deleteChat(with: Self.peer) else {
            Issue.record("Delete chat failed")
            return
        }
        #expect(!harness.model.chats().map(\.peer.destination).contains(Self.peer))
        #expect(harness.model.chats().map(\.peer.destination) == [Self.other])
        #expect(harness.model.messages(with: Self.peer).isEmpty)
        #expect(harness.model.draft(for: Self.peer).isEmpty)
        // The Chats list shows started threads without messages too: the deleted chat must not
        // come back as one while the app runs.
        #expect(!harness.contacts.startedConversations.contains(Self.peer))
        // Let any pending work run, then check again.
        for _ in 0..<5 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!harness.model.chats().map(\.peer.destination).contains(Self.peer))

        let reopened = try await Harness(directory: harness.directory)
        #expect(reopened.model.chats().map(\.peer.destination) == [Self.other])
        reopened.receive("Again", hash: 3)
        let chat = try #require(reopened.model.chats().first { $0.peer.destination == Self.peer })
        #expect(reopened.model.messages(with: Self.peer).map(\.text) == ["Again"])
        #expect(chat.peer.unreadCount == 1)
    }

    // MARK: - Persistence

    @Test("The block list reaches the engine before it starts and persists per identity")
    func persistsAndAppliesBeforeStart() async throws {
        let harness = try await Harness()
        #expect(await harness.model.block(Self.peer) == .changed)
        let reopened = try await Harness(directory: harness.directory)
        #expect(reopened.model.isBlocked(Self.peer))
        let calls = reopened.engine.calls
        let blockIndex = try #require(calls.firstIndex(of: .setBlockedDestinations([Self.peer])))
        let startIndex = try #require(calls.firstIndex { if case .start = $0 { return true } else { return false } })
        #expect(blockIndex < startIndex)
        // Another identity does not inherit the list.
        let otherIdentity = try await Harness(directory: harness.directory, launch: false, owner: Data(repeating: 0x77, count: 16))
        #expect(!otherIdentity.model.isBlocked(Self.peer))
    }

    @Test("The block list store writes atomically, ignores another owner's file and sets a damaged one aside")
    func blockListStore() throws {
        let directory = try TemporaryDirectory()
        let file = BlockListStore.defaultFile(in: directory.url)
        let store = BlockListStore(file: file, owner: Self.own)
        #expect(try store.add(Self.peer, at: Self.now))
        #expect(try !store.add(Self.peer, at: Self.now))
        #expect(try store.add(Self.other, at: Self.now.addingTimeInterval(1)))
        #expect(BlockListStore(file: file, owner: Self.own).destinations == Set([Self.peer, Self.other]))
        #expect(BlockListStore(file: file, owner: Data(repeating: 0x77, count: 16)).destinations.isEmpty)
        #expect(try store.remove(Self.peer))
        #expect(BlockListStore(file: file, owner: Self.own).destinations == Set([Self.other]))

        try Data("not json".utf8).write(to: file)
        let damaged = BlockListStore(file: file, owner: Self.own)
        #expect(damaged.destinations.isEmpty)
        #expect(damaged.recoveredFromDamage)
        #expect(FileManager.default.fileExists(atPath: file.appendingPathExtension("corrupt").path))
    }

    @Test("A block that cannot be written changes nothing")
    func failedWriteKeepsState() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        // A regular file where the list's folder should be makes every write fail.
        let blocker = directory.url.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let unwritable = blocker.appendingPathComponent("blocked.json")
        let engine = MockMessengerEngine(ownDestination: Self.own)
        let model = MessengerModel(engine: engine, store: store, now: { Self.now }, blockList: BlockListStore(file: unwritable, owner: Self.own))
        guard case .failed = await model.block(Self.peer) else {
            Issue.record("the block was not refused")
            return
        }
        #expect(!model.isBlocked(Self.peer))
        #expect(!engine.calls.contains { if case .setBlockedDestinations = $0 { return true } else { return false } })
    }

    @Test("Block, unblock and drop lines are classified without content")
    func activityLines() {
        let peer = String(repeating: "ab", count: 16)
        let blocked = ActivityClassifier.classify("BLOCK \(peer): applied on this device, nothing sent")
        #expect(blocked?.summary == "{peer} blocked on this device")
        #expect(blocked?.destination == Data(hex: peer))
        #expect(ActivityClassifier.classify("UNBLOCK \(peer): applied on this device, nothing sent")?.summary == "{peer} unblocked on this device")
        let drop = ActivityClassifier.classify("DROP <  opportunistic message from blocked \(peer)")
        #expect(drop?.summary == "Dropped traffic from blocked {peer}")
        #expect(drop?.destination == Data(hex: peer))
        #expect(ActivityClassifier.classify("DROP <  link packet from a blocked source")?.summary == "Dropped traffic from a blocked address")
        #expect(ActivityClassifier.classify("BLOCK LIST 2 blocked destination(s) applied")?.summary == "Block list applied")
    }
}
