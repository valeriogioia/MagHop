// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation

// The text of the personal status screens (RM-063, "Personal status" in design/README.md),
// kept out of the views so that it can be tested.

extension PeerPersonalStatus {
    /// The status text isolated from the surrounding direction (FSI … PDI), so that a
    /// right-to-left note never reorders a name, an address or a time next to it. The text holds
    /// no bidirectional controls of its own: they are removed when the status is validated.
    public var isolatedText: String {
        "\u{2068}\(text)\u{2069}"
    }

    /// Whether the status is marked Public: it came from a public announce.
    public var isPublic: Bool {
        provenance == .publicAnnounce
    }

    /// The source alone: "Public" or "Shared privately".
    public var sourceLabel: String {
        isPublic ? "Public" : "Shared privately"
    }

    /// The SF Symbol of the source on contact details: a globe for a public announce, a lock for
    /// a status shared privately.
    public var sourceSymbol: String {
        isPublic ? "globe" : "lock"
    }

    /// The secondary line under the note on contact details: the source, then the current
    /// network activity, for example "Shared privately · Active" or "Public · Heard recently".
    /// It never says when the status was received or announced.
    ///
    /// - Parameter activity: The network activity text of the contact, as under the name.
    public func secondaryLine(activity: String) -> String {
        "\(sourceLabel) · \(activity)"
    }

    /// What VoiceOver reads for the note under the name: "Personal status: …", without a time.
    public var noteAccessibilityLabel: String {
        "Personal status: \(isolatedText)"
    }

    /// What VoiceOver reads for the note in a row of "Active peers", which leaves the source to the
    /// sheet or popover of the person: "Status, …".
    public var rowAccessibilityLabel: String {
        "Status, \(isolatedText)"
    }

    /// What VoiceOver reads for the secondary line: the source, then the reachability, for
    /// example "Shared privately, direct link open".
    ///
    /// - Parameter reachability: The spoken network activity of the contact.
    public func secondaryAccessibilityLabel(reachability: String) -> String {
        "\(sourceLabel), \(reachability)"
    }

    /// What VoiceOver reads for the status after the name: the note, then its source.
    public var accessibilityDescription: String {
        "Status: \(isolatedText), \(isPublic ? "public" : "private")"
    }
}

/// The line under a contact's name on contact details (`mvp-status-contacts-*`,
/// `mvp-profile-contacts-*`): the network activity alone, or, when the peer has a personal
/// status, its source followed by the network activity. The note itself sits between the name
/// and this line.
public struct ContactStatusLine: Equatable, Sendable {
    /// The personal status shown under the name; nil leaves no note, source or spacing.
    public let status: PeerPersonalStatus?
    /// The network activity of the contact.
    public let activity: ContactActivity
    /// The time the activity text is computed for.
    public let now: Date

    /// Creates the line of a contact.
    public init(status: PeerPersonalStatus?, activity: ContactActivity, now: Date) {
        self.status = status
        self.activity = activity
        self.now = now
    }

    /// The visible text: "Shared privately · Active", "Public · Heard recently", or the activity
    /// alone ("Active") without a status.
    public var text: String {
        let activityText = activity.text(now: now)
        return status?.secondaryLine(activity: activityText) ?? activityText
    }

    /// What VoiceOver reads for the line: the source, when there is a status, then the
    /// reachability ("direct link open" while connected).
    public var accessibilityLabel: String {
        let reachability = activity.accessibilityText(now: now)
        return status?.secondaryAccessibilityLabel(reachability: reachability) ?? reachability
    }

    /// The VoiceOver reading order of the whole header: the name, the note, then the source
    /// with the reachability; without a status, the name and the reachability.
    ///
    /// - Parameter name: The contact's title.
    public func spokenHeader(name: String) -> [String] {
        [name] + (status.map { [$0.noteAccessibilityLabel] } ?? []) + [accessibilityLabel]
    }
}

extension StatusDraftMeasure {
    /// The counter under the editor, from 40 bytes: "41 of 50 bytes"; nil below.
    public var counterText: String? {
        showsCounter ? "\(byteCount) of \(limit) bytes" : nil
    }

    /// The correction over the limit: "Remove 1 character." or "Remove 3 characters."; nil
    /// when the draft fits.
    public var correctionText: String? {
        guard !fits else { return nil }
        let count = max(1, charactersToRemove)
        return "Remove \(count) \(count == 1 ? "character" : "characters")."
    }

    /// The announcement when the draft crosses the limit: "Status too long. Remove 1 character."
    public var limitAnnouncement: String? {
        correctionText.map { "Status too long. \($0)" }
    }
}

extension PersonalStatusDraft {
    /// The hint under the editor: the removal notice when Save would clear a saved status, else
    /// the limit.
    public var hintText: String {
        if original.hasText, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Save to remove your status for everyone."
        }
        return "Up to 50 bytes. Emoji can use several bytes."
    }

    /// The note under the audience row.
    public var deliveryNote: String {
        audience == .nobody
            ? "Your note stays on this device. Previous recipients may see the old note until they receive the removal."
            : "Updates arrive when people connect or check their relay. Your status stays out of public announcements."
    }

    /// The note shown in every editor state: other LXMF apps never receive a private status.
    public static let otherAppsNote = "People using other apps can’t see your status."
}
