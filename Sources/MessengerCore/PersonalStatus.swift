// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// Personal statuses (RM-063; see `LXMFPersonalStatus` and `PublicStatusExtension` in RNSKit, and
// docs/personal-status.md).
//
// - The owner's status goes in hidden, versioned messages only to peers whose MagHop showed the
//   marker "reads personal statuses" and that the status audience allows (Everyone, My Contacts,
//   Everyone I chat with, Nobody), independently of the photo audience. The audience is checked
//   again right before each message goes to the engine. Clearing the status or narrowing the
//   audience sends a removal with a newer revision.
// - Only with the audience Everyone our announces on the servers carry the text too, and after a
//   clear or with another audience an empty text for a day (`PublicStatusShare`). For all others
//   the announce keeps the standard LXMF application data. Announces by radio never have a status.
// - Public statuses are read from valid announces and hidden 24 hours after the last one. Of a
//   public and a private text of the same person the newer one counts, by that person's clock.
// - Status messages never appear as `.received`: they create no chat item, notification, unread
//   count, receipt or reordering.

/// Who may receive the owner's personal status: Settings → Edit profile → Personal status.
public enum StatusAudience: String, CaseIterable, Equatable, Sendable {
    /// Everyone on the network: our announces carry the status, and the people in the owner's
    /// contacts or chats get it in a message too, for when they miss an announce.
    case everyone
    /// People saved in the owner's contacts who use MagHop. The default.
    case contacts
    /// People the owner messaged first or replied to, saved or not, who use MagHop.
    case chats
    /// Nobody: the note stays on this device.
    case nobody

    /// Whether the app offers Everyone, and a new identity starts with it (`StartingStatus`). The
    /// setup says so before the identity exists (`StartingStatus.setupNote`).
    public static let offersEveryone = true

    /// The choices to show, in their order.
    public static var choices: [StatusAudience] {
        allCases.filter { offersEveryone || $0 != .everyone }
    }

    /// The title of the choice.
    public var title: String {
        switch self {
        case .everyone: return "Everyone"
        case .contacts: return "My Contacts"
        case .chats: return "Everyone I chat with"
        case .nobody: return "Nobody"
        }
    }

    /// The explanation under the choice.
    public var explanation: String {
        switch self {
        case .everyone: return "Anyone on the network, including servers and people without MagHop. Your status isn’t encrypted."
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

    /// Whether our announces carry the text.
    public var isPublic: Bool {
        audience == .everyone && hasText
    }
}

/// The saved form. A version without Everyone reads a file with it as My Contacts, and drops
/// `isForEveryone` with its next save: it never shares the text with more people. An audience that
/// this version does not know shares with nobody.
extension OwnPersonalStatus {
    private enum CodingKeys: String, CodingKey {
        case text, audience, updatedAt, isForEveryone
    }

    /// Reads a saved status.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        if try container.decodeIfPresent(Bool.self, forKey: .isForEveryone) == true {
            audience = .everyone
        } else {
            audience = StatusAudience(rawValue: try container.decode(String.self, forKey: .audience)) ?? .nobody
        }
    }

    /// Writes the status.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try container.encode((audience == .everyone ? .contacts : audience).rawValue, forKey: .audience)
        if audience == .everyone { try container.encode(true, forKey: .isForEveryone) }
    }
}

/// What our announces say about our status.
public enum AnnouncedStatus: Equatable, Sendable {
    /// Nothing: the application data is that of LXMF.
    case none
    /// The text, for everyone.
    case text(String)
    /// That there is no public status any more. Until `until`; nil until the first announce with it
    /// left (`MessengerEvent.statusClearAnnounced`).
    case cleared(until: Date?)

    /// What an announce made at `time` carries.
    func element(at time: Date) -> PublicStatusExtension {
        switch self {
        case .none: return .absent
        case .text(let text): return .text(text)
        case .cleared(let until): return until.map { time < $0 } ?? true ? .cleared : .absent
        }
    }
}

/// Where a peer's status comes from.
public enum StatusProvenance: String, Codable, Equatable, Sendable {
    /// A private MagHop status, sent to this device in a hidden message. Shows until replaced,
    /// cleared or revoked; aged by local receipt time.
    case privateContact
    /// A status that everyone can see. Read from the peer's announce, it is hidden 24 hours after
    /// the last valid announce and aged from when that was heard. One that came in a hidden message
    /// and says that the announces carry it too counts as public as well, and stays like a private one.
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
    /// The owner's status: received text is already sanitized. `isPublic`: the owner's announces
    /// carry it too.
    case status(revision: UInt64, text: String, isPublic: Bool = false)
    /// The owner removed every status up to this revision.
    case removal(revision: UInt64)
    /// The sender asks for our status, holding this revision (0 for none).
    case request(heldRevision: UInt64)

    /// The revision the payload names.
    public var revision: UInt64 {
        switch self {
        case .status(let revision, _, _), .removal(let revision): return revision
        case .request(let held): return held
        }
    }

    /// The LXMF fields of the payload, or nil when it is out of bounds.
    var fields: [MsgPackPair]? {
        switch self {
        case .status(let revision, let text, let isPublic):
            return try? LXMFPersonalStatus.statusFields(revision: revision, text: text, isPublic: isPublic)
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

    /// Sets what the following announces on the servers say about our status. It sends nothing: the
    /// next announce that is due carries it. Announces by radio never do.
    func setAnnouncedStatus(_ status: AnnouncedStatus) async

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

    /// Sets what the following announces say about our status (see `PersonalStatusHandling`).
    public func setAnnouncedStatus(_ status: AnnouncedStatus) async {
        await core.setAnnouncedStatus(status)
    }

    /// Sends a hidden status message (see `PersonalStatusHandling`).
    public func sendStatusMessage(id: UUID, to destination: Data, payload: StatusPayload, issuedAt: Date, retryUntil: Date) async {
        await core.sendStatusMessage(id: id, to: destination, payload: payload, issuedAt: issuedAt, retryUntil: retryUntil)
    }
}
