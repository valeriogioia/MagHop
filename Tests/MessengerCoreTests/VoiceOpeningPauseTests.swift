// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// Generated PCM at 48 kHz: sections of tone, digital silence or noise.
private enum PCM {
    static let rate = 48_000.0

    /// A speech-like tone.
    static func tone(_ seconds: Double, amplitude: Float = 0.3) -> [Float] {
        (0 ..< Int(rate * seconds)).map { index in
            let time = Double(index) / rate
            return amplitude * Float(sin(2 * .pi * 220 * time) + 0.5 * sin(2 * .pi * 660 * time)) / 1.5
        }
    }

    /// Digital silence.
    static func silence(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(rate * seconds))
    }

    /// Deterministic uniform noise of peak `amplitude`.
    static func noise(_ seconds: Double, amplitude: Float, seed: UInt64 = 7) -> [Float] {
        var state = seed
        return (0 ..< Int(rate * seconds)).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Float(state >> 40) / Float(1 << 24)
            return amplitude * (unit * 2 - 1)
        }
    }

    /// Adds two sections sample by sample (the shorter is padded).
    static func mix(_ first: [Float], _ second: [Float]) -> [Float] {
        (0 ..< max(first.count, second.count)).map { index in
            (index < first.count ? first[index] : 0) + (index < second.count ? second[index] : 0)
        }
    }
}

@Suite("Opening silence detector")
struct OpeningSilenceTests {
    @Test("Speech at 1.3 s gives a 1.1 s trim, keeping 0.2 s before it")
    func speechAfterPause() {
        let samples = PCM.silence(1.3) + PCM.tone(1.5)
        let analysis = OpeningSilence.analyze(samples, sampleRate: PCM.rate)
        #expect(analysis.lead.map { abs($0 - 1.3) < 1e-9 } == true)
        #expect(abs(analysis.trim - 1.1) < 1e-9)
        #expect(analysis.countsTowardSuggestion)
        #expect(analysis.trimmed(samples).count == samples.count - Int(1.1 * PCM.rate))
    }

    @Test("Pauses in the middle and the tail are kept")
    func middlePausesKept() {
        let samples = PCM.silence(1.3) + PCM.tone(0.7) + PCM.silence(1.0) + PCM.tone(1.0) + PCM.silence(0.8)
        let analysis = OpeningSilence.analyze(samples, sampleRate: PCM.rate)
        let kept = analysis.trimmed(samples)
        #expect(abs(analysis.trim - 1.1) < 1e-9)
        #expect(kept.count == samples.count - Int(1.1 * PCM.rate))
        #expect(Array(kept.suffix(Int(2.8 * PCM.rate))) == Array(samples.suffix(Int(2.8 * PCM.rate))))
    }

    @Test("A silent take stays intact")
    func silentTake() {
        let quiet = PCM.noise(3, amplitude: 0.001)
        let analysis = OpeningSilence.analyze(quiet, sampleRate: PCM.rate)
        #expect(analysis.outcome == .silent)
        #expect(analysis.trimSamples == 0)
        #expect(analysis.trimmed(quiet) == quiet)
        #expect(!analysis.countsTowardSuggestion)
        #expect(OpeningSilence.analyze(PCM.silence(3), sampleRate: PCM.rate).outcome == .silent)
    }

    @Test("A too-short take, or a cut that would leave less than the minimum, stays intact")
    func tooShort() {
        #expect(OpeningSilence.analyze(PCM.tone(0.3), sampleRate: PCM.rate).outcome == .tooShort)
        // 1.3 s of silence and 0.3 s of sound: cutting 1.1 s would leave 0.5 s minus a sliver.
        let short = PCM.silence(1.3) + PCM.tone(0.29)
        let analysis = OpeningSilence.analyze(short, sampleRate: PCM.rate)
        #expect(analysis.lead != nil)
        #expect(analysis.trimSamples == 0)
    }

    @Test("Speech over a noisy floor is found; noise as loud as the speech is uncertain")
    func noisyFloor() {
        let floor = PCM.noise(3, amplitude: 0.02)
        let noisy = PCM.mix(floor, PCM.silence(1.3) + PCM.tone(1.7))
        let analysis = OpeningSilence.analyze(noisy, sampleRate: PCM.rate)
        #expect(abs(analysis.trim - 1.1) < 1e-9)

        let loud = PCM.mix(PCM.noise(3, amplitude: 0.25), PCM.silence(1.3) + PCM.tone(1.7))
        let unsure = OpeningSilence.analyze(loud, sampleRate: PCM.rate)
        #expect(unsure.outcome == .uncertain)
        #expect(unsure.trimSamples == 0)
    }

    @Test("Levels measured on phone-recorded notes: a room-noise floor and a quiet hiss with a soft bump")
    func phoneLevels() {
        // A noisy room: floor about -51 dBFS, speech about -20 dBFS from 1.66 s.
        let room = PCM.mix(PCM.noise(4.9, amplitude: 0.0049), PCM.silence(1.66) + PCM.tone(3.24, amplitude: 0.19))
        let noisy = OpeningSilence.analyze(room, sampleRate: PCM.rate)
        #expect(noisy.lead.map { abs($0 - 1.66) < 1e-9 } == true)
        #expect(abs(noisy.trim - 1.46) < 1e-9)
        #expect(noisy.countsTowardSuggestion)
        // A quiet room: floor about -80 dBFS, a -65 dBFS rustle from 0.74 s, speech about -25 dBFS
        // from 1.0 s. The rustle stays below the -55 dBFS threshold and is cut with the pause.
        let quiet = PCM.mix(
            PCM.noise(3.7, amplitude: 0.00017),
            PCM.silence(0.74) + PCM.noise(0.26, amplitude: 0.00097, seed: 11) + PCM.tone(2.7, amplitude: 0.107)
        )
        let soft = OpeningSilence.analyze(quiet, sampleRate: PCM.rate)
        #expect(soft.lead.map { abs($0 - 1.0) < 1e-9 } == true)
        #expect(abs(soft.trim - 0.8) < 1e-9)
    }

    @Test("A click before the speech does not count as the first sound")
    func clickIgnored() {
        var samples = PCM.silence(1.3) + PCM.tone(1.5)
        for index in 9_600 ..< 9_960 { samples[index] = 0.5 }
        #expect(abs(OpeningSilence.analyze(samples, sampleRate: PCM.rate).trim - 1.1) < 1e-9)
    }

    @Test("Speech from the start is not cut")
    func noLead() {
        let analysis = OpeningSilence.analyze(PCM.tone(0.3) + PCM.silence(0.5) + PCM.tone(1), sampleRate: PCM.rate)
        #expect(analysis.trimSamples == 0)
        #expect(!analysis.countsTowardSuggestion)
    }

    @Test("Encoding a take cuts only with the preference on and keeps the measured lead")
    func encodeTake() throws {
        var take = VoiceTake()
        take.append(PCM.silence(1.3) + PCM.tone(1.0))
        let kept = try take.encode(skippingOpeningPause: false)
        #expect(kept.trimmedLead == nil)
        #expect(kept.openingSilence.map { abs($0 - 1.3) < 1e-9 } == true)
        #expect(kept.takeID == take.id)
        #expect(abs((kept.duration ?? 0) - 2.3) < 1e-9)
        let cut = try take.encode(skippingOpeningPause: true)
        #expect(cut.trimmedLead.map { abs($0 - 1.1) < 1e-9 } == true)
        #expect(abs((cut.duration ?? 0) - 1.2) < 1e-9)
        #expect(cut.data.count < kept.data.count)
    }
}

@Suite("Opening pause in the recorder and the store")
struct OpeningPauseFlowTests {
    /// A cut take in review.
    private let cut = VoiceNoteDraft(data: Data(repeating: 1, count: 100), duration: 1.2, trimmedLead: 1.1, openingSilence: 1.3)

    @Test("Keep original replaces a cut take in review, once")
    func keepOriginal() {
        var flow = VoiceRecorderFlow()
        _ = flow.start(access: .granted)
        _ = flow.stop()
        let effects = flow.encoded(cut)
        #expect(effects == [.announce(VoiceRecorderFlow.stoppedAnnouncement + " 1.1 s removed from the start.")])
        #expect(flow.keepOriginal() == [.stopPlayback, .encodeOriginal])
        let original = VoiceNoteDraft(data: Data(repeating: 2, count: 150), duration: 2.3, openingSilence: 1.3)
        _ = flow.restoredOriginal(original)
        #expect(flow.phase == .review(original))
        #expect(flow.keepOriginal().isEmpty)
    }

    @Test("The cut amount stays in local metadata and off the wire")
    func localMetadataOnly() throws {
        var draft = AttachmentDraft()
        draft.setVoice(cut)
        #expect(draft.outgoing.voiceTrimmedLead == 1.1)
        #expect(draft.fields().audio?.data == cut.data)
        let restored = AttachmentDraft.restoring(
            [StoredAttachment(kind: .audio, name: "Voice note.ogg", size: 100, audioMode: LXMFAudioMode.opusOgg, duration: 1.2, trimmedLead: 1.1)],
            fields: draft.fields()
        )
        #expect(restored.voice?.trimmedLead == 1.1)
        #expect(restored.voice?.openingSilence == nil)
        let record = StoredAttachment(kind: .audio, name: "Voice note.ogg", size: 100, trimmedLead: 1.1)
        let decoded = try JSONDecoder().decode(StoredAttachment.self, from: JSONEncoder().encode(record))
        #expect(decoded.trimmedLead == 1.1)
        let legacy = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"audio","name":"a","size":1,"usability":"ready","isRemoved":false}"#
        #expect(try JSONDecoder().decode(StoredAttachment.self, from: Data(legacy.utf8)).trimmedLead == nil)
    }
}

@Suite("Opening pause suggestion")
struct VoicePauseSuggestionTests {
    /// A fresh recording sent with `lead` seconds of opening silence.
    private func note(lead: Double?, take: UUID = UUID()) -> VoiceNoteDraft {
        VoiceNoteDraft(data: Data([1]), duration: 3, openingSilence: lead, takeID: take)
    }

    @Test("The first qualifying send offers the card; notes up to 1 s and non-fresh notes do not")
    func firstSend() {
        var state = VoicePauseSuggestion()
        func send(_ voice: VoiceNoteDraft?) -> Bool { state.noteAcceptedSend(voice, skipping: false) }
        #expect(!send(note(lead: 0.9)))
        #expect(!send(note(lead: 1.0)))
        #expect(!send(note(lead: nil)))
        #expect(!send(nil))
        #expect(!send(VoiceNoteDraft(data: Data([1]), openingSilence: 2)))
        #expect(!state.shouldOffer(skipping: false))
        #expect(send(note(lead: 1.4)))
        #expect(state.qualifyingNotes == 1)
        #expect(state.shouldOffer(skipping: false))
        #expect(!state.shouldOffer(skipping: true))
        state.markShown()
        #expect(!state.shouldOffer(skipping: false))
        #expect(!send(note(lead: 3)))
    }

    @Test("The first received note played with a long opening silence offers the card")
    func firstReceivedPlay() {
        var state = VoicePauseSuggestion()
        func play(_ lead: TimeInterval?) -> Bool { state.noteReceivedPlay(lead: lead, skipping: false) }
        #expect(!play(nil))
        #expect(!play(0.8))
        #expect(!play(1.0))
        #expect(!state.shouldOffer(skipping: false))
        #expect(play(1.6))
        #expect(state.shouldOffer(skipping: false))
        state.markShown()
        #expect(!play(2))
        #expect(!state.shouldOffer(skipping: false))
        var skipping = VoicePauseSuggestion()
        let counted = skipping.noteReceivedPlay(lead: 2, skipping: true)
        #expect(!counted)
    }

    @Test("Sends while the preference is on do not count")
    func skippingDoesNotCount() {
        var state = VoicePauseSuggestion()
        let counted = state.noteAcceptedSend(note(lead: 2), skipping: true)
        #expect(!counted)
        #expect(state.qualifyingNotes == 0)
    }

    /// Fresh UserDefaults for one test.
    private func defaults() -> UserDefaults {
        let name = "VoicePauseSuggestionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("The count and the shown flag persist; Not Now dismisses for good")
    @MainActor
    func persistence() {
        let store = defaults()
        let preferences = VoiceNotePreferences(defaults: store)
        #expect(!preferences.skipsOpeningPause)
        preferences.noteAcceptedSend(note(lead: 1.5))
        #expect(preferences.offersSuggestion)
        #expect(VoiceNotePreferences(defaults: store).offersSuggestion)
        preferences.declineSuggestion()
        preferences.noteReceivedPlay(lead: 2)
        #expect(!preferences.offersSuggestion)
        let reloaded = VoiceNotePreferences(defaults: store)
        #expect(!reloaded.offersSuggestion)
        #expect(reloaded.suggestion.wasShown)
        #expect(!reloaded.skipsOpeningPause)
    }

    @Test("Turn On applies the preference and ends the suggestion")
    @MainActor
    func turnOn() {
        let store = defaults()
        let preferences = VoiceNotePreferences(defaults: store)
        preferences.noteAcceptedSend(note(lead: 1.5))
        preferences.acceptSuggestion()
        let reloaded = VoiceNotePreferences(defaults: store)
        #expect(reloaded.skipsOpeningPause)
        #expect(!reloaded.offersSuggestion)
    }

    @Test("A choice in Settings suppresses the suggestion, even when switched off again")
    @MainActor
    func settingsSuppress() {
        let store = defaults()
        let preferences = VoiceNotePreferences(defaults: store)
        preferences.chooseInSettings(true)
        preferences.chooseInSettings(false)
        preferences.noteAcceptedSend(note(lead: 1.5))
        preferences.noteReceivedPlay(lead: 2)
        #expect(!preferences.offersSuggestion)
        #expect(!VoiceNotePreferences(defaults: store).offersSuggestion)
    }
}

@Suite("Voice note playback range and speed")
struct VoicePlaybackTests {
    @Test("Positions map to the file after the skipped opening, including seeking")
    func offsetMapping() {
        let range = VoicePlaybackRange(offset: 1.4, fullDuration: 7.4)
        #expect(abs(range.playableDuration - 6) < 1e-9)
        #expect(range.playerTime(for: 0) == 1.4)
        #expect(abs(range.playerTime(for: 2) - 3.4) < 1e-9)
        #expect(range.playerTime(for: -1) == 1.4)
        #expect(abs(range.playerTime(for: 10) - 7.4) < 1e-9)
        #expect(range.position(forPlayerTime: 0.5) == 0)
        #expect(abs(range.position(forPlayerTime: 3.4) - 2) < 1e-9)
        #expect(abs(range.position(forPlayerTime: 9) - 6) < 1e-9)
        let whole = VoicePlaybackRange(fullDuration: 7.4)
        #expect(whole.playerTime(for: 2) == 2)
        #expect(whole.playableDuration == 7.4)
        #expect(VoicePlaybackRange(offset: 9, fullDuration: 2).playableDuration == 0)
    }

    @Test("Turning the setting on or off between plays moves a loaded note to the new start")
    func settingChangesBetweenPlays() {
        // Played once with the setting off, finished and rewound to 0, then the setting is on.
        let off = VoicePlaybackRange(fullDuration: 4.9)
        let on = off.replacing(offset: 1.46, atPlayerTime: 0)
        #expect(on.range.offset == 1.46)
        #expect(on.playerTime == 1.46)
        #expect(on.range.position(forPlayerTime: on.playerTime) == 0)
        // Finished with the setting on (rewound to the offset), then the setting is off.
        let back = on.range.replacing(offset: 0, atPlayerTime: 1.46)
        #expect(back.playerTime == 0)
        #expect(back.range.playableDuration == 4.9)
        // Paused inside the skipped part with the setting off: resumes at the new start.
        #expect(off.replacing(offset: 1.46, atPlayerTime: 0.8).playerTime == 1.46)
        // Paused after the pause: keeps its place in the file.
        #expect(abs(off.replacing(offset: 1.46, atPlayerTime: 3).playerTime - 3) < 1e-9)
    }

    @Test("Time left is wall-clock at the rate, rounded up and capped")
    func timeLeft() {
        let range = VoicePlaybackRange(offset: 1.4, fullDuration: 7.4)
        #expect(range.secondsLeft(at: 2, rate: 1.5) == 3)
        #expect(range.secondsLeft(at: 2, rate: 1) == 4)
        #expect(range.secondsLeft(at: 2, rate: 2) == 2)
        #expect(range.secondsLeft(at: 0, rate: 1) == 6)
        #expect(range.secondsLeft(at: 6, rate: 1) == 0)
        #expect(VoicePlaybackRange(fullDuration: 5.6).secondsLeft(at: 0, rate: 1) == 5)
        #expect(VoiceNoteText.timeLeft(3) == "0:03 left")
    }

    @Test("Speed cycles 1× → 1.5× → 2× → 1× and steps stop at the ends")
    func steps() {
        #expect(VoicePlaybackSpeed.normal.next == .faster)
        #expect(VoicePlaybackSpeed.faster.next == .fastest)
        #expect(VoicePlaybackSpeed.fastest.next == .normal)
        #expect(VoicePlaybackSpeed.normal.stepped(up: false) == .normal)
        #expect(VoicePlaybackSpeed.fastest.stepped(up: true) == .fastest)
        #expect(VoicePlaybackSpeed.faster.stepped(up: false) == .normal)
        #expect(VoicePlaybackSpeed.faster.label == "1.5×")
        #expect(VoicePlaybackSpeed.faster.spokenValue == "1.5 times")
        #expect(VoicePlaybackSpeed(storedValue: 0) == .normal)
        #expect(VoicePlaybackSpeed(storedValue: 3) == .normal)
    }

    @Test("The speed persists, starting at 1×")
    @MainActor
    func speedPersists() {
        let name = "VoicePlaybackTests-\(UUID().uuidString)"
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let preferences = VoiceNotePreferences(defaults: store)
        #expect(preferences.speed == .normal)
        preferences.setSpeed(.fastest)
        #expect(VoiceNotePreferences(defaults: store).speed == .fastest)
    }

    @Test("Trim notices use one decimal")
    func notices() {
        #expect(VoiceNoteText.trimmedNotice(1.4) == "1.4 s removed from the start")
        #expect(VoiceNoteText.sentTrimNotice(1.4) == "1.4 s removed from the start before sending.")
        #expect(VoiceNoteText.playbackSkipNotice(1.4)
            == "Playback skips the first 1.4 s. Saved and shared copies include the full recording.")
    }
}
