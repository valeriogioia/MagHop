// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@MainActor
@Suite("Background App Refresh")
struct BackgroundRefreshTests {
    /// A refresh over a scripted host on a virtual clock, and the report it returned.
    private func run(
        _ configure: (ScriptedHost, VirtualClock) -> Void,
        restartEngine: Bool = true
    ) async -> (BackgroundRefresh.Outcome, BackgroundRefresh.Report?, ScriptedHost) {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        configure(host, clock)
        let outcome = await BackgroundRefresh(host: host, clock: clock).run(restartEngine: restartEngine)
        if case .completed(let report) = outcome {
            return (outcome, report, host)
        }
        return (outcome, nil, host)
    }

    @Test("Nothing happens when the settings do not allow connecting")
    func skipsWithoutSettings() async {
        let (outcome, _, host) = await run { host, _ in host.canRunInBackground = false }
        #expect(outcome == .skipped)
        #expect(outcome.success)
        #expect(host.calls.isEmpty)
    }

    @Test("Connects, waits for the inbox check, saves, and stops")
    func completesInboxCheck() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, host) = await run { host, _ in
            host.inboxTimeline = [
                (1.5, .checking(since: start)),
                (2, .downloading(completed: 0, total: 2)),
                (3, .finished(at: start, newMessages: 2, chats: 1)),
            ]
        }
        let result = try #require(report)
        #expect(result.connected)
        #expect(result.inbox == .finished(newMessages: 2))
        #expect(!result.expired)
        #expect(!result.outboundStillInFlight)
        #expect(result.duration == 3)
        #expect(outcome.success)
        #expect(host.calls == ["start(restart: true)", "save", "suspend"])
    }

    @Test("A relay that does not answer ends the refresh quickly and successfully")
    func relayUnreachableEndsQuickly() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, _) = await run { host, _ in
            host.inboxTimeline = [
                (1.25, .checking(since: start)),
                (1.5, .relayUnreachable(retryAt: start.addingTimeInterval(600))),
            ]
        }
        let result = try #require(report)
        #expect(result.inbox == .relayUnreachable)
        // One second to connect, then the settle delay for the resumed messages.
        #expect(result.duration == 3)
        #expect(outcome.success)
    }

    @Test("Without an inbox check starting, the refresh stops waiting after the grace period")
    func noCheckStarts() async throws {
        let start = Date(timeIntervalSince1970: 1_799_000_000)
        let (_, report, _) = await run { host, _ in
            host.initialInbox = .finished(at: start, newMessages: 0, chats: 0)
        }
        let result = try #require(report)
        #expect(result.inbox == .notRun)
        #expect(result.duration == 5)
    }

    @Test("A refresh waits for the preferred inbox although another relay was checked first")
    func waitsForPreferredInbox() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, _) = await run { host, _ in
            host.inboxTimeline = [
                (1.5, .checking(since: start)),
                (3, .finished(at: start, newMessages: 0, chats: 0)),
                (6, .checking(since: start)),
                (14, .finished(at: start, newMessages: 2, chats: 1)),
            ]
            host.preferredCheckEndsAfter = 14
        }
        let result = try #require(report)
        #expect(result.inbox == .finished(newMessages: 2))
        // The check started within the grace period and runs on past it.
        #expect(result.duration == 14)
        #expect(outcome.success)
    }

    @Test("A preferred inbox that is never found holds the refresh only for its grace period")
    func preferredInboxNotFound() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, _) = await run { host, _ in
            host.inboxTimeline = [
                (1.5, .checking(since: start)),
                (3, .finished(at: start, newMessages: 1, chats: 1)),
            ]
            host.preferredCheckEndsAfter = 100
        }
        let result = try #require(report)
        #expect(result.inbox == .finished(newMessages: 1))
        #expect(result.duration == 1 + BackgroundRefresh.Configuration().preferredInboxGrace)
        #expect(outcome.success)
    }

    @Test("With relay selection Off, the refresh does not wait for an inbox check")
    func relaysOff() async throws {
        let (_, report, _) = await run { host, _ in
            host.usesRelays = false
        }
        let result = try #require(report)
        #expect(result.inbox == .notRun)
        // Only the time the pending messages get to start.
        #expect(result.duration == 3)
    }

    @Test("A failed connection ends the refresh at once when the next attempt is too late")
    func connectionFails() async throws {
        let (outcome, report, host) = await run { host, _ in
            host.connectAfter = nil
            host.failAfter = (2, retryIn: 600)
        }
        let result = try #require(report)
        #expect(!result.connected)
        #expect(result.inbox == .notRun)
        #expect(result.duration == 2)
        #expect(!outcome.success)
        #expect(host.calls == ["start(restart: true)", "save", "suspend"])
    }

    @Test("A quick reconnection after a failed attempt is awaited")
    func reconnectsInTime() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, _) = await run { host, _ in
            host.failAfter = (1, retryIn: 2)
            host.connectAfter = 4
            host.inboxTimeline = [(4.5, .checking(since: start)), (5, .finished(at: start, newMessages: 0, chats: 0))]
        }
        let result = try #require(report)
        #expect(result.connected)
        #expect(result.duration == 6)
        #expect(outcome.success)
    }

    @Test("A node that never answers is given up at the connect timeout")
    func connectTimeout() async throws {
        let (outcome, report, _) = await run { host, _ in host.connectAfter = nil }
        let result = try #require(report)
        #expect(!result.connected)
        #expect(!result.expired)
        #expect(result.duration == BackgroundRefresh.Configuration().connectTimeout)
        #expect(!outcome.success)
    }

    @Test("A check that does not end is cut at the budget, and the engine still stops")
    func budgetCutsLongCheck() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, host) = await run { host, _ in
            host.inboxTimeline = [(1.5, .checking(since: start))]
        }
        let result = try #require(report)
        #expect(result.expired)
        #expect(result.inbox == .interrupted)
        #expect(result.duration == BackgroundRefresh.Configuration().budget)
        #expect(result.duration < 30)
        #expect(!outcome.success)
        #expect(host.calls == ["start(restart: true)", "save", "suspend"])
    }

    @Test("Outgoing messages in flight are awaited until they settle")
    func waitsForOutbound() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (_, report, _) = await run { host, _ in
            host.inboxTimeline = [(1.5, .checking(since: start)), (2, .finished(at: start, newMessages: 0, chats: 0))]
            host.outboundUntil = 10
        }
        let result = try #require(report)
        #expect(result.duration == 10)
        #expect(!result.outboundStillInFlight)
        #expect(!result.expired)
    }

    @Test("The system's expiration ends the waiting at once; saving and stopping still happen")
    func expirationStopsCleanly() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (outcome, report, host) = await run { host, clock in
            host.inboxTimeline = [(1.5, .checking(since: start))]
            clock.expireAfter = 6
        }
        let result = try #require(report)
        #expect(result.expired)
        #expect(result.inbox == .interrupted)
        #expect(result.duration == 6)
        #expect(!outcome.success)
        #expect(host.calls == ["start(restart: true)", "save", "suspend"])
    }

    @Test("A cancelled task saves and stops without waiting")
    func cancelledTask() async throws {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        let refresh = BackgroundRefresh(host: host, clock: clock)
        let task = Task { @MainActor in await refresh.run() }
        task.cancel()
        let outcome = await task.value
        guard case .completed(let report) = outcome else {
            Issue.record("The refresh did not run")
            return
        }
        #expect(report.expired)
        #expect(!report.connected)
        #expect(clock.elapsed == 0)
        #expect(host.calls == ["start(restart: true)", "save", "suspend"])
    }

    @Test("Coming back to the foreground ends the refresh and leaves the engine running")
    func foregroundKeepsEngine() async throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let (_, report, host) = await run { host, _ in
            host.inboxTimeline = [(1.5, .checking(since: start))]
            host.foregroundAfter = 3
        }
        let result = try #require(report)
        #expect(result.returnedToForeground)
        #expect(result.duration == 3)
        #expect(host.calls == ["start(restart: true)", "save"])
    }

    @Test("Right after a launch the engine is not restarted")
    func noRestartAfterLaunch() async {
        let (_, _, host) = await run({ _, _ in }, restartEngine: false)
        #expect(host.calls.first == "start(restart: false)")
    }
}

extension BackgroundRefreshTests {
    @Test("After stopping the engine, the refresh waits for the lingering sockets")
    func refreshHoldsLingeringSockets() async {
        let (_, report, host) = await run { host, _ in host.holdUntil = 26 }
        #expect(report?.connected == true)
        #expect(host.calls.last == "suspend")
        #expect(host.clockElapsed >= 26 && host.clockElapsed < 26.5)
    }

    @Test("The refresh hold ends at budget plus the linger allowance")
    func refreshHoldIsBounded() async {
        let (_, _, host) = await run { host, _ in host.holdUntil = 600 }
        #expect(host.clockElapsed <= 29.01)
    }
}

@MainActor
@Suite("Send on close")
struct SendOnCloseTests {
    @Test("Without work there is nothing to wait for")
    func nothingToDo() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        let routine = SendOnClose(host: host, clock: clock)
        #expect(!routine.needsTime)
        let outcome = await routine.run(until: routine.deadline(systemTimeRemaining: 30))
        #expect(outcome == .nothingToDo)
        #expect(clock.elapsed == 0)
        #expect(host.calls == ["save"])
    }

    @Test("A message in flight is awaited until it settles, then the work is saved")
    func waitsForMessage() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        host.markStarted()
        host.outboundUntil = 5
        let routine = SendOnClose(host: host, clock: clock)
        #expect(routine.needsTime)
        let outcome = await routine.run(until: routine.deadline(systemTimeRemaining: 30))
        #expect(outcome == .finished)
        #expect(clock.elapsed == 5)
        #expect(host.calls == ["save"])
    }

    @Test("After the work, waits until the young connection reaches its minimum session")
    func holdsYoungConnection() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        host.markStarted()
        host.outboundUntil = 5
        host.holdUntil = 12
        let routine = SendOnClose(host: host, clock: clock)
        let outcome = await routine.run(until: routine.deadline(systemTimeRemaining: 30))
        #expect(outcome == .finished)
        #expect(clock.elapsed >= 12 && clock.elapsed < 12.5)
    }

    @Test("The hold never goes past the deadline")
    func holdStopsAtDeadline() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        host.markStarted()
        host.outboundUntil = 1
        host.holdUntil = 60
        let routine = SendOnClose(host: host, clock: clock)
        _ = await routine.run(until: routine.deadline(systemTimeRemaining: 30))
        #expect(clock.elapsed <= 25.01)
    }

    @Test("A running inbox check is awaited")
    func waitsForInboxCheck() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        host.markStarted()
        host.inboxTimeline = [(0, .checking(since: clock.start)), (3, .finished(at: clock.start, newMessages: 1, chats: 1))]
        let routine = SendOnClose(host: host, clock: clock)
        let outcome = await routine.run(until: routine.deadline(systemTimeRemaining: 30))
        #expect(outcome == .finished)
        #expect(clock.elapsed == 3)
    }

    @Test("The deadline ends the wait with a safety margin")
    func deadline() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        host.markStarted()
        host.outboundUntil = 100
        let routine = SendOnClose(host: host, clock: clock)
        let outcome = await routine.run(until: routine.deadline(systemTimeRemaining: 29))
        #expect(outcome == .deadlineReached)
        #expect(clock.elapsed == 24)
        #expect(host.calls == ["save"])
    }

    @Test("Returning to the foreground ends the wait")
    func foreground() async {
        let clock = VirtualClock()
        let host = ScriptedHost(clock: clock)
        host.markStarted()
        host.outboundUntil = 100
        host.foregroundAfter = 2
        let routine = SendOnClose(host: host, clock: clock)
        let outcome = await routine.run(until: routine.deadline(systemTimeRemaining: 30))
        #expect(outcome == .returnedToForeground)
        #expect(clock.elapsed == 2)
    }

    @Test("The deadline follows the time the system grants, capped")
    func deadlineFromSystemTime() {
        let clock = VirtualClock()
        let routine = SendOnClose(host: ScriptedHost(clock: clock), clock: clock)
        #expect(routine.deadline(systemTimeRemaining: 30) == clock.start.addingTimeInterval(25))
        #expect(routine.deadline(systemTimeRemaining: 10) == clock.start.addingTimeInterval(5))
        #expect(routine.deadline(systemTimeRemaining: 3) == clock.start)
        #expect(routine.deadline(systemTimeRemaining: .greatestFiniteMagnitude) == clock.start.addingTimeInterval(25))
        #expect(routine.deadline(systemTimeRemaining: .infinity) == clock.start.addingTimeInterval(25))
    }
}
