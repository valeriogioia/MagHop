// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

// Contact cards ("Share contact"): the contract between the engine and the app. See
// `LXMFContactCard` in RNSKit for the wire format, and TECHNICAL.md.

/// The contact card of a message: a person's address and public name, as sent or received. Stored
/// with the message, so a retry or a relaunch rebuilds the same LXMF message, and the card stays as
/// it was when the person's name changes.
///
/// It says nothing about who the person is: the signature of the message only proves who sent the
/// card.
public struct SharedContact: Codable, Equatable, Hashable, Sendable {
    /// The person's `lxmf.delivery` destination hash (16 bytes).
    public var destination: Data
    /// The person's public name; nil when the sender did not know one. Never a local label.
    public var name: String?

    /// Creates a card.
    public init(destination: Data, name: String? = nil) {
        self.destination = Data(destination)
        self.name = name
    }

    /// The card read from a received message; nil when it has none or a malformed one.
    init?(_ content: LXMFContactCard.Content) {
        guard case .card(let card) = content else { return nil }
        self.init(destination: card.destination, name: card.name)
    }

    /// The LXMF fields of the card, or nil when the address is not 16 bytes.
    var fields: [MsgPackPair]? {
        try? LXMFContactCard.fields(destination: destination, name: name)
    }

    /// The text of the message that carries the card, shown by apps that do not know cards.
    public var fallbackText: String {
        LXMFContactCard.fallbackText(destination: destination, name: name)
    }

    /// The title of the card: the public name, or "LXMF contact".
    public var title: String {
        ActivePeerText.visibleName(name) ?? Self.unnamedTitle
    }

    /// The card in one line, for the chat list, notifications and quotes: "Contact · Eli Brooks", or
    /// "Contact" without a name.
    public var summary: String {
        ActivePeerText.visibleName(name).map { "Contact · \($0)" } ?? "Contact"
    }

    /// The title of a card without a public name.
    public static let unnamedTitle = "LXMF contact"

    /// What stands in place of a card whose signature is not verified, over the reason.
    public static let withheldTitle = "Contact details hidden"
}

extension StoredMessage {
    /// Why the card of this message says nothing: "Message not verified yet" while its signature waits
    /// for a check, or "Couldn’t verify message" when no check can follow. Its name, address and text then
    /// show nowhere, neither in the chat nor in previews and search. Nil for a verified card, for one of
    /// ours and for a message without a card. A card with an invalid signature follows the rules of any
    /// such message.
    public var withheldContactReason: String? {
        guard sharedContact != nil else { return nil }
        switch SignatureNotice(self) {
        case .pending: return "Message not verified yet"
        case .unavailable: return "Couldn’t verify message"
        case .none, .invalid: return nil
        }
    }

    /// Whether a report can include this message. A card that is not verified says nothing here, so its
    /// text, which has the same name and address, never leaves the device either.
    public var canBeEvidence: Bool { withheldContactReason == nil }

    /// The text the sender added to a contact card: the title of the message, and its text when that
    /// says something else than the card. Nil for a card alone, for one that is not verified, and for a
    /// message without a card. Show it with the card, so that nothing the sender wrote is hidden.
    public var sharedContactNote: String? {
        guard let sharedContact, withheldContactReason == nil else { return nil }
        let isFallback = LXMFContactCard.isFallbackText(text, destination: sharedContact.destination, name: sharedContact.name)
        let words = [title, isFallback ? "" : text].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return words.isEmpty ? nil : words.joined(separator: "\n")
    }

    /// The text of the message on Message info: for a card that is not verified only "Contact details
    /// hidden", next to the state of its signature; for an invalid signature what its previews say.
    public var infoText: String {
        if SignatureNotice(self) == .invalid { return SignatureNotice.invalidPreview }
        return withheldContactReason == nil ? text : SharedContact.withheldTitle
    }

    /// The text of the message in one line of the chat list, a notification or a quote: for a
    /// contact card its summary, with the public name only once it is verified; for any other message
    /// its visible text.
    var previewText: String {
        guard let sharedContact else { return visibleText }
        return withheldContactReason.map { "\(SharedContact.withheldTitle) · \($0)" } ?? sharedContact.summary
    }

    /// The text a search looks through: the visible text, and for a verified contact card its public
    /// name and complete address.
    var searchText: String {
        guard let sharedContact else { return visibleText }
        guard withheldContactReason == nil else { return "" }
        return [sharedContactNote, sharedContact.fallbackText].compactMap { $0 }.joined(separator: "\n")
    }
}

/// An engine that sends contact cards. `LXMFMessengerEngine` implements it. The app hands the text
/// alone to an engine that does not.
public protocol ContactSharing: MessengerEngine {
    /// Sends, or hands back after a stop or a relaunch (`lastAttemptAt` not nil), a message with a
    /// contact card. `content` is the card's `fallbackText`. The same values rebuild the same LXMF
    /// message, so a retry keeps its hash. The message is delivered, confirmed and retried like any
    /// text (see `MessengerEngine.send(id:to:content:sentAt:retryUntil:)`).
    func send(
        id: UUID, to destination: Data, content: String, contact: SharedContact, sentAt: Date, retryUntil: Date?,
        lastAttemptAt: Date?
    ) async
}

extension LXMFMessengerEngine: ContactSharing {
    /// Sends or resumes a contact card (see `ContactSharing`).
    public func send(
        id: UUID, to destination: Data, content: String, contact: SharedContact, sentAt: Date, retryUntil: Date?,
        lastAttemptAt: Date?
    ) async {
        if let lastAttemptAt {
            await core.resume(
                id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil, lastAttemptAt: lastAttemptAt,
                contact: contact
            )
        } else {
            await core.send(id: id, to: destination, content: content, sentAt: sentAt, retryUntil: retryUntil, contact: contact)
        }
    }
}
