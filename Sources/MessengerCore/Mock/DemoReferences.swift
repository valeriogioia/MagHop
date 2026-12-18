// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

// The scripted demo network exists in debug builds only (screenshots, previews and tests);
// release builds compile it out, so they carry neither the mock engine nor its sample data.
#if DEBUG
import Foundation
import RNSKit

/// Maya Chen's conversation of the reply and reaction boards (`mvp-replies`, `mvp-reply-details`,
/// `mvp-reactions` and `mvp-reaction-states`), for screenshots with the mock engine: two
/// messages each way, a reply each way, and reactions on both sides.
public enum DemoReferences {
    /// Maya's address.
    public static let maya = Data(hex: "6d61796163686e6e2a7e10c4b3d95f21")!
    /// Maya's name.
    public static let mayaName = "Maya Chen"

    /// The texts of the conversation, oldest first.
    public enum Text {
        /// Maya's question.
        public static let coffee = "Coffee by the lake?"
        /// Our answer.
        public static let six = "See you at six!"
        /// Maya's news, which the reaction boards react to.
        public static let pier = "I got us a table on the pier."
        /// Our reply to `pier`.
        public static let camera = "Perfect, I’ll bring the camera."
        /// Maya's reply to `six`.
        public static let ticket = "Six works. Meet at the ticket office."
        /// The draft of the reply strip board.
        public static let draft = "Yes, the north pier."
        /// The caption of Maya's photo, for the App Store screenshots (`reference-photo`).
        public static let view = "The view from our table."
    }

    /// The LXMF hash of Maya's photo message (`reference-photo`).
    static let photoHash = Data(repeating: 0xC7, count: 32)

    /// Maya's photo message of the `reference-photo` screen, sent two minutes before `now`: the
    /// demo landscape at Small with a caption. Hand it to the model as a received message, so
    /// that its attachment is stored like any other.
    public static func photoMessage(now: Date) -> InboundMessage {
        var fields = LXMFAttachmentFields()
        let photo = DemoAttachments.photo(width: 1200, height: 900)
        fields.image = .init(format: "jpg", data: (try? PhotoEncoder.encode(photo, quality: .small).data) ?? photo)
        return InboundMessage(
            messageHash: photoHash, source: maya, sentAt: now.addingTimeInterval(-120), receivedAt: now.addingTimeInterval(-118),
            title: "", content: Text.view, signature: .valid, route: .direct, attachments: fields
        )
    }

    /// Our ❤️ on Maya's photo (`reference-photo`), added with `seed`.
    ///
    /// - Parameters:
    ///   - store: The mock store.
    ///   - own: Our `lxmf.delivery` destination.
    ///   - now: The time of launch.
    public static func seedPhotoReaction(_ store: MessengerStore, own: Data, now: Date) {
        _ = store.applyReaction(StoredReaction(
            peer: maya, target: photoHash, author: own, emoji: "❤️", sentAt: now.addingTimeInterval(-60), messageHash: nil
        ))
    }

    /// The LXMF hashes of Maya's messages.
    static let coffeeHash = Data(repeating: 0xC1, count: 32)
    static let pierHash = Data(repeating: 0xC3, count: 32)
    static let ticketHash = Data(repeating: 0xC5, count: 32)
    /// The LXMF hashes of ours.
    static let sixHash = Data(repeating: 0xD2, count: 32)
    static let cameraHash = Data(repeating: 0xD4, count: 32)

    /// Adds Maya, her conversation and its reactions to a mock store, once. With
    /// `failedReaction`, our 🙏 to her first message failed (Couldn’t send 🙏, Try again).
    ///
    /// - Parameters:
    ///   - store: The mock store.
    ///   - own: Our `lxmf.delivery` destination, the author of our reactions.
    ///   - now: The time of launch; the messages are a few minutes older.
    ///   - failedReaction: Whether to add the failed reaction.
    public static func seed(_ store: MessengerStore, own: Data, now: Date, failedReaction: Bool) {
        guard store.messages(with: maya).isEmpty else { return }
        _ = store.recordAnnouncement(PeerAnnouncement(
            destination: maya, displayName: mayaName, identityHash: Data(repeating: 0x6D, count: 16),
            heardAt: now.addingTimeInterval(-60), hops: 1, rawPacket: Data("mock-announce".utf8) + maya
        ))
        func minutes(_ value: Double) -> Date { now.addingTimeInterval(-value * 60) }
        receive(Text.coffee, hash: coffeeHash, at: minutes(12), store: store)
        send(Text.six, hash: sixHash, at: minutes(10), reply: nil, store: store)
        receive(Text.pier, hash: pierHash, at: minutes(8), store: store)
        send(Text.camera, hash: cameraHash, at: minutes(6), reply: OutgoingReply(messageHash: pierHash, quote: Text.pier), store: store)
        receive(Text.ticket, hash: ticketHash, at: minutes(4), reply: .reference(messageHash: sixHash, quote: Text.six), store: store)
        store.markRead(maya)

        let reactions: [(target: Data, author: Data, emoji: String, at: Double)] = [
            (sixHash, maya, "❤️", 9),
            (pierHash, maya, "❤️", 7),
            (pierHash, own, "👍", 7),
            (ticketHash, maya, "👍", 3),
            (ticketHash, own, "👍", 3),
        ]
        for reaction in reactions {
            _ = store.applyReaction(StoredReaction(
                peer: maya, target: reaction.target, author: reaction.author, emoji: reaction.emoji, sentAt: minutes(reaction.at),
                messageHash: reaction.author == own ? nil : Data(repeating: UInt8(reaction.at), count: 32)
            ))
        }
        if failedReaction {
            store.addPendingReaction(PendingReaction(
                id: UUID(), peer: maya, target: coffeeHash, change: .react(emoji: "🙏", replacing: false), issuedAt: minutes(1),
                retryUntil: now.addingTimeInterval(24 * 3600), failure: "No path to the recipient."
            ))
        }
    }

    /// Stores one of Maya's messages, read, with a valid signature.
    private static func receive(_ text: String, hash: Data, at date: Date, reply: InboundReply? = nil, store: MessengerStore) {
        _ = store.addInbound(InboundMessage(
            messageHash: hash, source: maya, sentAt: date, receivedAt: date.addingTimeInterval(2), title: "",
            content: text, signature: .valid, route: .direct, reply: reply
        ), read: true)
    }

    /// Stores one of ours, delivered, with its LXMF hash.
    private static func send(_ text: String, hash: Data, at date: Date, reply: OutgoingReply?, store: MessengerStore) {
        let id = UUID()
        _ = store.addOutbound(id: id, to: maya, text: text, at: date, reply: reply)
        _ = store.recordOutboundMessage(id: id, messageHash: hash, requestsReceipt: false)
        _ = store.updateOutbound(id: id, status: .sent(at: date.addingTimeInterval(1)))
        _ = store.updateOutbound(id: id, status: .delivered(at: date.addingTimeInterval(3)))
    }
}
#endif
