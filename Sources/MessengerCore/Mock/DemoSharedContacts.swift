// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

#if DEBUG
import Foundation
import RNSKit

/// The boards of **Share contact** and of the contact cards of a chat, opened with the mock engine
/// and `--screen contact-…`, with the people of `SavedContactBoard`.
public enum SharedContactBoard: String, CaseIterable, Sendable {
    /// The picker for Eli Brooks, with nobody chosen (`contacts-share`).
    case share = "contact-share"
    /// The same with Maya Chen chosen.
    case chosen = "contact-share-chosen"
    /// The two people named Alex Park, the first one chosen.
    case search = "contact-share-search"
    /// Nobody matches.
    case noMatch = "contact-share-none"
    /// Eli Brooks is the only contact.
    case nobody = "contact-share-nobody"
    /// The card we sent to Maya Chen, delivered.
    case sent = "contact-card-sent"
    /// The card of Eli Brooks from Alex Morgan, a new contact (`contacts-receive`).
    case received = "contact-card"
    /// Cards that are saved, blocked, ours, not verified and without a name, one with words of its
    /// own, and one that failed.
    case states = "contact-card-states"
    /// Review contact for the card of Alex Morgan (`contacts-review`).
    case review = "contact-card-review"
    /// The same for a blocked address.
    case blocked = "contact-card-blocked"
    /// The chat after Save contact.
    case saved = "contact-card-saved"

    /// The board whose picker is asked at launch, until Contacts and the picker played it.
    @MainActor public static var requested: SharedContactBoard?

    /// The board named by a `--screen` value, if any.
    public init?(screen: String?) {
        guard let screen, let board = Self(rawValue: screen) else { return nil }
        self = board
    }

    /// Whether the board is the picker, over Contacts.
    public var isPicker: Bool { [.share, .chosen, .search, .noMatch, .nobody].contains(self) }

    /// Whether the board is Review contact, over the chat.
    public var isReview: Bool { self == .review || self == .blocked }

    /// The chat of the board; nil for the picker.
    public var peer: Data? {
        isPicker ? nil : self == .sent ? Self.maya.destination : Self.alexMorgan
    }

    /// Alex Morgan, who shares cards and is not a contact.
    static let alexMorgan = Data(hex: "7c0de5511b2f4f0c9a63d1e8b7a4c20f")!
    /// Eli Brooks, the contact of the boards.
    static let eli = DemoNetwork.savedPeople[3]
    /// Maya Chen, who gets the card.
    static let maya = DemoNetwork.savedPeople[7]
    /// Somebody nobody heard and nobody saved.
    static let stranger = Data(hex: "0b64f1d2839e4c57a1b0c8d7e6f59384")!

    /// Adds the chats of the board to a mock store, once.
    ///
    /// - Parameters:
    ///   - store: The mock store.
    ///   - own: Our `lxmf.delivery` destination, for the card with our own address.
    ///   - now: The time of launch; the messages are a few minutes older.
    public func seed(_ store: MessengerStore, own: Data, now: Date) {
        guard store.messages(with: Self.alexMorgan).isEmpty else { return }
        func minutes(_ value: Double) -> Date { now.addingTimeInterval(-value * 60) }
        if isPicker {
            guard self != .nobody else { return }
            // The three people written with last, for Recent.
            for (index, name) in ["Maya Chen", "Noor Ali", "Kai Nakamura"].enumerated() {
                guard let person = DemoNetwork.savedPeople.first(where: { $0.name == name }) else { continue }
                Self.receive("See you on Saturday!", from: person.destination, at: minutes(Double(20 + index * 30)), store: store)
            }
            return
        }
        guard let peer else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: peer, displayName: self == .sent ? Self.maya.name : "Alex Morgan",
            identityHash: Data(repeating: 0x7C, count: 16), heardAt: minutes(1), hops: 1,
            rawPacket: Data("mock-announce".utf8) + peer
        ))
        let card = SharedContact(destination: Self.eli.destination, name: Self.eli.name)
        if self == .sent {
            Self.send("Are you joining us on Saturday?", to: peer, at: minutes(10), store: store)
            Self.receive("Yes! I just need a ride to the trailhead.", from: peer, at: minutes(7), store: store)
            Self.send("Eli’s driving from town. He has two seats left.", to: peer, at: minutes(4), store: store)
            Self.receive("Perfect! Can you share his contact?", from: peer, at: minutes(1), store: store)
            Self.send(card.fallbackText, card: card, to: peer, at: minutes(0.2), store: store)
            return
        }
        let mine = SharedContact(destination: own, name: "Demo")
        if self == .received || self == .review || self == .saved {
            // The three incoming states of the board: not verified, our own address, and a new one.
            Self.receive(card.fallbackText, card: card, from: peer, at: minutes(3), signature: .unknownSender, store: store)
            Self.receive(mine.fallbackText, card: mine, from: peer, at: minutes(2), store: store)
            Self.receive("Eli can give you a ride.", card: card, from: peer, at: minutes(0.2), store: store)
            return
        }
        Self.receive("Are you joining us on Saturday?", from: peer, at: minutes(10), store: store)
        Self.send("Yes! I just need a ride to the trailhead.", to: peer, at: minutes(7), store: store)
        Self.receive("Eli’s driving from town. He has two seats left.", from: peer, at: minutes(4), store: store)
        Self.send("Perfect! Can you share his contact?", to: peer, at: minutes(1), store: store)
        guard self == .states else {
            let shared = SharedContact(destination: Self.stranger, name: "Robin Reyes")
            Self.receive(shared.fallbackText, card: shared, from: peer, at: minutes(0.2), store: store)
            return
        }
        let blocked = SharedContact(destination: DemoNetwork.blockedSavedPerson, name: "Luca Rossi")
        let unnamed = SharedContact(destination: Self.stranger, name: nil)
        Self.receive(card.fallbackText, card: card, from: peer, at: minutes(0.9), store: store)
        Self.receive(blocked.fallbackText, card: blocked, from: peer, at: minutes(0.8), store: store)
        Self.receive(mine.fallbackText, card: mine, from: peer, at: minutes(0.7), store: store)
        Self.receive(unnamed.fallbackText, card: unnamed, from: peer, at: minutes(0.6), store: store)
        Self.receive("This is the driver I told you about.", card: card, from: peer, at: minutes(0.5), store: store)
        Self.receive(card.fallbackText, card: card, from: peer, at: minutes(0.45), signature: .unknownSender, store: store)
        Self.receive(card.fallbackText, card: card, from: peer, at: minutes(0.4), signature: .unknownSender, checkEnded: true, store: store)
        // An address in ordinary text.
        Self.receive("Eli’s address is \(Self.eli.destination.hex), just in case.", from: peer, at: minutes(0.35), store: store)
        Self.send(card.fallbackText, card: card, to: peer, at: minutes(0.3), fails: true, store: store)
    }

    /// Saves and blocks the people of the board.
    @MainActor
    public func prepare(_ model: MessengerModel) async {
        let contacts = ContactsModel.shared(for: model)
        switch self {
        case .nobody:
            contacts.save(Self.eli.destination, alias: Self.eli.name)
        case .received, .review, .blocked:
            for person in DemoNetwork.savedPeople where person.destination != Self.eli.destination {
                contacts.save(person.destination, alias: person.name)
            }
            if self == .blocked { await model.block(Self.stranger) }
        case .share, .chosen, .search, .noMatch, .sent, .states, .saved:
            await SavedContactBoard.all.prepare(model)
        }
    }

    /// The contact whose picker Contacts opens for the requested board, once it is saved; nil when no
    /// board asks for it.
    @MainActor
    public static func sharedPerson(in contacts: ContactsModel) async -> Data? {
        guard requested != nil else { return nil }
        for _ in 0..<40 where !contacts.isSaved(eli.destination) || contacts.announcedName(eli.destination) == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
        return eli.destination
    }

    /// Types the words of the requested board in the picker and chooses its recipient, once
    /// everybody is saved.
    ///
    /// - Returns: Whether the board has words, so its field is edited.
    @MainActor
    @discardableResult
    public static func play(_ share: ContactShareModel) async -> Bool {
        guard let board = requested else { return false }
        requested = nil
        guard board != .nobody else { return false }
        for _ in 0..<40 where share.results().destinations.count < DemoNetwork.savedPeople.count - 2 {
            try? await Task.sleep(for: .milliseconds(250))
        }
        switch board {
        case .chosen: share.select(Self.maya.destination)
        case .search:
            share.text = "Alex"
            if let first = share.results().destinations.first { share.select(first) }
        case .noMatch: share.text = "Robin"
        default: break
        }
        return !share.text.isEmpty
    }

    /// Stores a received message, read. With `checkEnded`, one whose signature can no longer be checked.
    private static func receive(
        _ text: String, card: SharedContact? = nil, from peer: Data, at date: Date, signature: MessageSignature = .valid,
        checkEnded: Bool = false, store: MessengerStore
    ) {
        let hash = Data("card-\(Int(date.timeIntervalSince1970 * 10))".utf8) + peer
        _ = store.addInbound(InboundMessage(
            messageHash: hash, source: peer, sentAt: date,
            receivedAt: date.addingTimeInterval(2), title: "", content: text, signature: signature, route: .direct,
            sharedContact: card
        ), read: true)
        guard signature == .unknownSender else { return }
        if checkEnded {
            store.endSignatureChecks(from: [peer], messageHashes: [hash])
            return
        }
        // Its bytes wait for the sender's key, so the check has not ended.
        store.applyAwaitingKeyChange(MessagesAwaitingKeyChange(added: [MessageAwaitingKey(
            messageHash: hash, source: peer, receivedAt: date.addingTimeInterval(2), route: .direct,
            packed: Data(repeating: 0x01, count: 64)
        )], removed: []))
    }

    /// Stores a message of ours, delivered or failed.
    private static func send(
        _ text: String, card: SharedContact? = nil, to peer: Data, at date: Date, fails: Bool = false, store: MessengerStore
    ) {
        let id = UUID()
        _ = store.addOutbound(id: id, to: peer, text: text, at: date, sharedContact: card)
        guard !fails else {
            _ = store.updateOutbound(id: id, status: .failed(reason: "No path to the recipient."))
            return
        }
        _ = store.updateOutbound(id: id, status: .sent(at: date.addingTimeInterval(1)))
        _ = store.updateOutbound(id: id, status: .delivered(at: date.addingTimeInterval(3)))
    }
}
#endif
