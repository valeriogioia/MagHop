// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// What this device last handed to the engine for one peer: a status (`version` of the owner's
/// status) or a removal (`version` nil).
struct StatusShareRecord: Codable, Equatable, Sendable {
    /// The peer's `lxmf.delivery` destination.
    var peer: Data
    /// The `StatusLedger.ownVersion` of the status sent, or nil after a removal.
    var version: UInt64?
    /// The revision it carried.
    var revision: UInt64
}

/// A status message handed to the engine and not finished yet. It is handed again, identical,
/// after a relaunch, once the audience was checked again.
struct PendingStatusMessage: Codable, Equatable, Sendable {
    /// What it carries.
    enum Kind: String, Codable, Sendable {
        case status, removal, request
    }

    /// The id given to `PersonalStatusHandling.sendStatusMessage`.
    var id: UUID
    /// The recipient.
    var peer: Data
    /// What it carries.
    var kind: Kind
    /// The revision it names (the revision held, for a request).
    var revision: UInt64
    /// The owner's status version, for a status.
    var version: UInt64?
    /// The text, for a status: the message is rebuilt identical after a relaunch.
    var text: String?
    /// Whether the message says that our announces carry the text too, for a status.
    var isPublic: Bool?
    /// The LXMF timestamp.
    var issuedAt: Date
    /// When the engine stops trying.
    var retryUntil: Date
}

/// What this device accepted privately from one owner.
struct ReceivedStatusRecord: Codable, Equatable, Sendable {
    /// The owner's `lxmf.delivery` destination.
    var peer: Data
    /// The highest revision accepted: older statuses and removals are ignored.
    var revision: UInt64
    /// The text kept, or nil after a removal (a revocation).
    var text: String?
    /// When this device accepted it.
    var receivedAt: Date
    /// Whether the owner's announces carried the text too: then their clear is one for it as well.
    var isPublic: Bool?

    /// Second at which the owner sent it, by the owner's clock.
    var second: Int64 {
        // Our revisions are milliseconds since 1970. A smaller one, from before 2001, is no time.
        let sent = revision < 978_307_200_000 ? receivedAt.timeIntervalSince1970 : Double(revision) / 1000
        return StatusOrder.second(sent, arrival: receivedAt)
    }

    /// What to show: a text that everyone can see counts as public.
    var status: PeerPersonalStatus? {
        text.map { PeerPersonalStatus(text: $0, provenance: isPublic == true ? .publicAnnounce : .privateContact, updatedAt: receivedAt) }
    }
}

/// Which of two statuses of one person is newer. Messages and announces take different ways, so only
/// the time that their owner wrote into them counts, not when they arrive.
enum StatusOrder {
    /// The second of `sent` since 1970, as an announce holds it. A time more than a day after the
    /// arrival comes from a wrong clock: then the arrival counts.
    static func second(_ sent: TimeInterval, arrival: Date) -> Int64 {
        let arrived = arrival.timeIntervalSince1970
        let counted = sent.isFinite && sent <= arrived + 86_400 ? sent : arrived
        return Int64(min(max(0, counted), 1e15).rounded(.down))
    }
}

/// A public status extension heard in a peer's announce.
struct PublicStatusRecord: Codable, Equatable, Sendable {
    /// The peer's `lxmf.delivery` destination.
    var peer: Data
    /// The sanitized text.
    var text: String
    /// When the latest valid announce carrying it was heard.
    var heardAt: Date
    /// When that announce was made, by its owner's clock.
    var emittedAt: Date?

    /// Second at which the owner announced it, by the owner's clock.
    var second: Int64 {
        StatusOrder.second((emittedAt ?? heardAt).timeIntervalSince1970, arrival: heardAt)
    }
}

/// How far our own public status went, kept from the first announce that may carry it until its clear
/// is out for a day.
struct PublicStatusShare: Codable, Equatable, Sendable {
    /// When an announce with the clear left for the first time; nil before that, and while the
    /// status is public.
    var clearedAt: Date?

    /// How long our announces carry the clear.
    static let clearDuration: TimeInterval = 24 * 3600
}

/// A peer whose MagHop was seen to read personal statuses.
struct StatusSupportEntry: Codable, Equatable, Sendable {
    /// The peer's `lxmf.delivery` destination.
    var destination: Data
    /// When the support was first seen on a verified message.
    var since: Date
}

/// A request for a peer's status, to pace them.
struct StatusRequestRecord: Codable, Equatable, Sendable {
    /// The peer asked.
    var peer: Data
    /// When the request was made.
    var at: Date
}

/// The personal status bookkeeping the store keeps in `statuses.json`.
struct StatusLedger: Codable, Equatable, Sendable {
    /// The first launch of a version with personal statuses: messages written from then on carry
    /// the marker at the status version.
    var introducedAt: Date?
    /// The owner's saved status and audience.
    var own = OwnPersonalStatus()
    /// Grows with every save of a non-empty status: names the text a peer was sent.
    var ownVersion: UInt64 = 0
    /// The last revision used in a status or a removal.
    var revisionCounter: UInt64 = 0
    /// Peers seen to read personal statuses.
    var support: [StatusSupportEntry] = []
    /// What each peer was last sent.
    var shared: [StatusShareRecord] = []
    /// Status messages handed to the engine and not finished.
    var pending: [PendingStatusMessage] = []
    /// What was accepted privately from each owner.
    var received: [ReceivedStatusRecord] = []
    /// The public statuses heard in announces.
    var publicStatuses: [PublicStatusRecord] = []
    /// The latest request to each peer.
    var requests: [StatusRequestRecord] = []
    /// When the latest status messages were created, for the hourly limit.
    var sentTimes: [Date] = []
    // Optional, so that a file without them is read.
    /// Our own public status, when there is or was one.
    var publicShare: PublicStatusShare?
    /// The clears heard in announces, with an empty text, until they are a day old: an announce with the
    /// old text that arrives later changes nothing.
    var publicClears: [PublicStatusRecord]?

    /// Notes that the owner's status was saved: a public one may leave with the next announce.
    mutating func noteOwnStatus() {
        if own.isPublic { publicShare = PublicStatusShare() }
    }

    /// What our announces say about our status at `time`.
    func announcedStatus(at time: Date) -> AnnouncedStatus {
        if own.isPublic { return .text(own.text) }
        guard let publicShare else { return .none }
        // A time in the future comes from a clock set back: the clear starts again.
        guard let clearedAt = publicShare.clearedAt, clearedAt <= time else { return .cleared(until: nil) }
        let until = clearedAt.addingTimeInterval(PublicStatusShare.clearDuration)
        return time < until ? .cleared(until: until) : .none
    }

    /// Most entries kept in each list.
    static let capacity = 1024
}

/// Personal statuses in the store (`statuses.json`).
extension MessengerStore {
    /// When this store first ran with personal statuses.
    public var statusesAvailableSince: Date? {
        statusLedger.introducedAt
    }

    /// Changes the ledger and marks it for the next flush when it changed.
    @discardableResult
    func mutateStatuses(_ change: (inout StatusLedger) -> Void) -> Bool {
        var ledger = statusLedger
        change(&ledger)
        guard ledger != statusLedger else { return false }
        Self.trim(&ledger)
        statusLedger = ledger
        statusesDirty = true
        return true
    }

    /// Keeps every list within `StatusLedger.capacity`, dropping the oldest entries.
    private static func trim(_ ledger: inout StatusLedger) {
        let capacity = StatusLedger.capacity
        if ledger.support.count > capacity { ledger.support.removeFirst(ledger.support.count - capacity) }
        if ledger.shared.count > capacity { ledger.shared.removeFirst(ledger.shared.count - capacity) }
        if ledger.pending.count > capacity { ledger.pending.removeFirst(ledger.pending.count - capacity) }
        if ledger.received.count > capacity { ledger.received.removeFirst(ledger.received.count - capacity) }
        if ledger.publicStatuses.count > capacity {
            ledger.publicStatuses.sort { $0.heardAt < $1.heardAt }
            ledger.publicStatuses.removeFirst(ledger.publicStatuses.count - capacity)
        }
        if let clears = ledger.publicClears, clears.count > capacity {
            ledger.publicClears = Array(clears.sorted { $0.heardAt < $1.heardAt }.suffix(capacity))
        }
        if ledger.requests.count > capacity { ledger.requests.removeFirst(ledger.requests.count - capacity) }
        if ledger.sentTimes.count > capacity { ledger.sentTimes.removeFirst(ledger.sentTimes.count - capacity) }
    }
}
