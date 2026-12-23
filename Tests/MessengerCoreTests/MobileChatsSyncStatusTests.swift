// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// The connection button under Chats on iPhone and iPad, with the result and the recovery
/// (design/README.md, Chats sync on iPhone and iPad).
@Suite("Chats sync status on iPhone and iPad")
struct MobileChatsSyncStatusTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let checking = "Connected, checking for messages…"

    /// The status of `check` while connected with relays, unless told otherwise.
    static func status(
        _ check: InboxSyncProgress, transport: ConnectionSummary = .connected, usesRelays: Bool = true,
        manual: ChatsSyncStatus.ManualCheck = .init(), batchSettledAt: Date? = nil, failure: InboxSyncProgress? = nil,
        after seconds: TimeInterval = 0
    ) -> MobileChatsSyncStatus {
        let time = now.addingTimeInterval(seconds)
        return MobileChatsSyncStatus.make(
            status: ChatsSyncStatus.make(transport: transport, usesRelays: usesRelays, check: check, manual: manual, now: time),
            check: check, batchSettledAt: batchSettledAt, failure: failure, now: time
        )
    }

    @Test("At rest both forms are the transport alone")
    func idle() {
        for transport in [ConnectionSummary.connected, .reconnecting, .disconnected] {
            let status = Self.status(.idle, transport: transport)
            #expect(status.label == transport.label)
            #expect(status.shortLabel == transport.label)
            #expect(status.canCheck == (transport == .connected))
            #expect(status.nextChange == nil)
            #expect(!status.showsCheck)
        }
    }

    @Test("An automatic check shows after 400 ms, with one ellipsis character and a short form")
    func automaticDelay() {
        let check = InboxSyncProgress.checking(since: Self.now)
        let early = Self.status(check, after: 0.39)
        #expect(early.label == "Connected")
        #expect(!early.showsCheck)
        #expect(early.nextChange == Self.now.addingTimeInterval(0.4))
        let late = Self.status(check, after: 0.41)
        #expect(late.label == Self.checking)
        #expect(late.shortLabel == "Checking for messages…")
        #expect(late.showsCheck)
        #expect(late.progress == nil)
        #expect(late.fadeKey != early.fadeKey)
    }

    @Test("A check the user asked for shows at once, also before the engine reports it")
    func manualIsImmediate() {
        let pending = ChatsSyncStatus.ManualCheck(pendingUntil: Self.now.addingTimeInterval(15))
        #expect(Self.status(.idle, manual: pending).label == Self.checking)
        #expect(Self.status(.idle, manual: pending).nextChange == Self.now.addingTimeInterval(15))
        #expect(Self.status(.checking(since: Self.now), manual: .init(ownsRunningCheck: true)).label == Self.checking)
    }

    @Test("A reliable count shows in both forms, beside the ring of the transfer; a new count does not fade the text")
    func receiving() {
        let status = Self.status(.downloading(completed: 4, total: 7))
        #expect(status.label == "Connected, receiving 4 of 7")
        #expect(status.shortLabel == "Receiving 4 of 7")
        #expect(status.progress == nil)
        #expect(Self.status(.downloading(completed: 4, total: 7, transfer: 0.42)).progress == 0.42)
        #expect(Self.status(.downloading(completed: 4, total: 7, transfer: 0.42)).fadeKey == status.fadeKey)
        #expect(Self.status(.downloading(completed: 5, total: 7)).fadeKey == status.fadeKey)
        #expect(Self.status(.checking(since: .distantPast)).fadeKey != status.fadeKey)
        for (completed, total) in [(3, 0), (8, 7), (-1, 7)] {
            #expect(Self.status(.downloading(completed: completed, total: total)).label == Self.checking)
        }
    }

    @Test("A lost transport wins over the check, its result and its failure; Off has nothing to check")
    func transportAndOff() {
        let checks: [InboxSyncProgress] = [
            .checking(since: .distantPast), .downloading(completed: 4, total: 7), .failed(.noRelay),
            .finished(at: Self.now, newMessages: 2, chats: 1),
        ]
        for check in checks {
            let manual = ChatsSyncStatus.ManualCheck(ownsRunningCheck: true, settledAt: Self.now)
            let lost = Self.status(
                check, transport: .reconnecting, manual: manual, batchSettledAt: Self.now, failure: .failed(.noRelay)
            )
            #expect(lost.label == "Reconnecting")
            #expect(lost.shortLabel == "Reconnecting")
            #expect(lost.result == nil && lost.recovery == .none && lost.progress == nil && !lost.canCheck)
            let off = Self.status(check, usesRelays: false, manual: manual, batchSettledAt: Self.now, failure: .failed(.noRelay))
            #expect(off.label == "Connected")
            #expect(off.result == nil && off.recovery == .none && !off.usesRelays && !off.canCheck)
        }
    }

    @Test("Messages of any check show for 2.6 s, Up to date only after a manual one, a failure never")
    func results() {
        let batch = InboxSyncProgress.finished(at: Self.now, newMessages: 12, chats: 3)
        let shown = Self.status(batch, batchSettledAt: Self.now)
        #expect(shown.label == "Connected")
        #expect(shown.result == "12 new messages in 3 chats")
        #expect(shown.nextChange == Self.now.addingTimeInterval(2.6))
        #expect(Self.status(batch, batchSettledAt: Self.now, after: 2.6).result == nil)
        #expect(Self.status(batch).result == nil)
        let empty = InboxSyncProgress.finished(at: Self.now, newMessages: 0, chats: 0)
        let settled = ChatsSyncStatus.ManualCheck(settledAt: Self.now)
        #expect(Self.status(empty).result == nil)
        #expect(Self.status(empty, manual: settled).result == "Up to date")
        #expect(Self.status(empty, manual: settled, after: 2.6).result == nil)
        let failed = Self.status(.failed(.interrupted), manual: settled, failure: .failed(.interrupted))
        #expect(failed.result == nil)
        #expect(failed.label == "Connected")
        #expect(failed.recovery == .interrupted(.interrupted, lastUpdated: nil))
        // The next request takes an earlier result away.
        let pending = ChatsSyncStatus.ManualCheck(pendingUntil: Self.now.addingTimeInterval(15))
        #expect(Self.status(batch, manual: pending, batchSettledAt: Self.now).result == nil)
    }

    @Test("A failure stays while the next check runs, with the words of a relay lookup")
    func recoveryDuringCheck() {
        let running = Self.status(.checking(since: .distantPast), failure: .failed(.noRelay))
        #expect(running.recovery == .unavailable(lastUpdated: nil))
        #expect(running.showsCheck)
        let looking = InboxSyncProgress.lookingForRelay(since: .distantPast, until: .distantFuture)
        #expect(Self.status(looking, failure: .failed(.noRelay)).recovery == .lookingForRelay(lastUpdated: nil))
        // The first lookup is no failure yet: only the status shows it.
        #expect(Self.status(looking).recovery == .none)
        #expect(Self.status(looking).label == Self.checking)
    }
}

/// The same status from the events of the engine.
@MainActor
@Suite("Chats sync status on iPhone and iPad, from the model")
struct MobileChatsSyncStatusModelTests {
    /// A connected model whose time the test moves.
    private struct Harness {
        let harness: InboxRefreshTests.Harness
        let clock: ManualClock

        /// Creates the model at `MobileChatsSyncStatusTests.now`.
        @MainActor
        init() throws {
            let clock = ManualClock(start: MobileChatsSyncStatusTests.now)
            self.clock = clock
            harness = try InboxRefreshTests.Harness(now: { clock.now() })
        }

        /// The model.
        @MainActor var model: MessengerModel { harness.model }
        /// The status now.
        @MainActor var status: MobileChatsSyncStatus { model.mobileChatsSyncStatus(now: clock.now()) }

        /// Loses the connection.
        @MainActor
        func disconnect() {
            model.handle(.connection(.waitingToReconnect(retryAt: clock.now().addingTimeInterval(5), reason: "Connection closed")))
        }
    }

    /// A message of the relay from the peer `number`.
    private static func message(_ number: UInt8) -> MessengerEvent {
        .received(InboundMessage(
            messageHash: Fixture.hash(number), source: Fixture.destination(number), sentAt: MobileChatsSyncStatusTests.now,
            receivedAt: MobileChatsSyncStatusTests.now, title: "", content: "Hello", signature: .valid, route: .propagated
        ))
    }

    @Test("An automatic check with messages ends with their count; an empty one silently")
    func automaticResults() throws {
        let test = try Harness()
        test.model.handle(.inboxSync(.checking))
        #expect(test.status.label == "Connected")
        test.clock.advance(by: 1)
        #expect(test.status.label == "Connected, checking for messages…")
        test.model.handle(.inboxSync(.downloading(completed: 1, total: 2)))
        #expect(test.status.label == "Connected, receiving 1 of 2")
        test.model.handle(Self.message(1))
        test.model.handle(Self.message(2))
        test.model.handle(.inboxSync(.finished(at: test.clock.now(), downloaded: 2)))
        #expect(test.status.label == "Connected")
        #expect(test.status.result == "2 new messages in 2 chats")
        #expect(test.model.announcement?.id == 1)
        test.clock.advance(by: 2.6)
        #expect(test.status.result == nil)
        test.model.handle(.inboxSync(.checking))
        test.model.handle(.inboxSync(.finished(at: test.clock.now(), downloaded: 0)))
        #expect(test.status.result == nil)
        #expect(test.model.announcement?.id == 1)
    }

    @Test("A completion after the connection was lost shows no result, also once connected again")
    func staleCompletion() throws {
        let test = try Harness()
        test.model.handle(.inboxSync(.checking))
        test.model.handle(.inboxSync(.downloading(completed: 1, total: 2)))
        test.model.handle(Self.message(1))
        test.disconnect()
        #expect(test.status.label == "Reconnecting")
        test.model.handle(.inboxSync(.finished(at: test.clock.now(), downloaded: 1)))
        test.model.handle(.connection(.connected))
        #expect(test.status.label == "Connected")
        #expect(test.status.result == nil)
    }

    @Test("A result is gone when the connection is lost and comes back within its 2.6 s")
    func resultEndsWithConnection() throws {
        let test = try Harness()
        test.model.handle(.inboxSync(.checking))
        test.model.handle(Self.message(1))
        test.model.handle(.inboxSync(.finished(at: test.clock.now(), downloaded: 1)))
        #expect(test.status.result == "1 new message in 1 chat")
        test.disconnect()
        test.model.handle(.connection(.connected))
        #expect(test.status.result == nil)
    }

    @Test("A failure keeps its callout through the next checks and leaves with a success")
    func recovery() async throws {
        let test = try Harness()
        test.model.handle(.inboxSync(.checking))
        let retryAt = test.clock.now().addingTimeInterval(480)
        test.model.handle(.inboxSync(.relayUnreachable(retryAt: retryAt)))
        let callout = InboxSyncLine.unreachable(retryAt: retryAt, lastUpdated: nil)
        #expect(test.status.recovery == callout)
        test.clock.advance(by: 5)
        await test.model.retryInboxSync()
        #expect(test.status.recovery == callout)
        #expect(test.status.showsCheck)
        test.model.handle(.inboxSync(.checking))
        #expect(test.status.recovery == callout)
        test.model.handle(.inboxSync(.finished(at: test.clock.now(), downloaded: 0)))
        #expect(test.status.recovery == .none)
        #expect(test.status.result == "Up to date")
    }

    @Test("A download cut off and resumed at once, or cut off with the connection, asks for no recovery")
    func resumedDownload() throws {
        let test = try Harness()
        test.model.handle(.inboxSync(.checking))
        test.clock.advance(by: 5)
        test.model.handle(.inboxSync(.failed(.interrupted)))
        test.model.handle(.inboxSync(.checking))
        #expect(test.status.recovery == .none)
        // The connection goes first, then the failure, or the other way round.
        test.disconnect()
        test.model.handle(.inboxSync(.failed(.interrupted)))
        test.model.handle(.connection(.connected))
        #expect(test.status.recovery == .none)
        test.model.handle(.inboxSync(.checking))
        test.clock.advance(by: 5)
        test.model.handle(.inboxSync(.failed(.interrupted)))
        #expect(test.status.recovery.isProblem)
        test.disconnect()
        test.model.handle(.connection(.connected))
        #expect(test.status.recovery == .none)
    }
}
