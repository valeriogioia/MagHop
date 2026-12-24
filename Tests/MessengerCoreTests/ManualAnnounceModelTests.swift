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
