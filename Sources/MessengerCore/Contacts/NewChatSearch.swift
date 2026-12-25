// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// What the search of active peers carries to New chat, when the user asks for it. Opening New
/// chat with it only fills in the field: nothing is sent, saved, or unblocked.
public struct NewChatSearch: Hashable, Sendable {
    /// The words exactly as typed.
    public let text: String
    /// The complete address to review; nil for words to search with.
    public let address: Data?

    /// Carries the words of a search.
    public init(_ text: String) {
        self.text = text
        address = PeerSearchQuery(text).completeAddress
    }

    /// What the field of New chat starts with: the exact words, or the 32 digits of the address.
    public var fieldText: String { address?.hex ?? text }

    /// The title of the action that opens New chat.
    public var actionTitle: String { address == nil ? "Search in New chat" : "Review in New chat" }
}

/// A complete address entered in New chat that belongs to nobody listed there, to check before a
/// conversation opens.
public struct NewChatAddressReview: Equatable, Identifiable, Sendable {
    /// The full address.
    public let destination: Data
    /// Whether it is the user's own address, which cannot be written to.
    public let isOwn: Bool
    /// Whether the address is new, saved, or blocked.
    public let state: ActivePeerState

    /// The full address.
    public var id: Data { destination }
    /// The 32 digits.
    public var fullAddress: String { destination.hex }
    /// The label over the address.
    public static let label = "LXMF address"
    /// The title of the only action, which opens the conversation and sends nothing.
    public static let actionTitle = "Message"

    /// Whether Message is offered: not for the own address or a blocked one.
    public var canMessage: Bool { !isOwn && state != .blocked }

    /// The line under the address: what to check, or why there is no Message.
    public var note: String {
        if isOwn { return ContactAddressError.ownAddress.message }
        if state == .blocked { return "You blocked this address. Unblock it to send messages." }
        return "Check this address with your contact before messaging."
    }
}

extension ContactsModel {
    /// The review of a complete address in New chat; nil when `text` is not one, or when a row
    /// of `sections` already shows the person.
    public func newChatAddressReview(for text: String, in sections: NewChatSections) -> NewChatAddressReview? {
        guard let destination = PeerSearchQuery(text).completeAddress ?? (try? ContactAddress.parse(text).get()) else {
            return nil
        }
        let isListed = [sections.saved, sections.active, sections.earlier].contains { group in
            group.contains { $0.destination == destination }
        }
        guard !isListed else { return nil }
        return NewChatAddressReview(
            destination: destination, isOwn: destination == messenger.ownDestination,
            state: activePeerState(destination)
        )
    }

    /// Message in the review, after checking the block again. Nothing is sent.
    ///
    /// - Returns: The address to open, or nil when it cannot be written to.
    public func openReviewedAddress(_ review: NewChatAddressReview) -> Data? {
        guard review.destination != messenger.ownDestination, activePeerState(review.destination) != .blocked else {
            return nil
        }
        return startConversation(with: review.destination)
    }
}
