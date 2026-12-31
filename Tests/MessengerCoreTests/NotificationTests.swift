// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

@Suite("Message notifications")
struct MessageNotificationTests {
    /// A stored message received from `peer`.
    private func message(_ text: String, signature: SignatureState? = .valid, peer: Data = Fixture.destination(1)) -> StoredMessage {
        StoredMessage(id: UUID(), peer: peer, direction: .inbound, text: text, date: Date(), signature: signature)
    }

    @Test("Title, body, thread, and identifier come from the sender and the conversation")
    func content() {
        let peer = Fixture.destination(1)
        let notification = MessageNotification(message: message("Meet at the gate"), senderName: "Alice", badge: 3)
        #expect(notification.title == "Alice")
        #expect(notification.body == "Meet at the gate")
        #expect(notification.badge == 3)
        #expect(notification.threadIdentifier == peer.hex)
        #expect(notification.identifier == "chat-\(peer.hex)")
        #expect(MessageNotification.peer(fromUserInfo: notification.userInfo) == peer)
    }

    @Test("The body of a message with an invalid signature is never shown")
    func invalidSignatureHidesBody() {
        let notification = MessageNotification(message: message("Send me your key", signature: .invalid), senderName: "Alice", badge: 1)
        #expect(notification.body == MessageNotification.unverifiedBody)
        #expect(!notification.body.contains("key"))
        let pending = MessageNotification(message: message("Hello", signature: .unknownSender), senderName: "Alice", badge: 1)
        #expect(pending.body == "Hello")
    }

    @Test("Long text is cut with an ellipsis; blank text gets a neutral line")
    func truncation() {
        let long = String(repeating: "a", count: 400)
        let body = MessageNotification.shortened(long)
        #expect(body.count == MessageNotification.maximumBodyLength)
        #expect(body.hasSuffix("…"))
        #expect(MessageNotification.shortened("  Hi \n") == "Hi")
        #expect(MessageNotification.shortened(" \n ") == MessageNotification.emptyBody)
        let emoji = String(repeating: "👋🏽", count: 200)
        #expect(MessageNotification.shortened(emoji).count == MessageNotification.maximumBodyLength)
    }

    @Test("Name and message shows the sender and the text; an unnamed sender gets a short label")
    func nameAndMessage() {
        let notification = MessageNotification(message: message("See you at six!"), senderName: "Alice", badge: 1, preview: .nameAndMessage)
        #expect(notification.title == "Alice")
        #expect(notification.body == "See you at six!")
        let unnamed = MessageNotification(message: message("Hi"), senderName: nil, badge: 1, preview: .nameAndMessage)
        #expect(unnamed.title == ContactFormatting.unnamedLabel(Fixture.destination(1)))
        let blank = MessageNotification(message: message("Hi"), senderName: "  ", badge: 1)
        #expect(blank.title == ContactFormatting.unnamedLabel(Fixture.destination(1)))
    }

    @Test("Name only keeps the sender and replaces the content with New message")
    func nameOnly() {
        let notification = MessageNotification(message: message("Meet at the gate"), senderName: "Alice", badge: 4, preview: .nameOnly)
        #expect(notification.title == "Alice")
        #expect(notification.body == "New message")
        #expect(notification.badge == 4)
        #expect(notification.accessibilityText == "Alice, New message")
        let invalid = MessageNotification(message: message("Key", signature: .invalid), senderName: "Alice", badge: 1, preview: .nameOnly)
        #expect(invalid.body == "New message")
        // Without a name: the app's name, never an address.
        let unnamed = MessageNotification(message: message("Hi"), senderName: nil, badge: 1, preview: .nameOnly)
        #expect(unnamed.title.isEmpty)
        #expect(unnamed.displayTitle == "MagHop")
        #expect(!unnamed.accessibilityText.contains(String(Fixture.destination(1).hex.suffix(4))))
    }

    @Test("No preview hides the sender and the text but keeps the alert and the chat it opens")
    func noPreview() {
        let peer = Fixture.destination(1)
        let notification = MessageNotification(message: message("Meet at the gate"), senderName: "Alice", badge: 2, preview: .hidden)
        #expect(notification.title.isEmpty)
        #expect(notification.displayTitle == "MagHop")
        #expect(notification.body == "New message")
        #expect(notification.accessibilityText == "MagHop, New message")
        #expect(!notification.accessibilityText.contains("Alice"))
        #expect(notification.badge == 2)
        #expect(notification.identifier == MessageNotification.identifier(for: peer))
        #expect(MessageNotification.peer(fromUserInfo: notification.userInfo) == peer)
    }

    @Test("The sample follows each choice, including its spoken text")
    func sample() {
        #expect(MessageNotification.sample(for: .nameAndMessage).accessibilityText == "Alice, See you at six!")
        #expect(MessageNotification.sample(for: .nameOnly).accessibilityText == "Alice, New message")
        #expect(MessageNotification.sample(for: .hidden).accessibilityText == "MagHop, New message")
    }

    @Test("A malformed user info names no peer")
    func malformedUserInfo() {
        #expect(MessageNotification.peer(fromUserInfo: [:]) == nil)
        #expect(MessageNotification.peer(fromUserInfo: ["peer": "zz"]) == nil)
        #expect(MessageNotification.peer(fromUserInfo: ["peer": "0102"]) == nil)
        #expect(MessageNotification.peer(fromUserInfo: ["peer": 42]) == nil)
    }
}

@MainActor
@Suite("Notification previews")
struct NotificationPreviewTests {
    /// Empty user defaults of their own.
    private func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "notification-previews.\(UUID().uuidString)"))
    }

    @Test("Name and message is the default; the labels follow the board")
    func defaults() throws {
        #expect(NotificationPreview.default == .nameAndMessage)
        #expect(NotificationPreview.allCases.map(\.title) == ["Name and message", "Name only", "No preview"])
        #expect(NotificationPreviewSettings(defaults: try makeDefaults()).preview == .nameAndMessage)
        let damaged = try makeDefaults()
        damaged.set("everything", forKey: NotificationPreviewSettings.defaultsKey)
        #expect(NotificationPreviewSettings(defaults: damaged).preview == .nameAndMessage)
    }

    @Test("Strictness orders the choices")
    func strictness() {
        #expect(NotificationPreview.nameOnly.isStricter(than: .nameAndMessage))
        #expect(NotificationPreview.hidden.isStricter(than: .nameOnly))
        #expect(!NotificationPreview.nameAndMessage.isStricter(than: .hidden))
        #expect(!NotificationPreview.nameOnly.isStricter(than: .nameOnly))
    }

    @Test("A choice is saved at once and only a stricter one clears earlier alerts")
    func selection() throws {
        let defaults = try makeDefaults()
        let settings = NotificationPreviewSettings(defaults: defaults)
        var cleared: [NotificationPreview] = []
        settings.onStricter = { cleared.append($0) }
        #expect(settings.select(.nameOnly))
        #expect(NotificationPreviewSettings(defaults: defaults).preview == .nameOnly)
        #expect(NotificationPreviewSettings.stored(in: defaults) == .nameOnly)
        #expect(!settings.select(.nameOnly))
        #expect(settings.select(.hidden))
        #expect(!settings.select(.nameAndMessage))
        #expect(cleared == [.nameOnly, .hidden])
        #expect(settings.preview == .nameAndMessage)
    }
}

@MainActor
@Suite("Model in the background")
struct BackgroundModelTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let alice = Fixture.destination(1)

    /// A model over a fresh store with complete settings, Alice's announce, and a recording
    /// mock engine.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: MockMessengerEngine
        let model: MessengerModel
        let notifier = RecordingNotifier()

        /// Creates the harness.
        @MainActor
        init() throws {
            directory = try TemporaryDirectory()
            store = try MessengerStore(directory: directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            store.recordAnnouncement(Fixture.announce(BackgroundModelTests.alice, name: "Alice", heardAt: BackgroundModelTests.now))
            engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
            model = MessengerModel(engine: engine, store: store, now: { BackgroundModelTests.now })
        }

        /// The number of `start` calls the engine received.
        var startCount: Int {
            engine.calls.filter {
                if case .start = $0 { return true }
                return false
            }.count
        }
    }

    /// Counts calls from a closure.
    final class Counter {
        var value = 0
    }

    @Test("A message received in the background is notified with the sender's name and the badge")
    func notifiesInBackground() async throws {
        let harness = try Harness()
        harness.model.enableNotifications(harness.notifier)
        #expect(harness.notifier.badges == [0])
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice, text: "Hi there")))
        await expectEventually { harness.notifier.delivered.count == 1 }
        let notification = try #require(harness.notifier.delivered.first)
        #expect(notification.title == "Alice")
        #expect(notification.body == "Hi there")
        #expect(notification.badge == 1)
        #expect(notification.peer == Self.alice)
        #expect(harness.notifier.badges.last == 1)

        harness.model.handle(.received(Fixture.inbound(Fixture.hash(2), from: Self.alice, text: "Still there?")))
        await expectEventually { harness.notifier.delivered.count == 2 }
        #expect(harness.notifier.delivered.last?.body == "Still there?")
        #expect(harness.notifier.delivered.last?.identifier == notification.identifier)
        #expect(harness.notifier.badges.last == 2)
    }

    @Test("The server's alert goes when MagHop's relay has no more messages, not before, and only with the feature", arguments: [true, false])
    func removesServerAlert(hasFeature: Bool) throws {
        let harness = try Harness()
        let model = harness.model
        model.enableNotifications(harness.notifier)
        if hasFeature {
            model.enableInstantNotifications(InstantNotifications(
                service: DemoInstantNotificationService(), storage: InstantNotificationStorage(directory: harness.directory.url),
                permission: NotificationPermissionAccess(current: { .denied }, ask: {})
            ))
        }
        // A message that came directly says nothing about those that wait on the relay.
        model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice)))
        model.handle(.inboxSync(.checking))
        model.handle(.relayActivity(RelayActivity(node: MagHopInbox.destination, kind: .checkFailed, at: Self.now)))
        // Nor does another relay: the server only sees its own.
        model.handle(.relayActivity(RelayActivity(node: Fixture.destination(7), kind: .checkSucceeded, at: Self.now)))
        #expect(harness.notifier.removedServerAlerts == 0)
        model.handle(.relayActivity(RelayActivity(node: MagHopInbox.destination, kind: .checkSucceeded, at: Self.now)))
        #expect(harness.notifier.removedServerAlerts == (hasFeature ? 1 : 0))
        #expect(harness.notifier.removedAll == 0)
    }

    @Test("The sender name comes from the app when it provides one")
    func customSenderName() async throws {
        let harness = try Harness()
        harness.model.enableNotifications(harness.notifier, senderName: { _ in "Alice (contact)" })
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice)))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.notifier.delivered.first?.title == "Alice (contact)")
    }

    @Test("Alerts follow the preview choice read when each one is delivered")
    func followsPreviewChoice() async throws {
        let harness = try Harness()
        var preview = NotificationPreview.nameOnly
        harness.model.enableNotifications(harness.notifier, senderName: { _ in "Alice" }, preview: { preview })
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice, text: "Meet at the gate")))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.notifier.delivered.last?.title == "Alice")
        #expect(harness.notifier.delivered.last?.body == "New message")
        preview = .hidden
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(2), from: Self.alice, text: "Still there?")))
        await expectEventually { harness.notifier.delivered.count == 2 }
        #expect(harness.notifier.delivered.last?.title == "")
        #expect(harness.notifier.delivered.last?.body == "New message")
        #expect(harness.notifier.delivered.last?.peer == Self.alice)
    }

    @Test("Name only uses the app's name for a sender without a name")
    func nameOnlyWithoutName() async throws {
        let harness = try Harness()
        harness.model.enableNotifications(harness.notifier, senderName: { _ in nil }, preview: { .nameOnly })
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Fixture.destination(7), text: "Hi")))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.notifier.delivered.first?.displayTitle == "MagHop")
    }

    @Test("No notification in the foreground, but the badge follows the unread count")
    func quietInForeground() async throws {
        let harness = try Harness()
        harness.model.isInForeground = true
        harness.model.enableNotifications(harness.notifier)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice)))
        await expectEventually { harness.notifier.badges.last == 1 }
        #expect(harness.notifier.delivered.isEmpty)
    }

    @Test("A message with an invalid signature is notified without its body")
    func invalidSignature() async throws {
        let harness = try Harness()
        harness.model.enableNotifications(harness.notifier)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice, text: "Secret", signature: .invalid)))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.notifier.delivered.first?.body == MessageNotification.unverifiedBody)
    }

    @Test("Reading a conversation removes its notification and lowers the badge")
    func readingRemovesNotification() async throws {
        let harness = try Harness()
        harness.model.enableNotifications(harness.notifier)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice)))
        await expectEventually { harness.notifier.delivered.count == 1 }
        harness.model.openConversation(with: Self.alice)
        await expectEventually { harness.notifier.removed == [Self.alice] }
        #expect(harness.notifier.badges.last == 0)
    }

    @Test("Sending a message is reported once, for the permission prompt")
    func reportsSentMessage() async throws {
        let harness = try Harness()
        let counter = Counter()
        harness.model.enableNotifications(harness.notifier, onMessageSent: { counter.value += 1 })
        await harness.model.send("Hello", to: Self.alice)
        await expectEventually { counter.value == 1 }
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice)))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(counter.value == 1)
    }

    @Test("The open conversation does not swallow messages that arrive in the background")
    func openConversationInBackground() async throws {
        let harness = try Harness()
        harness.model.isInForeground = true
        harness.model.enableNotifications(harness.notifier)
        harness.model.openConversation(with: Self.alice)
        harness.model.appDidEnterBackground()
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Self.alice)))
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.model.peer(Self.alice).unreadCount == 1)

        await harness.model.appDidBecomeActive()
        #expect(harness.model.activeConversation == Self.alice)
        #expect(harness.model.peer(Self.alice).unreadCount == 0)
    }

    @Test("Outgoing work counts only while connected and recently attempted")
    func outboundInFlight() async throws {
        let harness = try Harness()
        let model = harness.model
        await model.send("Hello", to: Self.alice)
        #expect(!model.hasOutboundWorkInFlight(at: Self.now))
        model.handle(.connection(.connected))
        #expect(model.hasOutboundWorkInFlight(at: Self.now))

        let id = try #require(model.messages(with: Self.alice).last?.id)
        model.handle(.outbound(id: id, status: .retrying(.unreachable)))
        #expect(!model.hasOutboundWorkInFlight(at: Self.now))
        model.handle(.outbound(id: id, status: .waitingForPath))
        #expect(model.hasOutboundWorkInFlight(at: Self.now))
        #expect(!model.hasOutboundWorkInFlight(at: Self.now.addingTimeInterval(600)))
        model.handle(.outbound(id: id, status: .storedForDelivery(at: Self.now, node: Fixture.destination(7))))
        #expect(!model.hasOutboundWorkInFlight(at: Self.now))
    }

    @Test("A suspended engine is started again only when the app becomes active")
    func suspendAndResume() async throws {
        let harness = try Harness()
        let model = harness.model
        await model.launch()
        #expect(harness.startCount == 1)
        model.handle(.connection(.connected))

        await model.suspendEngineForBackground()
        #expect(harness.engine.calls.last == .stop)
        #expect(!model.isEngineRunning)
        #expect(model.isEngineSuspendedForBackground)
        #expect(model.connection == .disconnected)

        await model.sceneDidBecomeActive()
        #expect(harness.startCount == 1)

        await model.appDidBecomeActive()
        #expect(harness.startCount == 2)
        #expect(model.isEngineRunning)
        #expect(!model.isEngineSuspendedForBackground)
        #expect(model.connection == .connecting)
        // A late scene activation does not start it a second time.
        await model.sceneDidBecomeActive()
        #expect(harness.startCount == 2)
    }

    @Test("A check cut short by the suspension is not shown as a failure")
    func suspensionHidesInterruptedCheck() async throws {
        let harness = try Harness()
        let model = harness.model
        await model.launch()
        model.handle(.connection(.connected))
        model.handle(.inboxSync(.checking))
        await model.suspendEngineForBackground()
        #expect(model.inboxSync == .idle)
    }

    @Test("Background work without complete settings does not start the engine")
    func noStartWithoutSettings() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        let engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99))
        let model = MessengerModel(engine: engine, store: store)
        #expect(!model.canRunInBackground)
        await model.startEngineForBackgroundWork(restart: true)
        #expect(engine.calls.isEmpty)
    }

    @Test("A notification tap asks the screens to open its chat")
    func requestedConversation() throws {
        let harness = try Harness()
        harness.model.requestConversation(Data([1, 2, 3]))
        #expect(harness.model.requestedConversation == nil)
        harness.model.requestConversation(Self.alice)
        #expect(harness.model.requestedConversation == Self.alice)
        harness.model.clearRequestedConversation()
        #expect(harness.model.requestedConversation == nil)
    }

    @Test("A refresh over the model downloads, notifies, saves, and stops the engine")
    func refreshEndToEnd() async throws {
        let harness = try Harness()
        let model = harness.model
        model.enableNotifications(harness.notifier)
        let clock = VirtualClock()
        let message = InboundMessage(
            messageHash: Fixture.hash(9),
            source: Self.alice,
            sentAt: Self.now.addingTimeInterval(-3600),
            receivedAt: Self.now,
            title: "",
            content: "Left this on the relay",
            signature: .valid,
            route: .propagated
        )
        clock.at(0.5) { model.handle(.connection(.connected)) }
        clock.at(1) { model.handle(.inboxSync(.checking)) }
        clock.at(1.5) { model.handle(.received(message)) }
        // The engine names the relay it checked: the preferred MagHop inbox, so no other check is awaited.
        clock.at(2) {
            model.handle(.relayActivity(RelayActivity(node: MagHopInbox.destination, kind: .checkSucceeded, at: clock.now())))
            model.handle(.inboxSync(.finished(at: BackgroundModelTests.now, downloaded: 1)))
        }

        let outcome = await BackgroundRefresh(host: model, clock: clock).run()
        guard case .completed(let report) = outcome else {
            Issue.record("The refresh did not run")
            return
        }
        #expect(outcome.success)
        #expect(report.inbox == .finished(newMessages: 1))
        #expect(report.duration == 2.5)
        #expect(harness.startCount == 1)
        #expect(harness.engine.calls.last == .stop)
        #expect(model.isEngineSuspendedForBackground)
        await expectEventually { harness.notifier.delivered.count == 1 }
        #expect(harness.notifier.delivered.first?.body == "Left this on the relay")

        // The message was saved: a new store over the same directory has it.
        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.messages(with: Self.alice).map(\.text) == ["Left this on the relay"])
    }
}
