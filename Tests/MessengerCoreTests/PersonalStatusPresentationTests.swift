// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@Suite("Personal status presentation")
struct PersonalStatusPresentationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Contact details pair the source with the network activity, never with a time")
    func secondaryLine() {
        let shared = PeerPersonalStatus(text: "At the lake", provenance: .privateContact, updatedAt: now.addingTimeInterval(-12 * 60))
        let announced = PeerPersonalStatus(text: "Back Monday", provenance: .publicAnnounce, updatedAt: now.addingTimeInterval(-2 * 3600 - 5))
        #expect(shared.sourceSymbol == "lock")
        #expect(announced.sourceSymbol == "globe")
        let active = ContactStatusLine(status: shared, activity: .active, now: now)
        #expect(active.text == "Shared privately · Active")
        let recent = ContactStatusLine(status: announced, activity: .heardRecently, now: now)
        #expect(recent.text == "Public · Heard recently")
        #expect(!active.text.contains("ago") && !recent.text.contains("Announced"))
        #expect(announced.isPublic)
        #expect(!shared.isPublic)
    }

    @Test("Removing or expiring the status leaves the activity alone")
    func cleared() {
        let line = ContactStatusLine(status: nil, activity: .active, now: now)
        #expect(line.text == "Active")
        #expect(line.accessibilityLabel == "Active")
        #expect(line.spokenHeader(name: "Luca") == ["Luca", "Active"])
    }

    @Test("VoiceOver reads the name, the note, the source, then the reachability")
    func spokenOrder() {
        let shared = PeerPersonalStatus(text: "At the lake", provenance: .privateContact, updatedAt: now.addingTimeInterval(-60))
        let connected = ContactStatusLine(status: shared, activity: .connected, now: now)
        #expect(connected.text == "Shared privately · Connected")
        #expect(connected.spokenHeader(name: "Luca") == [
            "Luca",
            "Personal status: \u{2068}At the lake\u{2069}",
            "Shared privately, direct link open",
        ])
        let announced = PeerPersonalStatus(text: "Back Monday", provenance: .publicAnnounce, updatedAt: now.addingTimeInterval(-3 * 3600))
        let spoken = ContactStatusLine(status: announced, activity: .heardRecently, now: now).spokenHeader(name: "Alice")
        #expect(spoken == ["Alice", "Personal status: \u{2068}Back Monday\u{2069}", "Public, Heard recently"])
        #expect(spoken.allSatisfy { !$0.contains("ago") && !$0.contains("Received") })
    }

    @Test("New chat rows show the compact address and the time since the peer was last heard")
    func candidateLine() {
        let destination = Data([0xAA, 0x3C] + Array(repeating: 0x00, count: 12) + [0x82, 0x17])
        /// The line of a peer heard `seconds` ago, and what VoiceOver says of the time.
        func line(_ seconds: TimeInterval?) -> [String] {
            let heard = seconds.map { now.addingTimeInterval(-$0) }
            return [ContactFormatting.candidateLine(destination, lastHeard: heard, now: now), ContactFormatting.spokenElapsed(since: heard, now: now)]
        }
        #expect(line(59) == ["aa3c…8217 · Just now", "heard just now"])
        #expect(line(-600) == ["aa3c…8217 · Just now", "heard just now"], "a clock change")
        #expect(line(60) == ["aa3c…8217 · 1 min ago", "heard 1 min ago"])
        #expect(line(45 * 60) == ["aa3c…8217 · 45 min ago", "heard 45 min ago"])
        #expect(line(3 * 3600) == ["aa3c…8217 · 3 h ago", "heard 3 h ago"])
        #expect(line(26 * 3600) == ["aa3c…8217 · 1 d ago", "heard 1 d ago"])
        #expect(line(nil) == ["aa3c…8217 · Not heard yet", "Not heard yet"])
        // The header and contact details keep their two hours.
        #expect(ContactActivity(isLinkOpen: false, lastHeard: now.addingTimeInterval(-45 * 60), now: now).text(now: now) == "Active")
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
