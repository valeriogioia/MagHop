// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import RNSKit

/// The local notification of a message received while the app is in the background.
///
/// One notification per conversation: its identifier and thread are the peer's address, so a
/// newer message replaces the earlier notification of the same chat. The body of a message
/// with an invalid signature is never shown. What the alert reveals follows the device's
/// Notification previews choice (`NotificationPreview`), whatever App Lock does.
public struct MessageNotification: Equatable, Sendable {
    /// The app's name, which the system shows on an alert without a title (No preview).
    public static let appName = "MagHop"
    /// The notification category of message alerts. The app registers it with "New message" as
    /// the placeholder the system shows when iOS hides previews, and without the title.
    public static let categoryIdentifier = "message"
    /// The key of the peer's address (hex) in the notification's user info.
    public static let peerKey = "peer"
    /// The body shown instead of a message whose signature is invalid.
    public static let unverifiedBody = "New message (signature not verified)"
    /// The body shown when the message has no text.
    public static let emptyBody = "New message"
    /// Longest body, in characters; longer text is cut and ends with an ellipsis.
    public static let maximumBodyLength = 160

    /// The peer whose conversation the notification opens.
    public var peer: Data
    /// The sender's name: the contact's name, else the announced name, else a short address.
    /// Empty when the preview choice hides the sender: the system then shows the app's name.
    public var title: String
    /// The message text, shortened, or a neutral line when it must not be shown.
    public var body: String
    /// The app's unread count, for the badge.
    public var badge: Int
    /// Whether the alert is quiet: no sound or vibration (reaction alerts).
    public var isQuiet = false
    /// The identifier of a request that is not the conversation's own (a reaction alert, one
    /// per original message); nil for message alerts.
    public var customIdentifier: String?

    /// Creates a notification.
    public init(peer: Data, title: String, body: String, badge: Int) {
        self.peer = peer
        self.title = title
        self.body = body
        self.badge = badge
    }

    /// Creates the notification of a received message, revealing only what `preview` allows.
    ///
    /// - Name and message: the sender's name (a short address when it has none) and the text.
    /// - Name only: the sender's name, or the app's name when it has none, and "New message".
    /// - No preview: the app's name and "New message"; neither the sender nor the text.
    ///
    /// - Parameters:
    ///   - message: The message, as stored.
    ///   - senderName: The sender's name, or nil when it has none.
    ///   - badge: The app's unread count.
    ///   - preview: The device's Notification previews choice.
    public init(message: StoredMessage, senderName: String?, badge: Int, preview: NotificationPreview = .default) {
        let name = senderName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownName = (name?.isEmpty ?? true) ? nil : name
        let title: String
        let body: String
        switch preview {
        case .nameAndMessage:
            title = knownName ?? ContactFormatting.unnamedLabel(message.peer)
            body = SignatureNotice(message) == .invalid ? Self.unverifiedBody : Self.shortened(Self.shownText(of: message))
        case .nameOnly:
            title = knownName ?? ""
            body = Self.emptyBody
        case .hidden:
            title = ""
            body = Self.emptyBody
        }
        self.init(peer: message.peer, title: title, body: body, badge: badge)
    }

    /// The fixed sample of the Notification previews screen for `preview`: Alice's "See you at
    /// six!", never a real conversation.
    public static func sample(for preview: NotificationPreview) -> MessageNotification {
        let message = StoredMessage(
            id: UUID(uuidString: "6E0F3C1A-5B2D-4C8E-9A71-2F4D6B8C0E13") ?? UUID(),
            peer: Data(repeating: 0xA1, count: ContactAddress.byteCount),
            direction: .inbound,
            text: "See you at six!",
            date: Date(timeIntervalSince1970: 0),
            signature: .valid
        )
        return MessageNotification(message: message, senderName: "Alice", badge: 1, preview: preview)
    }

    /// The title as the system shows it: the app's name when the notification has none.
    public var displayTitle: String {
        title.isEmpty ? Self.appName : title
    }

    /// What VoiceOver reads for the alert: only the shown title and body.
    public var accessibilityText: String {
        "\(displayTitle), \(body)"
    }

    /// The identifier of the notification request: one per conversation.
    public var identifier: String {
        customIdentifier ?? Self.identifier(for: peer)
    }

    /// The thread the system groups the notifications of a conversation under.
    public var threadIdentifier: String {
        peer.hex
    }

    /// The user info of the notification: the peer's address.
    public var userInfo: [String: String] {
        [Self.peerKey: peer.hex]
    }

    /// The identifier of the notification of a conversation.
    public static func identifier(for peer: Data) -> String {
        "chat-\(peer.hex)"
    }

    /// The peer named by a notification's user info, or nil when it holds no valid address.
    public static func peer(fromUserInfo userInfo: [AnyHashable: Any]) -> Data? {
        guard let hex = userInfo[peerKey] as? String,
              let peer = Data(hex: hex),
              peer.count == ContactAddress.byteCount else { return nil }
        return peer
    }

    /// The text a notification may show for `message`: its visible text (without the automatic
    /// file name label of a received photo), or a short label ("Photo") for an attachment
    /// without text and for a contact card ("Contact · Eli Brooks").
    static func shownText(of message: StoredMessage) -> String {
        let text = message.previewText
        guard message.hasAttachments, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        return PhotoCaption.previewSummary(of: message)
    }

    /// The text cut to `maximumBodyLength` characters, without surrounding whitespace.
    public static func shortened(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return emptyBody }
        guard trimmed.count > maximumBodyLength else { return trimmed }
        let cut = trimmed.prefix(maximumBodyLength - 1).trimmingCharacters(in: .whitespacesAndNewlines)
        return cut + "…"
    }
}

/// Shows local notifications and the app badge. The app implements it with
/// `UNUserNotificationCenter`; tests record the calls.
@MainActor
public protocol MessageNotifying: AnyObject {
    /// Shows the notification, replacing the earlier one of the same conversation.
    func deliver(_ notification: MessageNotification)
    /// Sets the app badge to `count` (zero clears it).
    func setBadgeCount(_ count: Int)
    /// Removes the delivered notification of a conversation, once it was read.
    func removeDelivered(for peer: Data)
    /// Removes every delivered or pending notification of the app, when the preview choice
    /// became stricter and earlier alerts reveal more than it allows. The messages stay.
    func removeAllDelivered()
    /// Removes the delivered notification with this identifier, silently (a withdrawn reaction).
    func removeDelivered(identifier: String)
    /// Removes the alert of MagHop's server, once everything on MagHop's relay has arrived: each
    /// message then has a notification of its own.
    func removeServerAlert()
}

extension MessageNotifying {
    /// Does nothing: without Instant notifications there is no such alert.
    public func removeServerAlert() {}
    /// Does nothing: notifiers that show reaction alerts remove them by identifier.
    public func removeDelivered(identifier: String) {}
}

extension MessageNotification {
    /// The body of a reaction alert when the preview shows the message.
    public static func reactionBody(_ emoji: String) -> String {
        "Reacted \(emoji) to your message"
    }

    /// The body of a reaction alert when the preview hides the message.
    public static let reactionHiddenBody = "New activity"

    /// The identifier of the reaction alert for one original message: a change replaces it and
    /// a removal withdraws it.
    public static func reactionIdentifier(peer: Data, target: Data) -> String {
        "reaction-\(peer.hex)-\(target.prefix(16).hex)"
    }

    /// The quiet alert of a verified reaction to one of the owner's messages, grouped with the
    /// conversation's thread, revealing only what `preview` allows:
    ///
    /// - Name and message: "Maya" / "Reacted ❤️ to your message".
    /// - Name only: "Maya" / "New activity" (the app's name when the sender has no name).
    /// - No preview: "MagHop" / "New activity".
    ///
    /// - Parameters:
    ///   - peer: The author's destination, whose chat the alert opens.
    ///   - target: The LXMF hash of the original message.
    ///   - emoji: The reaction.
    ///   - senderName: The author's name, or nil when it has none.
    ///   - badge: The app's unread count, which reactions never change.
    ///   - preview: The device's Notification previews choice.
    public static func reaction(
        peer: Data, target: Data, emoji: String, senderName: String?, badge: Int, preview: NotificationPreview = .default
    ) -> MessageNotification {
        let name = senderName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let knownName = (name?.isEmpty ?? true) ? nil : name
        let title: String
        let body: String
        switch preview {
        case .nameAndMessage:
            title = knownName ?? ContactFormatting.unnamedLabel(peer)
            body = reactionBody(emoji)
        case .nameOnly:
            title = knownName ?? ""
            body = reactionHiddenBody
        case .hidden:
            title = ""
            body = reactionHiddenBody
        }
        var notification = MessageNotification(peer: peer, title: title, body: body, badge: badge)
        notification.isQuiet = true
        notification.customIdentifier = reactionIdentifier(peer: peer, target: target)
        return notification
    }
}
