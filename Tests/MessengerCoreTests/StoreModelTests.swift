// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@MainActor
@Suite("Store-backed app model")
struct StoreModelTests {
    /// A model over a fresh store and a recording mock engine.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: MockMessengerEngine
        let model: MessengerModel

        /// The server a harness with a display name connects to: a documentation address.
        static let endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)

        /// Creates the harness; `displayName` completes the settings, with `endpoint` as the
        /// server, when given.
        @MainActor
        init(displayName: String? = "Tester", directory: TemporaryDirectory? = nil) throws {
            self.directory = try directory ?? TemporaryDirectory()
            store = try MessengerStore(directory: self.directory.url)
            if let displayName {
                var settings = store.settings
                settings.displayName = displayName
                settings.endpoint = Self.endpoint
                store.updateSettings(settings)
            }
            engine = MockMessengerEngine(ownDestination: Fixture.destination(0x99), maximumContentLength: 20)
            model = MessengerModel(
                engine: engine,
                store: store,
                now: { Date(timeIntervalSince1970: 1_800_000_000) }
            )
        }

        /// The `start` calls the engine received.
        var starts: [MockMessengerEngine.Call] {
            engine.calls.filter {
                if case .start = $0 { return true }
                return false
            }
        }
    }

    @Test("Launch starts the engine with the saved settings and known peers")
    func launchStartsEngine() async throws {
        let harness = try Harness()
        // Heard by the model's clock: a stranger heard over a day earlier is forgotten at launch.
        harness.store.recordAnnouncement(Fixture.announce(Fixture.destination(1), name: "A", heardAt: Date(timeIntervalSince1970: 1_800_000_000)))
        await harness.model.launch()
        #expect(harness.engine.calls == [
            .setBlockedDestinations([]),
            .setProfilePhotoMarker(harness.store.profilesAvailableSince),
            .setPersonalStatusMarker(harness.store.statusesAvailableSince),
            .start(endpoint: Harness.endpoint, displayName: "Tester", knownPeerCount: 1),
        ])
        await harness.model.launch()
        #expect(harness.engine.calls.count == 4)
    }

    @Test("Launch waits for the display name, then the setup starts the engine")
    func setupStartsEngine() async throws {
        let harness = try Harness(displayName: nil)
        #expect(harness.model.needsSetup)
        await harness.model.launch()
        #expect(harness.engine.calls.isEmpty)

        var form = SettingsForm(settings: harness.model.settings)
        #expect(form.host.isEmpty, "there is no built-in server")
        #expect(await harness.model.apply(form) == false)
        form.displayName = "New user"
        #expect(await harness.model.apply(form) == false, "a server is still needed")
        form.host = "192.0.2.10"
        #expect(await harness.model.apply(form))
        #expect(!harness.model.needsSetup)
        #expect(harness.starts.count == 1)
    }

    @Test("A new endpoint updates the engine, a new name is announced in place, no change does nothing")
    func settingsChangeRestarts() async throws {
        let harness = try Harness()
        await harness.model.launch()
        #expect(harness.starts.count == 1)

        var form = SettingsForm(settings: harness.model.settings)
        #expect(await harness.model.apply(form))
        #expect(harness.starts.count == 1)

        form.nodeName = "Another label"
        #expect(await harness.model.apply(form))
        #expect(harness.starts.count == 1)

        form.host = "10.0.0.7"
        form.port = "4965"
        #expect(await harness.model.apply(form))
        // A new address updates the running engine in place.
        #expect(harness.starts.count == 1)
        #expect(harness.engine.calls.last == .updateServers([
            ServerEndpoint(id: harness.model.settings.servers.primary.id, endpoint: NodeEndpoint(host: "10.0.0.7", port: 4965))
        ]))

        form.displayName = "Renamed"
        #expect(await harness.model.apply(form))
        #expect(harness.starts.count == 1)
        #expect(Array(harness.engine.calls.suffix(2)) == [.setDisplayName("Renamed"), .announce])

        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.settings.displayName == "Renamed")
        #expect(reloaded.settings.nodeName == "Another label")
    }

    @Test("Disconnect stops the engine and is remembered; connect starts it again")
    func disconnectAndConnect() async throws {
        let harness = try Harness()
        await harness.model.launch()
        await harness.model.disconnect()
        #expect(harness.engine.calls.last == .stop)
        #expect(!harness.model.isEngineRunning)
        #expect(try MessengerStore(directory: harness.directory.url).settings.connectionEnabled == false)

        var form = SettingsForm(settings: harness.model.settings)
        form.host = "10.0.0.8"
        #expect(await harness.model.apply(form))
        #expect(harness.starts.count == 1)

        await harness.model.connect()
        #expect(harness.starts.count == 2)
        #expect(harness.model.settings.connectionEnabled)
    }

    @Test("Returning to the foreground restarts a dropped connection only")
    func foregroundReconnects() async throws {
        let harness = try Harness()
        await harness.model.launch()
        harness.model.handle(.connection(.connected))
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 1)

        harness.model.handle(.connection(.waitingToReconnect(retryAt: Date(), reason: "Reset")))
        await harness.model.sceneDidBecomeActive()
        #expect(harness.starts.count == 2)
    }

    @Test("Sending stores the message and hands it to the engine; status events update it")
    func sendAndStatus() async throws {
        let harness = try Harness()
        let bob = Fixture.destination(0xB0)
        await harness.model.launch()
        #expect(await harness.model.send("   ", to: bob) == false)
        #expect(await harness.model.send(String(repeating: "x", count: 21), to: bob) == false)
        #expect(await harness.model.send("  Hi Bob  ", to: bob))

        guard case .send(let id, let to, let content)? = harness.engine.calls.last else {
            Issue.record("no send call")
            return
        }
        #expect(to == bob)
        // The text is sent exactly as written: the composer counts every byte of it.
        #expect(content == "  Hi Bob  ")
        #expect(harness.model.messages(with: bob).map(\.delivery) == [.queued])

        let at = Date(timeIntervalSince1970: 1_800_000_010)
        harness.model.handle(.outbound(id: id, status: .sent(at: at)))
        harness.model.handle(.outbound(id: id, status: .delivered(at: at)))
        #expect(harness.model.messages(with: bob).map(\.delivery) == [.delivered(at: at)])
        #expect(harness.model.peers.first?.destination == bob)

        let reloaded = try MessengerStore(directory: harness.directory.url)
        #expect(reloaded.messages(with: bob).first?.delivery == .delivered(at: at))
    }

    @Test("A late close of an earlier copy of the open conversation keeps it read")
    func overlappingConversationViews() async throws {
        let harness = try Harness()
        let alice = Fixture.destination(0xA1)
        await harness.model.launch()
        // The second view appears before the first one disappears.
        harness.model.openConversation(with: alice)
        harness.model.openConversation(with: alice)
        harness.model.closeConversation(with: alice)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 0)

        harness.model.closeConversation(with: alice)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(2), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 1)
    }

    @Test("Messages arriving while the open conversation is out of sight stay unread until it shows again")
    func hiddenConversation() async throws {
        let harness = try Harness()
        let alice = Fixture.destination(0xA1)
        await harness.model.launch()
        harness.model.openConversation(with: alice)
        harness.model.hideConversationOnScreen()
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 1)
        #expect(!harness.model.isInForeground)

        harness.model.showConversationOnScreenAgain()
        #expect(harness.model.peer(alice).unreadCount == 0)
        #expect(harness.model.isInForeground)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(2), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 0)
    }

    @Test("Messages count as unread unless their conversation is open")
    func unreadCounts() async throws {
        let harness = try Harness()
        let alice = Fixture.destination(0xA1)
        await harness.model.launch()
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: alice)))
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 1)
        #expect(harness.model.totalUnreadCount == 1)

        harness.model.openConversation(with: alice)
        #expect(harness.model.peer(alice).unreadCount == 0)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(2), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 0)
        #expect(harness.model.messages(with: alice).count == 2)

        harness.model.closeConversation(with: alice)
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(3), from: alice)))
        #expect(harness.model.peer(alice).unreadCount == 1)
    }

    @Test("Signature updates reach the conversation")
    func signatureUpdated() async throws {
        let harness = try Harness()
        let alice = Fixture.destination(0xA1)
        await harness.model.launch()
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(4), from: alice, signature: .unknownSender)))
        harness.model.handle(.signatureUpdated(messageHash: Fixture.hash(4), signature: .invalid))
        #expect(harness.model.messages(with: alice).first?.signature == .invalid)
    }

    @Test("Peers are listed with conversations first")
    func modelPeerOrdering() async throws {
        let harness = try Harness()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        await harness.model.launch()
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(1), name: "Old", heardAt: base)))
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(2), name: "Recent", heardAt: base.addingTimeInterval(60))))
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: Fixture.destination(1))))
        #expect(harness.model.peers.map { $0.destination[0] } == [1, 2])
    }

    @Test("The last announce is the newest one heard")
    func lastAnnounce() async throws {
        let harness = try Harness()
        let now = Date(timeIntervalSince1970: 1_800_010_000)
        await harness.model.launch()
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(1), name: "Old", heardAt: now.addingTimeInterval(-3600))))
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(2), name: "New", heardAt: now.addingTimeInterval(-12))))
        harness.model.handle(.peer(Fixture.announce(Fixture.destination(3), name: "Mid", heardAt: now.addingTimeInterval(-600))))
        #expect(harness.model.lastAnnounceAt == now.addingTimeInterval(-12))
    }

    @Test("The chat list holds conversations only, newest first, with search and unread filter")
    func chatList() async throws {
        let harness = try Harness()
        // Earlier than the harness clock, so that the message sent at the end is the newest.
        let base = Date(timeIntervalSince1970: 1_799_000_000)
        let alice = Fixture.destination(0xA1)
        let bob = Fixture.destination(0xB0)
        let carol = Fixture.destination(0xC0)
        await harness.model.launch()
        harness.model.handle(.peer(Fixture.announce(alice, name: "Alice", heardAt: base)))
        harness.model.handle(.peer(Fixture.announce(bob, name: "Bob", heardAt: base)))
        harness.model.handle(.peer(Fixture.announce(carol, name: "Carol", heardAt: base)))
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(1), from: alice, text: "Meet at the gate", at: base.addingTimeInterval(10))))
        harness.model.handle(.received(Fixture.inbound(Fixture.hash(2), from: bob, text: "Hello", at: base.addingTimeInterval(20))))

        #expect(harness.model.chats().map(\.peer.destination) == [bob, alice])
        #expect(harness.model.unreadChatCount == 2)
        #expect(harness.model.chats(matching: "GATE").map(\.peer.destination) == [alice])
        #expect(harness.model.chats(matching: "bob").map(\.peer.destination) == [bob])

        harness.model.openConversation(with: bob)
        harness.model.closeConversation(with: bob)
        #expect(harness.model.chats(unreadOnly: true).map(\.peer.destination) == [alice])

        #expect(await harness.model.send("On my way", to: alice))
        let first = try #require(harness.model.chats().first)
        #expect(first.peer.destination == alice)
        #expect(first.preview == "You: On my way")
    }

    @Test("Drafts are kept per conversation")
    func drafts() throws {
        let harness = try Harness()
        harness.model.setDraft("Half a thought", for: Fixture.destination(1))
        #expect(harness.model.draft(for: Fixture.destination(1)) == "Half a thought")
        #expect(harness.model.draft(for: Fixture.destination(2)).isEmpty)
        harness.model.setDraft("", for: Fixture.destination(1))
        #expect(harness.model.draft(for: Fixture.destination(1)).isEmpty)
    }

    @Test("Events from the engine stream are applied")
    func eventStream() async throws {
        let harness = try Harness()
        await harness.model.launch()
        harness.engine.emit(.connection(.connected))
        for _ in 0..<200 where harness.model.connection != .connected {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(harness.model.connection == .connected)
    }

    @Test("After a relaunch, pending messages go to the engine again with their deadline; expired ones fail")
    func pendingMessagesResume() async throws {
        let directory = try TemporaryDirectory()
        let bob = Fixture.destination(0xB0)
        let launch = Date(timeIntervalSince1970: 1_800_000_000)
        let first = try MessengerStore(directory: directory.url)
        let pending = UUID()
        let expired = UUID()
        first.addOutbound(id: pending, to: bob, text: "Still trying", at: launch.addingTimeInterval(-3600))
        first.updateOutbound(id: pending, status: .waitingForPath)
        first.addOutbound(id: expired, to: bob, text: "Too late", at: launch.addingTimeInterval(-30 * 3600))
        first.updateOutbound(id: expired, status: .waitingForPath)
        try first.flush()

        let harness = try Harness(directory: directory)
        await harness.model.launch()
        let messages = harness.model.messages(with: bob)
        #expect(messages.first { $0.id == expired }?.delivery == .failed(reason: "No path to the recipient after 24 hours"))
        // The pending message keeps its state; the mock engine then reports `.queued` for every
        // message it is given, which a loaded machine may apply before this check.
        let resumed = try #require(messages.first { $0.id == pending })
        #expect(resumed.delivery == .waitingForPath || resumed.delivery == .queued)
        #expect(harness.engine.calls.contains(.send(id: pending, to: bob, content: "Still trying")))
        #expect(!harness.engine.calls.contains(.send(id: expired, to: bob, content: "Too late")))
        let receipt = DeliveryReceipt(message: resumed, now: launch,
                                      calendar: Calendar(identifier: .gregorian), locale: Locale(identifier: "en_GB"))
        #expect(receipt.text == (resumed.delivery == .queued ? "Queued" : "Waiting for path"))
        #expect(receipt.deadlineText?.hasPrefix("Trying until ") == true)
    }

    @Test("Stop sending and Try again go through the model and the engine")
    func stopAndRetry() async throws {
        let harness = try Harness()
        await harness.model.launch()
        let bob = Fixture.destination(0xB0)
        #expect(await harness.model.send("Wait", to: bob))
        let id = try #require(harness.model.messages(with: bob).first?.id)
        #expect(harness.model.actions(for: try #require(harness.model.messages(with: bob).first)) == [.copy, .stopSending, .info])
        #expect(await harness.model.stopSending(messageID: id))
        let stopped = try #require(harness.model.messages(with: bob).first)
        #expect(stopped.delivery == .stopped)
        #expect(DeliveryReceipt(stopped.delivery!).text == "Not delivered: Sending stopped.")
        #expect(harness.model.actions(for: stopped) == [.copy, .tryAgain, .info, .deleteMessage])
        #expect(harness.engine.calls.contains(.stopSending(id)))
        // A late report of the engine does not undo the stop.
        harness.model.handle(.outbound(id: id, status: .waitingForPath))
        #expect(harness.model.messages(with: bob).first?.delivery == .stopped)

        #expect(await harness.model.retry(messageID: id))
        let retried = try #require(harness.model.messages(with: bob).first)
        #expect(retried.delivery == .queued)
        #expect(retried.retryStartedAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(harness.engine.calls.filter { $0 == .send(id: id, to: bob, content: "Wait") }.count == 2)
    }

    @Test("An engine without in-place name updates is restarted on a name change")
    func nameChangeRestartsPlainEngine() async throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
        store.updateSettings(settings)
        let engine = RestartOnlyEngine()
        let model = MessengerModel(engine: engine, store: store)
        await model.launch()
        var form = SettingsForm(settings: model.settings)
        form.displayName = "Renamed"
        #expect(await model.apply(form))
        #expect(engine.startedNames == ["Tester", "Renamed"])
    }
}

/// An engine that only supports the base contract, recording the names it was started with.
final class RestartOnlyEngine: MessengerEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []

    let ownDestination = Data(repeating: 0x42, count: 16)
    let maximumContentLength = 100

    /// The display names of every `start` call.
    var startedNames: [String] {
        lock.withLock { names }
    }

    /// Returns a stream that never yields.
    func events() -> AsyncStream<MessengerEvent> {
        AsyncStream { _ in }
    }

    /// Records the display name.
    func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {
        lock.withLock { names.append(displayName) }
    }

    /// Does nothing.
    func updateServers(_ servers: [ServerEndpoint]) async {}

    /// Does nothing.
    func stop() async {}

    /// Does nothing.
    func announce() async {}

    /// Does nothing.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {}

    /// Does nothing.
    func stopSending(id: UUID) async {}

    /// Does nothing.
    func checkForMessages() async {}
}
