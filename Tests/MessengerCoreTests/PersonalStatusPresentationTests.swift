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
        #expect(draft.hintText == "Save to clear your status.")
        draft.text = "  "
        #expect(draft.hintText == "Save to clear your status." && draft.clearsSaved)
        let empty = PersonalStatusDraft(OwnPersonalStatus())
        #expect(empty.hintText == "Up to 50 bytes. Emoji can use several bytes.")
    }

    @Test("The old text is mentioned only while Save would change, clear or restrict a public status")
    func delay() {
        let delay = "Your old status may stay visible for up to 24 hours in MagHop and longer in other apps."
        let saved = PersonalStatusDraft(OwnPersonalStatus(text: "On a hike", audience: .everyone))
        #expect(saved.delayNote == nil, "unchanged")
        #expect(saved.saveDescription == "Saves the status and who can see it.")
        for text in ["Away", "", "  ", String(repeating: "a", count: 51)] {
            var draft = saved
            draft.text = text
            #expect(draft.delayNote == delay)
            #expect(draft.fieldDescription.contains(delay))
            #expect(draft.saveDescription == (draft.canSave ? "Saves the status and who can see it. " + delay : "Remove 1 character."))
            draft.text = saved.text
            #expect(draft.delayNote == nil, "changed back")
        }
        for audience in [StatusAudience.contacts, .chats, .nobody] {
            var draft = saved
            draft.audience = audience
            #expect(draft.delayNote == delay)
            // A private status, and the first public one.
            var other = PersonalStatusDraft(OwnPersonalStatus(text: "On a hike", audience: audience))
            other.text = "Away"
            #expect(other.delayNote == nil)
            other.audience = .everyone
            #expect(other.delayNote == nil)
        }
        var first = PersonalStatusDraft(OwnPersonalStatus(text: "", audience: .everyone))
        first.text = "Away"
        #expect(first.delayNote == nil)
    }

    @Test("VoiceOver reads the audience, its meaning and the correction with the field")
    func fieldDescription() {
        var draft = PersonalStatusDraft(OwnPersonalStatus(text: "", audience: .everyone))
        #expect(draft.fieldDescription == "Everyone. Anyone on the network can read this, including servers. "
            + "Up to 50 bytes. Emoji can use several bytes.")
        draft.text = String(repeating: "a", count: 53)
        #expect(draft.fieldDescription.hasSuffix("53 of 50 bytes. Remove 3 characters."))
    }

    @Test("My profile says who can see the saved status, and an empty one comes first", arguments: [
        (StatusAudience.everyone, "Anyone on the network can read your status."),
        (.contacts, "Only your contacts can see your status."),
        (.chats, "Your status is shared privately with people you chat with."),
        (.nobody, "Your status stays on this device."),
    ])
    func profileFooter(audience: StatusAudience, sentence: String) {
        #expect(OwnPersonalStatus(text: "Busy", audience: audience).profileFooter == "Your name is public. " + sentence)
        #expect(OwnPersonalStatus(text: "", audience: audience).profileFooter == "Your name is public. You haven’t set a status.")
    }
}
