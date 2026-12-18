// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// A temporary directory removed when the value is released.
final class TemporaryDirectory {
    /// The directory.
    let url: URL

    /// Creates an empty directory under the system temporary directory.
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MessengerStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Builders for test values.
enum Fixture {
    /// A 16-byte destination filled with `byte`.
    static func destination(_ byte: UInt8) -> Data {
        Data(repeating: byte, count: 16)
    }

    /// A 32-byte message hash filled with `byte`.
    static func hash(_ byte: UInt8) -> Data {
        Data(repeating: byte, count: 32)
    }

    /// An announce of `destination` heard at `heardAt`.
    static func announce(_ destination: Data, name: String?, heardAt: Date, hops: Int = 1) -> PeerAnnouncement {
        PeerAnnouncement(
            destination: destination,
            displayName: name,
            identityHash: Data(repeating: 0xEE, count: 16),
            heardAt: heardAt,
            hops: hops,
            rawPacket: Data("announce".utf8) + destination
        )
    }

    /// A message received from `source`.
    static func inbound(
        _ hash: Data,
        from source: Data,
        text: String = "Hello",
        at date: Date = Date(timeIntervalSince1970: 1_800_000_000),
        signature: MessageSignature = .valid
    ) -> InboundMessage {
        InboundMessage(
            messageHash: hash,
            source: source,
            sentAt: date.addingTimeInterval(-5),
            receivedAt: date,
            title: "",
            content: text,
            signature: signature
        )
    }
}

@Suite("Store")
struct StoreTests {
    @Test("Settings start with the defaults and survive a reload")
    func settingsRoundTrip() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        #expect(store.settings.endpoint == NodeEndpoint(host: "", port: 4242), "no built-in server")
        #expect(store.settings.nodeName.isEmpty)
        #expect(store.settings.displayName.isEmpty)
        #expect(!store.settings.isComplete)

        var settings = store.settings
        settings.displayName = "Tester"
        settings.endpoint = NodeEndpoint(host: "10.0.0.2", port: 4965)
        store.updateSettings(settings)
        try store.flush()

        let reloaded = try MessengerStore(directory: directory.url)
        #expect(reloaded.settings == settings)
        #expect(reloaded.settings.isComplete)
    }

    @Test("Peers and messages survive a reload")
    func roundTrip() throws {
        let directory = try TemporaryDirectory()
        let alice = Fixture.destination(0xA1)
        let heard = Date(timeIntervalSince1970: 1_800_000_000)
        let store = try MessengerStore(directory: directory.url)
        store.recordAnnouncement(Fixture.announce(alice, name: "Alice", heardAt: heard, hops: 2))
        store.addInbound(Fixture.inbound(Fixture.hash(1), from: alice, text: "Hi", at: heard.addingTimeInterval(10)))
        let id = UUID()
        store.addOutbound(id: id, to: alice, text: "Hello back", at: heard.addingTimeInterval(20))
        try store.flush()
        #expect(!store.hasUnsavedChanges)

        let reloaded = try MessengerStore(directory: directory.url)
        let peer = try #require(reloaded.peer(alice))
        #expect(peer.displayName == "Alice")
        #expect(peer.hops == 2)
        #expect(peer.lastHeard == heard)
        #expect(peer.announcePacket == Data("announce".utf8) + alice)
        #expect(peer.hasConversation)
        #expect(peer.lastMessageAt == heard.addingTimeInterval(20))
        #expect(peer.unreadCount == 1)
        #expect(reloaded.knownAnnouncePackets == [Data("announce".utf8) + alice])

        let messages = reloaded.messages(with: alice)
        #expect(messages.map(\.text) == ["Hi", "Hello back"])
        #expect(messages[0].direction == .inbound)
        #expect(messages[0].signature == .valid)
        #expect(messages[0].senderDate == heard.addingTimeInterval(5))
        #expect(messages[1].id == id)
        #expect(messages[1].delivery == .queued)
    }

    @Test("A received message is stored once, also after a reload")
    func inboundDeduplication() throws {
        let directory = try TemporaryDirectory()
        let alice = Fixture.destination(0xA1)
        let message = Fixture.inbound(Fixture.hash(7), from: alice)
        let store = try MessengerStore(directory: directory.url)
        #expect(store.addInbound(message) != nil)
        #expect(store.addInbound(message) == nil)
        try store.flush()

        let reloaded = try MessengerStore(directory: directory.url)
        #expect(reloaded.hasReceived(messageHash: Fixture.hash(7)))
        #expect(reloaded.addInbound(message) == nil)
        #expect(reloaded.messages(with: alice).count == 1)
        #expect(reloaded.peer(alice)?.unreadCount == 1)
    }

    @Test("Duplicates stay dropped after the message left the bounded conversation")
    func deduplicationOutlivesTrimming() throws {
        let directory = try TemporaryDirectory()
        let alice = Fixture.destination(0xA1)
        let limits = StoreLimits(messagesPerConversation: 2, peers: 10, seenMessageHashes: 100)
        let store = try MessengerStore(directory: directory.url, limits: limits)
        for byte in UInt8(1)...3 {
            store.addInbound(Fixture.inbound(Fixture.hash(byte), from: alice, text: "m\(byte)"))
        }
        #expect(store.messages(with: alice).map(\.text) == ["m2", "m3"])
        try store.flush()

        let reloaded = try MessengerStore(directory: directory.url, limits: limits)
        #expect(reloaded.addInbound(Fixture.inbound(Fixture.hash(1), from: alice, text: "m1")) == nil)
        #expect(reloaded.messages(with: alice).map(\.text) == ["m2", "m3"])
    }

    @Test("Malformed inbound messages are ignored")
    func malformedInbound() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url)
        #expect(store.addInbound(Fixture.inbound(Fixture.hash(1), from: Data([1, 2, 3]))) == nil)
        #expect(store.addInbound(Fixture.inbound(Data(), from: Fixture.destination(1))) == nil)
        #expect(store.peers.isEmpty)
    }

    @Test("Outbound status moves forward and never leaves delivered")
    func outboundTransitions() throws {
        let directory = try TemporaryDirectory()
        let bob = Fixture.destination(0xB0)
        let store = try MessengerStore(directory: directory.url)
        let id = UUID()
        let sentAt = Date(timeIntervalSince1970: 1_800_000_100)
        let deliveredAt = Date(timeIntervalSince1970: 1_800_000_105)
        store.addOutbound(id: id, to: bob, text: "Ping", at: sentAt)

        #expect(store.updateOutbound(id: id, status: .queued) == nil)
        #expect(store.updateOutbound(id: id, status: .waitingForPath)?.delivery == .waitingForPath)
        #expect(store.updateOutbound(id: id, status: .sent(at: sentAt))?.delivery == .sent(at: sentAt))
        #expect(store.updateOutbound(id: id, status: .delivered(at: deliveredAt))?.delivery == .delivered(at: deliveredAt))
        #expect(store.updateOutbound(id: id, status: .failed(reason: "Timeout")) == nil)
        #expect(store.updateOutbound(id: id, status: .sent(at: sentAt)) == nil)
        #expect(store.updateOutbound(id: UUID(), status: .queued) == nil)
        try store.flush()

        let reloaded = try MessengerStore(directory: directory.url)
        #expect(reloaded.messages(with: bob).first?.delivery == .delivered(at: deliveredAt))
    }

    @Test("A failed message only moves to delivered")
    func failedThenDelivered() throws {
        let directory = try TemporaryDirectory()
        let bob = Fixture.destination(0xB0)
        let store = try MessengerStore(directory: directory.url)
        let id = UUID()
        store.addOutbound(id: id, to: bob, text: "Ping", at: Date())
        #expect(store.updateOutbound(id: id, status: .failed(reason: "No path"))?.delivery == .failed(reason: "No path"))
        #expect(store.updateOutbound(id: id, status: .sent(at: Date())) == nil)
        let late = Date(timeIntervalSince1970: 1_800_000_200)
        #expect(store.updateOutbound(id: id, status: .delivered(at: late))?.delivery == .delivered(at: late))
    }

    @Test("Pending messages of an earlier launch resume inside their 24-hour window; expired ones fail with their reason")
    func pendingOutboundResumes() throws {
        let directory = try TemporaryDirectory()
        let bob = Fixture.destination(0xB0)
        let store = try MessengerStore(directory: directory.url)
        let launch = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = UUID()
        let sent = UUID()
        let lost = UUID()
        let refused = UUID()
        let delivered = UUID()
        store.addOutbound(id: lost, to: bob, text: "Lost", at: launch.addingTimeInterval(-25 * 3600))
        store.updateOutbound(id: lost, status: .waitingForPath)
        store.addOutbound(id: refused, to: bob, text: "Refused", at: launch.addingTimeInterval(-25 * 3600 + 60))
        store.updateOutbound(id: refused, status: .retrying(.declined))
        store.addOutbound(id: delivered, to: bob, text: "Done", at: launch.addingTimeInterval(-25 * 3600 + 120))
        store.updateOutbound(id: delivered, status: .delivered(at: launch.addingTimeInterval(-24 * 3600)))
        store.addOutbound(id: sent, to: bob, text: "Sent", at: launch.addingTimeInterval(-3600))
        store.updateOutbound(id: sent, status: .sent(at: launch.addingTimeInterval(-3600)))
        store.addOutbound(id: fresh, to: bob, text: "Fresh", at: launch.addingTimeInterval(-60))
        try store.flush()

        let reloaded = try MessengerStore(directory: directory.url)
        let pending = reloaded.resumeOutbound(now: launch)
        #expect(pending.map(\.id) == [sent, fresh])
        #expect(pending.last?.retryDeadline == launch.addingTimeInterval(-60 + 24 * 3600))
        let states = Dictionary(uniqueKeysWithValues: reloaded.messages(with: bob).map { ($0.id, $0.delivery) })
        #expect(states[lost] == .failed(reason: "No path to the recipient after 24 hours"))
        #expect(states[refused] == .failed(reason: "No relay accepted the message within 24 hours"))
        #expect(states[delivered] == .delivered(at: launch.addingTimeInterval(-24 * 3600)))
        #expect(states[fresh] == .queued)
        #expect(states[sent] == .sent(at: launch.addingTimeInterval(-3600)))
    }

    @Test("Stop and Try again: a stopped message keeps late evidence, and a retry starts a new window")
    func stopAndRetry() throws {
        let directory = try TemporaryDirectory()
        let bob = Fixture.destination(0xB0)
        let store = try MessengerStore(directory: directory.url)
        let sentAt = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        store.addOutbound(id: id, to: bob, text: "Hold on", at: sentAt)
        store.updateOutbound(id: id, status: .waitingForPath)
        #expect(store.recordAttempt(id: id, at: sentAt.addingTimeInterval(30))?.lastAttemptAt == sentAt.addingTimeInterval(30))
        #expect(store.markStopped(id: id)?.delivery == .stopped)
        #expect(store.markStopped(id: id) == nil)
        // Nothing but positive evidence changes a stopped message.
        #expect(store.updateOutbound(id: id, status: .waitingForPath) == nil)
        #expect(store.recordAttempt(id: id, at: sentAt.addingTimeInterval(60)) == nil)

        let tap = sentAt.addingTimeInterval(7200)
        let retried = try #require(store.resetForRetry(id: id, now: tap))
        #expect(retried.delivery == .queued)
        #expect(retried.date == sentAt)
        #expect(retried.retryStartedAt == tap)
        #expect(retried.retryDeadline == tap.addingTimeInterval(24 * 3600))
        #expect(store.resetForRetry(id: id, now: tap) == nil)

        store.updateOutbound(id: id, status: .failed(reason: "No path to the recipient after 24 hours"))
        let node = Data(repeating: 0x0E, count: 16)
        #expect(store.updateOutbound(id: id, status: .storedForDelivery(at: tap, node: node))?.delivery == .storedForDelivery(at: tap))
    }

    @Test("A later signature verdict updates the stored message")
    func signatureUpdate() throws {
        let directory = try TemporaryDirectory()
        let carol = Fixture.destination(0xC0)
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Fixture.inbound(Fixture.hash(9), from: carol, signature: .unknownSender))
        #expect(store.messages(with: carol).first?.signature == .unknownSender)
        try store.flush()

        let reloaded = try MessengerStore(directory: directory.url)
        #expect(reloaded.updateSignature(messageHash: Fixture.hash(9), signature: .valid)?.signature == .valid)
        #expect(reloaded.updateSignature(messageHash: Fixture.hash(9), signature: .valid) == nil)
        #expect(reloaded.updateSignature(messageHash: Fixture.hash(8), signature: .valid) == nil)
        try reloaded.flush()

        let third = try MessengerStore(directory: directory.url)
        #expect(third.messages(with: carol).first?.signature == .valid)
    }

    @Test("An older announce does not replace a newer one")
    func olderAnnounceIgnored() throws {
        let directory = try TemporaryDirectory()
        let alice = Fixture.destination(0xA1)
        let store = try MessengerStore(directory: directory.url)
        let newer = Date(timeIntervalSince1970: 1_800_000_500)
        store.recordAnnouncement(Fixture.announce(alice, name: "Alice 2", heardAt: newer, hops: 1))
        store.recordAnnouncement(Fixture.announce(alice, name: "Alice 1", heardAt: newer.addingTimeInterval(-100), hops: 3))
        let peer = try #require(store.peer(alice))
        #expect(peer.displayName == "Alice 2")
        #expect(peer.hops == 1)
        #expect(peer.lastHeard == newer)
    }

    @Test("Peers beyond the limit are dropped, keeping conversations")
    func peerLimit() throws {
        let directory = try TemporaryDirectory()
        let store = try MessengerStore(directory: directory.url, limits: StoreLimits(peers: 2))
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        store.addInbound(Fixture.inbound(Fixture.hash(1), from: Fixture.destination(1)))
        store.recordAnnouncement(Fixture.announce(Fixture.destination(2), name: "Old", heardAt: base))
        store.recordAnnouncement(Fixture.announce(Fixture.destination(3), name: "New", heardAt: base.addingTimeInterval(60)))
        #expect(Set(store.peers.map(\.destination)) == [Fixture.destination(1), Fixture.destination(3)])
    }

    @Test("Peers are ordered by conversation, then by last heard")
    func peerOrdering() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let peers = [
            StoredPeer(destination: Fixture.destination(1), lastHeard: base.addingTimeInterval(500)),
            StoredPeer(destination: Fixture.destination(2), lastHeard: base, lastMessageAt: base.addingTimeInterval(10)),
            StoredPeer(destination: Fixture.destination(3), lastHeard: nil),
            StoredPeer(destination: Fixture.destination(4), lastHeard: base, lastMessageAt: base.addingTimeInterval(20)),
            StoredPeer(destination: Fixture.destination(5), lastHeard: base.addingTimeInterval(900)),
        ]
        let order = PeerOrdering.sorted(peers).map { $0.destination[0] }
        #expect(order == [4, 2, 5, 1, 3])
    }

    @Test("A corrupt file is moved aside and the store opens empty")
    func corruptFile() throws {
        let directory = try TemporaryDirectory()
        try Data("not json".utf8).write(to: directory.url.appendingPathComponent("peers.json"))
        let store = try MessengerStore(directory: directory.url)
        #expect(store.peers.isEmpty)
        #expect(FileManager.default.fileExists(atPath: directory.url.appendingPathComponent("peers.json.corrupt").path))
    }

    @Test("Mark read clears the unread count")
    func markRead() throws {
        let directory = try TemporaryDirectory()
        let alice = Fixture.destination(0xA1)
        let store = try MessengerStore(directory: directory.url)
        store.addInbound(Fixture.inbound(Fixture.hash(1), from: alice))
        store.addInbound(Fixture.inbound(Fixture.hash(2), from: alice), read: true)
        #expect(store.peer(alice)?.unreadCount == 1)
        store.markRead(alice)
        #expect(store.peer(alice)?.unreadCount == 0)
    }
}

@Suite("Store settings and identity")
struct StoreSettingsTests {
    @Test("The settings form validates every field")
    func formValidation() {
        var form = SettingsForm(settings: AppSettings())
        #expect(form.displayNameError != nil)
        #expect(!form.isValid)

        form.displayName = "  Tester  "
        #expect(!form.isValid, "no server yet")
        form.host = "192.0.2.10"
        #expect(form.isValid)
        #expect(form.settings(basedOn: AppSettings())?.displayName == "Tester")

        form.host = "my host"
        #expect(form.hostError != nil)
        form.host = " node.local "
        #expect(form.hostError == nil)
        #expect(form.settings(basedOn: AppSettings())?.endpoint.host == "node.local")

        for port in ["", "0", "65536", "12a", "-1"] {
            form.port = port
            #expect(form.portError != nil, "port \(port)")
        }
        form.port = "65535"
        #expect(form.portNumber == 65535)

        form.displayName = String(repeating: "é", count: 40)
        #expect(form.displayNameError != nil)
    }

    @Test("The draft counts the exact UTF-8 bytes of the text, whitespace included")
    func draftLimit() {
        #expect(!MessageDraft(text: "   \n", limit: 10).canSend)
        #expect(MessageDraft(text: " hi ", limit: 10).byteCount == 4)
        let accented = MessageDraft(text: "ééééé", limit: 10)
        #expect(accented.byteCount == 10)
        #expect(accented.canSend)
        #expect(MessageDraft(text: "éééééé", limit: 10).isTooLong)
    }

    @Test("The identity is created once and reloaded afterwards")
    func identityCreatedOnce() throws {
        let keychain = InMemoryKeychain()
        let store = IdentityStore(secrets: keychain)
        let first = try store.loadOrCreate()
        let second = try store.loadOrCreate()
        #expect(first.privateKey == second.privateKey)
        #expect(first.hash == second.hash)
        #expect(keychain.writeCount == 1)
        #expect(try keychain.readSecret(account: IdentityStore.defaultAccount) == first.privateKey)

        let other = try IdentityStore(secrets: keychain, account: "other").loadOrCreate()
        #expect(other.hash != first.hash)
    }

    @Test("A corrupt saved key is reported, never replaced")
    func corruptIdentity() throws {
        let keychain = InMemoryKeychain()
        try keychain.writeSecret(Data([1, 2, 3]), account: IdentityStore.defaultAccount)
        #expect(throws: IdentityStoreError.corruptKey) {
            try IdentityStore(secrets: keychain).loadOrCreate()
        }
        #expect(try keychain.readSecret(account: IdentityStore.defaultAccount) == Data([1, 2, 3]))
    }

    @Test("A server typed at setup is shown by its host")
    func typedServer() throws {
        var settings = AppSettings()
        settings.displayName = "Tester"
        var form = SettingsForm(settings: settings)
        #expect(!form.isEndpointValid)

        form.host = "10.1.1.1"
        form.updateNodeNameFromEndpoint()
        #expect(form.port == "4242")
        #expect(form.settings(basedOn: settings)?.nodeLabel == "10.1.1.1")
    }
}
