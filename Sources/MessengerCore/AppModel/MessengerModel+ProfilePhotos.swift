// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A photo accepted from a peer, ready to show.
public struct PeerProfilePhoto: Equatable, Sendable {
    /// Clean JPEG bytes (see `ProfilePhotoImaging.sanitizeReceived`).
    public let data: Data
    /// The owner's revision of the photo: a new value means a new image.
    public let revision: UInt64
}

/// The profile photo work of the app model that does not persist.
struct ProfileWork {
    /// The pending flush.
    var flushTask: Task<Void, Never>?
    /// Peers whose share must be checked at the next flush.
    var dirtyPeers: Set<Data> = []
    /// Peers that asked for our photo: send it again even when it was already sent.
    var resendPhoto: Set<Data> = []
    /// Peers that hold a photo they may no longer see: send an invalidation again.
    var resendInvalidation: Set<Data> = []
    /// Peers that showed support and whose photo this device never heard about: ask once.
    var requestPeers: Set<Data> = []
    /// Messages with the marker whose signature was not verified yet: hash to sender.
    var awaitingSignature: [Data: Data] = [:]
    /// Whether the engine started and the pending profile messages went back to it: flushes
    /// wait until then.
    var isResumed = false
}

/// Private profile photos in the app model: the owner's photo and audience, sharing it with
/// eligible peers, and the photos accepted from peers.
///
/// A peer is eligible when the owner has a photo, the audience is not Nobody, the peer's app
/// was seen to support profile photos (the marker on a verified message, or a profile message),
/// and, for My Contacts, the peer is a saved contact. The eligibility is checked again right
/// before every profile message is handed to the engine, after a relaunch too; a peer that
/// lost it gets its pending photo stopped and an invalidation instead.
extension MessengerModel {
    /// How long a profile message keeps trying, also across relaunches.
    public static let profileMessageWindow: TimeInterval = 24 * 3600
    /// Most profile messages created per hour.
    public static let profileMessagesPerHour = 30
    /// Least time between two requests for the same peer's photo.
    public static let profileRequestInterval: TimeInterval = 7 * 24 * 3600
    /// Largest incoming transfer from a peer that supports profile photos that may be a profile
    /// photo: it shows no transfer card in the conversation.
    public static let profileTransferLimit = 40_000
    /// How long changes are collected before profile messages go out.
    static let profileCoalescingDelay: TimeInterval = 2

    // MARK: - Owner

    /// Changes who may receive the owner's photo. Applies at once: peers that lose access get
    /// their pending photo stopped and an invalidation.
    public func setProfilePhotoAudience(_ audience: ProfilePhotoAudience) {
        guard store.profileLedger.audience != audience else { return }
        store.mutateProfiles { $0.audience = audience }
        profilePhotoAudience = audience
        saveNow()
        markAllProfilePeersDirty()
        scheduleProfileFlush(after: 0)
    }

    /// The private source and crop of the owner's photo, for Adjust Crop; nil without a photo.
    public func ownProfilePhotoSource() -> (source: ProfilePhotoSource, crop: ProfilePhotoCrop)? {
        guard let own = store.profileLedger.own, let data = store.profilePhotoFiles.read(store.profilePhotoFiles.ownSource) else {
            return nil
        }
        return (ProfilePhotoSource(data: data, pixelSize: CGSize(width: own.sourceWidth, height: own.sourceHeight)), own.crop)
    }

    /// Use Photo: keeps the prepared source privately, renders the shared derivative from the
    /// crop, and shares it with every eligible peer. The previous photo is replaced only when
    /// everything was written.
    ///
    /// - Throws: `ProfilePhotoImaging.ImagingError` when the photo cannot be rendered, or a
    ///   file error; the previous photo is then intact.
    public func setOwnProfilePhoto(source: ProfilePhotoSource, crop: ProfilePhotoCrop) throws {
        let crop = crop.clamped(to: source.pixelSize)
        let derivative = try ProfilePhotoImaging.renderDerivative(source: source.data, crop: crop)
        let files = store.profilePhotoFiles
        try files.write(source.data, to: files.ownSource)
        try files.write(derivative, to: files.ownPhoto)
        let record = OwnProfilePhotoRecord(
            digest: ProfilePhotoImaging.digest(derivative), crop: crop, sourceWidth: Double(source.pixelSize.width),
            sourceHeight: Double(source.pixelSize.height), updatedAt: now()
        )
        store.mutateProfiles { $0.own = record }
        ownProfilePhoto = derivative
        saveNow()
        markAllProfilePeersDirty()
        scheduleProfileFlush(after: 0)
    }

    /// Remove Photo: deletes the derivative and the private source, returns to initials at once,
    /// stops sharing, and sends invalidations to the peers that had it when they are reachable.
    /// The audience is kept.
    public func removeOwnProfilePhoto() {
        let files = store.profilePhotoFiles
        files.remove(files.ownPhoto)
        files.remove(files.ownSource)
        store.mutateProfiles { $0.own = nil }
        ownProfilePhoto = nil
        saveNow()
        markAllProfilePeersDirty()
        scheduleProfileFlush(after: 0)
    }

    /// The photo accepted from a peer, or nil: then the usual initials show, whatever the
    /// reason (first download, no photo, private, unknown or other app, withdrawn).
    public func profilePhoto(for destination: Data) -> PeerProfilePhoto? {
        // A blocked contact's private photo disappears from every view.
        isBlocked(destination) ? nil : profilePhotos[destination]
    }

    /// Whether a peer's app was seen to support profile photos. Not shown to the user.
    func supportsProfilePhotos(_ destination: Data) -> Bool {
        store.profileLedger.support.contains { $0.destination == destination }
    }

    /// Whether the owner's photo may be sent to a peer now.
    func isProfileEligible(_ peer: Data) -> Bool {
        let ledger = store.profileLedger
        guard peer.count == 16, peer != engine.ownDestination, ledger.own != nil, ownProfilePhoto != nil,
              supportsProfilePhotos(peer), !isBlocked(peer) else { return false }
        switch ledger.audience {
        case .nobody: return false
        case .everyone: return true
        case .contacts: return savedContacts.contains(peer)
        }
    }

    /// The saved contacts, loaded on first use.
    var savedContacts: Set<Data> {
        if let savedContactDestinations {
            return savedContactDestinations
        }
        _ = ContactsModel.shared(for: self)
        return savedContactDestinations ?? []
    }

    /// The saved contacts changed (`ContactsModel`): a contact saved or removed may gain or lose
    /// access to the photo.
    func updateSavedContacts(_ destinations: Set<Data>) {
        let previous = savedContactDestinations
        savedContactDestinations = destinations
        // A saved contact is never forgotten as a stranger (`pruneStrangers()`).
        store.updateProtectedPeers(destinations.union(blockedDestinations))
        if radio != nil { Task { await shareKnownContacts() } }
        guard let previous, previous != destinations else { return }
        profileWork.dirtyPeers.formUnion(previous.symmetricDifference(destinations))
        scheduleProfileFlush(after: 0)
        noteStatusContactsChanged(previous.symmetricDifference(destinations))
    }

    // MARK: - Lifecycle

    /// Loads the owner's photo and the accepted photos from disk, dropping any file whose
    /// digest does not match the ledger.
    func loadProfilePhotos() {
        let ledger = store.profileLedger
        let files = store.profilePhotoFiles
        profilePhotoAudience = ledger.audience
        if let own = ledger.own, let data = files.read(files.ownPhoto), ProfilePhotoImaging.digest(data) == own.digest {
            ownProfilePhoto = data
        } else {
            ownProfilePhoto = nil
        }
        var photos: [Data: PeerProfilePhoto] = [:]
        for record in ledger.received {
            guard let digest = record.digest else { continue }
            if let data = files.read(files.peerPhoto(record.peer)), ProfilePhotoImaging.digest(data) == digest {
                photos[record.peer] = PeerProfilePhoto(data: data, revision: record.revision)
            }
        }
        profilePhotos = photos
    }

    /// Before the engine starts: which messages carry the marker.
    func prepareProfilesForStart() async {
        guard let engine = engine as? any ProfilePhotoHandling else { return }
        await engine.setProfilePhotoMarker(since: store.profilesAvailableSince)
    }

    /// After the engine started: the pending profile messages that are still right go back to
    /// it (identical), the others are dropped; then every peer is checked again.
    func resumeProfiles() async {
        guard let engine = engine as? any ProfilePhotoHandling else { return }
        profileWork.isResumed = true
        let time = now()
        var resumed: [PendingProfileMessage] = []
        store.mutateProfiles { ledger in
            ledger.pending.removeAll { time >= $0.retryUntil }
        }
        for pending in store.profileLedger.pending {
            if stillWanted(pending) {
                resumed.append(pending)
            } else {
                dropPending(pending.id)
            }
        }
        saveNow()
        for pending in resumed {
            if let payload = payload(of: pending) {
                await engine.sendProfileMessage(
                    id: pending.id, to: pending.peer, payload: payload, issuedAt: pending.issuedAt, retryUntil: pending.retryUntil
                )
            }
        }
        markAllProfilePeersDirty()
        await flushProfiles()
    }

    // MARK: - Events

    /// Applies the profile side of an engine event. Returns true when the event concerned only
    /// profile photos (it needs no other handling).
    func handleProfileEvent(_ event: MessengerEvent) -> Bool {
        switch event {
        case .profileMessage(let message):
            applyProfileMessage(message)
            return true
        case .outbound(let id, let status):
            guard let pending = store.profileLedger.pending.first(where: { $0.id == id }) else { return false }
            switch status {
            case .delivered, .storedForDelivery:
                finishPending(id)
                scheduleSave()
            case .failed, .relayFailed:
                finishPending(id)
                // A photo that failed is as if never sent; an invalidation that failed is sent
                // again the next time the peer shows up.
                switch pending.kind {
                case .photo:
                    store.mutateProfiles { ledger in
                        ledger.shared.removeAll { $0.peer == pending.peer && $0.revision == pending.revision }
                    }
                case .invalidation:
                    profileWork.resendInvalidation.insert(pending.peer)
                case .request:
                    break
                }
                scheduleSave()
            default:
                break
            }
            return true
        case .outboundAttempt(let id, _), .outboundSchedule(let id, _), .outboundRoute(let id, _):
            return store.profileLedger.pending.contains { $0.id == id }
        case .received(let inbound):
            noteReceivedForProfiles(inbound)
            return false
        case .signatureUpdated(let messageHash, let signature):
            if let source = profileWork.awaitingSignature.removeValue(forKey: messageHash), signature == .valid {
                noteProfileSupport(source)
            }
            return false
        case .inboundTransfer(let transfer):
            return isProfileTransfer(transfer)
        default:
            return false
        }
    }

    /// Whether an incoming transfer may be a profile photo, which shows no card: small, from a
    /// peer that supports profile photos, and not already shown.
    private func isProfileTransfer(_ transfer: InboundTransfer) -> Bool {
        guard let sender = transfer.sender, supportsProfilePhotos(sender) else { return false }
        if inboundTransfers[sender]?.contains(where: { $0.id == transfer.id }) == true {
            return false
        }
        switch transfer.state {
        case .receiving(let progress):
            return progress.total <= Self.profileTransferLimit
        case .refused(let size, _):
            return size <= Self.profileTransferLimit
        case .interrupted, .cancelled, .completed:
            return true
        }
    }

    /// Notes a received message that carries the marker; one whose signature is not verified
    /// yet waits for the verdict.
    private func noteReceivedForProfiles(_ inbound: InboundMessage) {
        guard inbound.supportsProfilePhotos, inbound.source != engine.ownDestination else { return }
        switch inbound.signature {
        case .valid:
            noteProfileSupport(inbound.source)
        case .unknownSender:
            profileWork.awaitingSignature[inbound.messageHash] = inbound.source
            if profileWork.awaitingSignature.count > 256, let any = profileWork.awaitingSignature.keys.first {
                profileWork.awaitingSignature[any] = nil
            }
        case .invalid:
            break
        }
    }

    /// Records that a verified message from `source` carried the marker: its share is checked,
    /// and its photo is asked for when this device never heard about it.
    private func noteProfileSupport(_ source: Data) {
        recordProfileSupport(source)
        if !store.profileLedger.received.contains(where: { $0.peer == source }) {
            profileWork.requestPeers.insert(source)
        }
        profileWork.dirtyPeers.insert(source)
        scheduleProfileFlush(after: Self.profileCoalescingDelay)
    }

    /// Records support of a peer once.
    private func recordProfileSupport(_ source: Data) {
        guard source.count == 16, !supportsProfilePhotos(source) else { return }
        store.mutateProfiles { $0.support.append(ProfileSupportEntry(destination: Data(source), since: now())) }
        scheduleSave()
    }

    /// Applies a profile message with a valid signature. Photos and invalidations older than
    /// what was accepted from that owner are ignored, so a late download never replaces a newer
    /// photo or resurrects a withdrawn one.
    func applyProfileMessage(_ message: IncomingProfileMessage) {
        let source = message.source
        guard source.count == 16, source != engine.ownDestination else { return }
        recordProfileSupport(source)
        profileWork.dirtyPeers.insert(source)
        let accepted = store.profileLedger.received.first { $0.peer == source }?.revision ?? 0
        let files = store.profilePhotoFiles
        switch message.payload {
        case .photo(let revision, let image):
            guard revision > accepted else { break }
            guard let clean = ProfilePhotoImaging.sanitizeReceived(image) else { break }
            do {
                try files.write(clean, to: files.peerPhoto(source))
            } catch {
                break
            }
            setReceived(source, revision: revision, digest: ProfilePhotoImaging.digest(clean))
            profilePhotos[source] = PeerProfilePhoto(data: clean, revision: revision)
            saveNow()
        case .invalidation(let revision):
            guard revision > accepted else { break }
            files.remove(files.peerPhoto(source))
            setReceived(source, revision: revision, digest: nil)
            profilePhotos[source] = nil
            saveNow()
        case .request(let held):
            if isProfileEligible(source) {
                let shared = store.profileLedger.shared.first { $0.peer == source }
                if shared?.digest != store.profileLedger.own?.digest || shared?.revision != held {
                    profileWork.resendPhoto.insert(source)
                }
            } else if held > 0 {
                profileWork.resendInvalidation.insert(source)
            }
        }
        scheduleProfileFlush(after: Self.profileCoalescingDelay)
    }

    /// Records what was accepted from an owner.
    private func setReceived(_ peer: Data, revision: UInt64, digest: Data?) {
        store.mutateProfiles { ledger in
            ledger.received.removeAll { $0.peer == peer }
            ledger.received.append(ReceivedProfileRecord(peer: Data(peer), revision: revision, digest: digest))
        }
    }

    // MARK: - Sending

    /// Checks every peer that supports profile photos or was sent something at the next flush.
    private func markAllProfilePeersDirty() {
        let ledger = store.profileLedger
        profileWork.dirtyPeers.formUnion(ledger.support.map(\.destination))
        profileWork.dirtyPeers.formUnion(ledger.shared.map(\.peer))
    }

    /// Flushes after `delay`, unless a flush is already scheduled.
    func scheduleProfileFlush(after delay: TimeInterval) {
        if delay == 0 {
            profileWork.flushTask?.cancel()
            profileWork.flushTask = nil
        }
        guard profileWork.flushTask == nil else { return }
        profileWork.flushTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            self.profileWork.flushTask = nil
            await self.flushProfiles()
        }
    }

    /// Checks the dirty peers and hands the engine what each needs, within the hourly limit:
    /// the photo to an eligible peer that does not have the current one, an invalidation to a
    /// peer that had a photo and lost access, a request to a peer this device knows nothing
    /// about. A pending photo that is no longer right is stopped first. Changes schedule it by
    /// themselves after a short pause; calling it sends what is due at once.
    public func flushProfiles() async {
        guard isEngineRunning, profileWork.isResumed, identityDeletion.isIdentityActive,
              let engine = engine as? any ProfilePhotoHandling else { return }
        let time = now()
        store.mutateProfiles { ledger in
            ledger.pending.removeAll { time >= $0.retryUntil }
            ledger.sentTimes.removeAll { time.timeIntervalSince($0) >= 3600 }
        }
        var toSend: [PendingProfileMessage] = []
        var toStop: [UUID] = []
        let peers = profileWork.dirtyPeers.union(profileWork.requestPeers).sorted { $0.hex < $1.hex }
        for peer in peers {
            guard store.profileLedger.sentTimes.count < Self.profileMessagesPerHour else { break }
            profileWork.dirtyPeers.remove(peer)
            for pending in plan(for: peer, at: time, stopping: &toStop) {
                toSend.append(pending)
            }
        }
        // Saved before the engine has them, so a relaunch hands back the same messages.
        saveNow()
        for id in toStop {
            await stopEngineSending(id: id)
        }
        for pending in toSend {
            // The grant is checked once more right before the engine gets a photo.
            if pending.kind == .photo, !stillWanted(pending) {
                dropPending(pending.id)
                continue
            }
            guard let payload = payload(of: pending) else {
                dropPending(pending.id)
                continue
            }
            await engine.sendProfileMessage(
                id: pending.id, to: pending.peer, payload: payload, issuedAt: pending.issuedAt, retryUntil: pending.retryUntil
            )
        }
        if !profileWork.dirtyPeers.isEmpty || !profileWork.requestPeers.isEmpty {
            let oldest = store.profileLedger.sentTimes.min() ?? time
            scheduleProfileFlush(after: max(1, oldest.addingTimeInterval(3600).timeIntervalSince(time)))
        }
    }

    /// What one peer needs now, recorded as pending; pending photos that are no longer right are
    /// added to `stopping` and dropped.
    private func plan(for peer: Data, at time: Date, stopping: inout [UUID]) -> [PendingProfileMessage] {
        var created: [PendingProfileMessage] = []
        let ledger = store.profileLedger
        let shared = ledger.shared.first { $0.peer == peer }
        let pendingForPeer = ledger.pending.filter { $0.peer == peer && $0.kind != .request }
        let resendPhoto = profileWork.resendPhoto.remove(peer) != nil
        let resendInvalidation = profileWork.resendInvalidation.remove(peer) != nil
        if isBlocked(peer) {
            // Blocked: whatever was on its way stops, and nothing new is sent, not even an
            // invalidation (which would be a signal). Unblocking resumes the checks on the next
            // exchange only.
            for pending in store.profileLedger.pending where pending.peer == peer {
                stopping.append(pending.id)
                dropPending(pending.id)
            }
            profileWork.requestPeers.remove(peer)
            return created
        }
        if isProfileEligible(peer), let own = ledger.own {
            for pending in pendingForPeer where pending.kind == .invalidation || pending.digest != own.digest {
                stopping.append(pending.id)
                dropPending(pending.id)
            }
            let current = shared?.digest == own.digest
            if !current || resendPhoto {
                let hasPending = store.profileLedger.pending.contains { $0.peer == peer && $0.kind == .photo }
                if !hasPending || resendPhoto {
                    for pending in store.profileLedger.pending where pending.peer == peer && pending.kind == .photo {
                        stopping.append(pending.id)
                        dropPending(pending.id)
                    }
                    created.append(record(.photo, to: peer, digest: own.digest, at: time))
                }
            }
        } else {
            // Recheck: a photo on its way to a peer that lost access is stopped.
            var hadPendingPhoto = false
            for pending in pendingForPeer where pending.kind == .photo {
                stopping.append(pending.id)
                dropPending(pending.id)
                hadPendingPhoto = true
            }
            let hasPendingInvalidation = store.profileLedger.pending.contains { $0.peer == peer && $0.kind == .invalidation }
            let hadPhoto = shared?.digest != nil || hadPendingPhoto
            if (hadPhoto && !hasPendingInvalidation) || (resendInvalidation && !hasPendingInvalidation) {
                if supportsProfilePhotos(peer) {
                    created.append(record(.invalidation, to: peer, digest: nil, at: time))
                }
            }
        }
        if profileWork.requestPeers.remove(peer) != nil {
            let asked = store.profileLedger.requests.first { $0.peer == peer }?.at
            let known = store.profileLedger.received.contains { $0.peer == peer }
            if !known, supportsProfilePhotos(peer), asked.map({ time.timeIntervalSince($0) >= Self.profileRequestInterval }) ?? true {
                created.append(record(.request, to: peer, digest: nil, at: time))
            }
        }
        return created
    }

    /// Creates and records a pending profile message (and the share it makes).
    private func record(_ kind: PendingProfileMessage.Kind, to peer: Data, digest: Data?, at time: Date) -> PendingProfileMessage {
        var revision: UInt64 = 0
        store.mutateProfiles { ledger in
            if kind != .request {
                let milliseconds = UInt64(max(0, time.timeIntervalSince1970 * 1000))
                revision = min(max(ledger.revisionCounter + 1, milliseconds), LXMFProfilePhoto.maximumRevision)
                ledger.revisionCounter = revision
                ledger.shared.removeAll { $0.peer == peer }
                ledger.shared.append(ProfileShareRecord(peer: Data(peer), digest: digest, revision: revision))
            } else {
                ledger.requests.removeAll { $0.peer == peer }
                ledger.requests.append(ProfileRequestRecord(peer: Data(peer), at: time))
            }
        }
        if kind == .request {
            revision = store.profileLedger.received.first { $0.peer == peer }?.revision ?? 0
        }
        let pending = PendingProfileMessage(
            id: UUID(), peer: Data(peer), kind: kind, revision: revision, digest: digest, issuedAt: time.asStored,
            retryUntil: time.addingTimeInterval(Self.profileMessageWindow)
        )
        store.mutateProfiles { ledger in
            ledger.pending.append(pending)
            ledger.sentTimes.append(time)
        }
        return pending
    }

    /// Whether a pending message is still right: a photo only to an eligible peer and for the
    /// current photo, an invalidation only to a peer that is not eligible.
    private func stillWanted(_ pending: PendingProfileMessage) -> Bool {
        guard !isBlocked(pending.peer) else { return false }
        switch pending.kind {
        case .photo:
            return isProfileEligible(pending.peer) && pending.digest == store.profileLedger.own?.digest
        case .invalidation:
            return !isProfileEligible(pending.peer)
        case .request:
            return true
        }
    }

    /// The payload of a pending message; nil when the photo it names is gone.
    private func payload(of pending: PendingProfileMessage) -> ProfilePayload? {
        switch pending.kind {
        case .photo:
            let files = store.profilePhotoFiles
            guard let data = files.read(files.ownPhoto), ProfilePhotoImaging.digest(data) == pending.digest else { return nil }
            return .photo(revision: pending.revision, image: data)
        case .invalidation:
            return .invalidation(revision: pending.revision)
        case .request:
            return .request(heldRevision: pending.revision)
        }
    }

    /// Forgets a pending message that the engine finished.
    private func finishPending(_ id: UUID) {
        store.mutateProfiles { ledger in
            ledger.pending.removeAll { $0.id == id }
        }
    }

    /// Forgets a pending message that is abandoned before it finished. A copy of an abandoned
    /// photo may have got through: its peer is left with an unknown share, so that it gets the
    /// current photo if eligible, else an invalidation.
    private func dropPending(_ id: UUID) {
        store.mutateProfiles { ledger in
            guard let pending = ledger.pending.first(where: { $0.id == id }) else { return }
            ledger.pending.removeAll { $0.id == id }
            if pending.kind == .photo,
               let index = ledger.shared.firstIndex(where: { $0.peer == pending.peer && $0.revision == pending.revision }) {
                ledger.shared[index].digest = Data([0])
            }
        }
    }
}
