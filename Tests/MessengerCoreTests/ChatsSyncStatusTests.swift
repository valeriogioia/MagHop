// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

/// The status line under the Chats title of the Mac and its refresh control
/// (design/macos/README.md, Chats sync on Mac).
@Suite("Chats sync status on the Mac")
struct ChatsSyncStatusTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let checking = "Connected, checking for messages..."

    /// The status of `check` while connected with relays, unless told otherwise.
    static func status(
        _ check: InboxSyncProgress, transport: ConnectionSummary = .connected, usesRelays: Bool = true,
        isStale: Bool = false, manual: ChatsSyncStatus.ManualCheck = .init(), after seconds: TimeInterval = 0
    ) -> ChatsSyncStatus {
        ChatsSyncStatus.make(
            transport: transport, usesRelays: usesRelays, check: check, isStale: isStale, manual: manual,
            now: now.addingTimeInterval(seconds)
        )
    }

    @Test("At rest the line is the transport alone, with the refresh icon")
    func idle() {
        let status = Self.status(.idle)
        #expect(status == ChatsSyncStatus(label: "Connected", phase: .idle, canCheck: true))
    }

    @Test("An automatic check shows only after 400 ms, with three literal periods")
    func automaticDelay() {
        let check = InboxSyncProgress.checking(since: Self.now)
        let early = Self.status(check, after: 0.39)
        #expect(early.label == "Connected")
        #expect(early.phase == .idle)
        #expect(early.isActive)
        #expect(early.nextChange == Self.now.addingTimeInterval(0.4))
        let late = Self.status(check, after: 0.41)
        #expect(late.label == Self.checking)
        #expect(late.phase == .checking)
        #expect(late.progress == nil)
        #expect(late.nextChange == nil)
    }

    @Test("A check the user asked for, or joined, shows at once, also before the engine reports it")
    func manualIsImmediate() {
        let pending = ChatsSyncStatus.ManualCheck(pendingUntil: Self.now.addingTimeInterval(15))
        #expect(Self.status(.idle, manual: pending).label == Self.checking)
        #expect(Self.status(.failed(.interrupted), manual: pending).problem == nil)
        // The engine never took it up.
        #expect(Self.status(.idle, manual: pending, after: 15).label == "Connected")
        let owned = ChatsSyncStatus.ManualCheck(ownsRunningCheck: true)
        #expect(Self.status(.checking(since: Self.now), manual: owned).phase == .checking)
        #expect(Self.status(.lookingForRelay(since: Self.now, until: Self.now), manual: owned).label == Self.checking)
    }

    @Test("A reliable count shows, with the ring of the transfer in flight; an unknown or impossible one does not")
    func receiving() {
        let status = Self.status(.downloading(completed: 4, total: 7))
        #expect(status.label == "Connected, receiving 4 of 7")
        #expect(status.phase == .receiving(completed: 4, total: 7))
        // The count is no progress of a transfer.
        #expect(status.progress == nil)
        #expect(Self.status(.downloading(completed: 4, total: 7, transfer: 0.5)).progress == 0.5)
        for (completed, total) in [(0, 0), (3, 0), (8, 7), (-1, 7)] {
            let unknown = Self.status(.downloading(completed: completed, total: total))
            #expect(unknown.label == Self.checking)
            #expect(unknown.progress == nil)
        }
    }

    @Test("A lost transport wins at once over every step and result, and nothing can be checked")
    func transportLoss() {
        let checks: [InboxSyncProgress] = [
            .checking(since: .distantPast), .downloading(completed: 4, total: 7), .failed(.interrupted),
            .finished(at: Self.now, newMessages: 2, chats: 1),
        ]
        for check in checks {
            let manual = ChatsSyncStatus.ManualCheck(ownsRunningCheck: true, settledAt: Self.now)
            #expect(Self.status(check, transport: .reconnecting, manual: manual)
                == ChatsSyncStatus(label: "Reconnecting", phase: .idle, canCheck: false))
            #expect(Self.status(check, transport: .disconnected, manual: manual).label == "Disconnected")
        }
    }

    @Test("Progress from before the transport was lost no longer counts")
    func staleProgress() {
        let status = Self.status(.downloading(completed: 4, total: 7), isStale: true)
        #expect(status.label == "Connected")
        #expect(status.progress == nil)
        #expect(!status.isActive)
    }

    @Test("A relay failure alone keeps Connected and is inspectable, with the next check")
    func relayFailure() {
        let retryAt = Self.now.addingTimeInterval(480)
        let unreachable = Self.status(.relayUnreachable(retryAt: retryAt))
        #expect(unreachable.label == "Connected")
        #expect(unreachable.canCheck)
        #expect(unreachable.problem == .unreachable(retryAt: retryAt, lastUpdated: nil))
        #expect(unreachable.nextChange == retryAt)
        #expect(unreachable.result == nil)
        for failure in [InboxSyncFailure.noRelay, .interrupted, .refused] {
            let status = Self.status(.failed(failure))
            #expect(status.label == "Connected")
            #expect(status.problem?.isProblem == true)
        }
    }

    @Test("Only a manual check leaves a result, for a moment")
    func results() {
        let settled = ChatsSyncStatus.ManualCheck(settledAt: Self.now)
        let empty = InboxSyncProgress.finished(at: Self.now, newMessages: 0, chats: 0)
        #expect(Self.status(empty).result == nil)
        #expect(Self.status(empty, manual: settled).result == "Up to date")
        #expect(Self.status(empty, manual: settled).label == "Connected")
        #expect(Self.status(empty, manual: settled).nextChange == Self.now.addingTimeInterval(2.6))
        #expect(Self.status(empty, manual: settled, after: 2.6).result == nil)
        let batch = InboxSyncProgress.finished(at: Self.now, newMessages: 7, chats: 2)
        #expect(Self.status(batch).result == nil)
        #expect(Self.status(batch, manual: settled).result == "7 new messages in 2 chats")
        #expect(Self.status(.failed(.interrupted), manual: settled).result == "Couldn’t finish downloading")
    }

    @Test("With relays off there is no check, no failure and no refresh control")
    func relaysOff() {
        for check in [InboxSyncProgress.downloading(completed: 4, total: 7), .failed(.noRelay)] {
            #expect(Self.status(check, usesRelays: false) == ChatsSyncStatus(label: "Connected", phase: .off, canCheck: false))
        }
        #expect(Self.status(.idle, transport: .disconnected, usesRelays: false).label == "Disconnected")
    }
}

/// The same status from the events of the engine.
@MainActor
@Suite("Chats sync status of the model")
struct ChatsSyncStatusModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Click, count, result: the line follows one check, and repeated requests join it")
    func manualCheck() async throws {
        let harness = try InboxRefreshTests.Harness(now: { Self.now })
        let model = harness.model
        #expect(model.chatsSyncStatus(now: Self.now).label == "Connected")
        #expect(await model.retryInboxSync() == .started)
        #expect(model.chatsSyncStatus(now: Self.now).label == "Connected, checking for messages...")
        #expect(await model.retryInboxSync() == .joined)
        model.handle(.inboxSync(.checking))
        #expect(model.chatsSyncStatus(now: Self.now).phase == .checking)
        model.handle(.inboxSync(.downloading(completed: 4, total: 7)))
        #expect(await model.retryInboxSync() == .joined)
        #expect(harness.checks == 1)
        #expect(model.chatsSyncStatus(now: Self.now).label == "Connected, receiving 4 of 7")
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.chatsSyncStatus(now: Self.now).label == "Connected")
        #expect(model.chatsSyncStatus(now: Self.now).result == "Up to date")
        // The next automatic check is silent.
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.chatsSyncStatus(now: Self.now).result == nil)
    }

    @Test("A click during an automatic check shows it at once")
    func joinShowsAtOnce() async throws {
        let model = try InboxRefreshTests.Harness(now: { Self.now }).model
        model.handle(.inboxSync(.checking))
        #expect(model.chatsSyncStatus(now: Self.now).phase == .idle)
        await model.retryInboxSync()
        #expect(model.chatsSyncStatus(now: Self.now).phase == .checking)
    }

    @Test("A completion that arrives after the connection was lost is not shown as the user's")
    func staleCompletion() async throws {
        let model = try InboxRefreshTests.Harness(now: { Self.now }).model
        await model.retryInboxSync()
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.downloading(completed: 4, total: 7)))
        model.handle(.connection(.waitingToReconnect(retryAt: Self.now.addingTimeInterval(5), reason: "Connection closed")))
        #expect(model.chatsSyncStatus(now: Self.now).label == "Reconnecting")
        model.handle(.connection(.connected))
        #expect(model.chatsSyncStatus(now: Self.now).label == "Connected")
        model.handle(.inboxSync(.finished(at: Self.now, downloaded: 0)))
        #expect(model.chatsSyncStatus(now: Self.now).result == nil)
        #expect(model.announcement == nil)
        // A new check counts again.
        model.handle(.inboxSync(.checking))
        model.handle(.inboxSync(.downloading(completed: 1, total: 3)))
        #expect(model.chatsSyncStatus(now: Self.now).label == "Connected, receiving 1 of 3")
    }

    @Test("A failed manual check is announced once and stays inspectable")
    func manualFailure() async throws {
        let model = try InboxRefreshTests.Harness(now: { Self.now }).model
        await model.retryInboxSync()
        model.handle(.inboxSync(.checking))
        let retryAt = Self.now.addingTimeInterval(480)
        model.handle(.inboxSync(.relayUnreachable(retryAt: retryAt)))
        let status = model.chatsSyncStatus(now: Self.now)
        #expect(status.label == "Connected")
        #expect(status.result == "Relay not responding")
        #expect(status.problem == .unreachable(retryAt: retryAt, lastUpdated: nil))
        #expect(model.announcement?.id == 1)
        #expect(model.chatsSyncStatus(now: Self.now.addingTimeInterval(60)).problem != nil)
    }
}
