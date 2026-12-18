// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
import MessengerCore
import Testing

@Suite("Composer length ring")
struct ComposerMeterTests {
    /// The provisional limit of the design, from `MessageLimits`.
    let limit = MessageLimits.maximumContentLength

    /// A draft of `bytes` ASCII letters, with an optional suffix.
    func ascii(_ bytes: Int, _ suffix: String = "") -> String {
        String(repeating: "a", count: bytes) + suffix
    }

    @Test("The limit and its thresholds live in MessageLimits: 16 000, 12 800 and 15 200 bytes")
    func thresholds() {
        #expect(limit == 16_000)
        #expect(MessageLimits.lengthRingVisibleFraction == 0.8)
        #expect(MessageLimits.lengthRingWarningFraction == 0.95)
        #expect(ComposerMeter.visibleThreshold(limit: limit) == 12_800)
        #expect(ComposerMeter.warningThreshold(limit: limit) == 15_200)
    }

    @Test("Bands and Send at each boundary of the 16 000-byte limit")
    func bands() {
        let cases: [(bytes: Int, band: ComposerMeter.Band, canSend: Bool)] = [
            (1, .quiet, true),
            (12_799, .quiet, true),
            (12_800, .neutral, true),
            (15_199, .neutral, true),
            (15_200, .warning, true),
            (15_999, .warning, true),
            (16_000, .warning, true),
            (16_001, .over, false),
        ]
        for item in cases {
            let draft = MessageDraft(text: ascii(item.bytes), limit: limit)
            let meter = ComposerMeter(draft: draft)
            #expect(meter.band == item.band, "\(item.bytes) bytes")
            #expect(draft.canSend == item.canSend, "\(item.bytes) bytes")
            #expect(meter.isVisible == (item.band != .quiet), "\(item.bytes) bytes")
            #expect((meter.repairText != nil) == (item.band == .over), "\(item.bytes) bytes")
        }
    }

    @Test("The exact text is counted, whitespace and line breaks included; blank drafts stay unsendable")
    func exactText() {
        #expect(MessageDraft(text: "  hi\n", limit: limit).byteCount == 5)
        #expect(!MessageDraft(text: "", limit: limit).canSend)
        #expect(!MessageDraft(text: " \n\t ", limit: limit).canSend)
        // Trailing spaces push a full draft over: they are part of what is sent.
        let padded = MessageDraft(text: ascii(15_999, "  "), limit: limit)
        #expect(padded.isTooLong)
        #expect(ComposerMeter(draft: padded).excessCharacters == 1)
    }

    @Test("The repair counts whole characters to remove from the end")
    func excessCharacters() {
        // 👩🏽‍🚀 is one character of 15 bytes.
        let astronaut = "👩🏽‍🚀"
        #expect(astronaut.utf8.count == 15)
        #expect(ComposerMeter(text: ascii(15_999, astronaut), limit: limit).repairText == "Remove 1 character")
        #expect(ComposerMeter(text: ascii(15_999, astronaut + "?"), limit: limit).repairText == "Remove 2 characters")
        #expect(ComposerMeter(text: ascii(16_005), limit: limit).excessCharacters == 5)
        // A flag is one character of 8 bytes; the first flag fits, the second does not.
        #expect(ComposerMeter(text: ascii(15_990, "🇮🇹🇫🇷"), limit: limit).excessCharacters == 1)
        #expect(ComposerMeter(text: ascii(15_998, "🇮🇹"), limit: limit).excessCharacters == 1)
        // A decomposed accent (e + U+0301) is one character of 3 bytes.
        #expect(ComposerMeter(text: ascii(15_999, "e\u{301}"), limit: limit).excessCharacters == 1)
        #expect(ComposerMeter(text: ascii(15_998, "e\u{301}x"), limit: limit).excessCharacters == 2)
        // A joined family is one character of 25 bytes.
        #expect(ComposerMeter(text: ascii(15_990, "👨‍👩‍👧‍👦"), limit: limit).excessCharacters == 1)
        // Nothing to remove when the text fits.
        #expect(ComposerMeter.excessCharacters(in: ascii(16_000), limit: limit) == 0)
        #expect(ComposerMeter.excessCharacters(in: ascii(15_985, astronaut), limit: limit) == 0)
    }

    @Test("The ring fills with the size and reads a rounded-down percentage")
    func accessibleValue() {
        func value(_ bytes: Int) -> String {
            ComposerMeter(text: ascii(bytes), limit: limit).accessibilityValue
        }
        #expect(ComposerMeter.accessibilityLabel == "Message length")
        #expect(value(12_800) == "80% of the limit.")
        #expect(value(15_199) == "94% of the limit.")
        #expect(value(15_200) == "95% of the limit. Approaching the limit.")
        #expect(value(16_000) == "100% of the limit. At the limit.")
        #expect(value(16_001) == "Over 100% of the limit.")
        #expect(value(16_160) == "101% of the limit. Message too long.")
        #expect(ComposerMeter(text: ascii(8_000), limit: limit).fraction == 0.5)
        #expect(ComposerMeter(text: ascii(16_001), limit: limit).fraction == 1)
    }

    @Test("Crossing 95% from below and crossing the limit are each announced once")
    func announcements() {
        let neutral = ComposerMeter(text: ascii(13_000), limit: limit)
        let warning = ComposerMeter(text: ascii(15_500), limit: limit)
        let over = ComposerMeter(text: ascii(16_042), limit: limit)
        #expect(warning.announcement(from: .neutral) == "Approaching the message limit.")
        #expect(warning.announcement(from: .quiet) == "Approaching the message limit.")
        #expect(over.announcement(from: .warning) == "Message too long. Remove 42 characters.")
        // A paste that crosses both boundaries only announces the overflow.
        #expect(over.announcement(from: .quiet) == "Message too long. Remove 42 characters.")
        // Edits within a band, and returning from overflow, stay quiet.
        #expect(warning.announcement(from: .warning) == nil)
        #expect(over.announcement(from: .over) == nil)
        #expect(warning.announcement(from: .over) == nil)
        #expect(neutral.announcement(from: .warning) == nil)
        #expect(neutral.announcement(from: .quiet) == nil)
        #expect(ComposerMeter(text: ascii(10), limit: limit).announcement(from: .over) == nil)
        #expect(ComposerMeter(text: ascii(16_001), limit: limit).announcement(from: .warning)
            == "Message too long. Remove 1 character.")
    }

    @Test("The demo drafts have the exact sizes of the composer boards")
    func demoDrafts() throws {
        #expect(DemoNetwork.fieldReport(bytes: 12_800).utf8.count == 12_800)
        #expect(DemoNetwork.fieldReport(bytes: 16_000).hasSuffix("The route to the cabin is clear."))
        let samples: [(String, Int)] = [("near", 12_800), ("warning", 15_200), ("exact", 16_000)]
        for (name, bytes) in samples {
            #expect(try #require(DemoNetwork.draftSample(named: name)).utf8.count == bytes, "\(name)")
        }
        let over = ComposerMeter(text: try #require(DemoNetwork.draftSample(named: "over")), limit: limit)
        #expect(over.band == .over)
        #expect(over.repairText == "Remove 42 characters")
        let overOne = ComposerMeter(text: try #require(DemoNetwork.draftSample(named: "over-one")), limit: limit)
        #expect(overOne.repairText == "Remove 1 character")
        #expect(ComposerMeter(text: try #require(DemoNetwork.draftSample(named: "everyday")), limit: limit).band == .quiet)
        #expect(DemoNetwork.draftSample(named: "unknown") == nil)
    }
}
