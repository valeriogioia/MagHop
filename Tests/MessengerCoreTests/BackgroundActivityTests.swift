// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// Records what the policy asks of the holder.
@MainActor
final class RecordingActivityHolder: BackgroundActivityHolding {
    /// The calls received, in order: "begin: <reason>" or "end".
    var calls: [String] = []
    /// Whether an activity is held now.
    var isHeld = false

    /// Records a begin.
    func begin(reason: String) {
        #expect(!isHeld, "begin while an activity is held")
        isHeld = true
        calls.append("begin: \(reason)")
    }

    /// Records an end.
    func end() {
        #expect(isHeld, "end without an activity")
        isHeld = false
        calls.append("end")
    }
}

/// A clock moved by hand whose `sleep` waits until the task is cancelled, so deadlines only
/// pass when a test calls `expireDue()`.
final class StoppedClock: BackgroundClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    /// The current time.
    func now() -> Date {
        lock.withLock { current }
    }

    /// Moves the clock forward by `seconds`.
    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }

    /// Waits until cancelled.
    func sleep(seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(3600))
    }
}

@MainActor
@Suite("Background activity (App Nap)")
struct BackgroundActivityTests {
    let holder = RecordingActivityHolder()
    let clock = StoppedClock()

    /// A policy on the stopped clock with a 120 s safety timeout.
    func makePolicy() -> BackgroundActivityPolicy {
        BackgroundActivityPolicy(holder: holder, clock: clock, safetyTimeout: 120)
    }

    @Test("Nothing is held while connected and idle")
    func idle() {
        let policy = makePolicy()
        policy.observe(.connection(.connected))
        policy.observe(.heard(destination: Data(repeating: 1, count: 16), server: UUID(), at: clock.now()))
        #expect(holder.calls.isEmpty)
        #expect(!policy.isHolding)
    }

    @Test("A send holds the activity until it is delivered")
    func send() {
        let policy = makePolicy()
        let id = UUID()
        policy.observe(.connection(.connected))
        policy.observe(.outbound(id: id, status: .queued))
        #expect(holder.isHeld)
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        #expect(holder.calls == ["begin: sending a message"])
        policy.observe(.outbound(id: id, status: .delivered(at: clock.now())))
        #expect(holder.calls == ["begin: sending a message", "end"])
    }

    @Test("A message queued while offline holds nothing; the reconnect does")
    func queuedOffline() {
        let policy = makePolicy()
        policy.observe(.connection(.waitingToReconnect(retryAt: clock.now().addingTimeInterval(4), reason: "Lost")))
        policy.observe(.outbound(id: UUID(), status: .queued))
        #expect(policy.activeWork == [.reconnect])
        policy.observe(.connection(.connected))
        #expect(policy.activeWork.isEmpty)
        #expect(holder.calls == ["begin: reconnecting", "end"])
    }

    @Test("Attachment transfers in both directions hold the activity, and progress renews it")
    func transfers() {
        let policy = makePolicy()
        let id = UUID()
        let resource = Data(repeating: 7, count: 32)
        policy.observe(.connection(.connected))
        policy.observe(.outboundTransfer(id: id, .progress(TransferProgress(completed: 10, total: 100))))
        policy.observe(.inboundTransfer(InboundTransfer(id: resource, sender: nil, state: .receiving(TransferProgress(completed: 1, total: 9)))))
        #expect(policy.activeWork == [.outboundTransfer(id), .inboundTransfer(resource)])
        clock.advance(by: 100)
        policy.observe(.outboundTransfer(id: id, .progress(TransferProgress(completed: 50, total: 100))))
        clock.advance(by: 30)
        policy.expireDue()
        // The incoming one made no progress for 130 s; the outgoing one did 30 s ago.
        #expect(policy.activeWork == [.outboundTransfer(id)])
        policy.observe(.outbound(id: id, status: .storedForDelivery(at: clock.now(), node: Data(repeating: 2, count: 16))))
        #expect(policy.activeWork.isEmpty)
        #expect(holder.calls.count == 2)
        #expect(holder.calls.last == "end")
    }

    @Test("An inbox check holds the activity from checking to finished")
    func inboxSync() {
        let policy = makePolicy()
        policy.observe(.connection(.connected))
        policy.observe(.inboxSync(.checking))
        policy.observe(.inboxSync(.downloading(completed: 0, total: 2)))
        #expect(holder.calls == ["begin: checking the relay inbox"])
        policy.observe(.inboxSync(.finished(at: clock.now(), downloaded: 2)))
        #expect(holder.calls == ["begin: checking the relay inbox", "end"])
        policy.observe(.inboxSync(.checking))
        policy.observe(.inboxSync(.relayUnreachable(retryAt: clock.now().addingTimeInterval(300))))
        #expect(holder.calls.suffix(2) == ["begin: checking the relay inbox", "end"])
    }

    @Test("Nested work is counted: the activity ends with the last piece")
    func nested() {
        let policy = makePolicy()
        let first = UUID()
        let second = UUID()
        policy.observe(.connection(.connected))
        policy.observe(.outbound(id: first, status: .sent(at: clock.now())))
        policy.observe(.inboxSync(.checking))
        policy.observe(.outbound(id: second, status: .waitingForPath))
        policy.observe(.outbound(id: first, status: .delivered(at: clock.now())))
        policy.observe(.inboxSync(.finished(at: clock.now(), downloaded: 0)))
        #expect(holder.isHeld)
        #expect(policy.activeWork == [.send(second)])
        policy.observe(.outbound(id: second, status: .failed(reason: "Not found")))
        #expect(!holder.isHeld)
        #expect(holder.calls.count == 2)
    }

    @Test("A reconnect sequence holds the activity for at most the safety timeout")
    func reconnectTimeout() {
        let policy = makePolicy()
        policy.observe(.connection(.connecting))
        clock.advance(by: 60)
        policy.observe(.connection(.waitingToReconnect(retryAt: clock.now().addingTimeInterval(30), reason: "Refused")))
        policy.expireDue()
        #expect(holder.isHeld)
        clock.advance(by: 61)
        policy.expireDue()
        #expect(!holder.isHeld)
        // Later attempts of the same sequence do not hold it again...
        policy.observe(.connection(.connecting))
        policy.observe(.connection(.waitingToReconnect(retryAt: clock.now().addingTimeInterval(600), reason: "Refused")))
        #expect(!holder.isHeld)
        // ...until the sequence ends; the next one does.
        policy.observe(.connection(.connected))
        policy.observe(.connection(.connecting))
        #expect(holder.isHeld)
        #expect(holder.calls == ["begin: reconnecting", "end", "begin: reconnecting"])
    }

    @Test("A send whose end never arrives is released by the safety timeout")
    func missedEnd() {
        let policy = makePolicy()
        let id = UUID()
        policy.observe(.connection(.connected))
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        clock.advance(by: 119)
        policy.expireDue()
        #expect(holder.isHeld)
        clock.advance(by: 1)
        policy.expireDue()
        #expect(!holder.isHeld)
        // A later status of the same send does not hold it again; its end clears it.
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        #expect(!holder.isHeld)
        policy.observe(.outbound(id: id, status: .delivered(at: clock.now())))
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        #expect(holder.isHeld)
    }

    @Test("Work the app begins and ends itself is counted with the engine's")
    func manualWork() {
        let policy = makePolicy()
        policy.begin(.inboxSync)
        policy.observe(.connection(.connecting))
        policy.end(.inboxSync)
        #expect(holder.isHeld)
        policy.observe(.connection(.disconnected))
        #expect(!holder.isHeld)
    }

    @Test("The expiry task ends the activity at the deadline on its own")
    func expiryTask() async {
        let virtual = VirtualClock()
        let log = RecordingActivityHolder()
        let policy = BackgroundActivityPolicy(holder: holder, clock: virtual, safetyTimeout: 120) { log.calls.append($0) }
        policy.observe(.connection(.connected))
        policy.observe(.inboxSync(.checking))
        #expect(holder.isHeld)
        for _ in 0..<20 where holder.isHeld {
            await Task.yield()
        }
        #expect(!holder.isHeld)
        #expect(virtual.elapsed == 120)
        #expect(log.calls.first == "activity started: checking the relay inbox")
        #expect(log.calls.last == "activity ended")
    }
}
