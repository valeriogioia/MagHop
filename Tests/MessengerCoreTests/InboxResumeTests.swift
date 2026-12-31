// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// A propagation node's message store, answering `/get` requests as LXMF 1.3.2 does
/// (`LXMRouter.message_get_request`): the list is sorted by size, smallest first, a download
/// request deletes the `haves` and then adds `wants` while `24 + Σ(size + 16)` fits the limit,
/// skipping those that do not fit, and a purge request only deletes.
private final class FakePropagationStore {
    /// Message sizes on the node, by transient ID.
    private(set) var sizes: [Data: Int]

    /// Creates a store holding messages of `sizes` bytes; transient IDs are 32 bytes.
    init(sizes: [Int]) {
        var stored: [Data: Int] = [:]
        for (index, size) in sizes.enumerated() {
            stored[Data(repeating: UInt8(index + 1), count: 32)] = size
        }
        self.sizes = stored
    }

    /// The answer to the list request.
    func list() -> [Data] {
        sizes.sorted { ($0.value, $0.key.hex) < ($1.value, $1.key.hex) }.map(\.key)
    }

    /// Answers a download or purge request: the transient IDs sent, in order.
    func answer(_ request: LXMFPropagationSync.Request) -> [Data] {
        switch request {
        case .list:
            return list()
        case .purge(let haves):
            haves.forEach { sizes[$0] = nil }
            return []
        case .download(let wants, let haves, let limit):
            haves.forEach { sizes[$0] = nil }
            let bytes = limit.map { $0 * 1000 }
            var cumulative = Double(InboxBatchPlan.responseOverhead)
            var sent: [Data] = []
            for transientID in wants {
                guard let size = sizes[transientID] else { continue }
                let next = cumulative + Double(size + InboxBatchPlan.perMessageOverhead)
                if let bytes, next > bytes { continue }
                sent.append(transientID)
                cumulative = next
            }
            return sent
        }
    }
}

/// Downloads everything from a fake store with a sync policy, while the link drops once
/// after `dropAfter` bytes of responses: the response in flight is lost, and a new check
/// (list, then download) starts over with what was kept. Returns the bytes received.
private func simulate(
    sizes: [Int], dropAfter: Int?, plan: (_ listed: [Data], _ downloaded: Set<Data>, _ acknowledged: Set<Data>) -> LXMFPropagationSync.Request?
) -> (received: Int, lost: Int, requests: Int) {
    let store = FakePropagationStore(sizes: sizes)
    var downloaded: Set<Data> = []
    var received = 0
    var lost = 0
    var requests = 0
    var dropAt = dropAfter
    checks: for _ in 0 ..< 20 {
        let listed = store.list()
        var acknowledged: Set<Data> = []
        while let request = plan(listed, downloaded, acknowledged) {
            requests += 1
            if case .download(_, let haves, _) = request { acknowledged.formUnion(haves) }
            if case .purge(let haves) = request { acknowledged.formUnion(haves) }
            let sizesBefore = store.sizes
            let sent = store.answer(request)
            let bytes = sent.reduce(0) { $0 + (sizesBefore[$1] ?? 0) }
            if let drop = dropAt, received + bytes > drop {
                // The resource cannot resume on a new link: what came of it is lost.
                lost += drop - received
                received = drop
                dropAt = nil
                continue checks
            }
            received += bytes
            downloaded.formUnion(sent)
            if case .purge = request { break }
            // The reference-style last request: nothing wanted, only haves.
            if case .download(let wants, _, _) = request, wants.isEmpty { break }
        }
        break
    }
    return (received, lost, requests)
}

/// Six text messages of 600 bytes and four pictures of 200 KB, below the 256 KB a default
/// node accepts per message.
private let mixedInbox = Array(repeating: 600, count: 6) + Array(repeating: 200_000, count: 4)

@Suite("Inbox batches and acknowledgements")
struct InboxBatchPlanTests {
    private func id(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }

    @Test("Wants stop at the batch size, haves carry only what was not reported yet, and the end is a purge")
    func planning() {
        let listed = (1 ... 14).map { id(UInt8($0)) }
        let held: Set<Data> = [id(1), id(2)]
        guard case .download(let wants, let haves, let limit)? = InboxBatchPlan.next(
            listed: listed, downloaded: { held.contains($0) }, acknowledged: [id(1)], batchSize: 10, transferLimit: 257
        ) else {
            Issue.record("expected a download request")
            return
        }
        #expect(wants == (3 ... 12).map { id(UInt8($0)) })
        #expect(haves == [id(2)])
        #expect(limit == 257)
        // Everything held: the held ones not reported yet go in a purge request, as the
        // reference client sends it.
        let all = Set(listed)
        let purge = InboxBatchPlan.next(listed: listed, downloaded: { all.contains($0) }, acknowledged: [id(1)], batchSize: 10, transferLimit: 257)
        #expect(purge == .purge(haves: Array(listed.dropFirst())))
        #expect(purge?.value == MsgPackValue.array([.null, .array(listed.dropFirst().map { .binary($0) })]))
        #expect(InboxBatchPlan.next(listed: listed, downloaded: { all.contains($0) }, acknowledged: all, batchSize: 10, transferLimit: 257) == nil)
        #expect(InboxBatchPlan.next(listed: [], downloaded: { _ in false }, acknowledged: [], batchSize: 10, transferLimit: 257) == nil)
    }

    @Test("A message waiting for its storage confirmation is neither asked for again nor reported to the node")
    func awaitingStorage() {
        let listed = [id(1), id(2)]
        let request = InboxBatchPlan.next(
            listed: listed, downloaded: { _ in false }, awaitingStorage: { $0 == id(1) }, acknowledged: [], batchSize: 10, transferLimit: 257
        )
        #expect(request == .download(wants: [id(2)], haves: [], transferLimit: 257))
        let waiting = InboxBatchPlan.next(
            listed: listed, downloaded: { $0 == id(2) }, awaitingStorage: { $0 == id(1) }, acknowledged: [id(2)], batchSize: 10, transferLimit: 257
        )
        #expect(waiting == nil)
    }

    @Test("The transfer limit is 256 KB, raised to the node's per-message limit plus 1 KB, within the node's and our limits")
    func transferLimit() {
        let response = EngineConfiguration().maximumInboxResponseSize
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: nil, nodeSyncLimit: nil, maximumResponseSize: response) == 256)
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 256, nodeSyncLimit: 10240, maximumResponseSize: response) == 257)
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 64, nodeSyncLimit: 10240, maximumResponseSize: response) == 256)
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 5000, nodeSyncLimit: 10240, maximumResponseSize: response) == 1000)
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 256, nodeSyncLimit: 100, maximumResponseSize: response) == 100)
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: nil, nodeSyncLimit: nil, maximumResponseSize: 200_000) == 200)
        // A node that takes 25 MB messages still sends ordinary batches of at most 1000 KB.
        #expect(InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 25_000, nodeSyncLimit: 26_000, maximumResponseSize: response) == 1000)
        #expect(InboxBatchPlan.fullTransferLimit(nodeSyncLimit: 10240, maximumResponseSize: response) == 10240)
        #expect(InboxBatchPlan.fullTransferLimit(nodeSyncLimit: 26_000, maximumResponseSize: response) == 25_001)
        #expect(InboxBatchPlan.fullTransferLimit(nodeSyncLimit: nil, maximumResponseSize: 200_000) == 200)
        #expect(EngineConfiguration().syncTransferLimit == 256)
    }

    @Test("Under the transfer limit, text messages come ten at a time and pictures one per response")
    func sizeBatching() {
        let limit = InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 256, nodeSyncLimit: 10240, maximumResponseSize: 1_000_000)
        let store = FakePropagationStore(sizes: Array(repeating: 600, count: 12) + mixedInbox)
        var downloaded: Set<Data> = []
        var acknowledged: Set<Data> = []
        var batches: [Int] = []
        while let request = InboxBatchPlan.next(
            listed: store.list(), downloaded: { downloaded.contains($0) }, acknowledged: acknowledged, batchSize: 10, transferLimit: limit
        ) {
            if case .download(_, let haves, _) = request { acknowledged.formUnion(haves) }
            if case .purge(let haves) = request { acknowledged.formUnion(haves) }
            let sent = store.answer(request)
            if case .purge = request { break }
            batches.append(sent.count)
            downloaded.formUnion(sent)
        }
        // 18 texts: 10, then 8 with the first picture; then the pictures one by one.
        #expect(batches == [10, 9, 1, 1, 1])
        #expect(store.sizes.isEmpty)
    }

    @Test("Messages over 1 MB come one per request under the full limit, up to the largest a 25 MB node takes")
    func largeMessages() {
        let response = EngineConfiguration().maximumInboxResponseSize
        let small = InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 25_000, nodeSyncLimit: 26_000, maximumResponseSize: response)
        let full = InboxBatchPlan.fullTransferLimit(nodeSyncLimit: 26_000, maximumResponseSize: response)
        let store = FakePropagationStore(sizes: [600, 700, 3_000_000, 2_000_000, 25_000_000])
        var downloaded: Set<Data> = []
        var acknowledged: Set<Data> = []
        var batches: [Int] = []
        var usesFull = false
        // The engine's rule: the first empty answer switches the check to the full limit.
        for _ in 0 ..< 20 {
            guard let request = InboxBatchPlan.next(
                listed: store.list(), downloaded: { downloaded.contains($0) }, acknowledged: acknowledged,
                batchSize: usesFull ? InboxBatchPlan.fullBatchSize : 10, transferLimit: usesFull ? full : small
            ) else { break }
            if case .download(_, let haves, _) = request { acknowledged.formUnion(haves) }
            if case .purge(let haves) = request { acknowledged.formUnion(haves) }
            let sent = store.answer(request)
            if case .purge = request { break }
            batches.append(sent.count)
            if sent.isEmpty { usesFull = true }
            downloaded.formUnion(sent)
        }
        #expect(batches == [2, 0, 1, 1, 1])
        #expect(store.sizes.isEmpty)
    }

    @Test("Each finished batch is acknowledged by the next request, and the last one by a purge")
    func batchAcknowledged() {
        let store = FakePropagationStore(sizes: Array(repeating: 600, count: 15))
        var downloaded: Set<Data> = []
        var acknowledged: Set<Data> = []
        var requests: [LXMFPropagationSync.Request] = []
        while let request = InboxBatchPlan.next(
            listed: store.list(), downloaded: { downloaded.contains($0) }, acknowledged: acknowledged, batchSize: 10, transferLimit: 256
        ) {
            requests.append(request)
            if case .download(_, let haves, _) = request { acknowledged.formUnion(haves) }
            if case .purge(let haves) = request { acknowledged.formUnion(haves) }
            downloaded.formUnion(store.answer(request))
            if case .purge = request { break }
        }
        #expect(requests.count == 3)
        guard case .download(let first, [], _) = requests[0], case .download(let second, let acked, _) = requests[1],
              case .purge(let last) = requests[2] else {
            Issue.record("unexpected requests \(requests)")
            return
        }
        #expect(acked == first)
        #expect(last == second)
        #expect(store.sizes.isEmpty)
    }

    @Test("A drop mid-download loses at most one picture instead of the whole batch")
    func redownloadedBytes() {
        let before = { (listed: [Data], downloaded: Set<Data>, _: Set<Data>) in
            LXMFPropagationSync.planDownload(listed: listed, have: { downloaded.contains($0) }, maxMessages: 10)
                .flatMap { request -> LXMFPropagationSync.Request? in
                    if case .download([], [], _) = request { return nil }
                    return request
                }
        }
        let limit = InboxBatchPlan.transferLimit(configured: 256, nodeTransferLimit: 256, nodeSyncLimit: 10240, maximumResponseSize: 1_000_000)
        let after = { (listed: [Data], downloaded: Set<Data>, acknowledged: Set<Data>) in
            InboxBatchPlan.next(listed: listed, downloaded: { downloaded.contains($0) }, acknowledged: acknowledged, batchSize: 10, transferLimit: limit)
        }
        let total = mixedInbox.reduce(0, +)
        let drop = total * 6 / 10
        let old = simulate(sizes: mixedInbox, dropAfter: drop, plan: before)
        let new = simulate(sizes: mixedInbox, dropAfter: drop, plan: after)
        // The mean loss over drop points every 10 KB of the transfer.
        let points = stride(from: 10_000, to: total, by: 10_000).map { $0 }
        let oldMean = points.map { simulate(sizes: mixedInbox, dropAfter: $0, plan: before).lost }.reduce(0, +) / points.count
        let newMean = points.map { simulate(sizes: mixedInbox, dropAfter: $0, plan: after).lost }.reduce(0, +) / points.count
        print("INBOX re-downloaded bytes, \(total) B inbox, drop at 60 %: before \(old.lost) B (\(old.received) B received, "
            + "\(old.requests) requests), after \(new.lost) B (\(new.received) B received, \(new.requests) requests); "
            + "mean over drop points: before \(oldMean) B, after \(newMean) B")
        #expect(new.lost < old.lost / 3)
        #expect(newMean < oldMean / 2)
        #expect(new.lost <= 200_000)
    }
}

@Suite("Inbox state across launches")
struct InboxPersistenceTests {
    private func id(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }

    /// An engine that is never started.
    private func engine() -> LXMFMessengerEngine {
        LXMFMessengerEngine(identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: testConfiguration())
    }

    @Test("Downloaded transient IDs survive a restart, most recent first, and go out as haves")
    func downloadedIDsSurvive() async throws {
        let first = engine()
        let own = first.ownDestination
        await first.restorePacing(EnginePacing(identity: own, downloadedTransientIDs: [id(3), id(2), id(1)]))
        await first.core.recordDownloadedForTest(id(4))
        let saved = await first.currentPacing()
        #expect(saved.downloadedTransientIDs == [id(4), id(3), id(2), id(1)])
        // Through the app's JSON file, into a new engine.
        let data = try JSONEncoder().encode(saved)
        let second = engine()
        await second.restorePacing(try JSONDecoder().decode(EnginePacing.self, from: data))
        let held = await second.core.downloadedTransientIDs
        #expect(held.recentFirst == [id(4), id(3), id(2), id(1)])
        let request = InboxBatchPlan.next(
            listed: [id(1), id(9), id(4)], downloaded: { held.contains($0) }, acknowledged: [], batchSize: 10, transferLimit: 256
        )
        #expect(request == .download(wants: [id(9)], haves: [id(1), id(4)], transferLimit: 256))
        // Another identity's IDs are ignored.
        let third = engine()
        await third.restorePacing(EnginePacing(identity: Data(repeating: 7, count: 16), downloadedTransientIDs: [id(5)]))
        #expect(await third.currentPacing().downloadedTransientIDs.isEmpty)
    }

    @Test("At most 2048 transient IDs are saved, the most recent")
    func savedIDsBounded() async {
        let engine = engine()
        let ids = (0 ..< 3000).map { index -> Data in
            var bytes = Data(repeating: 0, count: 32)
            bytes[0] = UInt8(index & 0xFF)
            bytes[1] = UInt8(index >> 8)
            return bytes
        }
        for transientID in ids {
            await engine.core.recordDownloadedForTest(transientID)
        }
        let saved = await engine.currentPacing().downloadedTransientIDs
        #expect(saved.count == EnginePacing.maximumDownloadedTransientIDs)
        #expect(saved.first == ids.last)
        #expect(saved.last == ids[3000 - 2048])
    }

    @Test("A pacing file written before the inbox fields reads as no IDs and nothing to resume")
    func oldPacingFile() throws {
        let current = EnginePacing(identity: Data(repeating: 1, count: 16), lastAutomaticInboxCheck: Date(timeIntervalSince1970: 1_700_000_000))
        var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        object["downloadedTransientIDs"] = nil
        object["inboxResumeWanted"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(EnginePacing.self, from: old)
        #expect(decoded.downloadedTransientIDs.isEmpty)
        #expect(decoded.inboxResumeWanted == false)
        #expect(decoded.lastAutomaticInboxCheck == current.lastAutomaticInboxCheck)
        // And back: the new fields round-trip.
        var resumed = decoded
        resumed.inboxResumeWanted = true
        resumed.downloadedTransientIDs = [Data(repeating: 2, count: 32)]
        #expect(try JSONDecoder().decode(EnginePacing.self, from: JSONEncoder().encode(resumed)) == resumed)
    }

    @Test("With storage confirmation, a downloaded message counts as held only once the app stored it")
    func storageConfirmation() async {
        let engine = engine()
        let core = engine.core
        await engine.requireInboxStorageConfirmation()
        let hash = Data(repeating: 0xAA, count: 32)
        await core.awaitStorageForTest(hash, transientID: id(1))
        #expect(await core.downloadedTransientIDs.contains(id(1)) == false)
        #expect(await core.awaitingTransientIDs == [id(1)])
        #expect(await engine.currentPacing().downloadedTransientIDs.isEmpty)
        // A confirmation for another message changes nothing.
        await engine.confirmInboxStored(messageHashes: [Data(repeating: 0xBB, count: 32)])
        #expect(await core.awaitingTransientIDs == [id(1)])
        await engine.confirmInboxStored(messageHashes: [hash])
        #expect(await core.downloadedTransientIDs.contains(id(1)))
        #expect(await core.awaitingTransientIDs.isEmpty)
        #expect(await engine.currentPacing().downloadedTransientIDs == [id(1)])
    }
}

extension EngineCore {
    /// Records a downloaded transient ID, as `receiveDownloaded` does.
    func recordDownloadedForTest(_ transientID: Data) {
        downloadedTransientIDs.insert(transientID)
    }

    /// Records a downloaded message waiting for its storage confirmation.
    func awaitStorageForTest(_ messageHash: Data, transientID: Data) {
        awaitStorage(of: messageHash, transientID: transientID)
    }
}

/// An engine connected to a fake node that also plays a propagation node whose links open but
/// whose `/get` requests get no answer, like a node cut off in the middle of a check.
private struct ResumeHarness: Sendable {
    let node: FakeNode
    let engine: LXMFMessengerEngine
    let events: EventLog
    /// The engine's clock: its timeouts and pauses pass only when a test moves it.
    let clock: ManualClock

    /// Starts the node and the engine.
    static func start(configure: (inout EngineConfiguration) -> Void = { _ in }) async throws -> ResumeHarness {
        var configuration = testConfiguration()
        // Never reached, so that a loaded machine cannot fail a link that the relay answers.
        configuration.linkEstablishmentTimeout = 86_400
        configuration.relayDiscoveryWait = 0.5
        configuration.syncRequestTimeout = 30
        configuration.inboxListTimeout = 30
        configure(&configuration)
        let clock = ManualClock(start: Date())
        let node = try FakeNode()
        let port = try await node.start()
        var logHandler: (@Sendable (String) -> Void)?
        if ProcessInfo.processInfo.environment["ENGINE_TEST_LOG"] != nil {
            logHandler = { line in print("LOG \(line)") }
        }
        let engine = LXMFMessengerEngine(
            identity: TestKeys.engine, announceStamp: TestKeys.engineStamp, configuration: configuration, now: clock.now,
            logHandler: logHandler
        )
        let events = EventLog(engine.events())
        await engine.start(endpoint: NodeEndpoint(host: "127.0.0.1", port: port), displayName: "Resume test", knownPeers: [])
        #expect(await eventually { events.connectedCount >= 1 && node.connections >= 1 })
        return ResumeHarness(node: node, engine: engine, events: events, clock: clock)
    }

    /// Delivers the relay's announce, as the node does on a connect or a path request.
    func announceNorth() throws {
        node.send(try RelayFactory.announce(RelayKeys.north, stamp: RelayKeys.northStamp, name: "North Ridge"))
    }

    /// How many checks started.
    var checks: Int {
        events.inboxSync.filter { $0 == .checking }.count
    }

    /// Whether a check was interrupted.
    var interruptions: Int {
        events.inboxSync.filter { $0 == .failed(.interrupted) }.count
    }

    /// Drops the connection, waits for the reconnect, and delivers the relay's announce again. The
    /// engine can be connected before the node has taken it: what the node sent then would be lost.
    func reconnect() async throws {
        let (connected, connections) = (events.connectedCount, node.connections)
        node.dropClient()
        #expect(await eventually { events.connectedCount > connected && node.connections > connections })
        try announceNorth()
    }

    /// Stops the engine and the node.
    func finish() async {
        await engine.stop()
        node.stop()
    }
}

@Suite("Resuming interrupted inbox checks", .serialized)
struct InboxResumeEngineTests {
    @Test("A check cut off by a lost connection resumes at once on reconnect, well within the 60 s between automatic checks")
    func resumeAfterDrop() async throws {
        let harness = try await ResumeHarness.start()
        let agent = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try harness.announceNorth()
        #expect(await eventually { harness.checks == 1 && agent.seen.events.contains { if case .identified = $0 { true } else { false } } })
        let started = harness.clock.now()
        try await harness.reconnect()
        #expect(await eventually { harness.interruptions >= 1 })
        #expect(await eventually { harness.checks == 2 && agent.linkRequests >= 2 })
        #expect(harness.clock.now() == started, "no time passed for the engine")
        // The line goes back from "stopped" to checking.
        #expect(harness.events.inboxSync.last == .checking)
        // Saved with the pacing state until a check completes.
        #expect(await harness.engine.currentPacing().inboxResumeWanted)
        agent.stop()
        await harness.finish()
    }

    @Test("A relay that fails is not retried in a loop: the resumed check respects its back-off")
    func noResumeLoopWhileFailing() async throws {
        let harness = try await ResumeHarness.start { configuration in
            configuration.linkEstablishmentTimeout = 30
        }
        let north = RelayFactory.destination(RelayKeys.north)
        let agent = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try harness.announceNorth()
        #expect(await eventually { harness.checks == 1 && agent.seen.events.contains { if case .identified = $0 { true } else { false } } })
        // The relay goes silent: the resumed check cannot open a link, and the relay backs off.
        agent.stop()
        try await harness.reconnect()
        #expect(await harness.clock.advance(upTo: 60) {
            harness.events.inboxSync.contains { if case .relayUnreachable = $0 { true } else { false } }
        })
        let requests = harness.node.parsed(.linkRequest).filter { $0.packet.destinationHash == north }.count
        let checks = harness.checks
        try await harness.reconnect()
        await harness.clock.pass(10)
        #expect(harness.node.parsed(.linkRequest).filter { $0.packet.destinationHash == north }.count == requests)
        #expect(harness.checks == checks)
        await harness.finish()
    }

    @Test("A list that never comes while connected ends the check, without a new one at once")
    func missingListEndsCheck() async throws {
        let harness = try await ResumeHarness.start { configuration in
            configuration.inboxListTimeout = 0.5
        }
        let agent = LinkAgent(node: harness.node, identity: RelayKeys.north, fullName: KnownAspect.lxmfPropagation.rawValue)
        try harness.announceNorth()
        #expect(await harness.clock.advance(upTo: 30) {
            harness.events.inboxSync.contains { if case .relayUnreachable = $0 { true } else { false } }
        })
        await harness.clock.pass(10)
        #expect(harness.checks == 1)
        #expect(harness.interruptions == 0)
        #expect(await harness.engine.currentPacing().inboxResumeWanted == false)
        agent.stop()
        await harness.finish()
    }

    @Test("The wait for the list follows the round trip of the link, up to two minutes")
    func listTimeout() {
        var configuration = EngineConfiguration()
        #expect(configuration.listTimeout(roundTrip: nil) == 11.25)
        #expect(abs(configuration.listTimeout(roundTrip: 0.15) - 12.15) < 0.001)
        #expect(abs(configuration.listTimeout(roundTrip: 8) - 59.25) < 0.001)
        #expect(configuration.listTimeout(roundTrip: 300) == 120)
        #expect(configuration.listTimeout(roundTrip: .infinity) == 11.25)
        #expect(configuration.listTimeout(roundTrip: -4) == 11.25)
        configuration.inboxListTimeout = 3
        #expect(configuration.listTimeout(roundTrip: 8) == 3)
    }
}
