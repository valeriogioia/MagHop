// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// Pull to refresh in Chats, Refresh messages and Try again (`mvp-offline-refresh-*` boards):
/// one shared request to check for messages.
@MainActor
@Suite("Pull to refresh in Chats")
struct InboxRefreshTests {
    /// A model on a recording mock engine with a fixed clock.
    struct Harness {
        let engine: MockMessengerEngine
        let model: MessengerModel
        let directory: TemporaryDirectory

        /// Creates the model, connected unless `connected` is false.
        @MainActor
        init(now: @escaping @Sendable () -> Date, connected: Bool = true) throws {
            directory = try TemporaryDirectory()
            let store = try MessengerStore(directory: directory.url)
            engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
            model = MessengerModel(engine: engine, store: store, now: now)
            if connected {
                model.handle(.connection(.connected))
            }
        }

        /// How many checks the engine was asked for.
        var checks: Int {
            engine.calls.filter { $0 == .checkForMessages }.count
        }
    }

    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A pull asks the engine once; an empty result shows Up to date for a moment and announces it once")
    func manualEmptyResult() async throws {
        let harness = try Harness(now: { Self.now })
        let model = harness.model
        #expect(model.canRefreshInbox)
        #expect(await model.retryInboxSync() == .started)
        #expect(harness.checks == 1)

        model.handle(.inboxSync(.checking))
        // The user asked for it: it shows at once.
        #expect(model.mobileChatsSyncStatus(now: Self.now).label == "Connected, checking for messages…")

        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.announcement?.text == "Up to date.")
        let announced = model.announcement?.id
        #expect(model.mobileChatsSyncStatus(now: Self.now).result == "Up to date")
        #expect(InboxSyncLine.upToDate.title(now: Self.now) == "Up to date")
        #expect(model.mobileChatsSyncStatus(now: Self.now).nextChange == Self.now.addingTimeInterval(2.6))
        #expect(model.mobileChatsSyncStatus(now: Self.now.addingTimeInterval(2.6)).result == nil)

        // The next automatic empty check is quiet and clears Up to date.
        model.handle(.inboxSync(.checking))
        #expect(model.mobileChatsSyncStatus(now: Self.now).result == nil)
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.mobileChatsSyncStatus(now: Self.now).result == nil)
        #expect(model.mobileChatsSyncStatus(now: Self.now).nextChange == nil)
        #expect(model.announcement?.id == announced)
    }

    @Test("Pulls during a running or pending check join it: no second check is ever asked for")
    func coalescesRequests() async throws {
        let harness = try Harness(now: { Self.now })
        let model = harness.model
        #expect(await model.retryInboxSync() == .started)
        // Pending: the engine has not reported a step yet.
        #expect(await model.retryInboxSync() == .joined)
        model.handle(.inboxSync(.checking))
        // Active.
        #expect(await model.retryInboxSync() == .joined)
        model.handle(.inboxSync(.downloading(completed: 1, total: 3)))
        #expect(await model.retryInboxSync() == .joined)
        #expect(harness.checks == 1)
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 3)))

        // A completed check frees the next request.
        #expect(await model.retryInboxSync() == .started)
        #expect(harness.checks == 2)
    }

    @Test("A pull during an automatic check joins it, and its empty result counts as the user's")
    func joinsAutomaticCheck() async throws {
        let harness = try Harness(now: { Self.now })
        let model = harness.model
        model.handle(.inboxSync(.checking))
        #expect(await model.retryInboxSync() == .joined)
        #expect(harness.checks == 0)
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.mobileChatsSyncStatus(now: Self.now).result == "Up to date")
        #expect(model.announcement?.text == "Up to date.")
    }

    @Test("A pull while the chosen relay is looked for joins the lookup")
    func joinsRelayLookup() async throws {
        let harness = try Harness(now: { Self.now })
        let model = harness.model
        model.handle(.inboxSync(.lookingForRelay(until: Self.now.addingTimeInterval(60))))
        #expect(await model.retryInboxSync() == .joined)
        #expect(harness.checks == 0)
    }

    @Test("While disconnected a pull asks for nothing and queues nothing")
    func offlineDoesNothing() async throws {
        let harness = try Harness(now: { Self.now }, connected: false)
        let model = harness.model
        #expect(!model.canRefreshInbox)
        #expect(await model.retryInboxSync() == .offline)
        #expect(harness.engine.calls.isEmpty)
        // A later automatic empty check is not taken for the user's.
        model.handle(.connection(.connected))
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.mobileChatsSyncStatus(now: Self.now).result == nil)
        #expect(model.announcement == nil)
    }

    @Test("A disconnection releases the pull without reporting success")
    func disconnectReleases() async throws {
        let harness = try Harness(now: { Self.now })
        let model = harness.model
        #expect(await model.retryInboxSync() == .started)
        model.handle(.connection(.waitingToReconnect(retryAt: Self.now.addingTimeInterval(5), reason: "Connection closed")))
        // The pending request is forgotten: once connected again, a pull asks the engine again.
        model.handle(.connection(.connected))
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.mobileChatsSyncStatus(now: Self.now).result == nil)
        #expect(model.announcement == nil)
        #expect(await model.retryInboxSync() == .started)
        #expect(harness.checks == 2)
    }

    @Test("A pending request that the engine never took up expires")
    func pendingExpires() async throws {
        let clock = ManualClock(start: Self.now)
        let harness = try Harness(now: { clock.now() })
        let model = harness.model
        #expect(await model.retryInboxSync() == .started)
        clock.advance(by: 5)
        #expect(await model.retryInboxSync() == .joined)
        clock.advance(by: 15)
        #expect(await model.retryInboxSync() == .started)
        #expect(harness.checks == 2)
    }
}
