// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

@MainActor
@Suite("Mute notifications")
struct MutingTests {
    nonisolated static let alice = Fixture.destination(1)
    nonisolated static let bob = Fixture.destination(2)
    nonisolated static let own = Fixture.destination(0x99)

    /// A model over a store in `directory`, with Alice and Bob announced, at a movable time.
    final class Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let model: MessengerModel
        let notifier = RecordingNotifier()
        let clock: MutableClock
        /// The model's current time.
        var now: Date {
            get { clock.now }
            set { clock.now = newValue }
        }

        @MainActor
        init(directory: TemporaryDirectory? = nil, owner: Data = MutingTests.own) throws {
            self.directory = try directory ?? TemporaryDirectory()
            store = try MessengerStore(directory: self.directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            store.recordAnnouncement(Fixture.announce(MutingTests.alice, name: "Alice", heardAt: MutableClock.start))
            store.recordAnnouncement(Fixture.announce(MutingTests.bob, name: "Bob", heardAt: MutableClock.start))
            let engine = MockMessengerEngine(ownDestination: owner)
            let clock = MutableClock()
            self.clock = clock
            model = MessengerModel(engine: engine, store: store, now: { clock.now })
        }
    }

    /// A time the test moves forward.
    final class MutableClock: @unchecked Sendable {
        static let start = Date(timeIntervalSince1970: 1_800_000_000)
        var now = MutableClock.start
    }

    @Test("A muted chat delivers no notification, still counts unread in the app, and leaves the badge")
    func mutedChatIsQuiet() async throws {
        let harness = try Harness()
        let model = harness.model
        model.enableNotifications(harness.notifier)
        #expect(model.setMuted(true, for: Self.alice))
        #expect(model.isMuted(Self.alice))
        #expect(!model.isMuted(Self.bob))

        model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice, text: "Quiet")))
        model.handle(.received(Fixture.inbound(Fixture.hash(2), from: Self.bob, text: "Loud")))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.notifier.delivered.map(\.peer) == [Self.bob])
        #expect(harness.notifier.delivered.first?.badge == 1)
        #expect(model.totalUnreadCount == 2)
        #expect(model.unreadChatCount == 2)
        #expect(model.badgeUnreadCount == 1)
        #expect(harness.notifier.badges.last == 1)

        // Unmuting restores the badge at once and notifications for new messages.
        #expect(model.setMuted(false, for: Self.alice))
        #expect(!model.isMuted(Self.alice))
        #expect(model.badgeUnreadCount == 2)
        #expect(harness.notifier.badges.last == 2)
        model.handle(.received(Fixture.inbound(Fixture.hash(3), from: Self.alice, text: "Back")))
        await expectEventually { harness.notifier.delivered.count == 2 }
        #expect(harness.notifier.delivered.last?.peer == Self.alice)
    }

    @Test("A timed mute ends by itself")
    func timedMuteEnds() throws {
        let harness = try Harness()
        #expect(harness.model.setMuted(true, for: Self.alice, duration: .oneHour))
        #expect(harness.model.isMuted(Self.alice))
        #expect(harness.model.muteEnd(of: Self.alice) == harness.now.addingTimeInterval(3600))
        harness.now = harness.now.addingTimeInterval(3601)
        #expect(!harness.model.isMuted(Self.alice))
        #expect(harness.model.muteEnd(of: Self.alice) == nil)
        #expect(MuteDuration.always.end(from: harness.now) == nil)
        #expect(MuteDuration.eightHours.end(from: harness.now) == harness.now.addingTimeInterval(8 * 3600))
        #expect(MuteDuration.oneWeek.end(from: harness.now) == harness.now.addingTimeInterval(7 * 24 * 3600))
    }

    @Test("Mutes survive a relaunch and stay with their identity")
    func persistsPerIdentity() throws {
        let first = try Harness()
        #expect(first.model.setMuted(true, for: Self.alice))
        #expect(first.model.setMuted(true, for: Self.bob, duration: .oneWeek))
        #expect(first.model.setMuted(false, for: Self.bob))

        let relaunched = try Harness(directory: first.directory)
        #expect(relaunched.model.isMuted(Self.alice))
        #expect(!relaunched.model.isMuted(Self.bob))

        let otherIdentity = try Harness(directory: first.directory, owner: Fixture.destination(0x77))
        #expect(!otherIdentity.model.isMuted(Self.alice))
    }

    @Test("The mute file refuses invalid addresses and ignores a damaged file")
    func storeValidation() throws {
        let directory = try TemporaryDirectory()
        let file = MuteListStore.defaultFile(in: directory.url)
        let store = MuteListStore(file: file, owner: Self.own)
        #expect(throws: MuteListError.invalidDestination) { try store.mute(Data([1, 2, 3]), until: nil) }
        #expect(try store.unmute(Self.alice) == false)
        try Data("not json".utf8).write(to: file)
        #expect(MuteListStore(file: file, owner: Self.own).entries.isEmpty)
    }
}
