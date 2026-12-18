// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// Personal statuses (RM-063; see `LXMFPersonalStatus` and `PublicStatusExtension` in RNSKit, and
// docs/personal-status.md).
//
// - The owner's status is private. Its app sends it in hidden, versioned messages only to peers
//   whose MagHop showed the marker "reads personal statuses" and that the status audience allows
//   (My Contacts, Everyone I chat with, Nobody), independently of the photo audience. The
//   audience is checked again right before each message goes to the engine. Clearing the status
//   or narrowing the audience sends a removal with a newer revision.
// - A status never goes into our announce: the announce keeps the standard LXMF application data.
// - Public statuses that other LXMF clients announce are read from valid announces and hidden 24 hours after the last
//   one. A private removal also drops the public value heard before it.
// - Status messages never appear as `.received`: they create no chat item, notification, unread
//   count, receipt or reordering.

/// Who may receive the owner's personal status: Settings → Edit profile → Personal status.
public enum StatusAudience: String, Codable, CaseIterable, Equatable, Sendable {
    /// People saved in the owner's contacts who use MagHop. The default.
    case contacts
    /// People the owner messaged first or replied to, saved or not, who use MagHop.
    case chats
    /// Nobody: the note stays on this device.
    case nobody

    /// The title of the choice.
    public var title: String {
        switch self {
        case .contacts: return "My Contacts"
        case .chats: return "Everyone I chat with"
        case .nobody: return "Nobody"
        }
    }

    /// The explanation under the choice.
    public var explanation: String {
        switch self {
        case .contacts: return "People you’ve saved as contacts."
        case .chats: return "People you’ve messaged first or replied to, even if they aren’t saved."
        case .nobody: return "Only you, on this device."
        }
    }
}

/// The owner's saved personal status.
public struct OwnPersonalStatus: Codable, Equatable, Sendable {
    /// The saved text, prepared (`LXMFPersonalStatus.prepareOwn`); empty when there is none.
    public var text: String
    /// Who may receive it.
    public var audience: StatusAudience
    /// When the text or the audience was last saved; nil before the first save.
    public var updatedAt: Date?

    /// Creates an own status.
    public init(text: String = "", audience: StatusAudience = .contacts, updatedAt: Date? = nil) {
        self.text = text
        self.audience = audience
        self.updatedAt = updatedAt
    }

    /// Whether there is a status to share.
    public var hasText: Bool {
        !text.isEmpty
    }
}

/// Where a peer's status comes from.
public enum StatusProvenance: String, Codable, Equatable, Sendable {
    /// A private MagHop status, sent to this device in a hidden message. Shows until replaced,
    /// cleared or revoked; aged by local receipt time.
    case privateContact
    /// A public status extension, read from the peer's announce. Hidden 24 hours after the last
    /// valid announce; aged from when that announce was heard.
    case publicAnnounce
}

/// A peer's status, ready to show: validated, sanitized and bounded. Render it as inert text in
/// an isolated direction (never as links or markup).
public struct PeerPersonalStatus: Equatable, Sendable {
    /// The text, at most `LXMFPersonalStatus.maximumLength` UTF-8 bytes.
    public let text: String
    /// Where it comes from.
    public let provenance: StatusProvenance
    /// When this device received it (private) or last heard the announce (public).
    public let updatedAt: Date

    /// Creates a peer status.
    public init(text: String, provenance: StatusProvenance, updatedAt: Date) {
        self.text = text
        self.provenance = provenance
        self.updatedAt = updatedAt
    }

    /// Seconds since `updatedAt`, never negative.
    public func age(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(updatedAt))
    }
}

/// What an editor shows about a draft (see `MessengerModel.statusDraftMeasure(_:)`).
public struct StatusDraftMeasure: Equatable, Sendable {
    /// UTF-8 bytes after replacing line breaks and tabs with spaces.
    public let byteCount: Int
    /// The limit, `LXMFPersonalStatus.maximumLength`.
    public let limit: Int
    /// Whether the exact count shows: from `LXMFPersonalStatus.counterThreshold` bytes.
    public let showsCounter: Bool
    /// Whether the draft fits: Save is enabled only then.
    public let fits: Bool
    /// Complete trailing characters (extended grapheme clusters, emoji included) to remove so
    /// that the draft fits; 0 when it fits.
    public let charactersToRemove: Int

    /// Measures a draft.
    public init(_ draft: String) {
        byteCount = LXMFPersonalStatus.byteCount(draft)
        limit = LXMFPersonalStatus.maximumLength
        showsCounter = byteCount >= LXMFPersonalStatus.counterThreshold
        fits = byteCount <= limit
        charactersToRemove = LXMFPersonalStatus.trailingCharactersToRemove(draft)
    }
}

/// The payload of a personal status message (see `LXMFPersonalStatus`).
public enum StatusPayload: Equatable, Sendable {
    /// The owner's status: received text is already sanitized.
    case status(revision: UInt64, text: String)
    /// The owner removed every status up to this revision.
    case removal(revision: UInt64)
    /// The sender asks for our status, holding this revision (0 for none).
    case request(heldRevision: UInt64)

    /// The revision the payload names.
    public var revision: UInt64 {
        switch self {
        case .status(let revision, _), .removal(let revision): return revision
        case .request(let held): return held
        }
    }

    /// The LXMF fields of the payload, or nil when it is out of bounds.
    var fields: [MsgPackPair]? {
        switch self {
        case .status(let revision, let text): return try? LXMFPersonalStatus.statusFields(revision: revision, text: text)
        case .removal(let revision): return try? LXMFPersonalStatus.removalFields(revision: revision)
        case .request(let held): return try? LXMFPersonalStatus.requestFields(heldRevision: held)
        }
    }

    /// A short name for the log, which never contains the text.
    var logName: String {
        switch self {
        case .status: return "status"
        case .removal: return "status removal"
        case .request: return "status request"
        }
    }
}

/// A personal status message that a peer sent us, with a valid signature.
public struct IncomingStatusMessage: Equatable, Sendable {
    /// The peer that sent it (its `lxmf.delivery` destination hash, 16 bytes).
    public var source: Data
    /// What it carries.
    public var payload: StatusPayload
    /// When this device received it.
    public var receivedAt: Date
    /// How it reached this device.
    public var route: DeliveryRoute

    /// Creates an incoming status message.
    public init(source: Data, payload: StatusPayload, receivedAt: Date, route: DeliveryRoute) {
        self.source = source
        self.payload = payload
        self.receivedAt = receivedAt
        self.route = route
    }
}

/// An engine that exchanges private personal statuses.
///
/// Optional on top of `MessengerEngine`. An engine that conforms reports
/// `InboundMessage.supportsPersonalStatus` for received messages and
/// `MessengerEvent.statusMessage` for valid status messages, which never appear as `.received`.
public protocol PersonalStatusHandling: MessengerEngine {
    /// Whether the messages built from now on for `send` carry the marker "reads personal
    /// statuses": those written at or after `since` do, so that an older message keeps its LXMF
    /// hash when it is built again. Nil (the default) marks none.
    func setPersonalStatusMarker(since: Date?) async

    /// Sends a hidden status message to `destination` (`issuedAt` is its LXMF timestamp), with the
    /// normal delivery until `retryUntil`. Progress is reported with `.outbound(id:status:)`
    /// events. Calling it again with the same values after a relaunch builds the same message.
    func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) async
}

extension LXMFMessengerEngine: PersonalStatusHandling {
    /// Sets which new messages carry the status marker (see `PersonalStatusHandling`).
    public func setPersonalStatusMarker(since: Date?) async {
        await core.setPersonalStatusMarker(since: since)
    }

    /// Sends a hidden status message (see `PersonalStatusHandling`).
    public func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) async {
        await core.sendStatusMessage(id: id, to: destination, payload: payload, issuedAt: issuedAt, retryUntil: retryUntil)
    }
}
