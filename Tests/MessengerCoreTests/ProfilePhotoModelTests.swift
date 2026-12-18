// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

/// An engine that records the profile photo calls of the app model.
final class ProfileRecordingEngine: MessengerEngine, ProfilePhotoHandling, @unchecked Sendable {
    /// One call the model made.
    enum Call: Equatable {
        case start
        case stopSending(UUID)
        case marker(Date?)
        case profile(id: UUID, to: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date)
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    let ownDestination = Data(repeating: 0x99, count: 16)
    let maximumContentLength = 1000

    /// Every call so far.
    var calls: [Call] {
        lock.withLock { recorded }
    }

    /// The profile messages handed over so far.
    var profiles: [(id: UUID, to: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date)] {
        calls.compactMap {
            if case .profile(let id, let to, let payload, let issuedAt, let retryUntil) = $0 { return (id, to, payload, issuedAt, retryUntil) }
            return nil
        }
    }

    /// The photos handed over so far, by recipient.
    func photos(to peer: Data) -> [(id: UUID, revision: UInt64)] {
        profiles.compactMap {
            if $0.to == peer, case .photo(let revision, _) = $0.payload { return ($0.id, revision) }
            return nil
        }
    }

    /// The invalidations handed over so far, by recipient.
    func invalidations(to peer: Data) -> [UInt64] {
        profiles.compactMap {
            if $0.to == peer, case .invalidation(let revision) = $0.payload { return revision }
            return nil
        }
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

    /// Does nothing.
    func send(id: UUID, to destination: Data, content: String, sentAt: Date, retryUntil: Date?) async {}

    /// Records the stop.
    func stopSending(id: UUID) async {
        record(.stopSending(id))
    }

    /// Does nothing.
    func checkForMessages() async {}

    /// Records the marker date.
    func setProfilePhotoMarker(since: Date?) async {
        record(.marker(since))
    }

    /// Records the message.
    func sendProfileMessage(id: UUID, to destination: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date) async {
        record(.profile(id: id, to: destination, payload: payload, issuedAt: issuedAt, retryUntil: retryUntil))
    }
}

@MainActor
@Suite("Profile photos in the app model")
struct ProfilePhotoModelTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// A saved contact whose app supports profile photos.
    nonisolated static let contact = Data(repeating: 0x11, count: 16)
    /// A peer that is not saved.
    nonisolated static let stranger = Data(repeating: 0x22, count: 16)

    /// A model over a fresh store, a recording engine, and saved contacts, launched.
    struct Harness {
        let directory: TemporaryDirectory
        let store: MessengerStore
        let engine: ProfileRecordingEngine
        let model: MessengerModel
        let contacts: ContactsModel

        @MainActor
        init(directory: TemporaryDirectory? = nil, saved: [Data] = [ProfilePhotoModelTests.contact], launch: Bool = true) async throws {
            self.directory = try directory ?? TemporaryDirectory()
            store = try MessengerStore(directory: self.directory.url)
            var settings = store.settings
            settings.displayName = "Tester"
            settings.endpoint = NodeEndpoint(host: "192.0.2.10", port: 4242)
            store.updateSettings(settings)
            engine = ProfileRecordingEngine()
            model = MessengerModel(engine: engine, store: store, now: { ProfilePhotoModelTests.now })
            contacts = ContactsModel.shared(for: model)
            for peer in saved {
                contacts.save(peer)
            }
            if launch {
                await model.launch()
            }
        }

        /// Gives the model a photo.
        @MainActor
        func setPhoto() throws {
            let source = try ProfilePhotoImaging.prepareSource(ProfileTestImages.jpegWithMetadata())
            try model.setOwnProfilePhoto(source: source, crop: .initial)
        }

        /// A verified message from `peer`, with or without the profile marker.
        @MainActor
        func receiveMessage(from peer: Data, marker: Bool, signature: MessageSignature = .valid, hash: UInt8 = 1) {
            model.handle(.received(InboundMessage(
                messageHash: Data(repeating: hash, count: 31) + peer.prefix(1), source: peer,
                sentAt: ProfilePhotoModelTests.now, receivedAt: ProfilePhotoModelTests.now, title: "", content: "Hi",
                signature: signature, route: .direct, supportsProfilePhotos: marker
            )))
        }

        /// A profile message from `peer`.
        @MainActor
        func receiveProfile(_ payload: ProfilePayload, from peer: Data = ProfilePhotoModelTests.contact) {
            model.handle(.profileMessage(IncomingProfileMessage(
                source: peer, payload: payload, receivedAt: ProfilePhotoModelTests.now, route: .direct
            )))
        }
    }

    /// A valid photo a peer could send.
    static let peerImage = ProfileTestImages.jpegWithMetadata(width: 256, height: 256)

    @Test("Only peers with the marker that the audience allows get the photo")
    func eligibilityMatrix() async throws {
        let unmarkedContact = Data(repeating: 0x33, count: 16)
        let unmarkedStranger = Data(repeating: 0x44, count: 16)
        let expected: [ProfilePhotoAudience: Set<Data>] = [
            .contacts: [Self.contact],
            .everyone: [Self.contact, Self.stranger],
            .nobody: [],
        ]
        for (audience, eligible) in expected {
            let harness = try await Harness(saved: [Self.contact, unmarkedContact])
            harness.model.setProfilePhotoAudience(audience)
            try harness.setPhoto()
            harness.receiveMessage(from: Self.contact, marker: true)
            harness.receiveMessage(from: Self.stranger, marker: true)
            harness.receiveMessage(from: unmarkedContact, marker: false)
            harness.receiveMessage(from: unmarkedStranger, marker: false)
            await harness.model.flushProfiles()
            let recipients = Set(harness.engine.profiles.compactMap { call -> Data? in
                if case .photo = call.payload { return call.to }
                return nil
            })
            #expect(recipients == eligible, "audience \(audience)")
            // Peers without the marker get nothing at all: no photo, no request.
            #expect(!harness.engine.profiles.contains { $0.to == unmarkedContact || $0.to == unmarkedStranger })
        }
    }

    @Test("The default audience is My Contacts, independent of receipts, and persists")
    func audienceDefaultAndPersistence() async throws {
        let harness = try await Harness()
        #expect(harness.model.profilePhotoAudience == .contacts)
        harness.model.setProfilePhotoAudience(.nobody)
        #expect(harness.model.sendsDeliveryReceipts)
        let reopened = try await Harness(directory: harness.directory, launch: false)
        #expect(reopened.model.profilePhotoAudience == .nobody)
    }

    @Test("Without a photo nothing is sent but a request to a peer this device knows nothing about")
    func noPhotoNoSend() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.contact).isEmpty)
        #expect(harness.engine.profiles.map(\.payload) == [.request(heldRevision: 0)])
        // The request is not repeated within a week.
        harness.receiveMessage(from: Self.contact, marker: true, hash: 2)
        await harness.model.flushProfiles()
        #expect(harness.engine.profiles.count == 1)
    }

    @Test("A message with an unverified signature counts only once verified; an invalid one never")
    func markerNeedsValidSignature() async throws {
        let harness = try await Harness()
        harness.model.setProfilePhotoAudience(.everyone)
        try harness.setPhoto()
        harness.receiveMessage(from: Self.stranger, marker: true, signature: .invalid)
        harness.receiveMessage(from: Self.contact, marker: true, signature: .unknownSender, hash: 7)
        await harness.model.flushProfiles()
        #expect(harness.engine.profiles.isEmpty)
        harness.model.handle(.signatureUpdated(messageHash: Data(repeating: 7, count: 31) + Self.contact.prefix(1), signature: .valid))
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.contact).count == 1)
        #expect(harness.engine.photos(to: Self.stranger).isEmpty)
    }

    @Test("Eligibility is checked again before each send: removal from contacts stops the photo and invalidates")
    func recheckBeforeSend() async throws {
        let harness = try await Harness()
        try harness.setPhoto()
        harness.receiveMessage(from: Self.contact, marker: true)
        await harness.model.flushProfiles()
        let photo = try #require(harness.engine.photos(to: Self.contact).first)
        // The photo is still on its way when the contact is removed.
        harness.contacts.remove(Self.contact)
        await harness.model.flushProfiles()
        #expect(harness.engine.calls.contains(.stopSending(photo.id)))
        let invalidation = try #require(harness.engine.invalidations(to: Self.contact).first)
        #expect(invalidation > photo.revision)
        // Saved again: a new photo with a newer revision.
        harness.contacts.save(Self.contact)
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.contact).count == 2)
        #expect((harness.engine.photos(to: Self.contact).last?.revision ?? 0) > invalidation)
        // The same photo is not sent twice.
        harness.receiveMessage(from: Self.contact, marker: true, hash: 3)
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.contact).count == 2)
    }

    @Test("A pending photo is checked again after a relaunch: it goes back only while still allowed")
    func recheckAfterRelaunch() async throws {
        let harness = try await Harness()
        try harness.setPhoto()
        harness.receiveMessage(from: Self.contact, marker: true)
        await harness.model.flushProfiles()
        let photo = try #require(harness.engine.profiles.first { if case .photo = $0.payload { return true } else { return false } })
        harness.model.saveNow()

        // Relaunched as is: the same message goes back, identical.
        let same = try await Harness(directory: harness.directory, saved: [])
        let resent = try #require(same.engine.profiles.first { $0.id == photo.id })
        #expect(resent.payload == photo.payload)
        #expect(resent.issuedAt == photo.issuedAt)
        same.model.saveNow()

        // Relaunched after the audience became Nobody (changed while the engine was off): the
        // photo is not handed back, and an invalidation goes instead.
        let offline = try await Harness(directory: harness.directory, saved: [], launch: false)
        offline.model.setProfilePhotoAudience(.nobody)
        await offline.model.launch()
        #expect(!offline.engine.profiles.contains { $0.id == photo.id })
        #expect(offline.engine.invalidations(to: Self.contact).count == 1)
    }

    @Test("Removing the photo or choosing Nobody stops sharing and invalidates previous grants")
    func removalAndNobody() async throws {
        let harness = try await Harness()
        harness.model.setProfilePhotoAudience(.everyone)
        try harness.setPhoto()
        #expect(harness.model.ownProfilePhoto != nil)
        harness.receiveMessage(from: Self.contact, marker: true)
        harness.receiveMessage(from: Self.stranger, marker: true)
        await harness.model.flushProfiles()
        for id in harness.engine.photos(to: Self.contact).map(\.id) + harness.engine.photos(to: Self.stranger).map(\.id) {
            harness.model.handle(.outbound(id: id, status: .delivered(at: Self.now)))
        }
        harness.model.setProfilePhotoAudience(.contacts)
        await harness.model.flushProfiles()
        #expect(harness.engine.invalidations(to: Self.stranger).count == 1)
        #expect(harness.engine.invalidations(to: Self.contact).isEmpty)

        harness.model.removeOwnProfilePhoto()
        #expect(harness.model.ownProfilePhoto == nil)
        #expect(harness.model.ownProfilePhotoSource() == nil)
        await harness.model.flushProfiles()
        #expect(harness.engine.invalidations(to: Self.contact).count == 1)
        // The stranger was already invalidated.
        #expect(harness.engine.invalidations(to: Self.stranger).count == 1)
        // The audience is kept.
        #expect(harness.model.profilePhotoAudience == .contacts)
    }

    @Test("A received photo shows; an invalidation removes it; stale photos are rejected")
    func invalidationAndStaleRejection() async throws {
        let harness = try await Harness()
        #expect(harness.model.profilePhoto(for: Self.contact) == nil)
        harness.receiveProfile(.photo(revision: 10, image: Self.peerImage))
        let first = try #require(harness.model.profilePhoto(for: Self.contact))
        #expect(first.revision == 10)
        #expect(!ProfileTestImages.carriesSourceMetadata(first.data))

        harness.receiveProfile(.invalidation(revision: 20))
        #expect(harness.model.profilePhoto(for: Self.contact) == nil)
        // A late download of an older photo never resurrects it.
        harness.receiveProfile(.photo(revision: 15, image: Self.peerImage))
        #expect(harness.model.profilePhoto(for: Self.contact) == nil)
        harness.receiveProfile(.photo(revision: 20, image: Self.peerImage))
        #expect(harness.model.profilePhoto(for: Self.contact) == nil)
        // A newer one shows again, and an older invalidation does not remove it.
        harness.receiveProfile(.photo(revision: 30, image: Self.peerImage))
        #expect(harness.model.profilePhoto(for: Self.contact)?.revision == 30)
        harness.receiveProfile(.invalidation(revision: 25))
        #expect(harness.model.profilePhoto(for: Self.contact)?.revision == 30)

        // Kept offline across a relaunch, with its file; discarded from disk when withdrawn.
        harness.model.saveNow()
        let reopened = try await Harness(directory: harness.directory, saved: [], launch: false)
        #expect(reopened.model.profilePhoto(for: Self.contact)?.revision == 30)
        reopened.receiveProfile(.invalidation(revision: 40))
        reopened.model.saveNow()
        let files = try FileManager.default.contentsOfDirectory(atPath: harness.directory.url.appendingPathComponent("ProfilePhotos").path)
        #expect(!files.contains { $0.hasPrefix("peer-") })
        let again = try await Harness(directory: harness.directory, saved: [], launch: false)
        #expect(again.model.profilePhoto(for: Self.contact) == nil)
    }

    @Test("The photo cache is excluded from backups")
    func cacheExcludedFromBackup() async throws {
        let harness = try await Harness()
        harness.receiveProfile(.photo(revision: 1, image: Self.peerImage))
        let folder = harness.directory.url.appendingPathComponent("ProfilePhotos")
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("Initials stay for missing, unknown, malformed or oversized photos")
    func initialsFallback() async throws {
        let harness = try await Harness()
        // Unknown peer, and a peer that never sent a photo.
        #expect(harness.model.profilePhoto(for: Self.stranger) == nil)
        harness.receiveMessage(from: Self.contact, marker: true)
        #expect(harness.model.profilePhoto(for: Self.contact) == nil)
        // Not an image, a GIF-like blob, a too-large image: refused, nothing shown.
        harness.receiveProfile(.photo(revision: 1, image: Data(repeating: 0x42, count: 500)))
        harness.receiveProfile(.photo(revision: 2, image: Data("GIF89a".utf8) + Data(count: 100)))
        harness.receiveProfile(.photo(revision: 3, image: ProfileTestImages.png(width: 2000, height: 40)))
        #expect(harness.model.profilePhoto(for: Self.contact) == nil)
        // A valid one after them is still accepted: refused photos do not use up revisions.
        harness.receiveProfile(.photo(revision: 2, image: Self.peerImage))
        #expect(harness.model.profilePhoto(for: Self.contact)?.revision == 2)
    }

    @Test("The exchange creates no chat item, notification, unread count, or change of order")
    func noChatEvents() async throws {
        let harness = try await Harness()
        let notifier = RecordingNotifier()
        harness.model.enableNotifications(notifier)
        harness.model.isInForeground = false
        let peersBefore = harness.model.peers
        harness.receiveProfile(.photo(revision: 5, image: Self.peerImage))
        harness.receiveProfile(.request(heldRevision: 0))
        harness.receiveProfile(.invalidation(revision: 6))
        await Task.yield()
        #expect(harness.model.peers == peersBefore)
        #expect(harness.model.messages(with: Self.contact).isEmpty)
        #expect(harness.model.peers.allSatisfy { $0.unreadCount == 0 })
        #expect(notifier.delivered.isEmpty)
        #expect(harness.model.inboundTransfers.isEmpty)

        // The status of our own profile messages changes no conversation either.
        try harness.setPhoto()
        await harness.model.flushProfiles()
        for call in harness.engine.profiles {
            harness.model.handle(.outbound(id: call.id, status: .sent(at: Self.now)))
            harness.model.handle(.outbound(id: call.id, status: .delivered(at: Self.now)))
        }
        #expect(harness.model.messages(with: Self.contact).isEmpty)
    }

    @Test("A small transfer from a peer that supports photos shows no card; others still do")
    func transferCards() async throws {
        let harness = try await Harness()
        harness.receiveMessage(from: Self.contact, marker: true)
        let small = InboundTransfer(id: Data([1]), sender: Self.contact, state: .receiving(TransferProgress(completed: 0, total: 33_000)))
        harness.model.handle(.inboundTransfer(small))
        harness.model.handle(.inboundTransfer(InboundTransfer(id: Data([1]), sender: Self.contact, state: .interrupted)))
        #expect(harness.model.inboundTransfers[Self.contact] == nil)
        let large = InboundTransfer(id: Data([2]), sender: Self.contact, state: .receiving(TransferProgress(completed: 0, total: 500_000)))
        harness.model.handle(.inboundTransfer(large))
        #expect(harness.model.inboundTransfers[Self.contact]?.count == 1)
        // A peer that never showed support keeps every card.
        let other = InboundTransfer(id: Data([3]), sender: Self.stranger, state: .receiving(TransferProgress(completed: 0, total: 33_000)))
        harness.model.handle(.inboundTransfer(other))
        #expect(harness.model.inboundTransfers[Self.stranger]?.count == 1)
    }

    @Test("A request gets the photo when allowed, an invalidation when the requester holds one it may not keep")
    func requests() async throws {
        let harness = try await Harness()
        try harness.setPhoto()
        harness.receiveProfile(.request(heldRevision: 0))
        await harness.model.flushProfiles()
        let photo = try #require(harness.engine.photos(to: Self.contact).first)
        // Asking again with the current revision changes nothing; with another one, it is resent.
        harness.receiveProfile(.request(heldRevision: photo.revision))
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.contact).count == 1)
        harness.receiveProfile(.request(heldRevision: 0))
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.contact).count == 2)

        // A stranger who holds an old photo is told to discard it; one who holds none gets nothing.
        harness.receiveProfile(.request(heldRevision: 0), from: Self.stranger)
        await harness.model.flushProfiles()
        #expect(harness.engine.photos(to: Self.stranger).isEmpty)
        #expect(harness.engine.invalidations(to: Self.stranger).isEmpty)
        harness.receiveProfile(.request(heldRevision: 3), from: Self.stranger)
        await harness.model.flushProfiles()
        #expect(harness.engine.invalidations(to: Self.stranger).count == 1)
    }

    @Test("The marker date reaches the engine before it starts")
    func markerAtStart() async throws {
        let harness = try await Harness()
        let since = try #require(harness.store.profilesAvailableSince)
        #expect(harness.engine.calls.first == .marker(since))
        #expect(harness.engine.calls.dropFirst().first == .start)
    }

    @Test("Adjust Crop starts from the private source; Use Photo replaces the photo")
    func adjustCrop() async throws {
        let harness = try await Harness()
        try harness.setPhoto()
        let first = try #require(harness.model.ownProfilePhoto)
        let (source, crop) = try #require(harness.model.ownProfilePhotoSource())
        #expect(crop == .initial)
        #expect(!ProfileTestImages.carriesSourceMetadata(source.data))
        let adjusted = crop.zoomed(to: 2, in: source.pixelSize)
        try harness.model.setOwnProfilePhoto(source: source, crop: adjusted)
        #expect(harness.model.ownProfilePhotoSource()?.crop == adjusted)
        #expect(harness.model.ownProfilePhoto != first)
    }
}
