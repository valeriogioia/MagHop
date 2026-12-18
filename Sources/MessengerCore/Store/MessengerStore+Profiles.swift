// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The owner's photo as recorded in `profiles.json`; its bytes are in `ProfilePhotoFiles`.
struct OwnProfilePhotoRecord: Codable, Equatable, Sendable {
    /// `ProfilePhotoImaging.digest` of the shared derivative.
    var digest: Data
    /// The crop of the private source that produced it.
    var crop: ProfilePhotoCrop
    /// The size of the private source in pixels.
    var sourceWidth: Double
    /// The size of the private source in pixels.
    var sourceHeight: Double
    /// When the photo was chosen or adjusted.
    var updatedAt: Date
}

/// What this device last handed to the engine for one peer: the photo with a digest, or an
/// invalidation (`digest` nil).
struct ProfileShareRecord: Codable, Equatable, Sendable {
    /// The peer's `lxmf.delivery` destination.
    var peer: Data
    /// The digest of the photo sent, or nil after an invalidation.
    var digest: Data?
    /// The revision it carried.
    var revision: UInt64
}

/// A profile message handed to the engine and not finished yet. It is handed again,
/// identical, after a relaunch, once its grant was checked again.
struct PendingProfileMessage: Codable, Equatable, Sendable {
    /// What it carries.
    enum Kind: String, Codable, Sendable {
        case photo, invalidation, request
    }

    /// The id given to `ProfilePhotoHandling.sendProfileMessage`.
    var id: UUID
    /// The recipient.
    var peer: Data
    /// What it carries.
    var kind: Kind
    /// The revision it names (the revision held, for a request).
    var revision: UInt64
    /// The digest of the photo, for a photo.
    var digest: Data?
    /// The LXMF timestamp.
    var issuedAt: Date
    /// When the engine stops trying.
    var retryUntil: Date
}

/// What this device accepted from one owner.
struct ReceivedProfileRecord: Codable, Equatable, Sendable {
    /// The owner's `lxmf.delivery` destination.
    var peer: Data
    /// The highest revision accepted: older photos and invalidations are ignored.
    var revision: UInt64
    /// The digest of the photo kept, or nil when none is kept (withdrawn).
    var digest: Data?
}

/// A peer whose app was seen to support profile photos.
struct ProfileSupportEntry: Codable, Equatable, Sendable {
    /// The peer's `lxmf.delivery` destination.
    var destination: Data
    /// When the support was first seen on a verified message.
    var since: Date
}

/// A request for a peer's photo, to pace them.
struct ProfileRequestRecord: Codable, Equatable, Sendable {
    /// The peer asked.
    var peer: Data
    /// When the request was made.
    var at: Date
}

/// The profile photo bookkeeping the store keeps in `profiles.json`.
struct ProfileLedger: Codable, Equatable, Sendable {
    /// The first launch of a version with profile photos: messages written from then on carry
    /// the marker.
    var introducedAt: Date?
    /// Peers seen to support profile photos.
    var support: [ProfileSupportEntry] = []
    /// Who may receive the owner's photo.
    var audience: ProfilePhotoAudience = .contacts
    /// The owner's photo, if any.
    var own: OwnProfilePhotoRecord?
    /// The last revision used in a photo or an invalidation.
    var revisionCounter: UInt64 = 0
    /// What each peer was last sent.
    var shared: [ProfileShareRecord] = []
    /// Profile messages handed to the engine and not finished.
    var pending: [PendingProfileMessage] = []
    /// What was accepted from each owner.
    var received: [ReceivedProfileRecord] = []
    /// The latest request to each peer.
    var requests: [ProfileRequestRecord] = []
    /// When the latest profile messages were created, for the hourly limit.
    var sentTimes: [Date] = []

    /// Most entries kept in each list.
    static let capacity = 1024
}

/// Profile photos in the store: the ledger (`profiles.json`) and the image files.
extension MessengerStore {
    /// When this store first ran with profile photos.
    public var profilesAvailableSince: Date? {
        profileLedger.introducedAt
    }

    /// Changes the ledger and marks it for the next flush when it changed.
    @discardableResult
    func mutateProfiles(_ change: (inout ProfileLedger) -> Void) -> Bool {
        var ledger = profileLedger
        change(&ledger)
        guard ledger != profileLedger else { return false }
        Self.trim(&ledger)
        profileLedger = ledger
        profilesDirty = true
        return true
    }

    /// The image files of profile photos.
    var profilePhotoFiles: ProfilePhotoFiles {
        ProfilePhotoFiles(directory: directory.appendingPathComponent("ProfilePhotos", isDirectory: true))
    }

    /// Keeps every list within `ProfileLedger.capacity`, dropping the oldest entries.
    private static func trim(_ ledger: inout ProfileLedger) {
        let capacity = ProfileLedger.capacity
        if ledger.support.count > capacity { ledger.support.removeFirst(ledger.support.count - capacity) }
        if ledger.shared.count > capacity { ledger.shared.removeFirst(ledger.shared.count - capacity) }
        if ledger.pending.count > capacity { ledger.pending.removeFirst(ledger.pending.count - capacity) }
        if ledger.received.count > capacity { ledger.received.removeFirst(ledger.received.count - capacity) }
        if ledger.requests.count > capacity { ledger.requests.removeFirst(ledger.requests.count - capacity) }
        if ledger.sentTimes.count > capacity { ledger.sentTimes.removeFirst(ledger.sentTimes.count - capacity) }
    }
}

/// The image files of profile photos, in `ProfilePhotos/` next to the store's other files and
/// excluded from backups: the owner's shared derivative and private source, and the photos
/// accepted from peers. Files are written atomically and readable only after first unlock.
struct ProfilePhotoFiles {
    /// The directory.
    let directory: URL

    /// The owner's shared derivative.
    var ownPhoto: URL { directory.appendingPathComponent("own.jpg") }
    /// The owner's private source, for Adjust Crop.
    var ownSource: URL { directory.appendingPathComponent("own-source.jpg") }

    /// The file of a peer's photo.
    func peerPhoto(_ peer: Data) -> URL {
        directory.appendingPathComponent("peer-\(peer.hex).jpg")
    }

    /// Reads a file, or nil.
    func read(_ url: URL) -> Data? {
        try? Data(contentsOf: url)
    }

    /// Writes a file atomically, creating the directory excluded from backups.
    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// Removes a file; a missing file is not an error.
    func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
