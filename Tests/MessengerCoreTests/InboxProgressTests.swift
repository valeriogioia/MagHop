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

@Suite("Inbox download bar")
struct InboxDownloadFillTests {
    @Test("The bar adds the share of the batch in flight; an advertised batch shows a sliver")
    func fill() {
        // One message, half arrived.
        #expect(InboxDownloadFill.fill(completed: 0, total: 1, batch: 1, fraction: 0.5) == 0.5)
        // Advertised, no part yet: a sliver, not an empty bar.
        #expect(InboxDownloadFill.fill(completed: 0, total: 1, batch: 1, fraction: 0) == InboxDownloadFill.advertisedSliver)
        // No response on its way: whole messages only.
        #expect(InboxDownloadFill.fill(completed: 0, total: 1, batch: 1, fraction: nil) == 0)
        // 10 of 30 done, a batch of 10 at 40 %: (10 + 4) / 30.
        let value = InboxDownloadFill.fill(completed: 10, total: 30, batch: 10, fraction: 0.4) ?? 0
        #expect(abs(value - 14.0 / 30.0) < 0.0001)
        // A batch asking for more than is left counts only what is left.
        #expect(InboxDownloadFill.fill(completed: 8, total: 12, batch: 10, fraction: 1) == 1)
        // A small batch share keeps its sliver within its share.
        let small = InboxDownloadFill.fill(completed: 0, total: 100, batch: 1, fraction: 0) ?? 0
        #expect(abs(small - 0.01) < 0.0001)
        #expect(InboxDownloadFill.fill(completed: 0, total: 0, batch: 0, fraction: 0.5) == nil)
    }

    @Test("Within a check the bar never goes back: across batches, when the node sends fewer, and when the total grows")
    func monotonic() {
        var fill: Double?
        var shown: [Double] = []
        func report(_ completed: Int, _ total: Int, batch: Int = 0, fraction: Double? = nil) {
            fill = InboxDownloadFill.next(previous: fill, completed: completed, total: total, batch: batch, fraction: fraction)
            shown.append(fill ?? 0)
        }
        report(0, 20)
        report(0, 20, batch: 10, fraction: 0)
        report(0, 20, batch: 10, fraction: 0.5)
        report(0, 20, batch: 10, fraction: 1)
        // The node sent only 7 of the 10 asked for.
        report(7, 20)
        report(7, 20, batch: 10, fraction: 0.2)
        // The total grows.
        report(9, 30)
        report(9, 30, batch: 10, fraction: 0.9)
        report(30, 30)
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(shown.last == 1)
        #expect(shown[2] == 0.25)
    }
}

/// The bar under Chats in the app model.
@MainActor
@Suite("Inbox download bar in the app model")
struct InboxProgressModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A single message fills the bar while it arrives; the count stays per message")
    func singleMessage() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store, now: { Self.now })
        model.handle(.connection(.connected))
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.downloading(completed: 0, total: 1)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == 0)
        model.handle(.inboxSync(.transferring(completed: 0, total: 1, batch: 1, fraction: 0)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == InboxDownloadFill.advertisedSliver)
        model.handle(.inboxSync(.transferring(completed: 0, total: 1, batch: 1, fraction: 0.5)))
        let line = model.inboxSyncLine(now: Self.now)
        #expect(line.fraction == 0.5)
        #expect(line.countText == "0 of 1")
        #expect(line.title(now: Self.now) == "Downloading messages…")
        #expect(model.announcement == nil)
        // The batch's response arrived: the count catches up; the bar stays full.
        model.handle(.inboxSync(.transferring(completed: 0, total: 1, batch: 1, fraction: 1)))
        model.handle(.inboxSync(.downloading(completed: 1, total: 1)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == 1)
        #expect(model.inboxSyncLine(now: Self.now).countText == "1 of 1")
    }

    @Test("The bar does not go back after the node sends fewer messages; a new check starts it again")
    func monotonicInModel() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store, now: { Self.now })
        model.handle(.connection(.connected))
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.transferring(completed: 0, total: 20, batch: 10, fraction: 1)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == 0.5)
        model.handle(.inboxSync(.downloading(completed: 7, total: 20)))
        #expect(model.chatsSyncStatus(now: Self.now).progress == 0.5)
        #expect(model.inboxSyncLine(now: Self.now).countText == "7 of 20")
        // Cut off, then resumed with the carried count: the bar goes on from 8 of 12.
        model.handle(.inboxSync(.failed(.interrupted)))
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.downloading(completed: 8, total: 12)))
        let resumed = try #require(model.chatsSyncStatus(now: Self.now).progress)
        #expect(abs(resumed - 8.0 / 12.0) < 0.0001)
    }

    @Test("The line maps a fill to the bar, never below the messages completed")
    func presentation() {
        let line = InboxSyncLine.make(progress: .downloading(completed: 2, total: 4, fill: 0.7), lastSuccess: nil, now: Self.now)
        #expect(line == .downloading(completed: 2, total: 4, fill: 0.7))
        #expect(line.fraction == 0.7)
        #expect(line.countText == "2 of 4")
        #expect(InboxSyncLine.downloading(completed: 3, total: 4, fill: 0.1).fraction == 0.75)
        #expect(InboxSyncLine.downloading(completed: 1, total: 4).fraction == 0.25)
        #expect(InboxSyncLine.downloading(completed: 0, total: 0, fill: 0.5).fraction == nil)
    }
}
