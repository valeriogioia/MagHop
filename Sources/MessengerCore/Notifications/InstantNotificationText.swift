// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// The English texts of Instant notifications (design/shared/instant-notifications.js), the same
/// on every device.
public enum InstantNotificationText {
    /// One part of What our server sees.
    public struct Section: Equatable, Sendable {
        /// The heading.
        public let title: String
        /// The explanation under it.
        public let paragraphs: [String]
    }

    /// The name of the switch.
    public static let title = "Instant notifications"
    /// The title of the notice.
    public static let noticeTitle = "Get messages sooner"
    /// The privacy summary, in the notice and under the switch while it is on.
    public static let summary = "For faster alerts, MagHop’s server links your address to this device and sees when messages arrive and how large they are. It can’t read your messages."
    /// The only way out of the notice.
    public static let next = "Continue"
    /// The link to the explanation, and its title.
    public static let explanation = "What our server sees"
    /// The parts of the explanation.
    public static let sections = [
        Section(
            title: "MagHop’s server",
            paragraphs: [
                "Our server links your MagHop address to a code from Apple that identifies MagHop on this device. It sees when a message arrives for you and how large it is. It can’t read your text or open your photos, videos, voice notes or files.",
                "The sender’s app tells our server which updates don’t need a “New message” alert. The server can’t tell who sent an update or whether it’s a receipt, reaction, profile photo or status update.",
            ]
        ),
        Section(
            title: "Apple",
            paragraphs: ["Apple sees when MagHop sends an alert to this device. We send only “New message”. Apple sees neither the sender nor the message."]
        ),
        Section(
            title: "Which messages arrive sooner?",
            paragraphs: ["Only messages that reach MagHop’s server. Alerts for other messages may arrive later."]
        ),
        Section(
            title: "If you turn this off",
            paragraphs: ["Our server removes the link between your address and this device. Messages may arrive later. Everything else still works."]
        ),
    ]
    /// The link after the explanation.
    public static let policy = "Privacy policy"
    /// Under the switch while it is off.
    public static let off = "Our server removes the link between your address and this device. Messages may arrive later."
    /// Under the switch while the system does not allow notifications.
    public static let denied = "Notifications are off in Settings."
    /// Under the switch while the device could not be linked yet.
    public static let pending = "Not active yet. MagHop will try again."
    /// Under the switch, off, while the link could not be removed yet.
    public static let removing = "We’ll remove the link between your address and this device when you’re back online."
    /// Under the switch while none of the servers is MagHop's.
    public static let otherServers = "Works for messages that pass through MagHop’s server."
    /// The action that adds MagHop's server.
    public static let addServer = "Add MagHop server"
    /// The action that saves it, after the review.
    public static let confirmServer = "Add server"
    /// Added to the final warning before a linked identity is deleted or replaced.
    public static let identityRemoval = "We’ll also remove the link between this address and this device."
}

/// What stands under the switch of Instant notifications: exactly one note, also read with it.
public enum InstantNotificationNote: Equatable, Sendable {
    /// On and working, or being linked: the privacy summary.
    case summary
    /// The system does not allow notifications.
    case denied
    /// Turned off.
    case off
    /// Turned off, and the server could not be told yet.
    case removing
    /// Turned on, and the device could not be linked yet.
    case pending
    /// Turned on, with no server of MagHop in the list.
    case otherServers

    /// The words of the note.
    public var text: String {
        switch self {
        case .summary: return InstantNotificationText.summary
        case .denied: return InstantNotificationText.denied
        case .off: return InstantNotificationText.off
        case .removing: return InstantNotificationText.removing
        case .pending: return InstantNotificationText.pending
        case .otherServers: return InstantNotificationText.otherServers
        }
    }
}
