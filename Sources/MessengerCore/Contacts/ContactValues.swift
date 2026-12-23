// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// A destination offered by Find by name and New chat: a saved contact or a heard peer.
public struct ContactCandidate: Equatable, Identifiable, Sendable {
    /// The `lxmf.delivery` destination hash (16 bytes).
    public var destination: Data
    /// The local name of a saved contact, if one was chosen.
    public var alias: String?
    /// The name from the latest announce, if any.
    public var announcedName: String?
    /// When the latest announce was received; nil when never heard.
    public var lastHeard: Date?
    /// Hops to the peer as of the latest announce; nil when unknown.
    public var hops: Int?
    /// Whether the destination is a saved contact.
    public var isSaved: Bool
    /// Whether the destination is blocked: pickers keep the row visible, marked Blocked, and
    /// unavailable for sending; hide its photo, status and reachability cues.
    public var isBlocked: Bool

    /// Creates a candidate.
    public init(
        destination: Data, alias: String?, announcedName: String?, lastHeard: Date?, hops: Int?, isSaved: Bool,
        isBlocked: Bool = false
    ) {
        self.destination = destination
        self.alias = alias
        self.announcedName = announcedName
        self.lastHeard = lastHeard
        self.hops = hops
        self.isSaved = isSaved
        self.isBlocked = isBlocked
    }

    /// The destination hash, which identifies the candidate.
    public var id: Data {
        destination
    }

    /// The name shown: the local alias, else the announced name; nil when there is neither.
    public var name: String? {
        alias ?? announcedName
    }

    /// The name shown, or "Unnamed · " and the last four address digits.
    public var label: String {
        name ?? ContactFormatting.unnamedLabel(destination)
    }

    /// The second line of a row: the 8…7 address and the last announce, for example
    /// `a1c3e5f7…99bbdcf · 4 min ago`, which tells apart peers with the same name.
    public func subtitle(now: Date) -> String {
        "\(ContactFormatting.shortAddress(destination)) · \(ContactFormatting.lastAnnounce(lastHeard, now: now))"
    }
}

/// The rows of New chat, in three groups. A destination appears in one group only.
public struct NewChatSections: Equatable, Sendable {
    /// Saved contacts, by name.
    public var saved: [ContactCandidate]
    /// Peers heard within `MessengerModel.activePeerWindow` that are not saved, newest first.
    public var active: [ContactCandidate]
    /// Peers heard before the active window that are not saved, newest first.
    public var earlier: [ContactCandidate]
    /// Matching active peers left out of `active` by the cap; a search reaches them.
    public var activeHiddenCount: Int
    /// Matching peers heard earlier left out of `earlier` by the cap; a search reaches them.
    public var earlierHiddenCount: Int

    /// Creates the sections.
    public init(
        saved: [ContactCandidate], active: [ContactCandidate], earlier: [ContactCandidate],
        activeHiddenCount: Int = 0, earlierHiddenCount: Int = 0
    ) {
        self.saved = saved
        self.active = active
        self.earlier = earlier
        self.activeHiddenCount = activeHiddenCount
        self.earlierHiddenCount = earlierHiddenCount
    }

    /// Whether every group is empty.
    public var isEmpty: Bool {
        saved.isEmpty && active.isEmpty && earlier.isEmpty
    }
}

/// Signature status of the latest message received from a destination. It describes that
/// message only, not the person or the other messages of the conversation.
public enum LatestSignatureStatus: Equatable, Sendable {
    /// The latest received message has a valid signature.
    case valid
    /// The latest received message has an invalid signature.
    case invalid
    /// The sender's key was not known when the latest message arrived.
    case notVerifiedYet
    /// The latest received message was never checked and no longer can be: the data to check
    /// it is gone.
    case couldNotVerify
    /// No message was received from the destination.
    case noReceivedMessages

    /// Creates the status from the stored verdict of the latest received message.
    public init(_ signature: SignatureState?) {
        switch signature {
        case .valid?: self = .valid
        case .invalid?: self = .invalid
        case .unknownSender?: self = .notVerifiedYet
        case nil: self = .noReceivedMessages
        }
    }

    /// Creates the status of the latest received message, which tells a check that can still
    /// resolve from one whose data is gone (`StoredMessage.signatureCheckEnded`).
    public init(latest message: StoredMessage) {
        if message.signature == .unknownSender, message.signatureCheckEnded == true {
            self = .couldNotVerify
        } else {
            self.init(message.signature)
        }
    }

    /// The text shown in contact details.
    public var text: String {
        switch self {
        case .valid: return "Valid signature"
        case .invalid: return "Invalid signature"
        case .notVerifiedYet: return "Not verified yet"
        case .couldNotVerify: return "Couldn’t verify"
        case .noReceivedMessages: return "No received messages"
        }
    }

    /// The short value of the Signature row in the iPad contact pane, beside its "Signature"
    /// label: "Verified", "Invalid", "Not verified yet", "Couldn’t verify" or "None received".
    public var compactText: String {
        switch self {
        case .valid: return "Verified"
        case .invalid: return "Invalid"
        case .notVerifiedYet: return "Not verified yet"
        case .couldNotVerify: return "Couldn’t verify"
        case .noReceivedMessages: return "None received"
        }
    }
}

/// Everything contact details show about a destination.
public struct ContactDetail: Equatable, Sendable {
    /// The `lxmf.delivery` destination hash (16 bytes).
    public var destination: Data
    /// The local name of a saved contact, if one was chosen.
    public var alias: String?
    /// The name from the latest announce, if any.
    public var announcedName: String?
    /// Whether the destination is a saved contact.
    public var isSaved: Bool
    /// When the latest announce was received; nil when never heard.
    public var lastHeard: Date?
    /// Hops to the peer as of the latest announce; nil when unknown. Zero is a known value.
    public var hops: Int?
    /// Signature status of the latest received message.
    public var latestSignature: LatestSignatureStatus
    /// Whether the destination is blocked: contact details show the Blocked label, Unblock, View
    /// chat history, and no photo, status or reachability.
    public var isBlocked: Bool

    /// Creates a detail.
    public init(
        destination: Data,
        alias: String?,
        announcedName: String?,
        isSaved: Bool,
        lastHeard: Date?,
        hops: Int?,
        latestSignature: LatestSignatureStatus,
        isBlocked: Bool = false
    ) {
        self.isBlocked = isBlocked
        self.destination = destination
        self.alias = alias
        self.announcedName = announcedName
        self.isSaved = isSaved
        self.lastHeard = lastHeard
        self.hops = hops
        self.latestSignature = latestSignature
    }

    /// The name shown: the local alias, else the announced name; nil when there is neither.
    public var name: String? {
        alias ?? announcedName
    }

    /// The title: the name, or "Unnamed · " and the last four address digits.
    public var title: String {
        name ?? ContactFormatting.unnamedLabel(destination)
    }

    /// The announced name when it differs from the title, so it stays visible under an alias.
    public var announcedNameIfDifferent: String? {
        guard let announcedName, announcedName != title else { return nil }
        return announcedName
    }

    /// The last announce in words: "Never heard", "Just now", "4 min ago", "2 h ago", "1 d ago".
    public func lastAnnounceText(now: Date) -> String {
        ContactFormatting.lastAnnounce(lastHeard, now: now)
    }

    /// The hop count in words: "Unknown", "0 hops", "1 hop", "7 hops".
    public var hopsText: String {
        ContactFormatting.hops(hops)
    }
}

/// Text formatting of contact values, shared by the model, the screens, and the tests.
public enum ContactFormatting {
    /// The address with its first eight and last seven digits, for example `a1c3e5f7…99bbdcf`.
    public static func shortAddress(_ destination: Data) -> String {
        let hex = destination.hex
        guard hex.count > 15 else { return hex }
        return "\(hex.prefix(8))…\(hex.suffix(7))"
    }

    /// The address with its first and last four digits, for accessibility text sizes.
    public static func compactAddress(_ destination: Data) -> String {
        let hex = destination.hex
        guard hex.count > 8 else { return hex }
        return "\(hex.prefix(4))…\(hex.suffix(4))"
    }

    /// The metadata line of a row in New chat and Find by name (`mvp-status-contacts-*`): the
    /// compact address and how long ago the peer was last heard, for example
    /// `aa3c…8217 · 45 min ago`. It stays on its own line below the personal status and never
    /// carries a status time.
    ///
    /// - Parameters:
    ///   - destination: The peer's destination.
    ///   - lastHeard: When the peer was last heard, if ever.
    ///   - now: The current time.
    public static func candidateLine(_ destination: Data, lastHeard: Date?, now: Date) -> String {
        "\(compactAddress(destination)) · \(elapsed(since: lastHeard, now: now))"
    }

    /// The time since the last announce or message of a peer: "Just now", "45 min ago", "3 h ago",
    /// "2 d ago", or "Not heard yet" when none is known. The two-hour Active tier belongs to the
    /// conversation header and contact details (`ContactActivity`).
    public static func elapsed(since lastHeard: Date?, now: Date) -> String {
        lastHeard == nil ? "Not heard yet" : lastAnnounce(lastHeard, now: now)
    }

    /// `elapsed(since:now:)` for VoiceOver, which reads it without its row: "heard 45 min ago".
    public static func spokenElapsed(since lastHeard: Date?, now: Date) -> String {
        let text = elapsed(since: lastHeard, now: now)
        return lastHeard == nil ? text : "heard \(text.lowercasedFirstLetter)"
    }

    /// The label of a destination without a name, for example `Unnamed · 18ce`.
    public static func unnamedLabel(_ destination: Data) -> String {
        "Unnamed · \(destination.hex.suffix(4))"
    }

    /// The full address split after its sixteenth digit by a zero-width space, so that it
    /// wraps into two equal halves when it does not fit on one line.
    public static func wrappingAddress(_ destination: Data) -> String {
        let hex = destination.hex
        guard hex.count == ContactAddress.digitCount else { return hex }
        return "\(hex.prefix(16))\u{200B}\(hex.suffix(16))"
    }

    /// How long ago the latest announce was received, or "Never heard".
    public static func lastAnnounce(_ date: Date?, now: Date) -> String {
        guard let date else { return "Never heard" }
        let minutes = max(0, Int(now.timeIntervalSince(date))) / 60
        if minutes < 1 {
            return "Just now"
        }
        if minutes < 60 {
            return "\(minutes) min ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) h ago"
        }
        return "\(hours / 24) d ago"
    }

    /// A hop count in words, or "Unknown" when it was never reported. Zero is a known value.
    public static func hops(_ count: Int?) -> String {
        guard let count else { return "Unknown" }
        return count == 1 ? "1 hop" : "\(count) hops"
    }
}

/// One row of Settings → Privacy → Blocked contacts (`mvp-bcList`): a saved name or an
/// address-only block, always with the abbreviated address.
public struct BlockedContactRow: Equatable, Identifiable, Sendable {
    /// The blocked destination.
    public var destination: Data
    /// The saved contact's local name, if any.
    public var alias: String?
    /// The last announced name, if known.
    public var announcedName: String?
    /// Whether the destination is a saved contact.
    public var isSaved: Bool
    /// When the block was applied.
    public var blockedAt: Date
    /// Whether a retained transcript exists (View chat history).
    public var hasHistory: Bool

    /// Creates a row.
    public init(destination: Data, alias: String?, announcedName: String?, isSaved: Bool, blockedAt: Date, hasHistory: Bool) {
        self.destination = destination
        self.alias = alias
        self.announcedName = announcedName
        self.isSaved = isSaved
        self.blockedAt = blockedAt
        self.hasHistory = hasHistory
    }

    /// The destination, which identifies the row.
    public var id: Data {
        destination
    }

    /// The name shown, or "Unnamed · " and the last four address digits.
    public var label: String {
        alias ?? announcedName ?? ContactFormatting.unnamedLabel(destination)
    }

    /// The abbreviated address that tells apart two rows with the same name.
    public var shortAddress: String {
        ContactFormatting.shortAddress(destination)
    }
}
