// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What is known about the first announce of the current identity, which tells whether others
/// can already reach the address they save.
public enum FirstAnnounceEvidence: Equatable, Sendable {
    /// Nothing is known (for example data from an earlier version): no note is shown.
    case unknown
    /// This identity is known never to have announced.
    case pending
    /// This identity announced at least once.
    case announced
}

/// The note under the contact card about reaching the address, combining both conditions in
/// one sentence (`mvp-identity-states` board).
public enum ContactCardNotice: Equatable, Sendable {
    /// Not connected: the code can still be shown and shared.
    case offline
    /// The identity has not announced yet: others may have to wait to reach it.
    case firstAnnouncePending
    /// Both conditions.
    case offlineAndFirstAnnouncePending

    /// The note for a connection state and the announce evidence; nil when none applies.
    public init?(isOnline: Bool, firstAnnounce: FirstAnnounceEvidence) {
        switch (isOnline, firstAnnounce == .pending) {
        case (true, false): return nil
        case (false, false): self = .offline
        case (true, true): self = .firstAnnouncePending
        case (false, true): self = .offlineAndFirstAnnouncePending
        }
    }

    /// The sentence shown under the card.
    public var text: String {
        switch self {
        case .offline:
            return "You’re offline. You can still show or share your code."
        case .firstAnnouncePending:
            return "Others can save your address now. They may need your first announce to reach you."
        case .offlineAndFirstAnnouncePending:
            return "You’re offline. Others can save your address now and may need your first announce to reach you."
        }
    }

    /// Whether the note is about the connection (shown with the Wi-Fi symbol rather than the
    /// information symbol).
    public var isAboutConnection: Bool {
        self != .firstAnnouncePending
    }
}

/// The public contact card of the current identity ("Show my code"): the public name, the
/// avatar text, and the `lxmf.delivery` address, plus the text and titles of what Share sends.
///
/// The card, the QR code, the pasteboard and both share attachments use the same address
/// string: exactly 32 lowercase hexadecimal digits, with no prefix. The card holds public
/// information only: no connection state, timestamps or local aliases.
public struct ContactCardPresentation: Equatable, Sendable {
    /// Number of address digits per line on the card where all 32 don't fit on one line.
    public static let digitsPerLine = 16
    /// Number of digits per group in the spoken address.
    public static let digitsPerGroup = 4
    /// Name shown when the identity has no public name.
    public static let missingNameTitle = "No public name"
    /// Heading of the shared image when the identity has no public name.
    public static let missingNameImageHeading = "LXMF contact"
    /// Sentence beside the card.
    public static let privacyText = "Anyone with this address can message you."
    /// The note under the personal card when the owner has a profile photo: the shared card
    /// stays initials-only (`mvp-profile-card` board).
    public static let privacyTextWithPhoto = "Anyone with this address can message you. Shared cards use your initials."
    /// First line of the shared text.
    public static let shareIntroduction = "Add me on MagHop"

    /// The public name, trimmed; nil when there is none.
    public let name: String?
    /// The `lxmf.delivery` destination hash (16 bytes).
    public let destination: Data

    /// Creates the card of `destination` with the public name `name` (blank means none).
    public init(name: String?, destination: Data) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed?.isEmpty == false ? trimmed : nil
        self.destination = destination
    }

    /// The address as encoded in the QR code and copied: 32 lowercase hexadecimal digits.
    public var address: String {
        PeerPresentation.fullAddress(destination)
    }

    /// What the QR code encodes: the address, unchanged.
    public var qrPayload: String {
        address
    }

    /// The name line of the card: the public name, or "No public name".
    public var title: String {
        name ?? Self.missingNameTitle
    }

    /// The avatar text: the initials of the name, or the first two digits of the address.
    public var initials: String {
        PeerPresentation.initials(name: name, destination: destination)
    }

    /// The address in lines of 16 digits, for a card too narrow for one line.
    public var addressLines: [String] {
        let digits = Array(address)
        return stride(from: 0, to: digits.count, by: Self.digitsPerLine).map {
            String(digits[$0..<min($0 + Self.digitsPerLine, digits.count)])
        }
    }

    /// The address in groups of four digits separated by commas, for VoiceOver to read digit by
    /// digit (for example `beee, 2e9c, …`).
    public var spokenAddress: String {
        let digits = Array(address)
        return stride(from: 0, to: digits.count, by: Self.digitsPerGroup).map {
            String(digits[$0..<min($0 + Self.digitsPerGroup, digits.count)])
        }
        .joined(separator: ", ")
    }

    /// The heading of the shared image: the public name, or "LXMF contact".
    public var imageHeading: String {
        name ?? Self.missingNameImageHeading
    }

    /// The plain-text attachment: "Add me on MagHop", the name when there is one, and the
    /// address, on separate lines.
    public var shareText: String {
        [Self.shareIntroduction, name, address].compactMap { $0 }.joined(separator: "\n")
    }

    /// The title of the share sheet preview: "<Name>’s contact card" or "MagHop contact card".
    public var shareTitle: String {
        name.map { "\($0)’s contact card" } ?? "MagHop contact card"
    }

    /// The last eight digits of the address, which identify it in the deletion alert.
    public var addressSuffix: String {
        String(address.suffix(8))
    }
}
