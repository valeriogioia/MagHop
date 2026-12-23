// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@MainActor
@Suite("Relay choice model")
struct RelayChoiceModelTests {
    /// The model's clock.
    nonisolated static let launch = Date(timeIntervalSince1970: 1_800_000_000)
    /// The relays of the tests.
    nonisolated static let home = Fixture.destination(0x51)
    nonisolated static let north = Fixture.destination(0x52)

    /// A model over a store in `directory` and a recording mock engine for `identity`.
    struct Harness {
        let store: MessengerStore
        let engine: MockMessengerEngine
        let model: MessengerModel

        @MainActor
        init(directory: TemporaryDirectory, identity: Data = Fixture.destination(0x99), clock: @escaping @Sendable () -> Date = { RelayChoiceModelTests.launch }) throws {
            store = try MessengerStore(directory: directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = MockMessengerEngine(ownDestination: identity)
            model = MessengerModel(engine: engine, store: store, now: clock)
        }

        /// The relay choices the engine received.
        var choices: [MockMessengerEngine.Call] {
            engine.calls.filter { if case .setRelayChoice = $0 { true } else { false } }
        }

        /// Waits until the model applied what the engine emitted.
        @MainActor
        func settle(_ condition: @MainActor () -> Bool) async throws {
            for _ in 0 ..< 200 where !condition() {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
        }
    }

    @Test("A chosen relay is saved for this identity, restored after a relaunch, and handed to the engine at start")
    func persistsPerIdentity() async throws {
        let directory = try TemporaryDirectory()
        let first = try Harness(directory: directory)
        #expect(first.model.relayPreference == .standard)
        await first.model.launch()
        // A new engine already uses Automatic: nothing is handed over.
        #expect(first.choices.isEmpty)
        await first.model.chooseRelay(Self.home, collectPrevious: true)
        #expect(first.model.relayPreference == .specific(Self.home))
        // No relay was in use, so there is no previous relay to collect.
        #expect(first.choices == [.setRelayChoice(.specific(Self.home), previous: nil)])

        let relaunched = try Harness(directory: directory)
        #expect(relaunched.model.relayPreference == .specific(Self.home))
        await relaunched.model.launch()
        #expect(relaunched.choices == [.setRelayChoice(.specific(Self.home), previous: nil)])

        // Another identity on the same storage starts in Automatic.
        let other = try Harness(directory: directory, identity: Fixture.destination(0x98))
        #expect(other.model.relayPreference == .standard)
    }

    @Test("Switching relays collects the previous relay for 24 hours from the switch, never longer")
    func previousWindow() async throws {
        let directory = try TemporaryDirectory()
        let harness = try Harness(directory: directory)
        await harness.model.launch()
        harness.engine.emit(.relay(RelaySelection(destination: Self.north, name: "North Ridge", hops: 2)))
        try await harness.settle { harness.model.currentRelayDestination == Self.north }
        #expect(harness.model.currentRelayDestination == Self.north)

        await harness.model.chooseRelay(Self.home, collectPrevious: true)
        let until = Self.launch.addingTimeInterval(PreviousRelayCollection.duration)
        let expected = PreviousRelayCollection(destination: Self.north, until: until)
        #expect(harness.model.previousRelay(now: Self.launch) == expected)
        #expect(harness.choices.last == .setRelayChoice(.specific(Self.home), previous: expected))
        // Choosing the same relay again changes nothing and does not extend the window.
        await harness.model.chooseRelay(Self.home, collectPrevious: true)
        #expect(harness.model.previousRelay(now: Self.launch) == expected)
        #expect(harness.choices.count == 1)
        // The window is absolute: it ends 24 hours after the switch.
        #expect(harness.model.previousRelay(now: until.addingTimeInterval(1)) == nil)

        // Stopping early forgets it and keeps the chosen relay.
        await harness.model.stopPreviousRelayCollection()
        #expect(harness.model.previousRelay(now: Self.launch) == nil)
        #expect(harness.model.relayPreference == .specific(Self.home))
        #expect(harness.choices.last == .setRelayChoice(.specific(Self.home), previous: nil))
        let relaunched = try Harness(directory: directory)
        #expect(relaunched.model.previousRelay(now: Self.launch) == nil)
    }

    @Test("The preferred inbox waits for its check until one ends, and only in Automatic with the switch on")
    func awaitsPreferredInbox() async throws {
        let harness = try Harness(directory: try TemporaryDirectory())
        let model = harness.model
        await model.launch()
        #expect(model.awaitsPreferredInboxCheck(since: Self.launch))
        // A check of another relay does not count.
        harness.engine.emit(.relayActivity(RelayActivity(node: Self.north, kind: .checkSucceeded, at: Self.launch)))
        try await harness.settle { model.relayChoice.observations(of: Self.north) != nil }
        #expect(model.awaitsPreferredInboxCheck(since: Self.launch))
        harness.engine.emit(.relayActivity(RelayActivity(node: MagHopInbox.destination, kind: .checkFailed, at: Self.launch)))
        try await harness.settle { !model.awaitsPreferredInboxCheck(since: Self.launch) }
        #expect(!model.awaitsPreferredInboxCheck(since: Self.launch))
        let later = Self.launch.addingTimeInterval(900)
        #expect(model.awaitsPreferredInboxCheck(since: later))
        await model.setPrefersMagHopInboxes(false)
        #expect(!model.awaitsPreferredInboxCheck(since: later))
        await model.setPrefersMagHopInboxes(true)
        await model.chooseRelay(Self.home, collectPrevious: false)
        #expect(!model.awaitsPreferredInboxCheck(since: later))
    }

    @Test("Opting out of the collection switches without a previous relay")
    func optOut() async throws {
        let harness = try Harness(directory: try TemporaryDirectory())
        await harness.model.launch()
        harness.engine.emit(.relay(RelaySelection(destination: Self.north, name: "North Ridge", hops: 2)))
        try await harness.settle { harness.model.currentRelayDestination == Self.north }
        await harness.model.chooseRelay(Self.home, collectPrevious: false)
        #expect(harness.model.previousRelay(now: Self.launch) == nil)
        #expect(harness.choices.last == .setRelayChoice(.specific(Self.home), previous: nil))
    }

    @Test("Returning to Automatic collects the chosen relay, and the engine may select it again")
    func returnToAutomatic() async throws {
        let harness = try Harness(directory: try TemporaryDirectory())
        await harness.model.launch()
        await harness.model.chooseRelay(Self.home, collectPrevious: true)
        await harness.model.useAutomaticRelay(collectPrevious: true)
        #expect(harness.model.relayPreference == .standard)
        let expected = PreviousRelayCollection(destination: Self.home, until: Self.launch.addingTimeInterval(PreviousRelayCollection.duration))
        #expect(harness.model.previousRelay(now: Self.launch) == expected)
        #expect(harness.choices.last == .setRelayChoice(.standard, previous: expected))
        // Automatic selects the same relay: still one previous relay, no new window.
        harness.engine.emit(.relay(RelaySelection(destination: Self.home, name: "Home Relay", hops: 1)))
        try await harness.settle { harness.model.currentRelayDestination == Self.home }
        #expect(harness.model.previousRelay(now: Self.launch) == expected)

        // Without the collection, Automatic is handed over as such.
        await harness.model.chooseRelay(Self.north, collectPrevious: false)
        await harness.model.useAutomaticRelay(collectPrevious: false)
        #expect(harness.choices.last == .setRelayChoice(.standard, previous: nil))
    }

    @Test("Relay addresses need exactly 32 hexadecimal digits and cannot be our own or a contact's")
    func addressValidation() async throws {
        let harness = try Harness(directory: try TemporaryDirectory())
        let model = harness.model
        #expect(model.checkRelayAddress("  ") == .empty)
        #expect(model.checkRelayAddress("9a0c3651") == .invalid(RelayPresentation.malformedAddress))
        #expect(model.checkRelayAddress("9a0c3651568d14ea3b6fd26b973eee7z") == .invalid(RelayPresentation.malformedAddress))
        #expect(model.checkRelayAddress("9a0c3651568d14ea3b6fd26b973eee7111") == .invalid(RelayPresentation.malformedAddress))
        #expect(model.checkRelayAddress("9a0c 3651 568d 14ea 3b6f d26b 973e ee71") == .invalid(RelayPresentation.malformedAddress))
        let relay = Data(hex: "9a0c3651568d14ea3b6fd26b973eee71")!
        #expect(model.checkRelayAddress(" 9A0C3651568D14EA3B6FD26B973EEE71\n") == .valid(relay))
        #expect(model.checkRelayAddress(Fixture.destination(0x99).hex) == .invalid(RelayPresentation.contactAddress))

        // A saved contact, and a peer heard as a contact, are refused.
        let contact = Fixture.destination(0x31)
        ContactsModel.shared(for: model).save(contact)
        #expect(model.checkRelayAddress(contact.hex) == .invalid(RelayPresentation.contactAddress))
        let heard = Fixture.destination(0x32)
        harness.store.recordAnnouncement(Fixture.announce(heard, name: "Bob", heardAt: Self.launch))
        #expect(model.checkRelayAddress(heard.hex) == .invalid(RelayPresentation.contactAddress))

        #expect(MessengerModel.relayAddress(inScannedPayload: "lxm://\(relay.hex)") == relay.hex)
        #expect(MessengerModel.relayAddress(inScannedPayload: "hello") == nil)
    }

    @Test("Observations of the relays are kept for Relay details; a message collected twice is kept once")
    func observationsAndDedup() async throws {
        let directory = try TemporaryDirectory()
        let harness = try Harness(directory: directory)
        await harness.model.launch()
        let checked = Self.launch.addingTimeInterval(-60)
        harness.engine.emit(.relayActivity(RelayActivity(node: Self.north, kind: .checkSucceeded, at: checked)))
        harness.engine.emit(.relayActivity(RelayActivity(node: Self.north, kind: .depositRefused, at: checked)))
        try await harness.settle { harness.model.relaySummary(Self.north).lastDeposit != nil }
        let summary = harness.model.relaySummary(Self.north)
        #expect(summary.lastSuccessfulCheck == checked)
        #expect(summary.lastDeposit?.accepted == false)

        // The same LXMF message from the current and the previous relay appears once.
        let sender = Fixture.destination(0x40)
        harness.engine.emit(.received(Fixture.inbound(Fixture.hash(0x77), from: sender)))
        harness.engine.emit(.received(Fixture.inbound(Fixture.hash(0x77), from: sender)))
        try await harness.settle { !harness.model.messages(with: sender).isEmpty }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(harness.model.messages(with: sender).count == 1)
    }

    @Test("Try again on a chosen relay never heard shows the lookup, then a failure stamped with the time of each lookup")
    func unheardRelayLookup() async throws {
        let directory = try TemporaryDirectory()
        let clock = ManualClock(start: Self.launch)
        let harness = try Harness(directory: directory, clock: { clock.now() })
        let model = harness.model
        await model.launch()
        await model.chooseRelay(Self.home, collectPrevious: false)
        let name = model.relaySummary(Self.home).displayName
        // Try again asks the engine only while connected.
        harness.engine.emit(.connection(.connected))
        try await harness.settle { model.connection == .connected }
        let connected = model.connection == .connected
        harness.engine.emit(.inboxSync(.failed(.noRelay)))
        try await harness.settle { model.inboxSync == .failed(.noRelay) }
        #expect(model.inboxSyncLine(now: clock.now()) == .unavailable(lastUpdated: nil))
        #expect(model.relayNotice(now: clock.now()) == .notHeardYet(isConnected: connected))

        // Try again: the engine looks for the relay; the callout stays, busy, and says so.
        await model.retryInboxSync()
        #expect(harness.engine.calls.contains(.checkForMessages))
        harness.engine.emit(.inboxSync(.lookingForRelay(until: Self.launch.addingTimeInterval(60))))
        try await harness.settle { model.inboxSync.isActive }
        let looking = model.inboxSyncLine(now: clock.now())
        #expect(looking == .lookingForRelay(lastUpdated: nil))
        #expect(looking.isProblem && looking.isBusy)
        #expect(model.chosenRelayInboxDetail(looking, now: clock.now())
            == "Looking for \(name) through your connected servers… You can still chat directly.")

        // No path within the timeout: a failure with the time of this lookup.
        clock.advance(by: 60)
        harness.engine.emit(.inboxSync(.failed(.relayNotFound)))
        let first = Self.launch.addingTimeInterval(60)
        try await harness.settle { model.inboxSync == .relayNotFound(at: first) }
        let failed = model.inboxSyncLine(now: clock.now())
        #expect(failed == .relayNotFound(at: first, lastUpdated: nil))
        #expect(failed.isProblem && !failed.isBusy)
        #expect(failed.title(now: clock.now()) == "Offline messages unavailable")
        #expect(model.chosenRelayInboxDetail(failed, now: clock.now()) == InboxSyncLine.relayNotFoundDetail(name: name, at: first))
        #expect(model.announcement?.text == "Still waiting for a path.")
        #expect(model.relayNotice(now: clock.now()) == .notHeardYet(isConnected: connected, stillWaiting: true))

        // The next Try again that finds nothing carries its own time.
        clock.advance(by: 90)
        await model.retryInboxSync()
        harness.engine.emit(.inboxSync(.lookingForRelay(until: clock.now().addingTimeInterval(60))))
        try await harness.settle { model.inboxSync.isActive }
        clock.advance(by: 60)
        harness.engine.emit(.inboxSync(.failed(.relayNotFound)))
        let second = first.addingTimeInterval(150)
        try await harness.settle { model.inboxSync == .relayNotFound(at: second) }
        #expect(model.inboxSync == .relayNotFound(at: second))

        // A path that arrives during a lookup becomes the check.
        await model.retryInboxSync()
        harness.engine.emit(.inboxSync(.lookingForRelay(until: clock.now().addingTimeInterval(60))))
        harness.engine.emit(.inboxSync(.checking))
        try await harness.settle { model.inboxSync == .checking(since: clock.now()) }
        #expect(model.inboxSync == .checking(since: clock.now()))
    }

    @Test("A chosen address that turns out to be a contact's says so instead of waiting for a relay")
    func chosenContactAddress() async throws {
        let directory = try TemporaryDirectory()
        let harness = try Harness(directory: directory)
        let model = harness.model
        await model.launch()
        // Our own address stands for any contact address: it can never answer as a relay.
        await model.chooseRelay(model.ownDestination, collectPrevious: false)
        harness.engine.emit(.inboxSync(.failed(.relayNotFound)))
        try await harness.settle { if case .relayNotFound = model.inboxSync { true } else { false } }
        let line = model.inboxSyncLine(now: Self.launch)
        #expect(model.chosenRelayInboxDetail(line, now: Self.launch) == RelayPresentation.contactAddress)
        #expect(model.relayNotice(now: Self.launch)?.detail(now: Self.launch) == RelayPresentation.contactAddress)
    }

    // MARK: - Off and Prefer MagHop inboxes

    @Test("Files of earlier versions load: a chosen relay becomes Manual, Automatic prefers the MagHop inbox")
    func migratesOldFiles() async throws {
        for chosen in [Self.home, nil] {
            let directory = try TemporaryDirectory()
            let first = try Harness(directory: directory)
            await first.model.launch()
            await first.model.chooseRelay(Self.home, collectPrevious: false)
            if chosen == nil {
                await first.model.useAutomaticRelay(collectPrevious: true)
            }
            // The file as an earlier version wrote it, without the new values.
            let file = try #require(FileManager.default.enumerator(at: directory.url, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.lastPathComponent == "relay-choice.json" })
            var record = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            #expect(record.removeValue(forKey: "isOff") != nil)
            #expect(record.removeValue(forKey: "prefersMagHopInboxes") != nil)
            try JSONSerialization.data(withJSONObject: record).write(to: file)

            let relaunched = try Harness(directory: directory)
            #expect(relaunched.model.relaySelectionMode == (chosen == nil ? .automatic : .manual))
            #expect(relaunched.model.relayPreference == chosen.map(RelayPreference.specific) ?? .standard)
            #expect(relaunched.model.prefersMagHopInboxes)
            #expect((relaunched.model.previousRelay(now: Self.launch) != nil) == (chosen == nil))
        }
    }

    @Test("Off is saved and handed over at once, clears the relay and its check, and keeps the switch and the receipts")
    func turnOff() async throws {
        let directory = try TemporaryDirectory()
        let harness = try Harness(directory: directory)
        let model = harness.model
        await model.launch()
        harness.engine.emit(.connection(.connected))
        harness.engine.emit(.relay(RelaySelection(destination: Self.north, name: "North Ridge", hops: 2)))
        let peer = Fixture.destination(0x41)
        for text in ["Waiting", "Stored"] {
            await model.send(text, to: peer)
        }
        let sent = model.messages(with: peer).map(\.id)
        #expect(sent.count == 2)
        harness.engine.emit(.outbound(id: sent[0], status: .retrying(.unreachable)))
        harness.engine.emit(.outbound(id: sent[1], status: .storedForDelivery(at: Self.launch, node: Self.north)))
        harness.engine.emit(.inboxSync(.relayUnreachable(retryAt: Self.launch.addingTimeInterval(300))))
        try await harness.settle { model.inboxSync != .idle }
        #expect(model.canRefreshInbox)
        await model.setPrefersMagHopInboxes(false)
        await model.chooseRelay(Self.home, collectPrevious: true)

        await model.turnOffOfflineDelivery()
        #expect(model.relaySelectionMode == .off)
        #expect(harness.choices.last == .setRelayChoice(.off, previous: nil))
        #expect(model.currentRelayDestination == nil)
        #expect(model.previousRelay(now: Self.launch) == nil)
        #expect(model.relayNotice(now: Self.launch) == nil)
        #expect(model.offlineDeliverySummary(now: Self.launch) == "Off")
        #expect(model.inboxSync == .idle)
        #expect(!model.canRefreshInbox)
        #expect(model.announcement?.text == "Offline delivery off. Direct messages still work.")
        #expect(harness.store.outboundMessage(id: sent[0])?.delivery == .retrying(.recipientUnreachable))
        #expect(harness.store.outboundMessage(id: sent[1])?.delivery == .storedForDelivery(at: Self.launch))

        // No check on request, on return to the foreground, or in the background.
        let checks = harness.engine.calls.filter { $0 == .checkForMessages }.count
        #expect(await model.retryInboxSync() == .disabled)
        await model.sceneDidBecomeActive()
        #expect(harness.engine.calls.filter { $0 == .checkForMessages }.count == checks)
        #expect(!model.usesRelays)

        // What the engine reported before the change shows no relay problem.
        harness.engine.emit(.outbound(id: sent[0], status: .waitingForPath))
        harness.engine.emit(.outbound(id: sent[0], status: .retrying(.noRelay)))
        harness.engine.emit(.inboxSync(.failed(.noRelay)))
        harness.engine.emit(.relay(RelaySelection(destination: Self.north, name: "North Ridge", hops: 2)))
        harness.engine.emit(.received(Fixture.inbound(Fixture.hash(0x78), from: Fixture.destination(0x42))))
        try await harness.settle { !model.messages(with: Fixture.destination(0x42)).isEmpty }
        #expect(harness.store.outboundMessage(id: sent[0])?.delivery == .retrying(.recipientUnreachable))
        #expect(model.inboxSync == .idle)
        #expect(model.currentRelayDestination == nil)

        // After a relaunch it is still Off, and the switch kept its value through every mode.
        let relaunched = try Harness(directory: directory)
        #expect(relaunched.model.relaySelectionMode == .off)
        #expect(!relaunched.model.prefersMagHopInboxes)
        await relaunched.model.launch()
        #expect(relaunched.choices == [.setRelayChoice(.off, previous: nil)])
        await relaunched.model.useAutomaticRelay(collectPrevious: false)
        #expect(relaunched.choices.last == .setRelayChoice(.automatic(prefersMagHopInboxes: false), previous: nil))
        #expect(relaunched.model.announcement?.text == "Automatic relay selection enabled.")
    }

    @Test("Manual from Off collects no previous relay, and the choice is per identity")
    func manualFromOff() async throws {
        let directory = try TemporaryDirectory()
        let harness = try Harness(directory: directory)
        await harness.model.launch()
        await harness.model.turnOffOfflineDelivery()
        await harness.model.chooseRelay(Self.home, collectPrevious: true)
        #expect(harness.model.relaySelectionMode == .manual)
        #expect(harness.choices.last == .setRelayChoice(.specific(Self.home), previous: nil))
        #expect(harness.model.offlineDeliverySummary(now: Self.launch).hasPrefix("Manual · "))
        #expect(harness.model.announcement?.text.hasSuffix(" selected.") == true)
        await harness.model.turnOffOfflineDelivery()
        let other = try Harness(directory: directory, identity: Fixture.destination(0x98))
        #expect(other.model.relayPreference == .standard)
    }

    @Test("The switch is handed over at once, and the relay it brings is announced once")
    func switchAnnouncesRelay() async throws {
        let harness = try Harness(directory: try TemporaryDirectory())
        let model = harness.model
        await model.launch()
        harness.engine.emit(.relay(RelaySelection(destination: MagHopInbox.destination, name: "Some name", hops: 2)))
        try await harness.settle { model.currentRelayDestination == MagHopInbox.destination }
        #expect(model.offlineDeliverySummary(now: Self.launch).hasSuffix(MagHopInbox.name) || model.connection != .connected)
        #expect(model.relaySummary(MagHopInbox.destination).displayName == MagHopInbox.name)
        let before = model.announcement?.id ?? 0
        await model.setPrefersMagHopInboxes(false)
        #expect(harness.choices.last == .setRelayChoice(.automatic(prefersMagHopInboxes: false), previous: nil))
        // The same value again changes nothing.
        await model.setPrefersMagHopInboxes(false)
        #expect(harness.choices.count == 1)
        harness.engine.emit(.relay(RelaySelection(destination: Self.north, name: "North Ridge", hops: 2)))
        try await harness.settle { model.currentRelayDestination == Self.north }
        #expect(model.announcement?.text == "Current relay, North Ridge.")
        // A later change of relay is not announced.
        harness.engine.emit(.relay(RelaySelection(destination: Self.home, name: "Home Relay", hops: 2)))
        try await harness.settle { model.currentRelayDestination == Self.home }
        #expect(model.announcement?.id == before + 1)
        // Failover and the switch never start a collection from the relay left behind.
        #expect(model.previousRelay(now: Self.launch) == nil)
    }

    @Test("The MagHop inbox has its own name and address fragment, and the hints follow the switch and the relay")
    func magHopInboxPresentation() {
        #expect(MagHopInbox.destination.hex == "68adfe8c7327a97e2db941af5e0a128c")
        #expect(RelayPresentation.shortAddress(MagHopInbox.destination) == "68ad…128c")
        #expect(RelayPresentation.shortAddress(Data(hex: "9a0c3651568d14ea3b6fd26b973eee71")!) == "9a0c36…ee71")
        #expect(RelaySummary(destination: MagHopInbox.destination, name: "Other").listName == MagHopInbox.name)
        #expect(RelaySummary(destination: Self.home, name: MagHopInbox.name).isMagHopInbox == false)
        #expect(RelayPresentation.preferenceHint(prefersMagHopInboxes: true, current: nil) == RelayPresentation.preferHint)
        #expect(RelayPresentation.preferenceHint(prefersMagHopInboxes: true, current: MagHopInbox.destination) == RelayPresentation.preferHint)
        #expect(RelayPresentation.preferenceHint(prefersMagHopInboxes: true, current: Self.home) == RelayPresentation.fallbackHint)
        #expect(RelayPresentation.preferenceHint(prefersMagHopInboxes: false, current: Self.home) == RelayPresentation.anyRelayHint)
        // It says what is in use, not why: the inbox may have failed a while ago, or never been heard.
        #expect(!RelayPresentation.fallbackHint.contains("unavailable"))
        #expect(DeliveryPathPresentation(lookup: .noPath, relayAvailable: false, usesRelays: false).detail == DeliveryPathPresentation.directOnly)
    }
}
