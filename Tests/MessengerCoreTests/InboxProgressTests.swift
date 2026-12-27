// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import os
import RNSKit
import Testing

/// A clock the tests move by hand.
private final class ProgressTestClock: Sendable {
    private let date = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))

    /// The current time.
    var now: Date { date.withLock { $0 } }

    /// Moves the clock forward by `seconds`.
    func advance(_ seconds: TimeInterval) {
        date.withLock { $0 = $0.addingTimeInterval(seconds) }
    }
}

extension EngineCore {
    /// Puts the engine in the middle of an inbox check with `node`: the download request
    /// `requestID` for `wants` is in flight.
    func startInboxDownloadForTest(
        node: Data, requestID: Data, listed: [Data], wants: [Data], total: Int, completed: Int, carried: Int = 0
    ) {
        var run = InboxSyncRun(node: node, order: [node], userInitiated: false)
        run.phase = .downloading(requestID: requestID)
        run.listed = listed
        run.pendingWants = wants
        run.total = total
        run.completed = completed
        run.carried = carried
        run.resumed = carried > 0
        inboxSync = run
    }

    /// Hands a transfer event of the link to `node` to the engine, as a link to a relay does.
    func relayTransferForTest(_ event: LinkTransfers.Event, node: Data) {
        linkTransfer(event, linkID: Data(repeating: 0x4C, count: 16), purpose: .relay(node))
    }
}

@Suite("Inbox download progress", .serialized)
struct InboxProgressEngineTests {
    private let node = Data(repeating: 0x11, count: 16)
    private let requestID = Data(repeating: 0x22, count: 16)
    private let resource = Data(repeating: 0x33, count: 32)

    private func id(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }

    /// The advertisement of the response resource to `request`.
    private func advertisement(request: Data?, hash: Data? = nil, parts: Int) -> ResourceAdvertisement {
        let hash = hash ?? resource
        return ResourceAdvertisement(
            transferSize: parts * 400, dataSize: parts * 400, partCount: parts, hash: hash,
            randomHash: Data(repeating: 0, count: 4), originalHash: hash, requestID: request,
            flags: ResourceAdvertisement.Flag.encrypted | ResourceAdvertisement.Flag.response, hashmap: Data()
        )
    }

    /// An engine on a manual clock, and its events.
    private func engine(interval: TimeInterval = 0.25) -> (LXMFMessengerEngine, EventLog, ProgressTestClock) {
        let clock = ProgressTestClock()
        var configuration = testConfiguration()
        configuration.inboxProgressInterval = interval
        let engine = LXMFMessengerEngine(identity: TestKeys.engine, configuration: configuration, now: { clock.now })
        return (engine, EventLog(engine.events()), clock)
    }

    @Test("The log line of a downloaded message names the relay, then the sender")
    func downloadedMessageNamesRelay() async throws {
        let lines = OSAllocatedUnfairLock(initialState: [String]())
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, configuration: testConfiguration(),
            logHandler: { line in lines.withLock { $0.append(line) } }
        )
        let destination = TestKeys.engine.destinationHash(for: .lxmfDelivery)
        let packed = try LXMFMessage(
            destinationHash: destination, sourceHash: PeerFactory.destination, timestamp: 1_796_900_000, content: "Hello"
        ).pack(signer: TestKeys.peer)
        let item = destination + (try IdentityEncryption.encrypt(
            Data(packed.bytes.dropFirst(destination.count)), recipientPublicKey: TestKeys.engine.publicKey
        ))
        await engine.core.startInboxDownloadForTest(
            node: node, requestID: requestID, listed: [id(1)], wants: [id(1)], total: 1, completed: 0
        )
        await engine.core.receiveDownloaded([item])
        let expected = "MESSAGE <  propagated via \(node.hex) from \(PeerFactory.destination.hex), 5 B,"
        #expect(await eventually { lines.withLock { $0.contains { $0.contains(expected) } } })
    }

    /// The `transferring` reports so far.
    private func transfers(_ events: EventLog) -> [(completed: Int, total: Int, batch: Int, fraction: Double)] {
        events.inboxSync.compactMap { state in
            if case .transferring(let completed, let total, let batch, let fraction) = state {
                return (completed, total, batch, fraction)
            }
            return nil
        }
    }

    @Test("A multi-part response reports its advertisement at once, then the parts as they arrive, rising to 1")
    func multiPartProgress() async throws {
        let (engine, events, clock) = engine()
        let core = engine.core
        await core.startInboxDownloadForTest(node: node, requestID: requestID, listed: [id(1)], wants: [id(1)], total: 1, completed: 0)
        await core.relayTransferForTest(.resourceOffered(advertisement(request: requestID, parts: 20), accepted: true), node: node)
        // Twenty parts, one every 0.3 s, past the 0.25 s between reports.
        for part in 1 ... 20 {
            clock.advance(0.3)
            await core.relayTransferForTest(.resourceProgress(hash: resource, received: part, total: 20), node: node)
        }
        #expect(await eventually(timeout: 5) { transfers(events).count == 21 })
        let reports = transfers(events)
        #expect(reports.first?.fraction == 0)
        #expect(reports.last?.fraction == 1)
        #expect(reports.allSatisfy { $0.completed == 0 && $0.total == 1 && $0.batch == 1 })
        #expect(zip(reports, reports.dropFirst()).allSatisfy { $0.fraction < $1.fraction })
        #expect(abs(reports[10].fraction - 0.5) < 0.0001)
    }

    @Test("Parts arriving faster than the interval are reported a few times per second, and the last part always")
    func throttled() async throws {
        let (engine, events, clock) = engine()
        let core = engine.core
        await core.startInboxDownloadForTest(node: node, requestID: requestID, listed: [id(1)], wants: [id(1)], total: 1, completed: 0)
        await core.relayTransferForTest(.resourceOffered(advertisement(request: requestID, parts: 100), accepted: true), node: node)
        // 100 parts in 2 s: one every 20 ms.
        for part in 1 ... 100 {
            clock.advance(0.02)
            await core.relayTransferForTest(.resourceProgress(hash: resource, received: part, total: 100), node: node)
        }
        // A repeated or lower count reports nothing.
        await core.relayTransferForTest(.resourceProgress(hash: resource, received: 100, total: 100), node: node)
        #expect(await eventually(timeout: 5) { transfers(events).last?.fraction == 1 })
        try await Task.sleep(for: .milliseconds(100))
        let reports = transfers(events)
        // The advertisement, one report per 0.25 s of the 2 s, and the last part.
        #expect(reports.count >= 8 && reports.count <= 10)
        #expect(reports.filter { $0.fraction == 1 }.count == 1)
    }

    @Test("Resources that do not answer the download request in flight are ignored")
    func otherResourcesIgnored() async throws {
        let (engine, events, clock) = engine()
        let core = engine.core
        await core.startInboxDownloadForTest(node: node, requestID: requestID, listed: [id(1)], wants: [id(1)], total: 1, completed: 0)
        let other = Data(repeating: 0x44, count: 32)
        // Another request's response, and a resource on another node's link.
        await core.relayTransferForTest(
            .resourceOffered(advertisement(request: Data(repeating: 0x55, count: 16), hash: other, parts: 5), accepted: true), node: node
        )
        await core.relayTransferForTest(.resourceOffered(advertisement(request: requestID, parts: 5), accepted: true), node: Data(repeating: 0x66, count: 16))
        clock.advance(1)
        await core.relayTransferForTest(.resourceProgress(hash: other, received: 3, total: 5), node: node)
        try await Task.sleep(for: .milliseconds(200))
        #expect(transfers(events).isEmpty)
    }

    @Test("A check cut off after some messages carries them into the resumed check's count; a completed check clears it")
    func resumeCarriesCount() async throws {
        let (engine, events, _) = engine()
        let core = engine.core
        let listed = (1 ... 12).map { id(UInt8($0)) }
        for transientID in listed.prefix(8) {
            await core.recordDownloadedForTest(transientID)
        }
        await core.startInboxDownloadForTest(
            node: node, requestID: requestID, listed: listed, wants: Array(listed[8...]), total: 12, completed: 8
        )
        await core.endInboxSync(failure: .interrupted, resumable: true)
        #expect(await core.inboxResumeWanted)
        #expect(await core.inboxCarriedCompleted == 8)
        // The resumed check lists the 4 left: it reports "8 of 12", not "0 of 4".
        let resumed = (await core.inboxCarriedCompleted)
        await core.startInboxDownloadForTest(
            node: node, requestID: requestID, listed: Array(listed[8...]), wants: Array(listed[8...]), total: 4, completed: 0, carried: resumed
        )
        if let run = await core.inboxSync {
            await core.reportInboxDownloading(run)
        }
        await core.relayTransferForTest(.resourceOffered(advertisement(request: requestID, parts: 4), accepted: true), node: node)
        #expect(await eventually(timeout: 5) { transfers(events).count == 1 })
        #expect(events.inboxSync.contains(.downloading(completed: 8, total: 12)))
        let first = try #require(transfers(events).first)
        #expect(first.completed == 8 && first.total == 12 && first.batch == 4)
        await core.finishInboxSync()
        #expect(await core.inboxCarriedCompleted == 0)
    }
}

/// The ring of the message now arriving, in the app model.
@MainActor
@Suite("Progress of the current transfer in the app model")
struct InboxProgressModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A connected model whose check just started.
    private func model(in directory: TemporaryDirectory) throws -> MessengerModel {
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store, now: { Self.now })
        model.handle(.connection(.connected))
        model.handle(.inboxSync(.checking))
        return model
    }

    /// Reports that `fraction` of the transfer in flight arrived.
    private func transfer(_ model: MessengerModel, _ completed: Int, of total: Int, _ fraction: Double) {
        model.handle(.inboxSync(.transferring(completed: completed, total: total, batch: 1, fraction: fraction)))
    }

    @Test("The ring shows the bytes of the message while the count is still 0 of 1, on every device")
    func singleMessage() throws {
        let directory = try TemporaryDirectory()
        let model = try model(in: directory)
        #expect(model.chatsSyncStatus(now: Self.now).progress == nil)
        // The count alone says nothing about the bytes.
        model.handle(.inboxSync(.downloading(completed: 0, total: 1)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == nil)
        transfer(model, 0, of: 1, 0)
        #expect(model.chatsSyncStatus(now: Self.now).progress == 0)
        transfer(model, 0, of: 1, 0.42)
        let mac = model.chatsSyncStatus(now: Self.now)
        let mobile = model.mobileChatsSyncStatus(now: Self.now)
        #expect(mac.progress == 0.42 && mobile.progress == 0.42)
        #expect(mac.label == "Connected, receiving 0 of 1" && mobile.label == mac.label)
        #expect(mac.spokenLabel == "Connected, receiving 0 of 1, current transfer 42 percent")
        #expect(mobile.spokenLabel == mac.spokenLabel)
        // No update is announced.
        #expect(model.announcement == nil)
        // Saved: the count goes on and the ring goes away.
        transfer(model, 0, of: 1, 1)
        model.handle(.inboxSync(.downloading(completed: 1, total: 1)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == nil)
        #expect(model.chatsSyncStatus(now: Self.now).spokenLabel == "Connected, receiving 1 of 1")
    }

    @Test("The next message starts from nothing, whatever the count says")
    func resets() throws {
        let directory = try TemporaryDirectory()
        let model = try model(in: directory)
        transfer(model, 0, of: 2, 0.9)
        model.handle(.inboxSync(.downloading(completed: 1, total: 2)))
        #expect(model.mobileChatsSyncStatus(now: Self.now).progress == nil)
        transfer(model, 1, of: 2, 0)
        #expect(model.mobileChatsSyncStatus(now: Self.now).progress == 0)
        transfer(model, 1, of: 2, 0.1)
        #expect(model.mobileChatsSyncStatus(now: Self.now).progress == 0.1)
        #expect(model.mobileChatsSyncStatus(now: Self.now).label == "Connected, receiving 1 of 2")
    }

    @Test("Completion, interruption, a lost connection and a new check leave no old progress")
    func cleared() throws {
        let endings: [(String, [MessengerEvent])] = [
            ("completion", [.inboxSync(.finished(at: Self.now, downloaded: 1))]),
            ("interruption", [.inboxSync(.failed(.interrupted))]),
            ("no answer", [.inboxSync(.relayUnreachable(retryAt: Self.now.addingTimeInterval(60)))]),
            ("disconnect", [.connection(.disconnected)]),
            ("reconnect", [.connection(.waitingToReconnect(retryAt: Self.now, reason: "Connection closed")), .connection(.connected)]),
            ("new check", [.inboxSync(.checking)]),
        ]
        for (name, events) in endings {
            let directory = try TemporaryDirectory()
            let model = try model(in: directory)
            transfer(model, 0, of: 1, 0.42)
            for event in events { model.handle(event) }
            #expect(model.chatsSyncStatus(now: Self.now).progress == nil, "\(name)")
            #expect(model.mobileChatsSyncStatus(now: Self.now).progress == nil, "\(name)")
            #expect(!model.mobileChatsSyncStatus(now: Self.now).spokenLabel.contains("percent"), "\(name)")
        }
    }

    @Test("Without a total there is neither a count nor a ring, and an impossible share is left out")
    func unknown() {
        let unknown = ChatsSyncStatusTests.status(.downloading(completed: 0, total: 0, transfer: 0.5))
        #expect(unknown.label == ChatsSyncStatusTests.checking)
        #expect(unknown.progress == nil)
        for share in [-0.1, 1.1, .nan, .infinity] {
            #expect(ChatsSyncStatusTests.status(.downloading(completed: 0, total: 1, transfer: share)).progress == nil)
        }
    }

    @Test("The percent is rounded down: 100 only once every byte arrived")
    func percent() {
        #expect(ChatsSyncStatus.spoken("Receiving", progress: 0.999) == "Receiving, current transfer 99 percent")
        #expect(ChatsSyncStatus.spoken("Receiving", progress: 0.29) == "Receiving, current transfer 29 percent")
        #expect(ChatsSyncStatus.spoken("Receiving", progress: 1) == "Receiving, current transfer 100 percent")
        #expect(ChatsSyncStatus.spoken("Receiving", progress: nil) == "Receiving")
    }
}
