// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import RNSKit

/// Text formatting shared by the screens.
enum Formatting {
    /// Shortens an address to its first and last four hexadecimal digits, for example `a3f1…9c2e`.
    static func shortAddress(_ hash: Data) -> String {
        let hex = hash.hex
        guard hex.count > 9 else { return hex }
        return "\(hex.prefix(4))…\(hex.suffix(4))"
    }

    /// The address as the conversation header shows it, for example `5df1a27e…ab73d09`.
    static func headerAddress(_ hash: Data) -> String {
        PeerPresentation.standardAddress(hash)
    }

    /// Up to two initials of a peer's name (whole grapheme clusters); the first two digits of
    /// its address when unnamed.
    static func initials(_ peer: StoredPeer) -> String {
        peer.avatarInitials
    }

    /// The time of the latest message in the chat list: the time today, "Yesterday", or the date.
    static func listTime(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// The day chip of a conversation: "Today", "Yesterday", or the date.
    static func dayChip(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// The name to show for a peer: its display name, or "Unnamed · " and an address suffix.
    static func peerName(_ peer: StoredPeer) -> String {
        peer.presentedName
    }

    /// Describes a hop count, for example `1 hop` or `2 hops`.
    static func hops(_ count: Int) -> String {
        count == 1 ? "1 hop" : "\(count) hops"
    }

    /// Describes how long ago something happened in a compact form: `now`, `1 min`, `2 h`, `3 d`.
    static func relativeTime(since date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 {
            return "now"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes) min"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) h"
        }
        return "\(hours / 24) d"
    }

    /// The time of a message: the time of day for today, the date and time otherwise.
    static func messageTime(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// The label of a connection state, shown next to its status color.
    static func connectionLabel(_ status: ConnectionStatus) -> String {
        switch status {
        case .disconnected:
            return "Disconnected"
        case .connecting:
            return "Connecting…"
        case .connected:
            return "Connected"
        case .waitingToReconnect:
            return "Connection lost"
        }
    }

    /// The server as shown to the user: its name when it has one, and its address.
    static func server(_ settings: AppSettings) -> String {
        let address = "\(settings.endpoint.host):\(settings.endpoint.port)"
        let name = settings.nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? address : "\(name) · \(address)"
    }

    /// How long ago an announce was heard, as the boards write it: `Just now`, `4 min ago`,
    /// `2 h ago`, `1 d ago`.
    static func heardAgo(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 {
            return "Just now"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return "\(minutes) min ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) h ago"
        }
        return "\(hours / 24) d ago"
    }

    /// The endpoint as `host:port`, with brackets around an IPv6 address.
    static func endpoint(_ endpoint: NodeEndpoint) -> String {
        let host = endpoint.host.contains(":") ? "[\(endpoint.host)]" : endpoint.host
        return "\(host):\(endpoint.port)"
    }

    /// How long ago something happened in words, for example `12 seconds ago` or `3 minutes ago`.
    static func timeAgo(since date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 5 {
            return "Just now"
        }
        if seconds < 60 {
            return "\(seconds) seconds ago"
        }
        let minutes = seconds / 60
        if minutes < 60 {
            return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        let days = hours / 24
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }

    /// A second line with details of the connection state, or nil when there are none.
    static func connectionDetail(_ status: ConnectionStatus, settings: AppSettings, now: Date) -> String? {
        switch status {
        case .waitingToReconnect(let retryAt, let reason):
            let seconds = Int(retryAt.timeIntervalSince(now).rounded(.up))
            let retry = seconds > 0 ? "Retrying in \(seconds) s" : "Retrying…"
            return reason.isEmpty ? retry : "\(retry). \(reason)"
        case .disconnected, .connecting, .connected:
            return "\(settings.endpoint.host):\(settings.endpoint.port)"
        }
    }

    /// A short description of the delivery state of an outbound message.
    static func delivery(_ state: DeliveryState) -> String {
        switch state {
        case .queued:
            return "Queued"
        case .waitingForPath:
            return "Waiting for path"
        case .sent:
            return "Sent"
        case .delivered:
            return "Delivered"
        case .failed, .preparing, .sendingToRelay, .storedForDelivery, .storageUnconfirmed, .relayFailed, .retrying, .stopped:
            return DeliveryReceipt(state).text
        }
    }
}

extension MessengerModel {
    /// A peer as the screens show it: the local alias of a saved contact replaces the announced
    /// name, which stays available in the contact details.
    @MainActor
    func peerWithAlias(_ destination: Data) -> StoredPeer {
        withAlias(peer(destination))
    }

    /// The name of a conversation title: the peer's name, with the last four address digits
    /// when another known peer shows the same name (unnamed peers carry them already).
    @MainActor
    func titleName(_ destination: Data) -> String {
        let shown = peerWithAlias(destination)
        let name = Formatting.peerName(shown)
        guard let trimmed = shown.trimmedName else { return name }
        // Counted once per change of the peers or contacts: a phone can know thousands of peers,
        // and titles render in every chat row, header and reply quote.
        let others = ContactsModel.shared(for: self).shownNameCount(trimmed) - (knownPeer(destination) != nil ? 1 : 0)
        let isShared = others > 0
        return isShared ? "\(name) · \(destination.hex.suffix(4))" : name
    }

    /// The same peer with the local alias of a saved contact as its name, when there is one.
    @MainActor
    func withAlias(_ peer: StoredPeer) -> StoredPeer {
        var shown = peer
        if let name = ContactsModel.shared(for: self).name(for: peer.destination) {
            shown.displayName = name
        }
        return shown
    }
}
