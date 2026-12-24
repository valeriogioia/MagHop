// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Observation
import os
import Testing

@MainActor
@Suite("Manual announce")
struct ManualAnnounceModelTests {
    typealias Harness = StoreModelTests.Harness

    /// The `announce()` calls the engine received.
    func announceCalls(_ harness: Harness) -> Int {
        harness.engine.calls.filter { $0 == .announce }.count
    }

    @Test("Announce now is available when connected, also with zero peers, and gives one receipt")
    func connected() async throws {
        let harness = try Harness()
        await harness.model.launch()
        harness.model.handle(.connection(.connected))
        #expect(harness.model.canAnnounce)
        #expect(await harness.model.announceNow())
        #expect(announceCalls(harness) == 1)
        #expect(harness.model.announcement?.text == MessengerModel.announceReceipt)
        #expect(harness.model.announceReceiptAt != nil)
        #expect(harness.model.lastAnnounceAt == nil, "a request is not an announce heard")
    }

    @Test("Announce now is refused while disconnected or reconnecting, and never queued")
    func offline() async throws {
        let harness = try Harness()
        await harness.model.launch()
        harness.model.handle(.connection(.connecting))
        #expect(!harness.model.canAnnounce)
        #expect(await !harness.model.announceNow())
        harness.model.handle(.connection(.waitingToReconnect(retryAt: Date(), reason: "Connection refused")))
        #expect(await !harness.model.announceNow())
        await harness.model.disconnect()
        #expect(await !harness.model.announceNow())
        #expect(announceCalls(harness) == 0)
        #expect(harness.model.announceReceiptAt == nil)

        // Connecting later sends nothing on its own.
        await harness.model.connect()
        harness.model.handle(.connection(.connected))
        #expect(announceCalls(harness) == 0)
    }

    @Test("A screen drawn while the engine is suspended learns that Announce now is available again")
    func observedAfterReturn() async throws {
        let harness = try Harness()
        await harness.model.launch()
        harness.model.handle(.connection(.connected))
        await harness.model.suspendEngineForBackground()

        let changed = OSAllocatedUnfairLock(initialState: false)
        let available = withObservationTracking {
            harness.model.canAnnounce
        } onChange: {
            changed.withLock { $0 = true }
        }
        #expect(!available)
        await harness.model.appDidBecomeActive()
        harness.model.handle(.connection(.connected))
        #expect(harness.model.canAnnounce)
        #expect(changed.withLock { $0 }, "the screen is drawn again")
    }

    @Test("Connect while the engine is still stopping keeps the state of the new run")
    func connectDuringStop() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("maghop-stop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try MessengerStore(directory: directory)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = Harness.endpoint
        store.updateSettings(settings)
        let engine = SlowStopEngine()
        let model = MessengerModel(engine: engine, store: store)
        await model.launch()
        let disconnecting = Task { await model.disconnect() }
        #expect(await eventually { engine.isStopping })
        await model.connect()
        model.handle(.connection(.connected))
        engine.finishStop()
        await disconnecting.value
        #expect(model.connection == .connected)
        #expect(model.canAnnounce)
    }

    @Test("Requests made while one is in flight are merged into it")
    func coalesced() async throws {
        let harness = try Harness()
        await harness.model.launch()
        harness.model.handle(.connection(.connected))
        let model = harness.model
        let first = Task { @MainActor in await model.announceNow() }
        let second = Task { @MainActor in await model.announceNow() }
        let results = [await first.value, await second.value]
        #expect(results.filter { $0 }.count == 1)
        #expect(announceCalls(harness) == 1)
    }
}

/// An engine whose `stop()` returns only when the test says so.
private final class SlowStopEngine: MessengerEngine, Sendable {
    private let waiting = OSAllocatedUnfairLock<CheckedContinuation<Void, Never>?>(initialState: nil)

    let ownDestination = Data(repeating: 0x42, count: 16)
    let maximumContentLength = 100

    /// Whether a `stop()` waits.
    var isStopping: Bool {
        waiting.withLock { $0 != nil }
    }

    /// Lets the waiting `stop()` return.
    func finishStop() {
        let continuation = waiting.withLock { waiting in
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume()
    }

    /// Returns a stream that never yields.
    func events() -> AsyncStream<MessengerEvent> {
        AsyncStream { _ in }
    }

    /// Does nothing.
    func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {}

    /// Does nothing.
    func updateServers(_ servers: [ServerEndpoint]) async {}

    /// Waits for `finishStop()`.
    func stop() async {
        await withCheckedContinuation { continuation in
            waiting.withLock { $0 = continuation }
        }
    }

    /// Does nothing.
    func announce() async {}

    /// Does nothing.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {}

    /// Does nothing.
    func stopSending(id: UUID) async {}

    /// Does nothing.
    func checkForMessages() async {}
}
