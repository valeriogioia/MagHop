// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Saved messages that wait for their sender's key, built from real signed LXMF messages.
private enum AwaitingFixture {
    /// The engine's `lxmf.delivery` destination.
    static var ownDestination: Data { TestKeys.engine.destinationHash(for: .lxmfDelivery) }

    /// A message from the test peer to the engine, packed and signed, saved as received at `receivedAt`.
    static func saved(_ content: String, receivedAt: Date, route: DeliveryRoute = .direct) throws -> MessageAwaitingKey {
        let message = LXMFMessage(
            destinationHash: ownDestination, sourceHash: PeerFactory.destination,
            timestamp: receivedAt.timeIntervalSince1970, content: content
        )
        let packed = try message.pack(signer: TestKeys.peer)
        return MessageAwaitingKey(
            messageHash: packed.hash, source: PeerFactory.destination, receivedAt: receivedAt, route: route, packed: packed.bytes
        )
    }

    /// The same saved message with one byte of its signature flipped: the hash and source still
    /// match, the signature does not.
    static func tampered(_ saved: MessageAwaitingKey) -> MessageAwaitingKey {
        var copy = saved
        var packed = copy.packed
        packed[40] ^= 0x01
        copy.packed = packed
        return copy
    }
}

/// The path requests for the test peer the node has received, with their connection.
private func peerPathRequests(_ node: FakeNode) -> [Int] {
    node.parsed(.data).filter { entry in
        entry.packet.destinationHash == PathRequest.controlDestinationHash
            && PathRequest(data: entry.packet.data)?.destinationHash == PeerFactory.destination
    }.map(\.connection)
}

extension EventLog {
    /// Messages reported as starting to wait for their sender's key.
    var awaitingAdded: [MessageAwaitingKey] {
        all.flatMap { event -> [MessageAwaitingKey] in
            if case .messagesAwaitingKey(let change) = event { return change.added }
            return []
        }
    }

    /// Hashes of messages reported as no longer waiting.
    var awaitingRemoved: [Data] {
        all.flatMap { event -> [Data] in
            if case .messagesAwaitingKey(let change) = event { return change.removed }
            return []
        }
    }

    /// The late signature verdict of a message, if one was reported.
    func verdict(_ hash: Data) -> MessageSignature? {
        all.compactMap { event -> MessageSignature? in
            if case .signatureUpdated(let updated, let signature) = event, updated == hash { return signature }
            return nil
        }.last
    }
}

/// An engine on a manual clock, connected to a fake node, optionally with saved messages put back
/// before its start.
private struct PersistenceHarness {
    let clock: ManualClock
    let start: Date
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog

    /// Starts the engine (restoring `saved` first) and waits for its connection.
    static func start(restoring saved: [MessageAwaitingKey] = [], clock: ManualClock = ManualClock()) async throws -> PersistenceHarness {
        let node = try FakeNode()
        let port = try await node.start()
        var configuration = testConfiguration()
        configuration.pathRequestGate = EngineConfiguration().pathRequestGate
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: { clock.now() }
        )
        let events = EventLog(engine.events())
        if !saved.isEmpty {
            await engine.restoreMessagesAwaitingKey(saved)
        }
        let server = ServerEndpoint(id: UUID(), endpoint: NodeEndpoint(host: "127.0.0.1", port: port))
        await engine.start(servers: [server], displayName: "Keys", knownPeers: [])
        #expect(await eventually { events.connectedCount == 1 })
        return PersistenceHarness(clock: clock, start: clock.now(), node: node, engine: engine, events: events)
    }

    /// Moves the clock to `seconds` after the start and gives the engine a few ticks.
    func at(_ seconds: TimeInterval) async throws {
        clock.advance(by: start.addingTimeInterval(seconds).timeIntervalSince(clock.now()))
        try await Task.sleep(for: .milliseconds(300))
    }

    /// Stops the engine and the node.
    func stop() async {
        await engine.stop()
        node.stop()
    }
}

@Suite("Messages waiting for their sender's key survive a relaunch", .serialized)
struct SenderKeyPersistenceEngineTests {
    @Test("A message from an unknown sender is saved, survives a relaunch, and verifies when the announce comes days later, with one request per relaunch")
    func survivesRelaunch() async throws {
        let first = try await PersistenceHarness.start()
        let message = try PeerFactory.message("Before the relaunch")
        first.node.send(message.packet)
        #expect(await eventually { first.events.awaitingAdded.contains { $0.messageHash == message.hash } })
        let saved = first.events.awaitingAdded.filter { $0.messageHash == message.hash }
        #expect(saved.first?.source == PeerFactory.destination)
        #expect(saved.first?.route == .opportunistic)
        await first.stop()

        // Two days later, a new engine gets the saved message back.
        let clock = ManualClock(start: first.clock.now().addingTimeInterval(2 * 86_400))
        let second = try await PersistenceHarness.start(restoring: saved, clock: clock)
        #expect(await eventually { peerPathRequests(second.node) == [1] }, "one request after the connection")
        // No flood: the relaunch episode has a single request.
        for time in [130.0, 610, 1810, 3010] {
            try await second.at(time)
        }
        #expect(peerPathRequests(second.node) == [1])
        #expect(second.events.awaitingRemoved.isEmpty)

        second.node.send(PeerFactory.relayed(try PeerFactory.announce(name: "Alice")))
        #expect(await eventually { second.events.verdict(message.hash) == .valid })
        #expect(await eventually { second.events.awaitingRemoved.contains(message.hash) })
        await second.stop()
    }

    @Test("A saved message whose signature turns out invalid is reported invalid and removed")
    func invalidSignatureRemoves() async throws {
        let clock = ManualClock(start: Date())
        let saved = AwaitingFixture.tampered(try AwaitingFixture.saved("Forged", receivedAt: clock.now().addingTimeInterval(-3600)))
        let harness = try await PersistenceHarness.start(restoring: [saved], clock: clock)
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        #expect(await eventually { harness.events.verdict(saved.messageHash) == .invalid })
        #expect(await eventually { harness.events.awaitingRemoved.contains(saved.messageHash) })
        await harness.stop()
    }

    @Test("A saved message expires seven days after it arrived")
    func expiresAfterSevenDays() async throws {
        let clock = ManualClock(start: Date())
        let saved = try AwaitingFixture.saved("Old", receivedAt: clock.now().addingTimeInterval(-MessageAwaitingKey.lifetime + 60))
        let harness = try await PersistenceHarness.start(restoring: [saved], clock: clock)
        try await harness.at(30)
        #expect(!harness.events.awaitingRemoved.contains(saved.messageHash))
        try await harness.at(90)
        #expect(await eventually { harness.events.awaitingRemoved.contains(saved.messageHash) })
        harness.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        try await harness.at(100)
        #expect(harness.events.verdict(saved.messageHash) == nil)
        await harness.stop()
    }

    @Test("Saved messages already expired, or not for us, are not put back and are reported removed")
    func rejectsInvalidSavedMessages() async throws {
        let clock = ManualClock(start: Date())
        let expired = try AwaitingFixture.saved("Expired", receivedAt: clock.now().addingTimeInterval(-MessageAwaitingKey.lifetime - 1))
        var unreadable = try AwaitingFixture.saved("Garbage", receivedAt: clock.now())
        unreadable.packed = Data(repeating: 0x42, count: 200)
        let garbage = unreadable
        let harness = try await PersistenceHarness.start(restoring: [expired, garbage], clock: clock)
        #expect(await eventually { Set(harness.events.awaitingRemoved) == [expired.messageHash, garbage.messageHash] })
        #expect(peerPathRequests(harness.node).isEmpty)
        await harness.stop()
    }

    @Test("Blocking the sender, or deleting its chat, removes its waiting messages")
    func blockAndForgetRemove() async throws {
        let clock = ManualClock(start: Date())
        let one = try AwaitingFixture.saved("One", receivedAt: clock.now().addingTimeInterval(-60))
        let harness = try await PersistenceHarness.start(restoring: [one], clock: clock)
        await harness.engine.setBlockedDestinations([PeerFactory.destination])
        #expect(await eventually { harness.events.awaitingRemoved.contains(one.messageHash) })
        await harness.stop()

        let two = try AwaitingFixture.saved("Two", receivedAt: clock.now().addingTimeInterval(-60))
        let again = try await PersistenceHarness.start(restoring: [two], clock: clock)
        await again.engine.forgetMessagesAwaitingKey(from: [PeerFactory.destination])
        #expect(await eventually { again.events.awaitingRemoved.contains(two.messageHash) })
        again.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        try await again.at(5)
        #expect(again.events.verdict(two.messageHash) == nil)
        await again.stop()
    }
}

@Suite("The store of messages waiting for their sender's key")
struct SenderKeyPersistenceStoreTests {
    @Test("A saved message survives reopening the store, in its own protected file")
    func survivesReopen() throws {
        let directory = try TemporaryDirectory()
        let saved = try AwaitingFixture.saved("Hello", receivedAt: Date().addingTimeInterval(-60))
        let store = try MessengerStore(directory: directory.url)
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [saved], removed: []))
        #expect(store.hasUnsavedChanges)
        try store.flush()
        let file = store.awaitingKeyFile(saved.messageHash)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(file.lastPathComponent == "\(saved.messageHash.hex).json")

        let reopened = try MessengerStore(directory: directory.url)
        // Times are saved to the millisecond.
        #expect(reopened.messagesAwaitingKey().map(\.messageHash) == [saved.messageHash])
        #expect(reopened.messagesAwaitingKey().first?.packed == saved.packed)
        #expect(abs((reopened.messagesAwaitingKey().first?.receivedAt ?? .distantPast).timeIntervalSince(saved.receivedAt)) < 0.01)

        reopened.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [], removed: [saved.messageHash]))
        try reopened.flush()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try MessengerStore(directory: directory.url).messagesAwaitingKey().isEmpty)
    }

    @Test("At most 200 messages are kept: the oldest is dropped")
    func countCapDropsOldest() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let start = Date().addingTimeInterval(-3600)
        let messages = try (0 ... MessageAwaitingKey.capacity).map {
            try AwaitingFixture.saved("Message \($0)", receivedAt: start.addingTimeInterval(Double($0)))
        }
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: messages, removed: []))
        let kept = store.messagesAwaitingKey()
        #expect(kept.count == 200)
        #expect(kept.first?.messageHash == messages[1].messageHash)
        #expect(!kept.contains { $0.messageHash == messages[0].messageHash })
        try store.flush()
        let files = try FileManager.default.contentsOfDirectory(atPath: store.awaitingKeyDirectory.path)
        #expect(files.count == 200)
        #expect(try MessengerStore(directory: directory.url).messagesAwaitingKey().count == 200)
    }

    @Test("At most 30 MB are kept in all: the oldest are dropped first")
    func byteCapDropsOldest() throws {
        let start = Date().addingTimeInterval(-3600)
        let big = String(repeating: "x", count: 900_000)
        let messages = try (0 ..< 34).map { try AwaitingFixture.saved("\($0)" + big, receivedAt: start.addingTimeInterval(Double($0))) }
        let bounded = MessageAwaitingKey.bounded(messages)
        #expect(bounded.kept.count == 33)
        #expect(bounded.dropped == [messages[0].messageHash])
        #expect(bounded.kept.reduce(0) { $0 + $1.packed.count } <= MessageAwaitingKey.byteCapacity)

        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: messages, removed: []))
        #expect(store.messagesAwaitingKey().map(\.messageHash) == bounded.kept.map(\.messageHash))
        // One message above the incoming limit is never saved.
        let huge = try AwaitingFixture.saved(String(repeating: "y", count: MessageAwaitingKey.maximumSize + 1), receivedAt: Date())
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [huge], removed: []))
        #expect(!store.messagesAwaitingKey().contains { $0.messageHash == huge.messageHash })
    }

    @Test("Corrupt, mismatched, oversized and expired files are ignored and deleted; valid ones load")
    func corruptFilesIgnored() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let valid = try AwaitingFixture.saved("Valid", receivedAt: Date().addingTimeInterval(-60))
        let expiring = try AwaitingFixture.saved("Expiring", receivedAt: Date().addingTimeInterval(-MessageAwaitingKey.lifetime + 1))
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [valid, expiring], removed: []))
        try store.flush()
        let folder = store.awaitingKeyDirectory
        let garbage = folder.appendingPathComponent(String(repeating: "ab", count: 32) + ".json")
        try Data("{not json".utf8).write(to: garbage)
        // A valid file renamed to another hash: the hash in the name does not match.
        let renamed = folder.appendingPathComponent(String(repeating: "cd", count: 32) + ".json")
        try FileManager.default.copyItem(at: store.awaitingKeyFile(valid.messageHash), to: renamed)
        // Bytes that do not unpack to the saved hash.
        var forged = try AwaitingFixture.saved("Forged", receivedAt: Date())
        forged.packed = try AwaitingFixture.saved("Other", receivedAt: Date()).packed
        let forgedFile = store.awaitingKeyFile(forged.messageHash)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(forged).write(to: forgedFile)
        let stray = folder.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: stray)

        // Two seconds later the expiring message is out of its seven days.
        Thread.sleep(forTimeInterval: 2)
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.messagesAwaitingKey().map(\.messageHash) == [valid.messageHash])
        for file in [garbage, renamed, forgedFile, stray, reopened.awaitingKeyFile(expiring.messageHash)] {
            #expect(!FileManager.default.fileExists(atPath: file.path), "\(file.lastPathComponent)")
        }
        #expect(FileManager.default.fileExists(atPath: reopened.awaitingKeyFile(valid.messageHash).path))
    }

    @Test("Deleting a chat deletes its sender's waiting messages and their files")
    func deleteConversationRemoves() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let saved = try AwaitingFixture.saved("In the chat", receivedAt: Date().addingTimeInterval(-60))
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [saved], removed: []))
        try store.flush()
        try store.deleteConversation(with: PeerFactory.destination)
        #expect(store.messagesAwaitingKey().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.awaitingKeyFile(saved.messageHash).path))
    }

    @Test("The saved files follow the chat backup setting, like the conversations")
    func followsBackupSetting() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let saved = try AwaitingFixture.saved("Backup", receivedAt: Date().addingTimeInterval(-60))
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [saved], removed: []))
        try store.flush()
        let file = store.awaitingKeyFile(saved.messageHash)
        let conversations = directory.url.appendingPathComponent("conversations")
        let locations = DeviceBackupLocations(roots: [directory.url])
        // The rule, on the plan: macOS applies flag writes asynchronously, so the files can
        // read an earlier state for a while (`DeviceBackupPolicyTests.onClearsTheFlagsOnDisk`).
        for included in [false, true] {
            let plan = locations.plan(included: included)
            for item in [file, store.awaitingKeyDirectory, conversations] {
                #expect(BackupFlag.planned(item, in: plan) == !included, "\(item.lastPathComponent), included: \(included)")
            }
        }
        #expect(!DeviceBackupLocations.isAlwaysExcluded(file))
        // Excluding a store that was never flagged reads at once (an excluded root covers
        // everything below it).
        try locations.apply(included: false)
        #expect(try BackupFlag.isExcluded(file))
        #expect(try BackupFlag.isExcluded(store.awaitingKeyDirectory))
        #expect(try BackupFlag.isExcluded(conversations))
    }
}

@MainActor
@Suite("The app model saves and restores messages waiting for their sender's key")
struct SenderKeyPersistenceModelTests {
    /// A model over the store in `directory`, with a recording mock engine and the real clock.
    private static func makeModel(_ directory: TemporaryDirectory) async throws -> (MessengerStore, MockMessengerEngine, MessengerModel) {
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: AwaitingFixture.ownDestination)
        let model = MessengerModel(engine: engine, store: store, now: { Date() })
        await model.launch()
        return (store, engine, model)
    }

    @Test("A reported message is saved at once and handed back to the engine after a relaunch")
    func savesAndRestores() async throws {
        let directory = try TemporaryDirectory()
        let saved = try AwaitingFixture.saved("Wait for me", receivedAt: Date().addingTimeInterval(-60))
        let (_, firstEngine, first) = try await Self.makeModel(directory)
        // Nothing saved: nothing to hand back.
        #expect(!firstEngine.calls.contains { if case .restoreMessagesAwaitingKey = $0 { true } else { false } })
        first.handle(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: [saved], removed: [])))

        let (store, engine, _) = try await Self.makeModel(directory)
        #expect(store.messagesAwaitingKey().map(\.messageHash) == [saved.messageHash])
        #expect(engine.calls.contains(.restoreMessagesAwaitingKey([saved.messageHash])))
        // Once per launch: a restart of the engine does not hand them back again.
        #expect(engine.calls.filter { if case .restoreMessagesAwaitingKey = $0 { true } else { false } }.count == 1)
    }

    @Test("Blocking the sender and deleting its chat remove its saved messages")
    func blockAndDeleteChat() async throws {
        let directory = try TemporaryDirectory()
        let (store, engine, model) = try await Self.makeModel(directory)
        let one = try AwaitingFixture.saved("One", receivedAt: Date().addingTimeInterval(-60))
        model.handle(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: [one], removed: [])))
        #expect(store.messagesAwaitingKey().count == 1)
        _ = await model.block(PeerFactory.destination)
        #expect(store.messagesAwaitingKey().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.awaitingKeyFile(one.messageHash).path))
        // While blocked, a late report is not saved.
        model.handle(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: [one], removed: [])))
        #expect(store.messagesAwaitingKey().isEmpty)
        _ = await model.unblock(PeerFactory.destination)

        let two = try AwaitingFixture.saved("Two", receivedAt: Date().addingTimeInterval(-30))
        model.handle(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: [two], removed: [])))
        #expect(store.messagesAwaitingKey().count == 1)
        _ = await model.deleteChat(with: PeerFactory.destination)
        #expect(store.messagesAwaitingKey().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.awaitingKeyFile(two.messageHash).path))
        #expect(engine.calls.contains(.forgetMessagesAwaitingKey([PeerFactory.destination])))
    }

    @Test("Deleting the identity deletes its saved messages")
    func identityWipe() throws {
        let fixture = try IdentityFixture()
        let saved = try AwaitingFixture.saved("Gone with the identity", receivedAt: Date().addingTimeInterval(-60))
        fixture.store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [saved], removed: []))
        try fixture.store.flush()
        let folder = fixture.store.awaitingKeyDirectory
        #expect(FileManager.default.fileExists(atPath: folder.path))
        let removal = IdentityRemoval(
            identity: IdentityStore(secrets: fixture.secrets, account: IdentityFixture.account), directory: fixture.directory
        )
        try removal.remove(keeping: fixture.store.settings)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(try MessengerStore(directory: fixture.directory).messagesAwaitingKey().isEmpty)
    }
}

@MainActor
@Suite("Unchecked messages that can never be verified stop waiting for the sender's identity")
struct UnverifiableSignatureTests {
    /// An unchecked message from the test peer.
    private static func inbound(_ hash: Data, _ text: String) -> InboundMessage {
        InboundMessage(
            messageHash: hash, source: PeerFactory.destination, sentAt: Date().addingTimeInterval(-120),
            receivedAt: Date().addingTimeInterval(-60), title: "", content: text, signature: .unknownSender, route: .direct
        )
    }

    /// The stored message with `hash`.
    private static func stored(_ model: MessengerModel, _ hash: Data) -> StoredMessage? {
        model.messages(with: PeerFactory.destination).first { $0.messageHash == hash }
    }

    @Test("The announce ends the wait of messages without saved bytes; saved ones keep waiting for their verdict")
    func announceEndsWait() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = MockMessengerEngine(ownDestination: AwaitingFixture.ownDestination)
        let model = MessengerModel(engine: engine, store: store, now: { Date() })
        await model.launch()

        let saved = try AwaitingFixture.saved("Still kept", receivedAt: Date().addingTimeInterval(-60))
        let lost = Data(repeating: 0x5A, count: 32)
        model.handle(.received(Self.inbound(lost, "Bytes gone")))
        model.handle(.received(Self.inbound(saved.messageHash, "Still kept")))
        model.handle(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: [saved], removed: [])))
        let before = try #require(Self.stored(model, lost))
        #expect(SignatureNotice(before) == .pending)
        #expect(SignatureNotice.pendingDetail(for: before) == "Waiting for sender identity")

        model.handle(.peer(PeerAnnouncement(
            destination: PeerFactory.destination, displayName: "Alice", identityHash: Data(repeating: 0x01, count: 16),
            heardAt: Date(), hops: 1, rawPacket: Data([0x01])
        )))
        let ended = try #require(Self.stored(model, lost))
        #expect(ended.signatureCheckEnded == true)
        #expect(SignatureNotice(ended) == .unavailable, "never verified, and no longer waiting")
        #expect(SignatureNotice(ended).title == "Couldn’t verify message")
        #expect(SignatureNotice.pendingDetail(for: ended) == nil, "no longer waiting")
        #expect(SignatureNotice(try #require(Self.stored(model, saved.messageHash))) == .pending)
        let waiting = try #require(Self.stored(model, saved.messageHash))
        #expect(SignatureNotice.pendingDetail(for: waiting) == "Waiting for sender identity")

        // The saved one expires without a verdict: it stops waiting too.
        model.handle(.messagesAwaitingKey(MessagesAwaitingKeyChange(added: [], removed: [saved.messageHash])))
        #expect(Self.stored(model, saved.messageHash)?.signatureCheckEnded == true)

        // The flag is saved with the conversation.
        let reopened = try MessengerStore(directory: directory.url)
        #expect(reopened.messages(with: PeerFactory.destination).allSatisfy { $0.signatureCheckEnded == true })
    }

    @Test("At launch, unchecked messages of a sender whose key is known and that have no saved bytes stop waiting")
    func launchEndsWait() async throws {
        let directory = try TemporaryDirectory()
        do {
            let store = try MessengerStore(directory: directory.url)
            _ = store.recordAnnouncement(PeerAnnouncement(
                destination: PeerFactory.destination, displayName: "Alice", identityHash: Data(repeating: 0x01, count: 16),
                heardAt: Date(), hops: 1, rawPacket: Data([0x01])
            ))
            _ = store.addInbound(Self.inbound(Data(repeating: 0x5B, count: 32), "From an earlier version"))
            try store.flush()
        }
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: AwaitingFixture.ownDestination), store: store, now: { Date() })
        await model.launch()
        let message = try #require(model.messages(with: PeerFactory.destination).first)
        #expect(message.signatureCheckEnded == true)
        #expect(SignatureNotice.pendingDetail(for: message) == nil)
    }

    @Test("At launch, unchecked messages without saved bytes stop waiting even when the sender's key is unknown; saved ones keep waiting")
    func launchEndsWaitForUnknownSenders() async throws {
        let directory = try TemporaryDirectory()
        let saved = try AwaitingFixture.saved("Still kept", receivedAt: Date().addingTimeInterval(-60))
        let lost = Data(repeating: 0x5C, count: 32)
        do {
            let store = try MessengerStore(directory: directory.url)
            _ = store.addInbound(Self.inbound(lost, "From an earlier version"))
            _ = store.addInbound(Self.inbound(saved.messageHash, "Still kept"))
            store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [saved], removed: []))
            try store.flush()
        }
        let store = try MessengerStore(directory: directory.url)
        #expect(store.peers.allSatisfy { $0.identityHash == nil }, "the sender never announced")
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: AwaitingFixture.ownDestination), store: store, now: { Date() })
        await model.launch()
        let ended = try #require(Self.stored(model, lost))
        #expect(SignatureNotice(ended) == .unavailable)
        let waiting = try #require(Self.stored(model, saved.messageHash))
        #expect(SignatureNotice(waiting) == .pending)
        #expect(SignatureNotice.pendingDetail(for: waiting) == "Waiting for sender identity")
    }
}
