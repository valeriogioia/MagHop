// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import Observation

/// What a message alert reveals on this device (Settings → Privacy → Notification previews, also
/// linked from Settings → Notifications). It is a device preference, independent of the iOS
/// authorization and of App Lock: turning App Lock, Face ID or Lock after on or off never
/// changes it. iOS may still hide more.
public enum NotificationPreview: String, CaseIterable, Codable, Sendable {
    /// The sender and a short message (the default).
    case nameAndMessage
    /// The sender and "New message".
    case nameOnly
    /// The app's name and "New message".
    case hidden

    /// The choice of a device that never picked one.
    public static let `default`: NotificationPreview = .nameAndMessage

    /// The label of the choice, in the picker and in the rows that open it.
    public var title: String {
        switch self {
        case .nameAndMessage: return "Name and message"
        case .nameOnly: return "Name only"
        case .hidden: return "No preview"
        }
    }

    /// How much an alert reveals: 2 for the name and the message, 1 for the name, 0 for nothing.
    public var disclosure: Int {
        switch self {
        case .nameAndMessage: return 2
        case .nameOnly: return 1
        case .hidden: return 0
        }
    }

    /// Whether this choice reveals less than `other`, so that alerts delivered under `other`
    /// must be removed.
    public func isStricter(than other: NotificationPreview) -> Bool {
        disclosure < other.disclosure
    }
}

/// The device's Notification previews choice, saved in the user defaults (not in the identity's
/// settings, so a restored or replaced identity keeps it). Selecting a stricter choice calls
/// `onStricter`, which removes the alerts that reveal more than it allows.
@MainActor
@Observable
public final class NotificationPreviewSettings {
    /// The user defaults key of the choice.
    public nonisolated static let defaultsKey = "notificationPreview"

    /// The current choice.
    public private(set) var preview: NotificationPreview
    @ObservationIgnored private let defaults: UserDefaults
    /// Called after the choice became stricter, with the new choice.
    @ObservationIgnored public var onStricter: (@MainActor (NotificationPreview) -> Void)?

    /// Reads the saved choice from `defaults`; a missing or unknown value is the default.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preview = Self.stored(in: defaults)
    }

    /// The choice saved in `defaults`, or the default when there is none or it is unknown.
    public nonisolated static func stored(in defaults: UserDefaults) -> NotificationPreview {
        defaults.string(forKey: defaultsKey).flatMap(NotificationPreview.init(rawValue:)) ?? .default
    }

    /// Saves `newValue` at once. It never asks for the notification permission. Returns whether
    /// it is stricter than the previous choice (then `onStricter` was called).
    @discardableResult
    public func select(_ newValue: NotificationPreview) -> Bool {
        guard newValue != preview else { return false }
        let stricter = newValue.isStricter(than: preview)
        preview = newValue
        defaults.set(newValue.rawValue, forKey: Self.defaultsKey)
        if stricter {
            onStricter?(newValue)
        }
        return stricter
    }
}
