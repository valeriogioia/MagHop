// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import Testing

@MainActor
@Suite("Background activity (screen of an iPhone or iPad)")
struct ScreenActivityTests {
    let holder = RecordingActivityHolder()
    let clock = StoppedClock()
    let id = UUID()
    let node = Data(repeating: 2, count: 16)
    let resource = Data(repeating: 7, count: 32)

    /// A policy for the screen, on the stopped clock and connected unless `connected` is false.
    func makePolicy(connected: Bool = true, counts: (@MainActor (MessengerEvent) -> Bool)? = nil) -> BackgroundActivityPolicy {
        let policy = BackgroundActivityPolicy(holder: holder, clock: clock, safetyTimeout: 120, scope: .cutOffByLock, counts: counts)
        if connected {
            policy.observe(.connection(.connected))
        }
        return policy
    }

    /// The progress of the outgoing transfer.
    func sending(_ completed: Int) -> MessengerEvent {
        .outboundTransfer(id: id, .progress(TransferProgress(completed: completed, total: 100)))
    }

    /// A state of the incoming transfer.
    func incoming(_ state: InboundTransfer.State, from sender: Data? = nil) -> MessengerEvent {
        .inboundTransfer(InboundTransfer(id: resource, sender: sender, state: state))
    }

    /// Moves the clock and ends what is due.
    func pass(_ seconds: TimeInterval, _ policy: BackgroundActivityPolicy) {
        clock.advance(by: seconds)
        policy.expireDue()
    }

    @Test("Connecting, reconnecting and waiting for a server hold nothing")
    func connecting() {
        let policy = makePolicy(connected: false)
        policy.observe(.connection(.connecting))
        policy.observe(.connection(.waitingToReconnect(retryAt: clock.now().addingTimeInterval(4), reason: "Lost")))
        policy.observe(.connection(.connecting))
        policy.observe(.connection(.connected))
        policy.observe(.connection(.disconnected))
        #expect(holder.calls.isEmpty)
    }

    @Test("Looking for a relay and only checking hold nothing; the download does, until it ends")
    func inbox() {
        let policy = makePolicy()
        policy.observe(.inboxSync(.lookingForRelay(until: clock.now().addingTimeInterval(60))))
        policy.observe(.inboxSync(.checking))
        #expect(holder.calls.isEmpty)
        policy.observe(.inboxSync(.finished(at: clock.now(), downloaded: 0)))
        #expect(holder.calls.isEmpty)

        policy.observe(.inboxSync(.checking))
        policy.observe(.inboxSync(.downloading(completed: 0, total: 3)))
        #expect(policy.activeWork == [.inboxSync])
        pass(100, policy)
        policy.observe(.inboxSync(.transferring(completed: 1, total: 3, batch: 2, fraction: 0.5)))
        pass(100, policy)
        #expect(holder.isHeld)
        policy.observe(.inboxSync(.finished(at: clock.now(), downloaded: 3)))
        #expect(holder.calls.count == 2)
        #expect(!holder.isHeld)
    }

    @Test("A download that fails lets the screen lock", arguments: [
        InboxSyncState.failed(.interrupted), .relayUnreachable(retryAt: .distantFuture), .checking,
    ])
    func inboxFails(end: InboxSyncState) {
        let policy = makePolicy()
        policy.observe(.inboxSync(.downloading(completed: 0, total: 3)))
        #expect(holder.isHeld)
        policy.observe(.inboxSync(end))
        #expect(!holder.isHeld)
    }

    @Test("A sent file holds from the start until its last part left and the proof came")
    func outboundFile() {
        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .queued))
        for step in 1 ... 10 {
            policy.observe(sending(step * 10))
            pass(100, policy)
            #expect(holder.isHeld)
        }
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        #expect(policy.activeWork == [.send(id)])
        policy.observe(.outbound(id: id, status: .delivered(at: clock.now())))
        #expect(holder.calls == ["begin: sending a message", "end"])
    }

    @Test("A received file holds until it ends", arguments: [InboundTransfer.State.completed, .interrupted, .cancelled])
    func inboundFile(end: InboundTransfer.State) {
        let policy = makePolicy()
        policy.observe(incoming(.receiving(TransferProgress(completed: 0, total: 100))))
        #expect(policy.activeWork == [.inboundTransfer(resource)])
        policy.observe(incoming(end))
        #expect(holder.calls == ["begin: receiving an attachment", "end"])
    }

    @Test("A refused file holds nothing")
    func refusedFile() {
        let policy = makePolicy()
        policy.observe(incoming(.refused(size: 90, limit: 10)))
        #expect(holder.calls.isEmpty)
    }

    @Test("A transfer without progress for 2 minutes is released, and holds again when it goes on")
    func stalledTransfer() {
        let policy = makePolicy()
        policy.observe(sending(10))
        policy.observe(incoming(.receiving(TransferProgress(completed: 1, total: 9))))
        pass(119, policy)
        #expect(holder.isHeld)
        pass(1, policy)
        #expect(!holder.isHeld)
        policy.observe(sending(20))
        #expect(policy.activeWork == [.outboundTransfer(id)])
        policy.observe(.outboundTransfer(id: id, .interrupted))
        #expect(holder.calls.count == 4)
        #expect(!holder.isHeld)
    }

    @Test("The expiry task releases stalled work on its own")
    func expiryTask() async {
        let virtual = VirtualClock()
        let policy = BackgroundActivityPolicy(holder: holder, clock: virtual, safetyTimeout: 120, scope: .cutOffByLock)
        policy.observe(.connection(.connected))
        policy.observe(sending(10))
        #expect(holder.isHeld)
        for _ in 0..<20 where holder.isHeld {
            await Task.yield()
        }
        #expect(!holder.isHeld)
        #expect(virtual.elapsed == 120)
    }

    @Test("A message queued offline, or waiting for a path, a link or its next attempt, holds nothing")
    func waitingMessages() {
        let offline = makePolicy(connected: false)
        offline.observe(.outbound(id: id, status: .queued))
        offline.observe(.outbound(id: id, status: .preparing))
        #expect(holder.calls.isEmpty)

        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .waitingForPath))
        policy.observe(.outboundSchedule(id: id, .reachingRecipient))
        #expect(holder.calls.isEmpty)
        let waits: [MessengerEvent] = [
            .outbound(id: id, status: .waitingForPath),
            .outbound(id: id, status: .retrying(.unreachable)),
            .outboundSchedule(id: id, .scheduled(at: clock.now().addingTimeInterval(60))),
            .outboundSchedule(id: id, .waitingForLink),
            .outboundSchedule(id: id, .waitingForConnection),
            .outboundSchedule(id: id, nil),
        ]
        for wait in waits {
            policy.observe(.outbound(id: id, status: .queued))
            #expect(holder.isHeld)
            policy.observe(wait)
            #expect(!holder.isHeld, "\(wait)")
        }
    }

    @Test("A contact who does not answer holds the screen for 30 s after the message left")
    func noProof() {
        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .queued))
        pass(5, policy)
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        policy.observe(.outboundSchedule(id: id, .trying))
        pass(29, policy)
        #expect(holder.isHeld)
        pass(1, policy)
        #expect(!holder.isHeld)
        // The repeats of the engine report attempts, not progress.
        policy.observe(.outboundAttempt(id: id, at: clock.now()))
        policy.observe(.outboundSchedule(id: id, .trying))
        #expect(!holder.isHeld)
    }

    @Test("The hand-over to a relay holds the screen until the relay stored the message")
    func relayHandover() {
        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        pass(10, policy)
        policy.observe(.outbound(id: id, status: .preparing))
        policy.observe(.outbound(id: id, status: .sendingToRelay(node: node)))
        pass(60, policy)
        #expect(holder.isHeld)
        policy.observe(.outbound(id: id, status: .storedForDelivery(at: clock.now(), node: node)))
        #expect(holder.calls == ["begin: sending a message", "end"])
    }

    @Test("After a failed attempt only moving bytes hold the screen, until the user sends again")
    func automaticRetries() {
        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .sendingToRelay(node: node)))
        policy.observe(.outbound(id: id, status: .retrying(.unreachable)))
        #expect(!holder.isHeld)
        policy.observe(.outbound(id: id, status: .preparing))
        policy.observe(.outbound(id: id, status: .sendingToRelay(node: node)))
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        #expect(!holder.isHeld)
        policy.observe(sending(10))
        #expect(holder.isHeld)
        policy.observe(.outbound(id: id, status: .storageUnconfirmed(node: node)))
        #expect(!holder.isHeld)
        policy.observe(.outbound(id: id, status: .queued))
        #expect(holder.isHeld)
    }

    @Test("A lost connection releases everything at once, and late reports change nothing")
    func connectionLost() {
        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .queued))
        policy.observe(sending(10))
        policy.observe(incoming(.receiving(TransferProgress(completed: 1, total: 9))))
        policy.observe(.inboxSync(.downloading(completed: 0, total: 3)))
        #expect(policy.activeWork.count == 4)
        policy.observe(.connection(.waitingToReconnect(retryAt: clock.now().addingTimeInterval(4), reason: "Lost")))
        #expect(policy.activeWork.isEmpty)
        policy.observe(sending(20))
        policy.observe(incoming(.receiving(TransferProgress(completed: 2, total: 9))))
        policy.observe(.inboxSync(.transferring(completed: 0, total: 3, batch: 3, fraction: 0.1)))
        #expect(holder.calls.count == 2)
        // The transfer goes on after the reconnection.
        policy.observe(.connection(.connected))
        policy.observe(sending(30))
        #expect(holder.isHeld)
    }

    @Test("Stop sending releases the screen, also against a report still on its way")
    func stopSending() {
        let policy = makePolicy()
        policy.observe(.outbound(id: id, status: .queued))
        policy.observe(sending(10))
        policy.sendingStopped(id)
        #expect(!holder.isHeld)
        policy.observe(sending(20))
        #expect(!holder.isHeld)
        policy.observe(.outbound(id: id, status: .queued))
        policy.observe(sending(30))
        #expect(policy.activeWork == [.send(id), .outboundTransfer(id)])
    }

    @Test("Work the app does not count holds nothing, and its end still ends it")
    func uncounted() {
        var isCounted = false
        let policy = makePolicy { _ in isCounted }
        policy.observe(.outbound(id: id, status: .queued))
        policy.observe(.outbound(id: id, status: .sent(at: clock.now())))
        policy.observe(incoming(.receiving(TransferProgress(completed: 1, total: 9))))
        #expect(holder.calls.isEmpty)
        isCounted = true
        policy.observe(incoming(.receiving(TransferProgress(completed: 2, total: 9))))
        #expect(holder.isHeld)
        isCounted = false
        policy.observe(incoming(.receiving(TransferProgress(completed: 3, total: 9))))
        #expect(!holder.isHeld)
    }

    // MARK: - The app model

    /// A connected model with a policy for the screen, over a recording engine.
    private func makeModel() throws -> (MessengerModel, MessengerStore, TemporaryDirectory) {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: store)
        model.backgroundActivity = BackgroundActivityPolicy(
            holder: holder, clock: clock, scope: .cutOffByLock, counts: { [weak model] in model?.mayKeepScreenOn($0) ?? false }
        )
        model.handle(.connection(.connected))
        return (model, store, directory)
    }

    @Test("Chat messages keep the screen on; what the app sends by itself does not")
    func onlyChatMessages() async throws {
        let (model, store, directory) = try makeModel()
        defer { withExtendedLifetime(directory) {} }
        model.handle(.outbound(id: UUID(), status: .queued))
        #expect(!holder.isHeld)
        _ = store.addOutbound(id: id, to: Fixture.destination(1), text: "Hello", at: Date())
        model.handle(.outbound(id: id, status: .queued))
        #expect(holder.isHeld)
        await model.stopSending(messageID: id)
        #expect(!holder.isHeld)
    }

    @Test("A transfer from a blocked contact does not keep the screen on")
    func blockedSender() async throws {
        let (model, _, directory) = try makeModel()
        defer { withExtendedLifetime(directory) {} }
        let sender = Fixture.destination(1)
        model.handle(incoming(.receiving(TransferProgress(completed: 0, total: 100)), from: sender))
        #expect(holder.isHeld)
        _ = await model.block(sender)
        model.handle(incoming(.receiving(TransferProgress(completed: 10, total: 100)), from: sender))
        #expect(!holder.isHeld)
    }

    @Test("Deleting the identity in the middle of a transfer releases the screen")
    func identityDeleted() async throws {
        let fixture = try IdentityFixture()
        let model = MessengerModel(engine: MockMessengerEngine(ownDestination: Fixture.destination(0x99)), store: fixture.store)
        model.enableIdentityDeletion(fixture.removal())
        model.backgroundActivity = BackgroundActivityPolicy(holder: holder, clock: clock, scope: .cutOffByLock)
        model.handle(.connection(.connected))
        model.handle(sending(10))
        #expect(holder.isHeld)
        #expect(await model.deleteIdentity())
        #expect(!holder.isHeld)
        #expect(holder.calls.count == 2)
    }
}
