// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@Suite("Personal status presentation")
struct PersonalStatusPresentationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Contact details give the source and the age of the status")
    func sourceAndAge() {
        let shared = PeerPersonalStatus(text: "At the lake", provenance: .privateContact, updatedAt: now.addingTimeInterval(-12 * 60))
        let announced = PeerPersonalStatus(text: "Back Monday", provenance: .publicAnnounce, updatedAt: now.addingTimeInterval(-2 * 3600 - 5))
        let fresh = PeerPersonalStatus(text: "Busy", provenance: .privateContact, updatedAt: now.addingTimeInterval(10))
        #expect(shared.sourceAndAge(now: now) == "Shared privately · Received 12 min ago")
        #expect(announced.sourceAndAge(now: now) == "Public · Announced 2 h ago")
        #expect(fresh.sourceAndAge(now: now) == "Shared privately · Received just now")
        #expect(announced.isPublic)
        #expect(!shared.isPublic)
    }

    @Test("The status text is isolated and read with its source")
    func isolation() {
        let status = PeerPersonalStatus(text: "أراكم غدًا", provenance: .publicAnnounce, updatedAt: now)
        #expect(status.isolatedText == "\u{2068}أراكم غدًا\u{2069}")
        #expect(status.accessibilityDescription == "Status: \u{2068}أراكم غدًا\u{2069}, public")
    }

    @Test("The counter shows from 40 bytes and the correction over 50")
    func measure() {
        #expect(StatusDraftMeasure("On a hike").counterText == nil)
        let near = StatusDraftMeasure("Taking the ridge trail. Back by 6 🏔️")
        #expect(near.counterText == "\(near.byteCount) of 50 bytes")
        #expect(near.correctionText == nil)
        let exact = StatusDraftMeasure(String(repeating: "a", count: 50))
        #expect(exact.counterText == "50 of 50 bytes")
        #expect(exact.correctionText == nil)
        let over = StatusDraftMeasure("Taking the river trail. Back at the cabin by 7 🏔️")
        #expect(over.counterText == "54 of 50 bytes")
        #expect(over.correctionText == "Remove 1 character.")
        #expect(over.limitAnnouncement == "Status too long. Remove 1 character.")
        let far = StatusDraftMeasure(String(repeating: "a", count: 53))
        #expect(far.correctionText == "Remove 3 characters.")
    }

    @Test("The editor hints at a removal only when a saved status would be cleared")
    func hints() {
        var draft = PersonalStatusDraft(OwnPersonalStatus(text: "On a hike", audience: .contacts))
        #expect(draft.hintText == "Up to 50 bytes. Emoji can use several bytes.")
        draft.clear()
        #expect(draft.hintText == "Save to remove your status for everyone.")
        draft.text = "  "
        #expect(draft.hintText == "Save to remove your status for everyone.")
        let empty = PersonalStatusDraft(OwnPersonalStatus())
        #expect(empty.hintText == "Up to 50 bytes. Emoji can use several bytes.")
        #expect(draft.deliveryNote.hasPrefix("Updates arrive"))
        draft.audience = .nobody
        #expect(draft.deliveryNote.hasPrefix("Your note stays on this device."))
    }
}
