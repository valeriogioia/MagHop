// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import os
import RNSKit
import Testing

/// The first time from `date` on whose last bit changes when a store file keeps it, as about one in
/// fifty does until 2038.
private func fragileTime(from date: Date = Date()) -> Date {
    var seconds = date.timeIntervalSince1970
    while seconds * 1000 / 1000 == seconds {
        seconds = seconds.nextUp
    }
    return Date(timeIntervalSince1970: seconds)
}

/// The LXMF hash of a text from the test identity to the test peer, written at `date`.
private func textHash(_ text: String, at date: Date) throws -> Data {
    try LXMFMessage(
        destinationHash: PeerFactory.destination, sourceHash: TestKeys.engine.destinationHash(for: .lxmfDelivery),
        timestamp: date.timeIntervalSince1970, content: text
    ).pack(signer: TestKeys.engine).hash
}

/// A clock that runs until the test stops it at one time.
private final class StoppableClock: Sendable {
    private let stopped = OSAllocatedUnfairLock<Date?>(initialState: nil)

    /// The time now.
    var now: Date {
        stopped.withLock { $0 } ?? Date()
    }

    /// Stops at the next time that the files do not keep as it is, and returns it.
    func stop() -> Date {
        let time = fragileTime()
        stopped.withLock { $0 = time }
        return time
    }
}

/// An engine that records what decides the hash of every message the app model hands over, of every
/// kind, and what was on disk at that moment.
private final class DateRecordingEngine: MessengerEngine, AttachmentSending, MessageReferencing, DeliveryReceiptHandling,
    ProfilePhotoHandling, PersonalStatusHandling, ContactSharing, @unchecked Sendable {
    /// What was handed over with one id.
    struct Entry: Equatable {
        let kind: String
        /// The LXMF timestamp.
        let timestamp: Double
        /// The markers a real engine adds: receipt, profile photo, status.
        var markers: [Bool] = []
    }

    /// What the model told the engine.
    private struct State {
        var entries: [UUID: Entry] = [:]
        var copies: [UUID: TemporaryDirectory] = [:]
        var requestsReceipts = false
        var receiptChoices: [UUID: Bool] = [:]
        var photosSince: Date?
        var statusesSince: Date?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let directory: TemporaryDirectory
    let ownDestination = Data(repeating: 0x99, count: 16)
    let maximumContentLength = 1000
    let maximumMessageSize = 1_000_000

    /// Records for the app whose data is in `directory`.
    init(_ directory: TemporaryDirectory) {
        self.directory = directory
    }

    /// The messages so far, by id.
    var messages: [UUID: Entry] {
        state.withLock { $0.entries }
    }

    /// The app's data when each message was handed over, before any packet of it could leave.
    var copies: [UUID: TemporaryDirectory] {
        state.withLockUnchecked { $0.copies }
    }

    /// Records a message; `isMarked` when a real engine adds the markers to its kind.
    private func record(_ id: UUID, _ kind: String, _ date: Date, isMarked: Bool = false) {
        let copy = try? TemporaryDirectory(copying: directory)
        state.withLockUnchecked { state in
            var entry = Entry(kind: kind, timestamp: date.timeIntervalSince1970)
            if isMarked {
                entry.markers = [
                    state.receiptChoices.removeValue(forKey: id) ?? state.requestsReceipts,
                    state.photosSince.map { date >= $0 } ?? false, state.statusesSince.map { date >= $0 } ?? false,
                ]
            }
            state.entries[id] = entry
            state.copies[id] = copy
        }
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

    /// Does nothing.
    func stopSending(id: UUID) async {}

    /// Does nothing.
    func checkForMessages() async {}

    /// Notes the setting.
    func setRequestsDeliveryReceipts(_ enabled: Bool) async {
        state.withLock { $0.requestsReceipts = enabled }
    }

    /// Notes the choice.
    func setRequestsDeliveryReceipt(_ requests: Bool, forMessage id: UUID) async {
        state.withLock { $0.receiptChoices[id] = requests }
    }

    /// Notes since when messages are marked.
    func setProfilePhotoMarker(since: Date?) async {
        state.withLock { $0.photosSince = since }
    }

    /// Notes since when messages are marked.
    func setPersonalStatusMarker(since: Date?) async {
        state.withLock { $0.statusesSince = since }
    }

    /// Does nothing.
    func setAnnouncedStatus(_ status: AnnouncedStatus) async {}

    /// Records a text.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {
        record(id, "text", sentAt, isMarked: true)
    }

    /// Records a message with attachments.
    func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool, sentAt: Date,
        retryUntil: Date?
    ) async {
        record(id, "file", sentAt, isMarked: true)
    }

    /// Records a message with attachments handed back.
    func resume(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool, sentAt: Date,
        retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        record(id, "file", sentAt, isMarked: true)
    }

    /// Records a reply.
    func send(
        id: UUID, to destination: Data, content: String, attachments: LXMFAttachmentFields, directOnly: Bool, reply: OutgoingReply,
        sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        record(id, "reply", sentAt, isMarked: true)
    }

    /// Records a contact card.
    func send(
        id: UUID, to destination: Data, content: String, contact: SharedContact, sentAt: Date, retryUntil: Date?, lastAttemptAt: Date?
    ) async {
        record(id, "contact", sentAt, isMarked: true)
    }

    /// Records a reaction.
    func sendReaction(id: UUID, to destination: Data, target: Data, change: ReactionChange, issuedAt: Date, retryUntil: Date) async {
        record(id, "reaction", issuedAt)
    }

    /// Records a delivery receipt.
    func sendDeliveryReceipt(id: UUID, to destination: Data, messageHashes: [Data], issuedAt: Date, retryUntil: Date) async {
        record(id, "receipt", issuedAt)
    }

    /// Records a profile message.
    func sendProfileMessage(id: UUID, to destination: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date) async {
        record(id, "profile", issuedAt)
    }

    /// Records a status message.
    func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) async {
        record(id, "status", issuedAt)
    }
}

extension TemporaryDirectory {
    /// A new directory with the files of `other`.
    fileprivate convenience init(copying other: TemporaryDirectory) throws {
        try self.init()
        for file in try FileManager.default.contentsOfDirectory(at: other.url, includingPropertiesForKeys: nil) {
            try FileManager.default.copyItem(at: file, to: url.appendingPathComponent(file.lastPathComponent))
        }
    }
}

/// A message built again after a relaunch has the same time and markers as before, so the same LXMF hash.
@MainActor
@Suite("The time and the markers of a message survive a relaunch")
struct MessageDateTests {
    private static let peer = PeerFactory.destination

    /// A model over the store in `directory` with `engine`, launched.
    private static func launch(
        _ engine: DateRecordingEngine, in directory: TemporaryDirectory, clock: StoppableClock = StoppableClock()
    ) async throws -> MessengerModel {
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let model = MessengerModel(engine: engine, store: store, now: { clock.now })
        ContactsModel.shared(for: model).save(peer)
        await model.launch()
        return model
    }

    @Test("Messages written at real times keep their hash through the store")
    func realTimes() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var hashes: [UUID: Data] = [:]
        for index in 0 ..< 900 {
            // Every third one is a time that the files do not keep as it is.
            let id = UUID()
            let message = store.addOutbound(id: id, to: Self.peer, text: "Hello", at: index % 3 == 0 ? fragileTime() : Date())
            hashes[id] = try textHash("Hello", at: message.date)
        }
        try store.flush()

        let reopened = try MessengerStore(directory: directory.url)
        let messages = reopened.messages(with: Self.peer)
        #expect(messages.count == hashes.count)
        let changed = try messages.count { try textHash("Hello", at: $0.date) != hashes[$0.id] }
        #expect(changed == 0)
    }

    @Test("A stored time no longer changes, and is the written one within a microsecond")
    func storedTimeIsFinal() {
        // Also across 2038, where the seconds need one more bit.
        for start in [0, 1_000_000_000, 1_798_600_000, 2_147_483_600, 2_199_023_200, 4_000_000_000] as [Double] {
            for step in 0 ..< 5000 {
                let date = Date(timeIntervalSince1970: start + Double(step) * 0.013_700_123)
                let stored = date.asStored
                #expect(stored.asStored.timeIntervalSince1970 == stored.timeIntervalSince1970)
                #expect(abs(stored.timeIntervalSince(date)) < 0.000_001)
            }
        }
    }

    @Test("Every kind of message is the same after the app ended as soon as the engine had it")
    func everyKind() async throws {
        let directory = try TemporaryDirectory()
        let engine = DateRecordingEngine(directory), clock = StoppableClock()
        let model = try await Self.launch(engine, in: directory, clock: clock)
        let time = clock.stop()
        #expect(await model.send("Hello", to: Self.peer))
        var draft = AttachmentDraft()
        draft.addFile(name: "Trail notes.txt", data: Data("notes".utf8))
        #expect(await model.send("The notes", attachments: draft, sendDirectly: false, to: Self.peer) == .sent)
        let contacts = ContactsModel.shared(for: model), friend = Data(repeating: 0x33, count: 16)
        contacts.save(friend)
        let offer = try #require(contacts.shareOffer(for: friend))
        _ = try await contacts.share(offer, with: Self.peer).get()
        model.handle(.received(InboundMessage(
            messageHash: Data(repeating: 7, count: 32), source: Self.peer, sentAt: time.addingTimeInterval(-60), receivedAt: time,
            title: "", content: "Hi", signature: .valid, route: .propagated, requestsDeliveryReceipt: true,
            supportsProfilePhotos: true, supportsPersonalStatus: true
        )))
        let received = try #require(model.messages(with: Self.peer).first { $0.direction == .inbound })
        #expect(model.setReplyTarget(received.id, in: Self.peer))
        #expect(await model.send("An answer", to: Self.peer))
        #expect(await model.react("👍", to: received))
        await model.flushReceipts()
        await model.flushProfiles()
        #expect(model.saveOwnStatus(text: "Available", audience: .contacts))
        await model.flushStatuses()
        let before = engine.messages, copies = engine.copies
        #expect(Set(before.values.map(\.kind)) == ["text", "file", "contact", "reply", "reaction", "receipt", "profile", "status"])
        #expect(before.values.filter { !$0.markers.isEmpty }.map(\.markers) == Array(repeating: [true, true, true], count: 4))

        for (id, entry) in before {
            let copy = try #require(copies[id])
            let relaunched = DateRecordingEngine(copy)
            let again = try await Self.launch(relaunched, in: copy)
            #expect(relaunched.messages[id] == entry)
            withExtendedLifetime(again) {}
        }
        withExtendedLifetime(model) {}
    }

    @Test("A message pending from an earlier version keeps the time in its file")
    func pendingBeforeUpdate() async throws {
        let directory = try TemporaryDirectory()
        let id = UUID()
        // A whole second, to find it in the file.
        let written = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let store = try MessengerStore(directory: directory.url)
        store.addOutbound(id: id, to: Self.peer, text: "Hello", at: written)
        try store.flush()
        // An earlier version wrote the time as it was.
        let fragile = fragileTime(from: written).timeIntervalSince1970 * 1000
        let old = "\(Int(written.timeIntervalSince1970) * 1000)"
        var replaced = 0
        let files = try #require(FileManager.default.enumerator(at: directory.url, includingPropertiesForKeys: nil)).allObjects
        for case let file as URL in files where file.pathExtension == "json" {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard text.contains(old), text.contains(id.uuidString) else { continue }
            try text.replacingOccurrences(of: old, with: "\(fragile)").write(to: file, atomically: true, encoding: .utf8)
            replaced += 1
        }
        #expect(replaced == 1)

        for _ in 1 ... 3 {
            let engine = DateRecordingEngine(directory)
            let model = try await Self.launch(engine, in: directory)
            let resumed = try #require(engine.messages[id])
            #expect(resumed.timestamp == fragile / 1000)
            #expect(resumed.markers.first == false, "it had no receipt marker, so it gets none")
            model.handle(.outbound(id: id, status: .waitingForPath))
            model.saveNow()
        }
    }
}

/// Two phones on two nodes, and the texts carried by hand from the first to the second.
@MainActor
@Suite("A second copy after a relaunch is recognized", .serialized)
struct SecondCopyAfterRelaunchTests {
    /// An app: its model over a store and a real engine on its own node.
    @MainActor
    private struct App {
        let node: FakeNode
        let engine: LXMFMessengerEngine
        let model: MessengerModel
        let log: OSAllocatedUnfairLock<[String]>

        /// Launches the app with the data in `directory`.
        static func launch(
            _ identity: Identity, stamp: Data, in directory: TemporaryDirectory, clock: StoppableClock = StoppableClock()
        ) async throws -> App {
            let node = try FakeNode()
            let port = try await node.start()
            var configuration = testConfiguration()
            configuration.retryInterval = 0.5
            let log = OSAllocatedUnfairLock<[String]>(initialState: [])
            let engine = LXMFMessengerEngine(
                identity: identity, announceStamp: stamp, configuration: configuration,
                logHandler: { line in log.withLock { $0.append(line) } }
            )
            let store = try MessengerStore(directory: directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "127.0.0.1", port: port)
            store.updateSettings(settings)
            let model = MessengerModel(engine: engine, store: store, now: { clock.now })
            await model.launch()
            #expect(await eventually { node.connections > 0 })
            return App(node: node, engine: engine, model: model, log: log)
        }

        /// Whether the engine logged a line with `text`.
        nonisolated func logged(_ text: String) -> Bool {
            log.withLock { $0.contains { $0.contains(text) } }
        }

        /// Ends the app.
        func quit() async {
            await engine.stop()
            node.stop()
        }
    }

    /// The first text `sender` sent to the peer, as the last node delivers it.
    private func carriedText(of sender: App) async throws -> Data {
        #expect(await eventually { !messagesToPeer(sender.node).isEmpty })
        let raw = try #require(messagesToPeer(sender.node).first).raw
        return Data([raw[0] & 0x0F, 1]) + raw.dropFirst(18)
    }

    @Test("Received, confirmation lost, app ended right after Send, sent again: shown once, then delivered")
    func shownOnce() async throws {
        let senderFiles = try TemporaryDirectory(), recipientFiles = try TemporaryDirectory()
        let recipient = try await App.launch(TestKeys.peer, stamp: TestKeys.peerStamp, in: recipientFiles)
        recipient.node.send(PeerFactory.relayed(try PeerFactory.ownAnnounce()))
        let sender = TestKeys.engine.destinationHash(for: .lxmfDelivery)
        #expect(await eventually { recipient.logged(sender.hex) })

        let clock = StoppableClock()
        let first = try await App.launch(TestKeys.engine, stamp: TestKeys.engineStamp, in: senderFiles, clock: clock)
        first.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        _ = clock.stop()
        #expect(await first.model.send("Lunch at one?", to: PeerFactory.destination))
        // What iOS finds when it ends the app now: what the engine reports is saved seconds later.
        let filesAtEnd = try TemporaryDirectory(copying: senderFiles)
        recipient.node.send(try await carriedText(of: first))
        #expect(await eventually { !recipient.node.parsed(.proof).isEmpty })
        // The confirmation is never carried back.
        await first.quit()

        let second = try await App.launch(TestKeys.engine, stamp: TestKeys.engineStamp, in: filesAtEnd)
        second.node.send(PeerFactory.relayed(try PeerFactory.announce()))
        recipient.node.send(try await carriedText(of: second))
        #expect(await eventually { recipient.node.parsed(.proof).count == 2 })
        #expect(await eventually(timeout: 10) { recipient.logged("already received") })
        for _ in 0 ..< 500 where recipient.model.messages(with: sender).isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(recipient.model.messages(with: sender).map(\.text) == ["Lunch at one?"])

        // This time the confirmation arrives.
        let packet = try #require(messagesToPeer(second.node).first)
        second.node.send(try #require(PacketProof.packet(provingPacketHash: packet.packetHash, identity: TestKeys.peer)))
        /// Whether the sender's message is delivered.
        func isConfirmed() -> Bool {
            if case .delivered? = second.model.messages(with: PeerFactory.destination).first?.delivery { return true }
            return false
        }
        for _ in 0 ..< 500 where !isConfirmed() {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(isConfirmed())
        await second.quit()
        await recipient.quit()
    }
}
