// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

/// Mute notifications, per conversation.
///
/// A muted conversation delivers no notification and no sound. Its messages still count as
/// unread inside the app (the row, the Unread filter, the conversation), but they are left out
/// of the app icon badge, as in iOS Messages. Unmuting, or the end of a timed mute, restores
/// notifications for new messages and the badge. Nothing is sent on the network.
extension MessengerModel {
    /// Whether notifications of the conversation with `destination` are muted now.
    public func isMuted(_ destination: Data) -> Bool {
        guard let until = mutedConversations[destination] else { return false }
        return until.map { $0 > now() } ?? true
    }

    /// When the mute of `destination` ends: nil when it is not muted, `.distantFuture` for Always.
    public func muteEnd(of destination: Data) -> Date? {
        guard isMuted(destination), let until = mutedConversations[destination] else { return nil }
        return until ?? .distantFuture
    }

    /// Mutes (for `duration`) or unmutes the conversation with `destination`. The setting is
    /// written before it applies; on a write failure nothing changes.
    ///
    /// - Returns: Whether the conversation is now in the requested state.
    @discardableResult
    public func setMuted(_ muted: Bool, for destination: Data, duration: MuteDuration = .always) -> Bool {
        do {
            if muted {
                try muteList.mute(destination, until: duration.end(from: now()))
            } else {
                try muteList.unmute(destination)
            }
        } catch {
            return false
        }
        reloadMutes()
        updateNotifications()
        return true
    }

    /// The app icon badge: the unread messages of conversations that are neither blocked nor
    /// muted.
    public var badgeUnreadCount: Int {
        peers.reduce(0) { total, peer in
            isBlocked(peer.destination) || isMuted(peer.destination) ? total : total + peer.unreadCount
        }
    }

    /// Reads the in-memory mute state from the durable list.
    func reloadMutes() {
        var muted: [Data: Date?] = [:]
        for entry in muteList.entries {
            muted.updateValue(entry.until, forKey: entry.destination)
        }
        mutedConversations = muted
    }
}
