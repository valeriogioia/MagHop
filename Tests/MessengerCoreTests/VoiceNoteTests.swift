// MagHop - Copyright (c) 2026 Valerio Gioia
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE, LICENSE-EXCEPTION (App Store permission) and NOTICE in the repository root.

import Foundation
@testable import MessengerCore
import RNSKit
import Testing

/// One second of a speech-like tone at the codec rate.
private func tone(seconds: Double, amplitude: Double = 0.4) -> [Float] {
    (0 ..< Int(48_000 * seconds)).map { index in
        let time = Double(index) / 48_000
        return Float(amplitude * sin(2 * .pi * 220 * time) + amplitude / 2 * sin(2 * .pi * 660 * time))
    }
}

@Suite("Voice recorder flow")
struct VoiceRecorderFlowTests {
    /// A kept note for the review phase.
    private let note = VoiceNoteDraft(mode: LXMFAudioMode.opusOgg, data: Data(repeating: 1, count: 100), duration: 2)

    /// A flow that is recording.
    private func recording() -> VoiceRecorderFlow {
        var flow = VoiceRecorderFlow()
        _ = flow.start(access: .granted)
        return flow
    }

    @Test("Granted access starts recording and announces once")
    func grantedStarts() {
        var flow = VoiceRecorderFlow()
        let effects = flow.start(access: .granted)
        #expect(flow.phase == .recording)
        #expect(effects == [.startCapture, .announce(VoiceRecorderFlow.startedAnnouncement)])
        #expect(flow.start(access: .granted).isEmpty)
    }

    @Test("Undetermined access asks, and the answer decides")
    func asksFirst() {
        var flow = VoiceRecorderFlow()
        #expect(flow.start(access: .undetermined) == [.requestPermission])
        #expect(flow.phase == .askingPermission)
        _ = flow.accessChanged(.denied)
        #expect(flow.phase == .accessOff(restricted: false))

        var allowed = VoiceRecorderFlow()
        _ = allowed.start(access: .undetermined)
        #expect(allowed.accessChanged(.granted).contains(.startCapture))
        #expect(allowed.phase == .recording)
    }

    @Test("Denied and restricted access keep the draft: closing finishes with nil")
    func accessOff() {
        var denied = VoiceRecorderFlow()
        #expect(denied.start(access: .denied).isEmpty)
        #expect(denied.phase == .accessOff(restricted: false))
        // Still off on return from Settings: nothing happens.
        #expect(denied.accessChanged(.denied).isEmpty)
        // Turned on in Settings: recording starts.
        #expect(denied.accessChanged(.granted).contains(.startCapture))

        var restricted = VoiceRecorderFlow()
        _ = restricted.start(access: .restricted)
        #expect(restricted.phase == .accessOff(restricted: true))
        #expect(restricted.cancel() == [.finish(nil)])
        #expect(restricted.cancel().isEmpty)
    }

    @Test("Cancel drops only the current take and finishes with nil")
    func cancelDropsTake() {
        var flow = recording()
        let effects = flow.cancel()
        #expect(effects == [.discardCapture, .announce("Recording canceled."), .finish(nil)])
        #expect(flow.phase == .finished)
        // Finishes once only.
        #expect(flow.cancel().isEmpty)
        #expect(flow.stop().isEmpty)
    }

    @Test("Stop opens review without finishing")
    func stopOpensReview() {
        var flow = recording()
        #expect(flow.stop() == [.stopCapture])
        #expect(flow.phase == .encoding)
        let effects = flow.encoded(note)
        #expect(flow.phase == .review(note))
        #expect(effects == [.announce(VoiceRecorderFlow.stoppedAnnouncement)])
        #expect(!effects.contains { if case .finish = $0 { return true } else { return false } })
    }

    @Test("Only Add hands the note over; removing in review finishes with nil")
    func addIsExplicit() {
        var flow = recording()
        _ = flow.stop()
        _ = flow.encoded(note)
        // Nothing else finishes with the note.
        #expect(flow.stop().isEmpty)
        #expect(flow.accessChanged(.granted).isEmpty)
        var removed = flow
        #expect(removed.cancel() == [.stopPlayback, .finish(nil)])
        #expect(flow.add() == [.stopPlayback, .finish(note)])
        #expect(flow.phase == .finished)
        #expect(flow.add().isEmpty)
    }

    @Test("Record again replaces the take under review")
    func recordAgain() {
        var flow = recording()
        _ = flow.stop()
        _ = flow.encoded(note)
        #expect(flow.recordAgain() == [.stopPlayback, .startCapture, .announce(VoiceRecorderFlow.startedAnnouncement)])
        #expect(flow.phase == .recording)
    }

    @Test("A take that is too short or fails offers to record again")
    func shortAndFailed() {
        var flow = recording()
        _ = flow.stop()
        _ = flow.encoded(VoiceNoteDraft(data: Data([1]), duration: 0.2))
        guard case .failed = flow.phase else {
            Issue.record("expected failed")
            return
        }
        #expect(flow.recordAgain().contains(.startCapture))
        let effects = flow.failed("The microphone couldn’t start. Try again.")
        #expect(effects.first == .discardCapture)
        #expect(flow.cancel() == [.finish(nil)])
    }
}

@Suite("Voice take")
struct VoiceTakeTests {
    @Test("Duration follows the samples and the meter keeps the latest levels")
    func durationAndLevels() {
        var take = VoiceTake(levelCount: 4)
        for _ in 0 ..< 10 {
            take.append(Array(tone(seconds: 0.1)))
        }
        #expect(abs(take.duration - 1.0) < 0.001)
        #expect(take.levels.count == 4)
        #expect(take.levels.allSatisfy { $0 > 0.5 })
        take.append(Array(repeating: 0, count: 4800))
        #expect(take.levels.last == 0)
    }

    @Test("Level maps RMS on a 50 dB scale")
    func level() {
        #expect(VoiceTake.level(of: []) == 0)
        #expect(VoiceTake.level(of: [0, 0]) == 0)
        #expect(VoiceTake.level(of: [1, -1]) == 1)
        let quiet = VoiceTake.level(of: [Float](repeating: 0.01, count: 100))
        #expect(abs(quiet - 0.2) < 0.01)
    }

    @Test("A take stops growing at the maximum duration")
    func maximum() {
        var take = VoiceTake()
        let minute = [Float](repeating: 0.1, count: 48_000 * 60)
        for _ in 0 ..< 6 {
            take.append(minute)
        }
        #expect(take.duration == VoiceRecorderFlow.maximumDuration)
        #expect(take.isFull)
    }

    @Test("A take encodes to Ogg Opus that decodes back with its duration")
    func encodeRoundTrip() throws {
        var take = VoiceTake()
        take.append(tone(seconds: 1.5))
        let note = try take.encode()
        #expect(note.mode == LXMFAudioMode.opusOgg)
        #expect(note.duration == 1.5)
        let stream = try OggOpusStream.read(note.data)
        #expect(abs(stream.duration - 1.5) < 0.03)
        #expect(VoiceNotePlayability.decide(mode: note.mode, data: note.data) == .playable(duration: stream.duration))
        let decoded = try OpusVoiceCodec.decode(note.data)
        #expect(abs(Double(decoded.count) / 48_000 - 1.5) < 0.03)
    }
}

@Suite("Voice note presentation")
struct VoiceNotePresentationTests {
    @Test("Only parsable Ogg Opus plays; Codec2, Opus profiles, custom and junk are saved")
    func playability() throws {
        let ogg = try OpusVoiceCodec.encode(samples: tone(seconds: 0.5))
        guard case .playable = VoiceNotePlayability.decide(mode: LXMFAudioMode.opusOgg, data: ogg) else {
            Issue.record("Ogg Opus should play")
            return
        }
        for mode in [LXMFAudioMode.codec2_700C, LXMFAudioMode.codec2_2400, LXMFAudioMode.codec2_3200,
                     LXMFAudioMode.opusLBW, LXMFAudioMode.opusHQ, LXMFAudioMode.custom] {
            #expect(VoiceNotePlayability.decide(mode: mode, data: ogg) == .saveOnly)
        }
        #expect(VoiceNotePlayability.decide(mode: LXMFAudioMode.opusOgg, data: Data([0x4F, 0x67, 0x67])) == .saveOnly)
        #expect(VoiceNotePlayability.decide(mode: LXMFAudioMode.opusOgg, data: Data()) == .saveOnly)
    }

    @Test("Clock, position and spoken durations")
    func text() {
        #expect(VoiceNoteText.clock(4.9) == "0:04")
        #expect(VoiceNoteText.clock(65) == "1:05")
        #expect(VoiceNoteText.clock(-3) == "0:00")
        #expect(VoiceNoteText.clock(.nan) == "0:00")
        #expect(VoiceNoteText.position(2, of: 6) == "0:02 / 0:06")
        #expect(VoiceNoteText.position(9, of: 6) == "0:06 / 0:06")
        #expect(VoiceNoteText.position(2, of: nil) == "0:02")
        #expect(VoiceNoteText.spokenDuration(1) == "1 second")
        #expect(VoiceNoteText.spokenDuration(6.2) == "6 seconds")
        #expect(VoiceNoteText.spokenDuration(65) == "1 minute 5 seconds")
        #expect(VoiceNoteText.spokenDuration(120) == "2 minutes")
        #expect(VoiceNoteText.controlLabel(owner: "Maya Chen", duration: 6, isPlaying: false) == "Play, Maya Chen, voice note, 6 seconds")
        #expect(VoiceNoteText.controlLabel(owner: "You", duration: nil, isPlaying: true) == "Pause, You, voice note")
        #expect(VoiceNoteText.seekValue(2, of: 6) == "0:02 of 0:06")
    }

    @Test("Waveform bars scale to the peak and track the played part")
    func waveform() {
        #expect(VoiceWaveform.placeholder.count == VoiceWaveform.barCount)
        #expect(VoiceWaveform.bars(fromLevels: [0.25, 0.5, 0]) == [0.5, 1, 0.08])
        #expect(VoiceWaveform.bars(fromLevels: [0, 0]) == [0.08, 0.08])
        #expect(VoiceWaveform.playedBars(count: 36, position: 2, duration: 6) == 12)
        #expect(VoiceWaveform.playedBars(count: 36, position: 10, duration: 6) == 36)
        #expect(VoiceWaveform.playedBars(count: 36, position: 1, duration: 0) == 0)
    }
}
