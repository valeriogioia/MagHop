// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// Private profile photos (see `LXMFProfilePhoto` in RNSKit and the protocol notes in README.md).
//
// - Every new outgoing message carries the marker "supports profile photos"
//   (`ProfilePhotoHandling.setProfilePhotoMarker(since:)`). It says nothing about the photo.
// - The owner's app sends its photo in a hidden profile message to each destination that
//   showed the marker and that the audience allows (Settings → Privacy → Profile Photo), and
//   an invalidation when the photo is removed or the destination loses access. It checks the
//   audience again right before handing each message to the engine.
// - The receiver's engine checks the signature and reports the payload
//   (`MessengerEvent.profileMessage`); profile messages never appear as `.received`, so they
//   create no chat item, notification, or unread count.

/// Who may receive the owner's profile photo: Settings → Privacy → Profile Photo, and the
/// shortcut on My profile.
public enum ProfilePhotoAudience: String, Codable, CaseIterable, Equatable, Sendable {
    /// People saved in the owner's contacts who use this app. The default.
    case contacts
    /// Anyone who uses this app and has the owner's address.
    case everyone
    /// Nobody: the image stays on this device.
    case nobody

    /// The value shown in the entry rows and the title of the choice.
    public var title: String {
        switch self {
        case .contacts: return "My Contacts"
        case .everyone: return "Everyone"
        case .nobody: return "Nobody"
        }
    }

    /// The explanation under the choice.
    public var explanation: String {
        switch self {
        case .contacts: return "Only people you’ve saved as contacts who use MagHop."
        case .everyone: return "Anyone who uses MagHop and has your address, even if you haven’t saved them."
        case .nobody: return "Keep your photo on this device only."
        }
    }
}

/// The payload of a profile message (see `LXMFProfilePhoto`).
public enum ProfilePayload: Equatable, Sendable {
    /// The owner's photo, as received: untrusted bytes, decoded only with bounded sizes.
    case photo(revision: UInt64, image: Data)
    /// The owner withdrew every photo up to this revision.
    case invalidation(revision: UInt64)
    /// The sender asks for our photo, holding this revision (0 for none).
    case request(heldRevision: UInt64)

    /// The revision the payload names.
    public var revision: UInt64 {
        switch self {
        case .photo(let revision, _), .invalidation(let revision): return revision
        case .request(let held): return held
        }
    }

    /// The LXMF fields of the payload, or nil when it is out of bounds.
    var fields: [MsgPackPair]? {
        switch self {
        case .photo(let revision, let image): return try? LXMFProfilePhoto.photoFields(revision: revision, image: image)
        case .invalidation(let revision): return try? LXMFProfilePhoto.invalidationFields(revision: revision)
        case .request(let held): return try? LXMFProfilePhoto.requestFields(heldRevision: held)
        }
    }

    /// A short name for the log.
    var logName: String {
        switch self {
        case .photo(_, let image): return "photo (\(image.count) B)"
        case .invalidation: return "invalidation"
        case .request: return "request"
        }
    }
}

/// A profile message that a peer sent us, with a valid signature.
public struct IncomingProfileMessage: Equatable, Sendable {
    /// The peer that sent it (its `lxmf.delivery` destination hash, 16 bytes).
    public var source: Data
    /// What it carries.
    public var payload: ProfilePayload
    /// When this device received it.
    public var receivedAt: Date
    /// How it reached this device.
    public var route: DeliveryRoute

    /// Creates an incoming profile message.
    public init(source: Data, payload: ProfilePayload, receivedAt: Date, route: DeliveryRoute) {
        self.source = source
        self.payload = payload
        self.receivedAt = receivedAt
        self.route = route
    }
}

/// An engine that exchanges private profile photos.
///
/// Optional on top of `MessengerEngine`. An engine that conforms reports
/// `InboundMessage.supportsProfilePhotos` for received messages and
/// `MessengerEvent.profileMessage` for valid profile messages, which never appear as
/// `.received`.
public protocol ProfilePhotoHandling: MessengerEngine {
    /// Whether the messages built from now on for `send` carry the marker "supports profile
    /// photos": those written at or after `since` do, so that a message from before the feature
    /// keeps its LXMF hash when it is built again. Nil (the default) marks none.
    func setProfilePhotoMarker(since: Date?) async

    /// Sends a hidden profile message to `destination` (`issuedAt` is its LXMF timestamp), with
    /// the normal delivery until `retryUntil`. Progress is reported with `.outbound(id:status:)`
    /// events like any message. Calling it again with the same values after a relaunch builds
    /// the same LXMF message.
    func sendProfileMessage(id: UUID, to destination: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date) async
}

extension LXMFMessengerEngine: ProfilePhotoHandling {
    /// Sets which new messages carry the marker (see `ProfilePhotoHandling`).
    public func setProfilePhotoMarker(since: Date?) async {
        await core.setProfilePhotoMarker(since: since)
    }

    /// Sends a hidden profile message (see `ProfilePhotoHandling`).
    public func sendProfileMessage(id: UUID, to destination: Data, payload: ProfilePayload, issuedAt: Date, retryUntil: Date) async {
        await core.sendProfileMessage(id: id, to: destination, payload: payload, issuedAt: issuedAt, retryUntil: retryUntil)
    }
}
