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

    /// The source and age on contact details: "Public · Announced 2 h ago" or
    /// "Shared privately · Received 12 min ago". A private status is aged by local receipt
    /// time, a public one by when its announce was heard.
    public func sourceAndAge(now: Date) -> String {
        "\(sourceLabel) · \(isPublic ? "Announced" : "Received") \(Self.age(since: updatedAt, now: now))"
    }

    /// What VoiceOver reads for the status after the name: the note, then its source.
    public var accessibilityDescription: String {
        "Status: \(isolatedText), \(isPublic ? "public" : "private")"
    }

    /// An age such as "just now", "12 min ago", "2 h ago" or "3 d ago".
    static func age(since date: Date, now: Date) -> String {
        let text = ContactFormatting.lastAnnounce(date, now: now)
        return text == "Just now" ? "just now" : text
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
