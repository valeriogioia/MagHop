// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The owner's status being edited: Settings → Edit profile → Personal status. Save commits the
/// text and the audience together (`MessengerModel.saveStatusDraft(_:)`); Cancel discards the
/// draft and changes nothing.
public struct PersonalStatusDraft: Equatable, Sendable {
    /// The text as typed or pasted, line breaks included; measured after normalization.
    public var text: String
    /// The audience chosen in the editor.
    public var audience: StatusAudience
    /// The saved status the draft started from.
    public let original: OwnPersonalStatus

    /// A draft of the saved status.
    public init(_ original: OwnPersonalStatus) {
        self.original = original
        text = original.text
        audience = original.audience
    }

    /// The counter, the limit and the correction for the current text.
    public var measure: StatusDraftMeasure {
        StatusDraftMeasure(text)
    }

    /// Whether Save is enabled: the text fits. Empty or whitespace-only text saves a removal.
    public var canSave: Bool {
        measure.fits
    }

    /// Whether Save would change the saved text or audience.
    public var hasChanges: Bool {
        LXMFPersonalStatus.prepareOwn(text) != original.text || audience != original.audience
    }

    /// Selects a suggestion: it replaces the draft text.
    public mutating func applySuggestion(_ suggestion: String) {
        text = suggestion
    }

    /// Clear: empties the draft text.
    public mutating func clear() {
        text = ""
    }
}

/// The personal status work of the app model that does not persist.
struct StatusWork {
    /// The pending flush.
    var flushTask: Task<Void, Never>?
    /// The pending removal of the earliest public status to expire.
    var expiryTask: Task<Void, Never>?
    /// Peers whose share must be checked at the next flush.
    var dirtyPeers: Set<Data> = []
    /// Peers that asked for our status: send it again even when it was already sent.
    var resendStatus: Set<Data> = []
    /// Peers that asked while our status was on its way to them: they get it again if that fails.
    var askedMeanwhile: Set<Data> = []
    /// Peers that may hold a status they may no longer see: send a removal again.
    var resendRemoval: Set<Data> = []
    /// Peers that showed support and whose status this device never heard about: ask once.
    var requestPeers: Set<Data> = []
    /// Messages with the status marker whose signature was not verified yet: hash to sender.
    var awaitingSignature: [Data: Data] = [:]
    /// Whether the engine started and the pending status messages went back to it.
    var isResumed = false
    /// What the engine's announces were last told to say about our status.
    var announced = AnnouncedStatus.none
    /// The latest hand-over of it: they reach the engine in their order.
    var announcedTask: Task<Void, Never>?
}

/// Personal statuses in the app model: the owner's status and audience, sharing it with eligible
/// MagHop peers, and the private and public statuses of peers.
///
/// With Everyone our announces carry the status, and the people in the owner's contacts or chats get
/// it in a message as well. A copy says whether the announces carry the text too: then a clear heard
/// in an announce takes it away even when the removal is lost. So when the audience becomes Everyone
/// or stops being it, those who may still see the text get a new copy.
///
/// A peer is eligible when the owner has a status, the audience is not Nobody, the peer's MagHop
/// was seen to read statuses (the marker at version 2 on a verified message, or a status message),
/// and the peer is a saved contact (My Contacts), someone the owner messaged (Everyone I chat with)
/// or either of them (Everyone; messaged means an outgoing message in the conversation; an incoming message, an announce or a path alone
/// never qualifies). The eligibility is checked again right before every status message goes to
/// the engine, after a relaunch too; a peer that lost it gets its pending status stopped and a
/// versioned removal instead. Status messages never touch the conversations: no chat item,
/// notification, unread count, receipt or reordering.
extension MessengerModel {
    /// How long a status message keeps trying, also across relaunches.
    public static let statusMessageWindow: TimeInterval = 24 * 3600
    /// Most status messages created per hour.
    public static let statusMessagesPerHour = 30
    /// Least time between two requests for the same peer's status.
    public static let statusRequestInterval: TimeInterval = 7 * 24 * 3600
    /// How long a public status shows after the last valid announce that carried it.
    public static let publicStatusLifetime: TimeInterval = 24 * 3600
    /// The suggestions of the editor, in order: selecting one replaces the draft.
    public static let statusSuggestions = ["Available", "Busy", "Away", "Back later"]
    /// How long saves and changes are collected before status messages go out.
    static let statusCoalescingDelay: TimeInterval = 2

    // MARK: - Owner

    /// A draft of the saved status, for the editor.
    public func makeStatusDraft() -> PersonalStatusDraft {
        PersonalStatusDraft(ownStatus)
    }

    /// Measures a draft for the editor: the exact byte count from 40 bytes, whether it fits, and
    /// how many trailing characters to remove when it does not.
    public func statusDraftMeasure(_ text: String) -> StatusDraftMeasure {
        StatusDraftMeasure(text)
    }

    /// Save: commits the draft's text and audience together.
    ///
    /// - Returns: false, changing nothing, when the text is over the limit.
    @discardableResult
    public func saveStatusDraft(_ draft: PersonalStatusDraft) -> Bool {
        saveOwnStatus(text: draft.text, audience: draft.audience)
    }

    /// Saves the owner's status text and audience together. Empty or whitespace-only text clears
    /// the status, which sends a versioned removal to the peers that had it; narrowing the
    /// audience withdraws it from the peers that lose access. Rapid saves are coalesced. There is
    /// no automatic expiry.
    ///
    /// - Returns: false, changing nothing, when the text is over the limit.
    @discardableResult
    public func saveOwnStatus(text: String, audience: StatusAudience) -> Bool {
        guard let prepared = LXMFPersonalStatus.prepareOwn(text) else { return false }
        let ledger = store.statusLedger
        guard prepared != ledger.own.text || audience != ledger.own.audience else { return true }
        let time = now()
        store.mutateStatuses { ledger in
            let changesCopies = prepared != ledger.own.text || (audience == .everyone) != (ledger.own.audience == .everyone)
            if changesCopies, !prepared.isEmpty {
                ledger.ownVersion += 1
            }
            ledger.own = OwnPersonalStatus(text: prepared, audience: audience, updatedAt: time)
            ledger.noteOwnStatus()
        }
        ownStatus = store.statusLedger.own
        // Saved before an announce can carry it, so that its clear is never forgotten.
        saveNow()
        updateAnnouncedStatus()
        markAllStatusPeersDirty()
        scheduleStatusFlush(after: Self.statusCoalescingDelay)
        return true
    }

    /// Clears the owner's status, keeping the audience.
    public func clearOwnStatus() {
        saveOwnStatus(text: "", audience: ownStatus.audience)
    }

    // MARK: - Peers

    /// The status to show for a peer at `date` (now by default), or nil: a public status heard less
    /// than 24 hours ago or the one of a hidden message. Both are kept only while they have the same
    /// text, which then shows as public. Missing, expired, revoked or invalid statuses leave no
    /// placeholder.
    public func personalStatus(for destination: Data, at date: Date? = nil) -> PeerPersonalStatus? {
        // A blocked contact's status, private or public, disappears from every view.
        guard !isBlocked(destination) else { return nil }
        let held = privateStatuses[destination]
        guard let status = publicStatuses[destination], status.age(at: date ?? now()) < Self.publicStatusLifetime,
              held.map({ $0.text == status.text }) ?? true else { return held }
        return status
    }

    /// Whether a peer's MagHop was seen to read personal statuses. Not shown to the user.
    func supportsPersonalStatus(_ destination: Data) -> Bool {
        store.statusLedger.support.contains { $0.destination == destination }
    }

    /// Whether the owner sent a message to a peer (first, or as a reply).
    func hasMessaged(_ peer: Data) -> Bool {
        store.messages(with: peer).contains { $0.direction == .outbound }
    }

    /// Whether the owner's status may be sent to a peer now.
    func isStatusEligible(_ peer: Data) -> Bool {
        let ledger = store.statusLedger
        guard peer.count == 16, peer != engine.ownDestination, ledger.own.hasText, supportsPersonalStatus(peer), !isBlocked(peer) else {
            return false
        }
        switch ledger.own.audience {
        case .nobody: return false
        case .everyone: return savedContacts.contains(peer) || hasMessaged(peer)
        case .contacts: return savedContacts.contains(peer)
        case .chats: return hasMessaged(peer)
        }
    }

    /// The owner messaged a peer: with Everyone or Everyone I chat with, it may now get the status.
    func noteStatusConversation(with peer: Data) {
        let audience = store.statusLedger.own.audience
        guard audience == .chats || audience == .everyone, supportsPersonalStatus(peer) else { return }
        statusWork.dirtyPeers.insert(peer)
        scheduleStatusFlush(after: Self.statusCoalescingDelay)
    }

    /// Saved contacts were added or removed: with My Contacts or Everyone, they gain or lose the message.
    func noteStatusContactsChanged(_ peers: Set<Data>) {
        guard !peers.isEmpty else { return }
        statusWork.dirtyPeers.formUnion(peers)
        scheduleStatusFlush(after: 0)
    }

    // MARK: - Lifecycle

    /// Loads the owner's status and the peers' statuses, leaving out expired public ones.
    func loadStatuses() {
        let ledger = store.statusLedger
        ownStatus = ledger.own
        var privates: [Data: PeerPersonalStatus] = [:]
        for record in ledger.received {
            privates[record.peer] = record.status
        }
        privateStatuses = privates
        prunePublicStatuses()
    }

    /// Before the engine starts: which messages carry the status marker, and what our announces say
    /// about our status.
    func prepareStatusesForStart() async {
        guard let engine = engine as? any PersonalStatusHandling else { return }
        await engine.setPersonalStatusMarker(since: store.statusesAvailableSince)
        updateAnnouncedStatus()
        await statusWork.announcedTask?.value
    }

    /// Tells the engine what our next announces say about our status, when that changed. A clear that
    /// was out for its time is forgotten.
    func updateAnnouncedStatus() {
        guard let engine = engine as? any PersonalStatusHandling else { return }
        let status = store.statusLedger.announcedStatus(at: now())
        if status == .none {
            store.mutateStatuses { $0.publicShare = nil }
        }
        guard status != statusWork.announced else { return }
        statusWork.announced = status
        let earlier = statusWork.announcedTask
        statusWork.announcedTask = Task {
            await earlier?.value
            await engine.setAnnouncedStatus(status)
        }
    }

    /// An announce with the clear of our public status left: the announces of a day carry it from then on.
    private func noteStatusClearAnnounced(at time: Date) {
        guard let share = store.statusLedger.publicShare, !store.statusLedger.own.isPublic,
              share.clearedAt.map({ $0 > time }) ?? true else { return }
        store.mutateStatuses { $0.publicShare?.clearedAt = time }
        saveNow()
        updateAnnouncedStatus()
    }

    /// After the engine started: the pending status messages that are still right go back to it
    /// (identical), the others are dropped; then every peer is checked again.
    func resumeStatuses() async {
        guard let engine = engine as? any PersonalStatusHandling else { return }
        statusWork.isResumed = true
        let time = now()
        store.mutateStatuses { ledger in
            ledger.pending.removeAll { time >= $0.retryUntil }
        }
        var resumed: [PendingStatusMessage] = []
        for pending in store.statusLedger.pending {
            if stillWanted(pending) {
                resumed.append(pending)
            } else {
                dropPendingStatus(pending.id)
            }
        }
        saveNow()
        for pending in resumed {
            if let payload = payload(of: pending) {
                await engine.sendStatusMessage(
                    id: pending.id, to: pending.peer, payload: payload, issuedAt: pending.issuedAt, retryUntil: pending.retryUntil
                )
            }
        }
        markAllStatusPeersDirty()
        await flushStatuses()
    }

    // MARK: - Events

    /// Applies the status side of an engine event. Returns true when the event concerned only
    /// personal statuses (it needs no other handling).
    func handleStatusEvent(_ event: MessengerEvent) -> Bool {
        switch event {
        case .statusMessage(let message):
            applyStatusMessage(message)
            return true
        case .outbound(let id, let status):
            guard let pending = store.statusLedger.pending.first(where: { $0.id == id }) else { return false }
            switch status {
            case .delivered, .storedForDelivery:
                if pending.kind == .status { statusWork.askedMeanwhile.remove(pending.peer) }
                finishPendingStatus(id)
                scheduleSave()
            case .failed, .relayFailed:
                finishPendingStatus(id)
                // A status that failed is as if never sent; a removal that failed is sent again
                // the next time the peer is checked.
                switch pending.kind {
                case .status:
                    store.mutateStatuses { ledger in
                        ledger.shared.removeAll { $0.peer == pending.peer && $0.revision == pending.revision }
                    }
                    if statusWork.askedMeanwhile.remove(pending.peer) != nil {
                        statusWork.resendStatus.insert(pending.peer)
                        statusWork.dirtyPeers.insert(pending.peer)
                        scheduleStatusFlush(after: Self.statusCoalescingDelay)
                    }
                case .removal:
                    statusWork.resendRemoval.insert(pending.peer)
                case .request:
                    break
                }
                scheduleSave()
            default:
                break
            }
            return true
        case .outboundAttempt(let id, _), .outboundSchedule(let id, _), .outboundRoute(let id, _):
            return store.statusLedger.pending.contains { $0.id == id }
        case .received(let inbound):
            noteReceivedForStatuses(inbound)
            return false
        case .signatureUpdated(let messageHash, let signature):
            if let source = statusWork.awaitingSignature.removeValue(forKey: messageHash), signature == .valid {
                noteStatusSupport(source)
            }
            return false
        case .peer(let announcement):
            applyPublicStatus(of: announcement)
            return false
        case .olderPublicStatus(let announcement):
            applyPublicStatus(of: announcement)
            return true
        case .statusClearAnnounced(let time):
            noteStatusClearAnnounced(at: time)
            return true
        default:
            return false
        }
    }

    /// Notes a received message that carries the status marker; one whose signature is not
    /// verified yet waits for the verdict.
    private func noteReceivedForStatuses(_ inbound: InboundMessage) {
        guard inbound.supportsPersonalStatus, inbound.source != engine.ownDestination else { return }
        switch inbound.signature {
        case .valid:
            noteStatusSupport(inbound.source)
        case .unknownSender:
            statusWork.awaitingSignature[inbound.messageHash] = inbound.source
            if statusWork.awaitingSignature.count > 256, let any = statusWork.awaitingSignature.keys.first {
                statusWork.awaitingSignature[any] = nil
            }
        case .invalid:
            break
        }
    }

    /// Records that a verified message from `source` carried the status marker: its share is
    /// checked, and its status is asked for when this device never heard about it.
    private func noteStatusSupport(_ source: Data) {
        recordStatusSupport(source)
        if !store.statusLedger.received.contains(where: { $0.peer == source }) {
            statusWork.requestPeers.insert(source)
        }
        statusWork.dirtyPeers.insert(source)
        scheduleStatusFlush(after: Self.statusCoalescingDelay)
    }

    /// Records support of a peer once.
    private func recordStatusSupport(_ source: Data) {
        guard source.count == 16, !supportsPersonalStatus(source) else { return }
        store.mutateStatuses { $0.support.append(StatusSupportEntry(destination: Data(source), since: now())) }
        scheduleSave()
    }

    /// Applies a status message with a valid signature. Statuses and removals older than what was
    /// accepted from that owner are ignored, so a late status never comes back after a removal. A
    /// status drops an older public one with another text, and a removal every older one. Where an
    /// announce already told something newer, only the revision is kept.
    func applyStatusMessage(_ message: IncomingStatusMessage) {
        let source = message.source
        guard source.count == 16, source != engine.ownDestination else { return }
        recordStatusSupport(source)
        statusWork.dirtyPeers.insert(source)
        let accepted = store.statusLedger.received.first { $0.peer == source }?.revision ?? 0
        switch message.payload {
        case .status(let revision, let text, let isPublic):
            // Checked again: the event may come from another engine than ours.
            guard revision > accepted, revision <= LXMFPersonalStatus.maximumRevision,
                  case .text(let clean) = LXMFPersonalStatus.sanitizeReceived(Data(text.utf8)) else { break }
            var record = ReceivedStatusRecord(
                peer: Data(source), revision: revision, text: clean, receivedAt: message.receivedAt, isPublic: isPublic ? true : nil
            )
            let ledger = store.statusLedger
            if let announced = ledger.publicStatuses.first(where: { $0.peer == source }), announced.text != clean {
                if announced.second >= record.second {
                    record.text = nil
                } else {
                    dropPublicStatus(of: source)
                }
            }
            if isPublic, let clear = ledger.publicClears?.first(where: { $0.peer == source }), clear.second >= record.second {
                record.text = nil
            }
            keepReceivedStatus(record)
            saveNow()
        case .removal(let revision):
            guard revision > accepted, revision <= LXMFPersonalStatus.maximumRevision else { break }
            let record = ReceivedStatusRecord(peer: Data(source), revision: revision, text: nil, receivedAt: message.receivedAt)
            keepReceivedStatus(record)
            // One announced after it is not meant: the owner only took back the message.
            if let announced = store.statusLedger.publicStatuses.first(where: { $0.peer == source }), announced.second <= record.second {
                dropPublicStatus(of: source)
            }
            saveNow()
        case .request(let held):
            if isStatusEligible(source) {
                let ledger = store.statusLedger
                let shared = ledger.shared.first { $0.peer == source }
                let isOnItsWay = ledger.pending.contains {
                    $0.peer == source && $0.kind == .status && $0.version == ledger.ownVersion && now() < $0.retryUntil
                }
                if isOnItsWay {
                    // Two people who meet send their status and ask for the other's at the same time:
                    // the one on its way is the answer.
                    statusWork.askedMeanwhile.insert(source)
                } else if shared?.version != ledger.ownVersion || shared?.revision != held {
                    statusWork.resendStatus.insert(source)
                }
            } else if held > 0 {
                statusWork.resendRemoval.insert(source)
            }
        }
        scheduleStatusFlush(after: Self.statusCoalescingDelay)
    }

    /// Records what was accepted from an owner.
    private func keepReceivedStatus(_ record: ReceivedStatusRecord) {
        store.mutateStatuses { ledger in
            ledger.received.removeAll { $0.peer == record.peer }
            ledger.received.append(record)
        }
        privateStatuses[record.peer] = record.status
    }

    /// Forgets the text a message brought: an announce told something newer. The revision stays.
    private func dropReceivedText(of peer: Data) {
        guard var record = store.statusLedger.received.first(where: { $0.peer == peer }), record.text != nil else { return }
        record.text = nil
        keepReceivedStatus(record)
    }

    /// Forgets the public status of a peer.
    private func dropPublicStatus(of peer: Data) {
        store.mutateStatuses { $0.publicStatuses.removeAll { $0.peer == peer } }
        publicStatuses[peer] = nil
    }

    /// Applies the public status extension of a valid announce: a status is kept 24 hours from when
    /// the announce was heard, an explicit clear removes it, and an announce without a valid
    /// extension, as every one by radio, changes nothing.
    ///
    /// An announce older than the latest status, clear or removal of that person never brings a text
    /// back. A newer one takes away the text of an earlier message when it has another one, or when it
    /// is a clear and the message said that its text is public. A clear leaves other messages alone:
    /// with a narrower audience the text stays for the people in it.
    func applyPublicStatus(of announcement: PeerAnnouncement) {
        let peer = announcement.destination
        guard peer.count == 16, peer != engine.ownDestination else { return }
        let ledger = store.statusLedger
        var record = PublicStatusRecord(peer: Data(peer), text: "", heardAt: announcement.heardAt, emittedAt: announcement.emittedAt)
        let known = ledger.publicStatuses.first { $0.peer == peer }
        let clear = ledger.publicClears?.first { $0.peer == peer }
        let received = ledger.received.first { $0.peer == peer }
        if let known, known.second > record.second { return }
        switch announcement.publicStatus {
        case .absent, .invalid:
            return
        case .cleared:
            guard clear.map({ $0.second < record.second }) ?? true else { return }
            let shown = personalStatus(for: peer)
            dropPublicStatus(of: peer)
            if let received, received.isPublic == true, received.second <= record.second { dropReceivedText(of: peer) }
            store.mutateStatuses { ledger in
                ledger.publicClears = (ledger.publicClears ?? []).filter { $0.peer != peer } + [record]
            }
            // What was taken away must not be back after a crash.
            if personalStatus(for: peer) != shown { saveNow() }
        case .text(let text):
            guard now().timeIntervalSince(record.heardAt) < Self.publicStatusLifetime,
                  clear.map({ $0.second < record.second }) ?? true,
                  case .text(let clean) = LXMFPersonalStatus.sanitizeReceived(Data(text.utf8)) else { return }
            if let received, received.text != clean {
                guard received.second < record.second || received.text != nil && received.second == record.second else { return }
                dropReceivedText(of: peer)
            }
            record.text = clean
            if let known { record.heardAt = max(record.heardAt, known.heardAt) }
            guard known != record else { return }
            store.mutateStatuses { ledger in
                ledger.publicStatuses.removeAll { $0.peer == peer }
                ledger.publicStatuses.append(record)
                ledger.publicClears?.removeAll { $0.peer == peer }
            }
            publicStatuses[peer] = PeerPersonalStatus(text: clean, provenance: .publicAnnounce, updatedAt: record.heardAt)
        }
        prunePublicStatuses()
        scheduleSave()
    }

    /// Forgets the public statuses older than `publicStatusLifetime`, and schedules the next one
    /// to go when it expires.
    func prunePublicStatuses() {
        let time = now()
        let lifetime = Self.publicStatusLifetime
        store.mutateStatuses { ledger in
            ledger.publicStatuses.removeAll { time.timeIntervalSince($0.heardAt) >= lifetime }
            ledger.publicClears?.removeAll { time.timeIntervalSince($0.heardAt) >= lifetime }
        }
        var statuses: [Data: PeerPersonalStatus] = [:]
        for record in store.statusLedger.publicStatuses {
            statuses[record.peer] = PeerPersonalStatus(text: record.text, provenance: .publicAnnounce, updatedAt: record.heardAt)
        }
        if statuses != publicStatuses {
            publicStatuses = statuses
        }
        statusWork.expiryTask?.cancel()
        statusWork.expiryTask = nil
        guard let oldest = store.statusLedger.publicStatuses.map(\.heardAt).min() else { return }
        let delay = max(1, oldest.addingTimeInterval(lifetime).timeIntervalSince(time))
        statusWork.expiryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.prunePublicStatuses()
            self.scheduleSave()
        }
    }

    // MARK: - Sending

    /// Checks every peer that reads statuses or was sent something at the next flush.
    private func markAllStatusPeersDirty() {
        let ledger = store.statusLedger
        statusWork.dirtyPeers.formUnion(ledger.support.map(\.destination))
        statusWork.dirtyPeers.formUnion(ledger.shared.map(\.peer))
    }

    /// Flushes after `delay`, unless a flush is already scheduled; 0 flushes at once.
    func scheduleStatusFlush(after delay: TimeInterval) {
        if delay == 0 {
            statusWork.flushTask?.cancel()
            statusWork.flushTask = nil
        }
        guard statusWork.flushTask == nil else { return }
        statusWork.flushTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            self.statusWork.flushTask = nil
            await self.flushStatuses()
        }
    }

    /// Checks the dirty peers and hands the engine what each needs, within the hourly limit: the
    /// status to an eligible peer that does not have the current one, a removal to a peer that had
    /// it and lost access (or after a clear), a request to a peer this device knows nothing about.
    /// A pending status that is no longer right is stopped first. Changes schedule it by
    /// themselves after a short pause; calling it sends what is due at once.
    public func flushStatuses() async {
        guard isEngineRunning, statusWork.isResumed, identityDeletion.isIdentityActive,
              let engine = engine as? any PersonalStatusHandling else { return }
        let time = now()
        store.mutateStatuses { ledger in
            ledger.pending.removeAll { time >= $0.retryUntil }
            ledger.sentTimes.removeAll { time.timeIntervalSince($0) >= 3600 }
        }
        var toSend: [PendingStatusMessage] = []
        var toStop: [UUID] = []
        let peers = statusWork.dirtyPeers.union(statusWork.requestPeers).sorted { $0.hex < $1.hex }
        for peer in peers {
            guard store.statusLedger.sentTimes.count < Self.statusMessagesPerHour else { break }
            statusWork.dirtyPeers.remove(peer)
            toSend += plan(for: peer, at: time, stopping: &toStop)
        }
        // Saved before the engine has them, so a relaunch hands back the same messages.
        saveNow()
        for id in toStop {
            await engine.stopSending(id: id)
        }
        for pending in toSend {
            // The audience is checked once more right before the engine gets a status.
            guard stillWanted(pending), let payload = payload(of: pending) else {
                dropPendingStatus(pending.id)
                continue
            }
            await engine.sendStatusMessage(
                id: pending.id, to: pending.peer, payload: payload, issuedAt: pending.issuedAt, retryUntil: pending.retryUntil
            )
        }
        if !statusWork.dirtyPeers.isEmpty || !statusWork.requestPeers.isEmpty {
            let oldest = store.statusLedger.sentTimes.min() ?? time
            scheduleStatusFlush(after: max(1, oldest.addingTimeInterval(3600).timeIntervalSince(time)))
        }
    }

    /// What one peer needs now, recorded as pending; pending statuses that are no longer right are
    /// added to `stopping` and dropped.
    private func plan(for peer: Data, at time: Date, stopping: inout [UUID]) -> [PendingStatusMessage] {
        var created: [PendingStatusMessage] = []
        let ledger = store.statusLedger
        let shared = ledger.shared.first { $0.peer == peer }
        let pendingForPeer = ledger.pending.filter { $0.peer == peer && $0.kind != .request }
        let resendStatus = statusWork.resendStatus.remove(peer) != nil
        let resendRemoval = statusWork.resendRemoval.remove(peer) != nil
        if isBlocked(peer) {
            // Blocked: pending statuses stop and nothing new is sent, not even a removal.
            for pending in store.statusLedger.pending where pending.peer == peer {
                stopping.append(pending.id)
                dropPendingStatus(pending.id)
            }
            statusWork.requestPeers.remove(peer)
            return created
        }
        if isStatusEligible(peer) {
            let version = ledger.ownVersion
            // Coalescing: a removal or an older status on its way is replaced by the latest one.
            for pending in pendingForPeer where pending.kind == .removal || pending.version != version {
                stopping.append(pending.id)
                dropPendingStatus(pending.id)
            }
            let hasPending = store.statusLedger.pending.contains { $0.peer == peer && $0.kind == .status }
            if shared?.version != version || resendStatus, !hasPending || resendStatus {
                for pending in store.statusLedger.pending where pending.peer == peer && pending.kind == .status {
                    stopping.append(pending.id)
                    dropPendingStatus(pending.id)
                }
                created.append(record(.status, to: peer, at: time))
            }
        } else {
            // Recheck: a status on its way to a peer that lost access is stopped.
            var hadPendingStatus = false
            for pending in pendingForPeer where pending.kind == .status {
                stopping.append(pending.id)
                dropPendingStatus(pending.id)
                hadPendingStatus = true
            }
            let hasPendingRemoval = store.statusLedger.pending.contains { $0.peer == peer && $0.kind == .removal }
            let hadStatus = store.statusLedger.shared.first { $0.peer == peer }?.version != nil || hadPendingStatus
            if (hadStatus || resendRemoval), !hasPendingRemoval, supportsPersonalStatus(peer) {
                created.append(record(.removal, to: peer, at: time))
            }
        }
        if statusWork.requestPeers.remove(peer) != nil {
            let asked = store.statusLedger.requests.first { $0.peer == peer }?.at
            let known = store.statusLedger.received.contains { $0.peer == peer }
            if !known, supportsPersonalStatus(peer), asked.map({ time.timeIntervalSince($0) >= Self.statusRequestInterval }) ?? true {
                created.append(record(.request, to: peer, at: time))
            }
        }
        return created
    }

    /// Creates and records a pending status message (and the share it makes).
    private func record(_ kind: PendingStatusMessage.Kind, to peer: Data, at time: Date) -> PendingStatusMessage {
        var revision: UInt64 = 0
        var version: UInt64?
        var text: String?
        var isPublic: Bool?
        store.mutateStatuses { ledger in
            switch kind {
            case .status, .removal:
                let milliseconds = UInt64(max(0, time.timeIntervalSince1970 * 1000))
                revision = min(max(ledger.revisionCounter + 1, milliseconds), LXMFPersonalStatus.maximumRevision)
                ledger.revisionCounter = revision
                if kind == .status {
                    version = ledger.ownVersion
                    text = ledger.own.text
                    isPublic = ledger.own.isPublic ? true : nil
                }
                ledger.shared.removeAll { $0.peer == peer }
                ledger.shared.append(StatusShareRecord(peer: Data(peer), version: version, revision: revision))
            case .request:
                revision = ledger.received.first { $0.peer == peer }?.revision ?? 0
                ledger.requests.removeAll { $0.peer == peer }
                ledger.requests.append(StatusRequestRecord(peer: Data(peer), at: time))
            }
        }
        let pending = PendingStatusMessage(
            id: UUID(), peer: Data(peer), kind: kind, revision: revision, version: version, text: text, isPublic: isPublic,
            issuedAt: time.asStored, retryUntil: time.addingTimeInterval(Self.statusMessageWindow)
        )
        store.mutateStatuses { ledger in
            ledger.pending.append(pending)
            ledger.sentTimes.append(time)
        }
        return pending
    }

    /// Whether a pending message is still right: a status only to an eligible peer and for the
    /// current text, a removal only to a peer that is not eligible.
    private func stillWanted(_ pending: PendingStatusMessage) -> Bool {
        guard !isBlocked(pending.peer) else { return false }
        switch pending.kind {
        case .status:
            let ledger = store.statusLedger
            return isStatusEligible(pending.peer) && pending.version == ledger.ownVersion && pending.text == ledger.own.text
        case .removal:
            return !isStatusEligible(pending.peer)
        case .request:
            return true
        }
    }

    /// The payload of a pending message; nil when it is out of bounds.
    private func payload(of pending: PendingStatusMessage) -> StatusPayload? {
        switch pending.kind {
        case .status:
            guard let text = pending.text, !text.isEmpty else { return nil }
            return .status(revision: pending.revision, text: text, isPublic: pending.isPublic == true)
        case .removal:
            return .removal(revision: pending.revision)
        case .request:
            return .request(heldRevision: pending.revision)
        }
    }

    /// Forgets a pending message that the engine finished.
    private func finishPendingStatus(_ id: UUID) {
        store.mutateStatuses { ledger in
            ledger.pending.removeAll { $0.id == id }
        }
    }

    /// Forgets a pending message abandoned before it finished. A copy of an abandoned status may
    /// have got through: its peer is left with an unknown share (version 0), so that it gets the
    /// current status if eligible, else a removal.
    private func dropPendingStatus(_ id: UUID) {
        store.mutateStatuses { ledger in
            guard let pending = ledger.pending.first(where: { $0.id == id }) else { return }
            ledger.pending.removeAll { $0.id == id }
            if pending.kind == .status,
               let index = ledger.shared.firstIndex(where: { $0.peer == pending.peer && $0.revision == pending.revision }) {
                ledger.shared[index].version = 0
            }
        }
    }
}
