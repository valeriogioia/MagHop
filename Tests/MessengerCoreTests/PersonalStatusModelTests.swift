// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit
import Testing

/// An engine that records the personal status calls of the app model.
final class StatusRecordingEngine: MessengerEngine, PersonalStatusHandling, @unchecked Sendable {
    /// One call the model made.
    enum Call: Equatable {
        case start
        case send(to: Data, content: String)
        case stopSending(UUID)
        case marker(Date?)
        case announced(AnnouncedStatus)
        case status(id: UUID, to: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date)
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    let ownDestination = Data(repeating: 0x99, count: 16)
    let maximumContentLength = 1000

    /// Every call so far.
    var calls: [Call] {
        lock.withLock { recorded }
    }

    /// The status messages handed over so far.
    var statuses: [(id: UUID, to: Data, payload: StatusPayload)] {
        calls.compactMap {
            if case .status(let id, let to, let payload, _, _) = $0 { return (id, to, payload) }
            return nil
        }
    }

    /// The payloads handed over so far to `peer`.
    func payloads(to peer: Data) -> [StatusPayload] {
        statuses.filter { $0.to == peer }.map(\.payload)
    }

    /// The texts handed over so far to `peer`.
    func texts(to peer: Data) -> [String] {
        payloads(to: peer).compactMap { if case .status(_, let text, _) = $0 { return text } else { return nil } }
    }

    /// The removals handed over so far to `peer`.
    func removals(to peer: Data) -> [UInt64] {
        payloads(to: peer).compactMap { if case .removal(let revision) = $0 { return revision } else { return nil } }
    }

    /// Forgets the calls so far.
    func reset() {
        lock.withLock { recorded = [] }
    }

    /// Records a call.
    private func record(_ call: Call) {
        lock.withLock { recorded.append(call) }
    }

    /// Returns a stream that never yields: the tests hand events to the model directly.
    func events() -> AsyncStream<MessengerEvent> {
        AsyncStream { _ in }
    }

    /// Records the start.
    func start(servers: [ServerEndpoint], displayName: String, knownPeers: [Data]) async {
        record(.start)
    }

    /// Does nothing.
    func updateServers(_ servers: [ServerEndpoint]) async {}

    /// Does nothing.
    func stop() async {}

    /// Does nothing.
    func announce() async {}

    /// Records the message.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {
        record(.send(to: destination, content: content))
    }

    /// Records the stop.
    func stopSending(id: UUID) async {
        record(.stopSending(id))
    }

    /// Does nothing.
    func checkForMessages() async {}

    /// Records the marker date.
    func setPersonalStatusMarker(since: Date?) async {
        record(.marker(since))
    }

    /// Records what our announces say.
    func setAnnouncedStatus(_ status: AnnouncedStatus) async {
        record(.announced(status))
    }

    /// Records the message.
    func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) async {
        record(.status(id: id, to: destination, payload: payload, issuedAt: issuedAt, retryUntil: retryUntil))
    }
}

/// A clock the tests move forward.
final class StatusClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    /// Starts at `date`.
    init(_ date: Date) {
        current = date
    }

    /// The time now.
    var now: Date {
        lock.withLock { current }
    }

    /// Moves the clock forward.
    func advance(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

@MainActor
@Suite("Personal status in the app model")
struct PersonalStatusModelTests {
    nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)
    /// A saved contact whose MagHop reads statuses.
    nonisolated static let contact = Data(repeating: 0x11, count: 16)
    /// A peer that is not saved.
    nonisolated static let stranger = Data(repeating: 0x22, count: 16)

    /// A model over a fresh store, a recording engine, and saved contacts, launched.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: StatusRecordingEngine
        let model: MessengerModel
        let contacts: ContactsModel
        let clock: StatusClock

        @MainActor
        init(
            directory: TemporaryDirectory? = nil, saved: [Data] = [PersonalStatusModelTests.contact], launch: Bool = true,
            clock: StatusClock = StatusClock(PersonalStatusModelTests.start)
        ) async throws {
            self.directory = try directory ?? TemporaryDirectory()
            self.clock = clock
            store = try MessengerStore(directory: self.directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = StatusRecordingEngine()
            model = MessengerModel(engine: engine, store: store, now: { clock.now })
            contacts = ContactsModel.shared(for: model)
            for peer in saved {
                contacts.save(peer)
            }
            if launch {
                await model.launch()
            }
        }

        /// A verified message from `peer`, with or without the status marker.
        @MainActor
        func receiveMessage(from peer: Data, marker: Bool, signature: MessageSignature = .valid, hash: UInt8 = 1) {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: hash, count: 31) + peer.prefix(1), source: peer,
                sentAt: clock.now, receivedAt: clock.now, title: "", content: "Hi",
                signature: signature, route: .direct, supportsProfilePhotos: marker, supportsPersonalStatus: marker
            )))
        }

        /// A status message from `peer`.
        @MainActor
        func receiveStatus(_ payload: StatusPayload, from peer: Data = PersonalStatusModelTests.contact) {
            model.handle(.statusMessage(IncomingStatusMessage(source: peer, payload: payload, receivedAt: clock.now, route: .direct)))
        }

        /// An announce of `peer` heard `ago` seconds before now.
        @MainActor
        func announce(_ peer: Data, status: PublicStatusExtension, ago: TimeInterval = 0, name: String = "Announcing peer") {
            model.handle(.peer(PeerAnnouncement(
                destination: peer, displayName: name, identityHash: Data(repeating: 0x55, count: 16),
                heardAt: clock.now.addingTimeInterval(-ago), hops: 2, rawPacket: Data([0x01]) + peer, publicStatus: status
            )))
        }
    }

    @Test("Only peers with the marker that the audience allows get the status")
    func eligibilityMatrix() async throws {
        let chatted = Data(repeating: 0x33, count: 16)
        let unmarked = Data(repeating: 0x44, count: 16)
        let expected: [StatusAudience: Set<Data>] = [
            .contacts: [Self.contact],
            .chats: [chatted],
            .nobody: [],
        ]
        for (audience, eligible) in expected {
            let harness = try await Harness(saved: [Self.contact, unmarked])
            #expect(harness.model.saveOwnStatus(text: "Available", audience: audience))
            // The owner wrote to `chatted` and to `unmarked`; the contact and the stranger only wrote to us.
            #expect(await harness.model.send("Hello", to: chatted))
            #expect(await harness.model.send("Hello", to: unmarked))
            harness.receiveMessage(from: Self.contact, marker: true)
            harness.receiveMessage(from: Self.stranger, marker: true)
            harness.receiveMessage(from: chatted, marker: true)
            harness.receiveMessage(from: unmarked, marker: false)
            await harness.model.flushStatuses()
            let recipients = Set(harness.engine.statuses.compactMap { call -> Data? in
                if case .status = call.payload { return call.to }
                return nil
            })
            #expect(recipients == eligible, "audience \(audience)")
            #expect(harness.engine.payloads(to: unmarked).isEmpty)
        }
    }

    @Test("The default audience is My Contacts, independent of the photo audience, and the status persists")
    func defaultsAndPersistence() async throws {
        let harness = try await Harness()
        #expect(harness.model.ownStatus == OwnPersonalStatus())
        #expect(harness.model.ownStatus.audience == .contacts)
        harness.model.setProfilePhotoAudience(.nobody)
        #expect(harness.model.ownStatus.audience == .contacts)
        #expect(harness.model.saveOwnStatus(text: "  Back\nlater ", audience: .chats))
        #expect(harness.model.profilePhotoAudience == .nobody)
        #expect(harness.model.ownStatus.text == "Back later")
        #expect(harness.model.ownStatus.updatedAt == Self.start)
        harness.receiveStatus(.status(revision: 5, text: "Hiking"))
        let reopened = try await Harness(directory: harness.directory, launch: false)
        #expect(reopened.model.ownStatus.text == "Back later")
        #expect(reopened.model.ownStatus.audience == .chats)
        #expect(reopened.model.personalStatus(for: Self.contact)?.text == "Hiking")
        #expect(reopened.model.personalStatus(for: Self.contact)?.provenance == .privateContact)
    }

    @Test("Over the limit nothing is saved; drafts measure, cancel and save")
    func draftAndLimits() async throws {
        let harness = try await Harness()
        let over = String(repeating: "a", count: 48) + "⛰️"
        #expect(!harness.model.saveOwnStatus(text: over, audience: .contacts))
        #expect(harness.model.ownStatus.text.isEmpty)
        var draft = harness.model.makeStatusDraft()
        draft.text = over
        #expect(!draft.canSave)
        #expect(draft.measure.byteCount == 54)
        #expect(draft.measure.showsCounter)
        #expect(draft.measure.charactersToRemove == 1)
        draft.applySuggestion(MessengerModel.statusSuggestions[1])
        draft.audience = .nobody
        #expect(draft.canSave && draft.hasChanges)
        // Cancel: the draft is dropped and nothing changes.
        #expect(harness.model.ownStatus == OwnPersonalStatus())
        #expect(harness.model.saveStatusDraft(draft))
        #expect(harness.model.ownStatus.text == "Busy")
        #expect(harness.model.ownStatus.audience == .nobody)
        #expect(!harness.model.makeStatusDraft().hasChanges)
        #expect(harness.model.statusDraftMeasure(String(repeating: "b", count: 39)).showsCounter == false)
    }

    @Test("Rapid saves are coalesced into the latest status")
    func coalescing() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        harness.receiveStatus(.status(revision: 1, text: "Hi"))
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        harness.model.saveOwnStatus(text: "Away", audience: .contacts)
        harness.model.saveOwnStatus(text: "Back later", audience: .contacts)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Back later"])
        // A newer save stops the one still on its way and replaces it.
        let first = try #require(harness.engine.statuses.first)
        harness.model.saveOwnStatus(text: "Available", audience: .contacts)
        await harness.model.flushStatuses()
        #expect(harness.engine.calls.contains(.stopSending(first.id)))
        #expect(harness.engine.texts(to: Self.contact) == ["Back later", "Available"])
        #expect((harness.engine.statuses.last?.payload.revision ?? 0) > first.payload.revision)
        // Saving the same text again sends nothing.
        harness.model.saveOwnStatus(text: "Available ", audience: .contacts)
        harness.receiveMessage(from: Self.contact, marker: true, hash: 2)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact).count == 2)
    }

    @Test("Clearing and narrowing send versioned removals without text")
    func removals() async throws {
        let harness = try await Harness()
        harness.receiveStatus(.status(revision: 1, text: "Hi"))
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        let sent = try #require(harness.engine.statuses.last)
        harness.model.handle(.outbound(id: sent.id, status: .delivered(at: Self.start)))
        harness.model.clearOwnStatus()
        #expect(harness.model.ownStatus.text.isEmpty)
        await harness.model.flushStatuses()
        let removal = try #require(harness.engine.removals(to: Self.contact).first)
        #expect(removal > sent.payload.revision)
        // Set again, then narrowed to Nobody: a newer removal, no text.
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        harness.model.saveOwnStatus(text: "Busy", audience: .nobody)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Busy", "Busy"])
        #expect(harness.engine.removals(to: Self.contact).count == 2)
        #expect((harness.engine.removals(to: Self.contact).last ?? 0) > removal)
        // Removed from contacts while on its way: stopped and withdrawn.
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        let pending = try #require(harness.engine.statuses.last)
        harness.contacts.remove(Self.contact)
        await harness.model.flushStatuses()
        #expect(harness.engine.calls.contains(.stopSending(pending.id)))
        #expect(harness.engine.removals(to: Self.contact).count == 3)
    }

    @Test("A pending status goes back after a relaunch only while still allowed")
    func recheckAfterRelaunch() async throws {
        let harness = try await Harness()
        harness.receiveStatus(.status(revision: 1, text: "Hi"))
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        let sent = try #require(harness.engine.statuses.first)
        harness.model.saveNow()
        let relaunched = try await Harness(directory: harness.directory)
        let resent = try #require(relaunched.engine.statuses.first)
        #expect(resent.id == sent.id && resent.payload == sent.payload)
        #expect(relaunched.engine.calls.contains(.marker(relaunched.store.statusesAvailableSince)))
        // The same relaunch without the contact: a removal instead.
        relaunched.contacts.remove(Self.contact)
        relaunched.model.saveNow()
        let narrowed = try await Harness(directory: harness.directory, saved: [])
        #expect(narrowed.engine.texts(to: Self.contact).isEmpty)
        #expect(narrowed.engine.removals(to: Self.contact).count <= 1)
    }

    @Test("Received statuses keep the newest revision; removals revoke silently and drop public values")
    func receiving() async throws {
        let harness = try await Harness()
        let peersBefore = harness.model.peers
        harness.receiveStatus(.status(revision: 10, text: "Hiking ⛰️"))
        let status = try #require(harness.model.personalStatus(for: Self.contact))
        #expect(status == PeerPersonalStatus(text: "Hiking ⛰️", provenance: .privateContact, updatedAt: Self.start))
        // No chat item, unread count or reordering.
        #expect(harness.model.messages(with: Self.contact).isEmpty)
        #expect(harness.model.peers == peersBefore)
        #expect(harness.model.totalUnreadCount == 0)
        // An older status is ignored; unsafe text is cleaned.
        harness.receiveStatus(.status(revision: 9, text: "Old"))
        #expect(harness.model.personalStatus(for: Self.contact)?.text == "Hiking ⛰️")
        harness.receiveStatus(.status(revision: 11, text: "\u{202E}Back"))
        #expect(harness.model.personalStatus(for: Self.contact)?.text == "Back")
        // A public value heard before the removal never comes back.
        harness.announce(Self.contact, status: .text("Public note"), ago: 60)
        harness.clock.advance(5)
        harness.receiveStatus(.removal(revision: 12))
        #expect(harness.model.personalStatus(for: Self.contact) == nil)
        harness.announce(Self.contact, status: .text("Public note"), ago: 30)
        #expect(harness.model.personalStatus(for: Self.contact) == nil)
        harness.receiveStatus(.status(revision: 11, text: "Late"))
        #expect(harness.model.personalStatus(for: Self.contact) == nil)
        // A new announce after the removal shows the public value.
        harness.clock.advance(5)
        harness.announce(Self.contact, status: .text("Fresh"))
        #expect(harness.model.personalStatus(for: Self.contact)?.provenance == .publicAnnounce)
    }

    @Test("Public statuses show for 24 hours after the last valid announce and clear explicitly")
    func publicStatuses() async throws {
        let harness = try await Harness()
        let peer = Data(repeating: 0x66, count: 16)
        harness.announce(peer, status: .text("Solar node"))
        let status = try #require(harness.model.personalStatus(for: peer))
        #expect(status.provenance == .publicAnnounce && status.text == "Solar node" && status.updatedAt == Self.start)
        // Announces without a valid extension change nothing.
        harness.clock.advance(3600)
        harness.announce(peer, status: .absent)
        harness.announce(peer, status: .invalid)
        #expect(harness.model.personalStatus(for: peer)?.updatedAt == Self.start)
        #expect(harness.model.personalStatus(for: peer, at: Self.start.addingTimeInterval(24 * 3600)) == nil)
        // A new announce renews it; a message never does.
        harness.announce(peer, status: .text("Solar node"))
        harness.receiveMessage(from: peer, marker: false)
        #expect(harness.model.personalStatus(for: peer)?.updatedAt == Self.start.addingTimeInterval(3600))
        // An older announce is ignored, an expired one too.
        harness.announce(peer, status: .cleared, ago: 7200)
        #expect(harness.model.personalStatus(for: peer) != nil)
        harness.announce(Data(repeating: 0x67, count: 16), status: .text("Stale"), ago: 25 * 3600)
        #expect(harness.model.personalStatus(for: Data(repeating: 0x67, count: 16)) == nil)
        // A newer private status wins over the public one.
        harness.clock.advance(1)
        harness.receiveStatus(.status(revision: 1, text: "Private"), from: peer)
        #expect(harness.model.personalStatus(for: peer)?.provenance == .privateContact)
        // An explicit clear hides the public one.
        let other = Data(repeating: 0x68, count: 16)
        harness.announce(other, status: .text("Here"))
        harness.announce(other, status: .cleared)
        #expect(harness.model.personalStatus(for: other) == nil)
        // Expired values are gone after a relaunch.
        harness.clock.advance(1)
        harness.announce(other, status: .text("Here"))
        harness.model.saveNow()
        let later = StatusClock(harness.clock.now.addingTimeInterval(24 * 3600 + 1))
        let reopened = try await Harness(directory: harness.directory, launch: false, clock: later)
        #expect(reopened.model.publicStatuses[other] == nil)
        #expect(reopened.model.personalStatus(for: peer)?.text == "Private")
    }

    @Test("Statuses resolve by the full destination, even when two peers share a name, and are never searched")
    func duplicateNames() async throws {
        let harness = try await Harness()
        let first = Data(repeating: 0x71, count: 16)
        let second = Data(repeating: 0x72, count: 16)
        harness.announce(first, status: .text("Back Monday"), name: "Alice")
        harness.announce(second, status: .absent, name: "Alice")
        #expect(harness.model.personalStatus(for: first)?.text == "Back Monday")
        #expect(harness.model.personalStatus(for: second) == nil)
        harness.receiveStatus(.status(revision: 1, text: "At the lake"), from: second)
        #expect(harness.model.personalStatus(for: first)?.text == "Back Monday")
        #expect(harness.model.personalStatus(for: second)?.text == "At the lake")
        // Search matches names and addresses, never the note text.
        #expect(harness.contacts.candidates(matching: "lake").isEmpty)
        #expect(harness.contacts.candidates(matching: "Alice").map(\.destination).sorted { $0.hex < $1.hex } == [first, second])
        // Clearing one leaves the other untouched.
        harness.clock.advance(5)
        harness.announce(first, status: .cleared, name: "Alice")
        #expect(harness.model.personalStatus(for: first) == nil)
        #expect(harness.model.personalStatus(for: second)?.text == "At the lake")
    }

    @Test("Requests are answered while allowed, and peers that know nothing are asked once")
    func requests() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        await harness.model.flushStatuses()
        #expect(harness.engine.payloads(to: Self.contact) == [.request(heldRevision: 0)])
        harness.receiveMessage(from: Self.contact, marker: true, hash: 2)
        await harness.model.flushStatuses()
        #expect(harness.engine.payloads(to: Self.contact).count == 1)
        harness.model.saveOwnStatus(text: "Busy", audience: .contacts)
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Busy"])
        // It asks while the status is on its way: that one is the answer, unless it fails.
        harness.receiveStatus(.request(heldRevision: 0))
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Busy"])
        harness.model.handle(.outbound(id: try #require(harness.engine.statuses.last).id, status: .failed(reason: "")))
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Busy", "Busy"])
        // The peer lost the copy that was delivered and asks: it gets the status again.
        let delivered = try #require(harness.engine.statuses.last)
        harness.model.handle(.outbound(id: delivered.id, status: .delivered(at: harness.clock.now)))
        harness.receiveStatus(.request(heldRevision: delivered.payload.revision))
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact).count == 2)
        harness.receiveStatus(.request(heldRevision: 0))
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact) == ["Busy", "Busy", "Busy"])
        // One that expired on its way is no answer any more.
        harness.clock.advance(MessengerModel.statusMessageWindow)
        harness.receiveStatus(.request(heldRevision: 0))
        await harness.model.flushStatuses()
        #expect(harness.engine.texts(to: Self.contact).count == 4)
        // A stranger that holds something gets a removal.
        harness.receiveStatus(.request(heldRevision: 4), from: Self.stranger)
        await harness.model.flushStatuses()
        #expect(harness.engine.removals(to: Self.stranger).count == 1)
        #expect(harness.engine.texts(to: Self.stranger).isEmpty)
    }

    @Test("Status lines in the activity log never carry the text")
    func activityLog() {
        let peer = String(repeating: "ab", count: 16)
        let queued = ActivityClassifier.classify("STATUS \(UUID().uuidString) queued for \(peer): status, trying until 10:00:00.000")
        #expect(queued?.summary == "Sending a status update to {peer}")
        #expect(queued?.destination == Data(hex: peer))
        let received = ActivityClassifier.classify("STATUS <  direct from \(peer): status removal")
        #expect(received?.summary == "Status update received from {peer}")
        let ignored = ActivityClassifier.classify("STATUS <  direct from \(peer): unreadable payload; ignored")
        #expect(ignored?.severity == .warning)
        let marker = ActivityClassifier.classify("PROFILE new messages carry the personal status marker")
        #expect(marker?.summary == "Personal status support is shown on new messages")
        let announced = ActivityClassifier.classify("STATUS our next announces carry the public status")
        #expect(announced?.summary == "Your public status goes out with the next announce")
        let cleared = ActivityClassifier.classify("STATUS our next announces clear the public status")
        #expect(cleared?.summary == "Your public status is removed with the next announce")
    }
}
